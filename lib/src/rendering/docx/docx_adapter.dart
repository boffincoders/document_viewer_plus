import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import '../../models/document_exception.dart';
import '../../models/document_format.dart';
import '../../models/document_info.dart';
import '../../models/document_outline.dart';
import '../../models/document_overlay.dart';
import '../../models/document_page_size.dart';
import '../../models/document_text.dart';
import '../../platform/docx_surface.dart';
import '../../platform/platform.dart';
import '../../widgets/default_states.dart';
import '../background_parse.dart';
import '../cancellation.dart';
import '../office/heading_outline.dart';
import '../renderer_adapter.dart';
import '../source_loader.dart';
import 'docx_archive.dart';
import 'docx_layout.dart';
import 'docx_reader.dart';
import 'docx_reading.dart';
import 'docx_reading_view.dart';
import 'docx_session.dart';

/// DOCX capabilities: pages as laid out by the renderer, zoom, thumbnails
/// of any page and text.
const DocumentCapabilities docxCapabilities = DocumentCapabilities(
  pagination: true,
  zoom: true,
  thumbnails: true,
  anyPageThumbnail: true,
  text: true,
  readingMode: true,
);

/// Creates the page a DOCX renders in; see `createDocxSurface`.
typedef DocxSurfaceFactory = DocxSurface Function({
  required Color background,
  required bool visible,
});

/// The color behind DOCX pages when the viewer sets none.
const Color docxDefaultBackground = Color(0xFFE5E5E5);

/// Hidden pages need no background of their own.
const Color _transparent = Color(0x00000000);

/// Each zoom step multiplies or divides the zoom by this factor.
const double docxZoomStep = 1.25;

/// The smallest and largest DOCX zoom levels.
const double docxMinZoom = 0.25;

/// See [docxMinZoom].
const double docxMaxZoom = 5;

/// Renders DOCX documents with the bundled docx-preview library in a local
/// page without network access: a WebView on Android, iOS and macOS, an
/// iframe on the web. Windows and Linux have neither.
class DocxRendererAdapter implements RendererAdapter {
  /// Creates the adapter. [createSurface] defaults to the platform's page.
  const DocxRendererAdapter({this.createSurface});

  /// Creates the page a document renders in, or `null` for the default.
  final DocxSurfaceFactory? createSurface;

  @override
  DocumentFormat get format => DocumentFormat.docx;

  @override
  DocumentCapabilities get capabilities => docxCapabilities;

  @override
  Future<OpenedDocument> open(
    LoadedDocument document, {
    String? password,
  }) async {
    final bytes = switch (document) {
      LoadedBytes(:final bytes) => bytes,
      LoadedFile(:final path) => await readFileBytes(path),
    };
    checkDocxArchive(bytes);
    final factory = createSurface ?? createDocxSurface;
    final session = DocxSession(
      factory(background: _transparent, visible: false),
    );
    try {
      await session.open(bytes);
    } on Object {
      await session.dispose();
      rethrow;
    }
    return DocxOpenedDocument(bytes, session, factory);
  }
}

/// A DOCX document rendered in a hidden page, used for page count, text and
/// thumbnails. The viewer renders its own visible copy.
class DocxOpenedDocument implements OpenedDocument, ReflowableDocument {
  /// Wraps a rendered [session] of [bytes]; [createSurface] makes the
  /// viewer's page.
  DocxOpenedDocument(this.bytes, this.session, this.createSurface)
    : info = DocumentInfo(
        format: DocumentFormat.docx,
        pageCount: session.pageSizes.length,
        capabilities: docxCapabilities,
      );

  /// The document content.
  final Uint8List bytes;

  /// The hidden rendering.
  final DocxSession session;

  /// Creates the viewer's page.
  final DocxSurfaceFactory createSurface;

  @override
  final DocumentInfo info;

  Future<List<String>>? _text;
  DocxReading? _reading;
  bool _disposed = false;

  @override
  Future<Uint8List> renderThumbnail({
    required int pageIndex,
    required int maxWidth,
    required int maxHeight,
    CancellationToken? cancellation,
  }) {
    final count = session.pageSizes.length;
    if (pageIndex < 0 || pageIndex >= count) {
      throw DocumentException(
        DocumentErrorCode.pageOutOfRange,
        'Page index $pageIndex is outside 0..${count - 1}.',
      );
    }
    return session.thumbnail(
      pageIndex,
      maxWidth,
      maxHeight,
      cancellation: cancellation,
    );
  }

