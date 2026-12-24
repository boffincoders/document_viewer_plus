import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

import '../cache/memory_cache.dart';
import '../cache/thumbnail_store.dart';
import '../models/document_exception.dart';
import '../models/document_format.dart';
import '../models/document_info.dart';
import '../models/document_outline.dart';
import '../models/document_renderer_config.dart';
import '../models/document_source.dart';
import '../models/document_text.dart';
import '../platform/platform.dart';
import '../summary/document_summarizer.dart';
import 'cancellation.dart';
import 'doc/doc_adapter.dart';
import 'docx/docx_adapter.dart';
import 'docx/docx_page_adapter.dart';
import 'pdf/pdf_adapter.dart';
import 'pptx/pptx_adapter.dart';
import 'renderer_adapter.dart';
import 'source_loader.dart';
import 'text/text_adapters.dart';
import 'xlsx/xlsx_adapter.dart';

/// Loads, opens and renders documents; owns the thumbnail caches.
///
/// Internal. The public entry points are `DocumentRenderer`,
/// `DocumentViewer` and `DocumentThumbnail`.
class RenderingEngine {
  /// Creates an engine with [config] and [adapters], by default one for each
  /// format this platform can show.
  RenderingEngine({
    List<RendererAdapter>? adapters,
    DocumentRendererConfig config = const DocumentRendererConfig(),
    ThumbnailStore? diskCache,
  }) : _config = config,
       loader = SourceLoader(config),
       memoryCache = MemoryLruCache(config.memoryCacheBytes),
       diskCache = diskCache ?? defaultThumbnailStore(config.diskCacheBytes),
       _adapters = {
         for (final adapter in adapters ?? _defaultAdapters)
           adapter.format: adapter,
       },
       _slots = _Semaphore(config.maxConcurrentRenders);

  static List<RendererAdapter> get _defaultAdapters => [
    const PdfRendererAdapter(),
    hasDocxSurface ? const DocxRendererAdapter() : const DocxPageAdapter(),
    const PptxRendererAdapter(),
    const PptRendererAdapter(),
    const XlsxRendererAdapter(),
    const XlsRendererAdapter(),
    const DocRendererAdapter(),
    const CsvRendererAdapter(),
    const TextRendererAdapter(),
    const MarkdownRendererAdapter(),
  ];

  static RenderingEngine? _instance;

  /// The engine used by the public API.
  static RenderingEngine get instance => _instance ??= RenderingEngine();

  /// Replaces the engine, for tests.
  @visibleForTesting
  static set instance(RenderingEngine? engine) => _instance = engine;

  final Map<DocumentFormat, RendererAdapter> _adapters;

  /// Resolves sources.
  final SourceLoader loader;

  /// The memory thumbnail cache.
  final MemoryLruCache memoryCache;

  /// The persistent thumbnail cache: files in the app's cache
  /// directory, none on the web.
  final ThumbnailStore diskCache;

  final _Semaphore _slots;
  final Map<String, _ThumbnailJob> _inFlight = {};

  DocumentRendererConfig _config;

  /// The active configuration.
  DocumentRendererConfig get config => _config;
  set config(DocumentRendererConfig value) {
    _config = value;
    loader.config = value;
    memoryCache.maxBytes = value.memoryCacheBytes;
    diskCache.maxBytes = value.diskCacheBytes;
    _slots.limit = value.maxConcurrentRenders;
  }

  /// The formats with a registered adapter.
  Set<DocumentFormat> get supportedFormats => _adapters.keys.toSet();

  /// The adapter for [format], or `null`.
  RendererAdapter? adapterFor(DocumentFormat format) =>
      format == DocumentFormat.docx && _config.docxWithoutWebView
      ? const DocxPageAdapter()
      : _adapters[format];

  /// Loads and opens [source]. The caller must dispose the result.
  Future<OpenedDocument> open(
    DocumentSource source, {
    String? password,
    CancellationToken? cancellation,
  }) async {
    final loaded = await loader.load(source, cancellation: cancellation);
    cancellation?.throwIfCancelled();
    final adapter = adapterFor(loaded.format);
    if (adapter == null) {
      throw DocumentException(
        DocumentErrorCode.unsupportedFormat,
        loaded.format == DocumentFormat.unknown
            ? 'The document format is not recognised.'
            : 'The ${loaded.format.name.toUpperCase()} format is not '
                  'supported on this platform.',
      );
    }
    final OpenedDocument opened;
    try {
      opened = await adapter.open(loaded, password: password);
    } on DocumentException {
      rethrow;
    } on Object catch (error) {
      // Adapters should throw DocumentException; never leak anything else.
      throw DocumentException(
        DocumentErrorCode.renderFailed,
        'The document could not be opened.',
        cause: error,
      );
    }
    if (cancellation?.isCancelled ?? false) {
      await opened.dispose();
      throw cancelledException;
    }
    if (opened case final OcrDocument scanned) {
      scanned.ocr = config.ocr;
    }
    return opened;
  }

