import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' show Color, Rect, Size;

import '../../models/document_exception.dart';
import '../../models/document_text.dart';
import '../../platform/docx_surface.dart';
import '../cancellation.dart';

/// Raw bytes per message when sending a document to the page. Keeps each
/// JavaScript call small on every platform.
const int docxChunkBytes = 512 * 1024;

/// How long the viewer page may take to load, render or answer.
const Duration docxResponseTimeout = Duration(seconds: 60);

/// One DOCX document rendered in a [DocxSurface].
///
/// Talks to the bundled viewer page with JSON requests (`{id, call, args}`)
/// and reads its responses (`{id, ok, result | error}`) and events
/// (`{event, ...}`). Every failure is a [DocumentException].
class DocxSession {
  /// Creates a session on [surface]; [onPage] and [onZoom] receive the page
  /// in view and the zoom level reported by the page.
  DocxSession(
    this.surface, {
    this.onPage,
    this.onZoom,
    this.onLayout,
    this.onLink,
    this.onScroll,
    this.onSelection,
  });

  /// The page the document is rendered in.
  final DocxSurface surface;

  /// Called with the zero-based page in view.
  void Function(int pageIndex)? onPage;

  /// Called with the zoom level (1.0 is one CSS pixel per logical pixel).
  void Function(double zoom)? onZoom;

  /// Called with the visible pages and where they are in the view, in
  /// logical pixels, after [trackLayout] turns reporting on.
  void Function(List<({int pageIndex, Rect rect})> pages)? onLayout;

  /// Called when the user taps a link to a web page, email address or phone
  /// number. Bookmarks inside the document scroll in the page instead.
  void Function(Uri uri)? onLink;

  /// Called when the page scrolls, with how far down the page in view the
  /// top of the view is, as a share of the page's height.
  void Function(double pageOffset)? onScroll;

  /// Called with the selected text, empty when nothing is selected.
  void Function(String text)? onSelection;

  final Map<int, Completer<Object?>> _pending = {};
  final Completer<void> _loaded = Completer();
  StreamSubscription<String>? _subscription;
  int _nextId = 0;
  bool _disposed = false;

  /// The size of every rendered page in CSS pixels, after [open].
  List<Size> pageSizes = const [];

  /// Loads the viewer page and renders [bytes]. Returns the page sizes.
  ///
  /// The page fits its width to the view, kept within [minZoom] and
  /// [maxZoom] when they are set, and fits again when the view resizes until
  /// [setZoom] is called.
  Future<List<Size>> open(
    Uint8List bytes, {
    double? minZoom,
    double? maxZoom,
    CancellationToken? cancellation,
  }) async {
    _subscription ??= surface.messages.listen(_onMessage);
    await surface.load();
    await _guard(_loaded.future, cancellation, 'The DOCX viewer did not load.');
    for (var offset = 0; offset < bytes.length; offset += docxChunkBytes) {
      cancellation?.throwIfCancelled();
      final end = offset + docxChunkBytes < bytes.length
          ? offset + docxChunkBytes
          : bytes.length;
      await _call('append', {
        'data': base64Encode(Uint8List.sublistView(bytes, offset, end)),
      }, cancellation: cancellation);
    }
    final Object? result;
    try {
      result = await _call('render', {
        'minZoom': ?minZoom,
        'maxZoom': ?maxZoom,
      }, cancellation: cancellation);
    } on DocumentException catch (error) {
      if (error.code == DocumentErrorCode.cancelled) {
        rethrow;
      }
      throw DocumentException(
        DocumentErrorCode.invalidFile,
        'The file is not a valid DOCX document or is damaged.',
        cause: error,
      );
    }
    final pages = (result! as Map<String, Object?>)['pages']! as List<Object?>;
    pageSizes = [
      for (final page in pages.cast<Map<String, Object?>>())
        Size(
          (page['width']! as num).toDouble(),
          (page['height']! as num).toDouble(),
        ),
    ];
    if (pageSizes.isEmpty) {
      throw const DocumentException(
        DocumentErrorCode.invalidFile,
        'The DOCX document has no pages.',
      );
    }
    return pageSizes;
  }

  /// Page [pageIndex] as PNG bytes that fit inside [maxWidth] x [maxHeight].
  Future<Uint8List> thumbnail(
    int pageIndex,
    int maxWidth,
    int maxHeight, {
    CancellationToken? cancellation,
  }) async {
    final data = await _call('thumbnail', {
      'index': pageIndex,
      'maxWidth': maxWidth,
      'maxHeight': maxHeight,
    }, cancellation: cancellation);
    try {
      return base64Decode(data! as String);
    } on Object catch (error) {
      throw DocumentException(
        DocumentErrorCode.renderFailed,
        'The page image could not be decoded.',
        cause: error,
      );
    }
  }

  /// The text of every page, in page order.
  Future<List<String>> text({CancellationToken? cancellation}) async {
    final pages = await _call('text', const {}, cancellation: cancellation);
    return (pages! as List<Object?>).cast<String>();
  }

  /// Highlights [matches] with [color], the one at [current] with
  /// [activeColor].
  Future<void> highlight(
    List<DocumentSearchMatch> matches,
    int? current, {
    required Color color,
    required Color activeColor,
  }) => _call('highlight', {
    'matches': [
      for (final match in matches)
        {'page': match.pageIndex, 'start': match.start, 'end': match.end},
    ],
    'current': current,
    'color': cssColor(color),
    'activeColor': cssColor(activeColor),
  });