  @override
  Future<List<String>> extractText({CancellationToken? cancellation}) {
    cancellation?.throwIfCancelled();
    final text = _text ??= session.text();
    // A failed read is retried next time.
    text.ignore();
    unawaited(
      text.then<void>(
        (_) {},
        onError: (Object _) {
          if (identical(_text, text)) {
            _text = null;
          }
        },
      ),
    );
    return text;
  }

  @override
  Future<List<DocumentSearchMatch>> search(
    String query, {
    bool caseSensitive = false,
    int? maxMatches,
    CancellationToken? cancellation,
  }) async => findMatches(
    await extractText(cancellation: cancellation),
    query,
    caseSensitive: caseSensitive,
    maxMatches: maxMatches,
  );

  @override
  OpenedDocument withPageSize(DocumentPageSize? pageSize) => this;

  @override
  Future<ReadingDocument> reading() async {
    var reading = _reading;
    if (reading == null) {
      final file = await parseInBackground(
        LoadedBytes(
          bytes: bytes,
          format: DocumentFormat.docx,
          // Nothing is stored for a document that is open already.
          cacheKey: '',
        ),
        parseDocx,
      );
      reading = _reading = DocxReading(file, await layoutDocx(file));
    }
    return DocxReadingDocument(this, reading);
  }

  @override
  Future<List<DocumentOutlineEntry>> loadOutline() async => headingOutline([
    for (final heading in await session.headings())
      (level: heading.level, title: heading.title, page: heading.pageIndex),
  ]);

  @override
  Widget buildViewer(ViewerBinding binding) =>
      _DocxDocumentView(opened: this, binding: binding);

  @override
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _text = null;
    await session.dispose();
  }
}

class _DocxDocumentView extends StatefulWidget {
  const _DocxDocumentView({required this.opened, required this.binding});

  final DocxOpenedDocument opened;
  final ViewerBinding binding;

  @override
  State<_DocxDocumentView> createState() => _DocxDocumentViewState();
}