  /// Opens [source], reads its outline and closes it.
  ///
  /// PDF bookmarks, slide titles, sheet names and Markdown headings are
  /// returned with zero-based pages. Every other format, and a document
  /// without any, returns an empty list. This does not
  /// require a text layer.
  Future<List<DocumentOutlineEntry>> outline(
    DocumentSource source, {
    String? password,
  }) async {
    final opened = await open(source, password: password);
    try {
      return await opened.loadOutline();
    } finally {
      await opened.dispose();
    }
  }

  /// Opens [source], reads its [DocumentInfo] and closes it.
  Future<DocumentInfo> inspect(
    DocumentSource source, {
    String? password,
  }) async {
    final opened = await open(source, password: password);
    try {
      return opened.info;
    } finally {
      await opened.dispose();
    }
  }

  Future<T> _withDocument<T>(
    DocumentSource source,
    String? password,
    Future<T> Function(OpenedDocument opened) action,
  ) async {
    final opened = await open(source, password: password);
    try {
      if (!opened.info.capabilities.text) {
        throw const DocumentException(
          DocumentErrorCode.unsupportedFormat,
          'This format does not support text extraction yet.',
        );
      }
      return await action(opened);
    } finally {
      await opened.dispose();
    }
  }

  /// Opens [source] and returns the text of every page.
  Future<DocumentText> extractText(DocumentSource source, {String? password}) =>
      _withDocument(
        source,
        password,
        (opened) async => DocumentText(await opened.extractText()),
      );

  /// Opens [source] and finds every occurrence of [query].
  Future<List<DocumentSearchMatch>> search(
    DocumentSource source,
    String query, {
    bool caseSensitive = false,
    int? maxMatches,
    String? password,
  }) => _withDocument(
    source,
    password,
    (opened) => opened.search(
      query,
      caseSensitive: caseSensitive,
      maxMatches: maxMatches,
    ),
  );

  /// Opens [source] and summarises its text with [summarizer].
  ///
  /// Throws [DocumentErrorCode.noText] when the document has no text layer.
  Future<DocumentSummary> summarize(
    DocumentSource source, {
    int maxSentences = DocumentSummarizer.defaultMaxSentences,
    DocumentSummarizer summarizer = const DocumentSummarizer(),
    String? password,
  }) async {
    final text = await extractText(source, password: password);
    if (!text.hasText) {
      throw const DocumentException(
        DocumentErrorCode.noText,
        'The document has no extractable text.',
      );
    }
    return summarizer.summarizePages(text.pages, maxSentences: maxSentences);
  }

  /// Returns a PNG thumbnail of [pageIndex], from the cache when possible.
  ///
  /// Identical concurrent requests share one render. At most
  /// [DocumentRendererConfig.maxConcurrentRenders] renders run at once.
  Future<Uint8List> thumbnail(
    DocumentSource source, {
    int pageIndex = 0,
    required int maxWidth,
    required int maxHeight,
    String? password,
    CancellationToken? cancellation,
  }) async {
    if (pageIndex < 0) {
      throw DocumentException(
        DocumentErrorCode.pageOutOfRange,
        'Page index $pageIndex is negative.',
      );
    }
    if (maxWidth <= 0 || maxHeight <= 0) {
      throw ArgumentError('maxWidth and maxHeight must be positive.');
    }
    final documentKey = await loader.cacheKeyOf(source);
    cancellation?.throwIfCancelled();
    // The two ways of drawing Word documents look different.
    final look = _config.docxWithoutWebView ? '|pages' : '';
    final key = '$documentKey|$pageIndex|${maxWidth}x$maxHeight$look';
    final cached = _config.memoryCacheBytes > 0 ? memoryCache.get(key) : null;
    if (cached != null) {
      return cached;
    }
    final running = _inFlight[key];
    // A job whose callers all cancelled may still be winding down; never
    // hand a new caller a cancelled result.
    final job = running != null && !running.isCancelled
        ? running
        : _inFlight[key] = _startJob(
            key,
            _produceThumbnail(
              key,
              source,
              pageIndex: pageIndex,
              maxWidth: maxWidth,
              maxHeight: maxHeight,
              password: password,
            ),
          );
    return job.join(cancellation);
  }