  /// Scrolls the match at [index] of the last [highlight] call into view.
  Future<void> goToMatch(int index) => _call('goToMatch', {'index': index});

  /// Scrolls to the zero-based page [pageIndex].
  Future<void> goToPage(int pageIndex) =>
      _call('goToPage', {'index': pageIndex});

  /// The headings of the document, in order.
  Future<List<({int level, String title, int pageIndex})>> headings() async {
    final found = await _call('headings', const {});
    return [
      for (final heading
          in (found! as List<Object?>).whereType<Map<String, Object?>>())
        (
          level: (heading['level']! as num).toInt(),
          title: heading['title']! as String,
          pageIndex: (heading['page']! as num).toInt(),
        ),
    ];
  }

  /// Turns text selection on or off.
  Future<void> setSelectable({required bool enabled}) =>
      _call('setSelectable', {'enabled': enabled});

  /// Shows page [pageIndex] with the top of the view at [pageOffset], at
  /// [zoom] when that is not null.
  Future<void> restore(int pageIndex, double pageOffset, double? zoom) => _call(
    'restore',
    {'index': pageIndex, 'offset': pageOffset, 'zoom': ?zoom},
  );

  /// Sets the zoom level (1.0 is one CSS pixel per logical pixel).
  Future<void> setZoom(double zoom) => _call('setZoom', {'zoom': zoom});

  /// Lays the pages out side by side when [horizontal], else one above the
  /// other, keeping the current page in view.
  Future<void> setDirection({required bool horizontal}) =>
      _call('setDirection', {'horizontal': horizontal});

  /// Turns [onLayout] reports on or off.
  Future<void> trackLayout({required bool enabled}) =>
      _call('trackLayout', {'enabled': enabled});

  /// Releases the page; pending requests fail as cancelled.
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    for (final completer in _pending.values) {
      completer.completeError(_cancelled);
    }
    _pending.clear();
    if (!_loaded.isCompleted) {
      _loaded.future.ignore();
      _loaded.completeError(_cancelled);
    }
    final closing = surface.dispose();
    await _subscription?.cancel();
    await closing;
  }

  static const DocumentException _cancelled = DocumentException(
    DocumentErrorCode.cancelled,
    'The DOCX viewer was closed.',
  );

  Future<Object?> _call(
    String name,
    Map<String, Object?> args, {
    CancellationToken? cancellation,
  }) async {
    if (_disposed) {
      throw _cancelled;
    }
    cancellation?.throwIfCancelled();
    final id = _nextId++;
    final completer = Completer<Object?>();
    // Closing can fail the request while its message is still being sent,
    // before anyone waits for the answer.
    completer.future.ignore();
    _pending[id] = completer;
    try {
      await surface.send(jsonEncode({'id': id, 'call': name, 'args': args}));
      return await _guard(
        completer.future,
        cancellation,
        'The DOCX viewer did not answer.',
      );
    } finally {
      _pending.remove(id);
    }
  }

  Future<T> _guard<T>(
    Future<T> future,
    CancellationToken? cancellation,
    String timeoutMessage,
  ) {
    final guarded = future.timeout(
      docxResponseTimeout,
      onTimeout: () => throw DocumentException(
        DocumentErrorCode.renderFailed,
        timeoutMessage,
      ),
    );
    if (cancellation == null) {
      return guarded;
    }
    return Future.any([
      guarded,
      cancellation.whenCancelled.then<T>((_) => throw cancelledException),
    ]);
  }

  void _onMessage(String text) {
    final Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException {
      return;
    }
    if (decoded is! Map<String, Object?>) {
      return;
    }
    switch (decoded) {
      case {'event': 'loaded'}:
        if (!_loaded.isCompleted) {
          _loaded.complete();
        }
      case {'event': 'page', 'index': final int index}:
        onPage?.call(index);
      case {'event': 'zoom', 'zoom': final num zoom}:
        onZoom?.call(zoom.toDouble());
      case {'event': 'scroll', 'offset': final num offset}:
        onScroll?.call(offset.toDouble());
      case {'event': 'selection', 'text': final String text}:
        onSelection?.call(text);
      case {'event': 'link', 'url': final String url}:
        final uri = Uri.tryParse(url);
        if (uri != null) {
          onLink?.call(uri);
        }
      case {'event': 'layout', 'pages': final List<Object?> pages}:
        onLayout?.call([
          for (final page in pages.whereType<Map<String, Object?>>())
            (
              pageIndex: (page['index']! as num).toInt(),
              rect: Rect.fromLTWH(
                (page['left']! as num).toDouble(),
                (page['top']! as num).toDouble(),
                (page['width']! as num).toDouble(),
                (page['height']! as num).toDouble(),
              ),
            ),
        ]);
      case {'id': final int id, 'ok': true}:
        _pending.remove(id)?.complete(decoded['result']);
      case {'id': final int id, 'ok': false}:
        _pending
            .remove(id)
            ?.completeError(
              DocumentException(
                DocumentErrorCode.renderFailed,
                'The DOCX viewer failed (${decoded['error']}).',
              ),
            );
    }
  }
}

/// [color] as a CSS `rgba()` value.
String cssColor(Color color) =>
    'rgba(${(color.r * 255).round()}, ${(color.g * 255).round()}, '
    '${(color.b * 255).round()}, ${color.a.toStringAsFixed(3)})';