class _DocxDocumentViewState extends State<_DocxDocumentView>
    implements ViewerDelegate {
  late final DocxSession _session = DocxSession(
    widget.opened.createSurface(
      background: widget.binding.backgroundColor ?? docxDefaultBackground,
      visible: true,
    ),
    onPage: _onPage,
    onZoom: _onZoom,
    onLayout: _onLayout,
    onLink: _onLink,
    onScroll: _onScroll,
    onSelection: _onSelection,
  );
  late final Widget _surfaceView = _session.surface.buildView();

  bool _ready = false;
  bool _attached = false;
  DocumentException? _error;
  double _zoom = 1;
  double _pageOffset = 0;
  List<DocumentSearchMatch> _matches = const [];
  List<({int pageIndex, Rect rect})> _layout = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  Future<void> _open() async {
    try {
      await _session.open(
        widget.opened.bytes,
        minZoom: widget.binding.minZoom ?? docxMinZoom,
        maxZoom: widget.binding.maxZoom ?? docxMaxZoom,
      );
      if (!mounted) {
        return;
      }
      if (widget.binding.pageOverlayBuilder != null) {
        await _session.trackLayout(enabled: true);
      }
      if (widget.binding.scrollDirection == Axis.horizontal) {
        await _session.setDirection(horizontal: true);
      }
      if (!widget.binding.enableTextSelection) {
        await _session.setSelectable(enabled: false);
      }
      final initial = widget.binding.initialPageIndex;
      if (initial > 0) {
        await _session.goToPage(initial);
      }
      if (!mounted) {
        return;
      }
      setState(() => _ready = true);
      _attached = true;
      widget.binding.onAttach(this);
    } on DocumentException catch (error) {
      if (mounted && error.code != DocumentErrorCode.cancelled) {
        setState(() => _error = error);
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A route above this one (the toolbar's menus, the summary sheet, a
    // dialog) gets the taps over the page.
    _session.surface.interactive = ModalRoute.of(context)?.isCurrent ?? true;
  }

  @override
  void didUpdateWidget(_DocxDocumentView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final binding = widget.binding;
    if (identical(oldWidget.binding, binding)) {
      return;
    }
    if (_attached) {
      oldWidget.binding.onDetach(this);
      binding.onAttach(this);
    }
    final hadOverlays = oldWidget.binding.pageOverlayBuilder != null;
    final hasOverlays = binding.pageOverlayBuilder != null;
    if (_ready && hadOverlays != hasOverlays) {
      unawaited(_ignoreClosed(_session.trackLayout(enabled: hasOverlays)));
    }
    final selectable = binding.enableTextSelection;
    if (_ready && oldWidget.binding.enableTextSelection != selectable) {
      unawaited(_ignoreClosed(_session.setSelectable(enabled: selectable)));
    }
    final direction = binding.scrollDirection;
    if (_ready && oldWidget.binding.scrollDirection != direction) {
      unawaited(
        _ignoreClosed(
          _session.setDirection(horizontal: direction == Axis.horizontal),
        ),
      );
    }
  }

  @override
  void dispose() {
    if (_attached) {
      widget.binding.onDetach(this);
    }
    unawaited(_session.dispose());
    super.dispose();
  }

  void _onPage(int pageIndex) {
    if (mounted) {
      widget.binding.onPageChanged(pageIndex);
    }
  }

  void _onZoom(double zoom) {
    _zoom = zoom;
    if (mounted) {
      widget.binding.onZoomChanged(zoom);
    }
  }

  void _onScroll(double pageOffset) {
    _pageOffset = pageOffset;
    if (mounted) {
      widget.binding.onScroll?.call();
    }
  }

  void _onSelection(String text) {
    if (mounted) {
      widget.binding.onSelectionChanged?.call(text);
    }
  }

  void _onLink(Uri uri) {
    if (mounted) {
      widget.binding.onLinkTap?.call(uri);
    }
  }

  void _onLayout(List<({int pageIndex, Rect rect})> pages) {
    if (mounted) {
      setState(() => _layout = pages);
    }
  }

  /// Commands may race with closing the viewer; a closed page is not an
  /// error for the caller.
  static Future<void> _ignoreClosed(Future<void> command) async {
    try {
      await command;
    } on DocumentException catch (error) {
      if (error.code != DocumentErrorCode.cancelled) {
        rethrow;
      }
    }
  }

  @override
  Future<void> goToPage(int pageIndex) =>
      _ignoreClosed(_session.goToPage(pageIndex));

  @override
  double get pageOffset => _pageOffset;

  @override
  Future<void> restore(int pageIndex, double pageOffset, double? zoom) =>
      _ignoreClosed(
        _session.restore(
          pageIndex,
          pageOffset,
          zoom == null
              ? null
              : widget.binding.clampZoom(zoom, docxMinZoom, docxMaxZoom),
        ),
      );

  @override
  Future<void> setZoom(double zoom) => _ignoreClosed(
    _session.setZoom(widget.binding.clampZoom(zoom, docxMinZoom, docxMaxZoom)),
  );

  @override
  Future<void> zoomIn() => setZoom(_zoom * docxZoomStep);

  @override
  Future<void> zoomOut() => setZoom(_zoom / docxZoomStep);

  @override
  void showSearchMatches(List<DocumentSearchMatch> matches, int? currentIndex) {
    _matches = matches;
    final binding = widget.binding;
    unawaited(
      _ignoreClosed(
        _session.highlight(
          matches,
          currentIndex,
          color: binding.searchHighlightColor,
          activeColor: binding.activeSearchHighlightColor,
        ),
      ),
    );
  }

  @override
  Future<void> goToMatch(DocumentSearchMatch match) {
    final index = _matches.indexOf(match);
    return index < 0
        ? goToPage(match.pageIndex)
        : _ignoreClosed(_session.goToMatch(index));
  }

  @override
  Widget build(BuildContext context) {
    final error = _error;
    if (error != null) {
      return DefaultDocumentError(error: error);
    }
    final builder = widget.binding.pageOverlayBuilder;
    return Stack(
      fit: StackFit.expand,
      children: [
        _surfaceView,
        if (!_ready)
          ColoredBox(
            color: widget.binding.backgroundColor ?? docxDefaultBackground,
            child: const DefaultDocumentLoading(),
          ),
        if (_ready && builder != null)
          for (final page in _layout)
            if (builder(
                  context,
                  DocumentPageOverlay(
                    pageIndex: page.pageIndex,
                    size: page.rect.size,
                  ),
                )
                case final overlay?)
              Positioned.fromRect(
                rect: page.rect,
                child: ClipRect(child: overlay),
              ),
      ],
    );
  }
}