  _ThumbnailJob _startJob(
    String key,
    Future<Uint8List> Function(CancellationToken token) work,
  ) {
    final job = _ThumbnailJob();
    job.run(work).whenComplete(() {
      if (identical(_inFlight[key], job)) {
        _inFlight.remove(key);
      }
    }).ignore();
    return job;
  }

  Future<Uint8List> Function(CancellationToken) _produceThumbnail(
    String key,
    DocumentSource source, {
    required int pageIndex,
    required int maxWidth,
    required int maxHeight,
    String? password,
  }) {
    return (token) async {
      if (_config.diskCacheBytes > 0) {
        final fromDisk = await diskCache.get(key);
        if (fromDisk != null) {
          _remember(key, fromDisk, disk: false);
          return fromDisk;
        }
      }
      await _slots.acquire();
      try {
        token.throwIfCancelled();
        final opened = await open(
          source,
          password: password,
          cancellation: token,
        );
        try {
          if (!opened.info.capabilities.thumbnails) {
            throw const DocumentException(
              DocumentErrorCode.unsupportedFormat,
              'This format does not support thumbnails yet.',
            );
          }
          if (pageIndex > 0 && !opened.info.capabilities.anyPageThumbnail) {
            throw const DocumentException(
              DocumentErrorCode.pageOutOfRange,
              'This format only supports a first-page thumbnail.',
            );
          }
          final png = await opened.renderThumbnail(
            pageIndex: pageIndex,
            maxWidth: maxWidth,
            maxHeight: maxHeight,
            cancellation: token,
          );
          token.throwIfCancelled();
          _remember(key, png, disk: true);
          return png;
        } finally {
          await opened.dispose();
        }
      } finally {
        _slots.release();
      }
    };
  }

  void _remember(String key, Uint8List png, {required bool disk}) {
    if (_config.memoryCacheBytes > 0) {
      memoryCache.put(key, png);
    }
    if (disk && _config.diskCacheBytes > 0) {
      unawaited(diskCache.put(key, png));
    }
  }

  /// Empties the memory and disk thumbnail caches.
  Future<void> clearCache() async {
    memoryCache.clear();
    await diskCache.clear();
  }
}

/// One render shared by every caller that asked for the same thumbnail.
///
/// The render is cancelled only when every caller has cancelled.
class _ThumbnailJob {
  final CancellationToken _token = CancellationToken();
  final Completer<Uint8List> _result = Completer<Uint8List>();
  int _waiters = 0;

  bool get isCancelled => _token.isCancelled;

  Future<void> run(Future<Uint8List> Function(CancellationToken) work) async {
    try {
      _result.complete(await work(_token));
    } on Object catch (error, stack) {
      _result.completeError(error, stack);
    }
  }

  Future<Uint8List> join(CancellationToken? cancellation) {
    _waiters++;
    if (cancellation == null) {
      return _result.future;
    }
    final mine = Completer<Uint8List>();
    _result.future.then(
      (value) {
        if (!mine.isCompleted) {
          mine.complete(value);
        }
      },
      onError: (Object error, StackTrace stack) {
        if (!mine.isCompleted) {
          mine.completeError(error, stack);
        }
      },
    );
    cancellation.whenCancelled.then((_) {
      if (mine.isCompleted) {
        return;
      }
      mine.completeError(cancelledException);
      _waiters--;
      if (_waiters == 0) {
        _token.cancel();
      }
    });
    return mine.future;
  }
}

/// Limits how many renders run at the same time.
class _Semaphore {
  _Semaphore(this._limit);

  int _limit;
  int _active = 0;
  final Queue<Completer<void>> _waiting = Queue<Completer<void>>();

  set limit(int value) {
    _limit = value;
    _wake();
  }

  Future<void> acquire() {
    if (_active < _limit) {
      _active++;
      return Future.value();
    }
    final waiter = Completer<void>();
    _waiting.add(waiter);
    return waiter.future;
  }

  void release() {
    _active--;
    _wake();
  }

  void _wake() {
    while (_active < _limit && _waiting.isNotEmpty) {
      _active++;
      _waiting.removeFirst().complete();
    }
  }
}
