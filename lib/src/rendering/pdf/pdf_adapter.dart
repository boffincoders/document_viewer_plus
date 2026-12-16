import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/widgets.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../models/document_exception.dart';
import '../../models/document_format.dart';
import '../../models/document_info.dart';
import '../../models/document_ocr.dart';
import '../../models/document_outline.dart';
import '../../models/document_overlay.dart';
import '../../models/document_page_size.dart';
import '../../models/document_text.dart';
import '../../platform/platform.dart';
import '../cancellation.dart';
import '../renderer_adapter.dart';
import '../source_loader.dart';

/// PDF capabilities: fixed pages, zoom, thumbnails of any page and text.
const DocumentCapabilities pdfCapabilities = DocumentCapabilities(
  pagination: true,
  zoom: true,
  thumbnails: true,
  anyPageThumbnail: true,
  text: true,
);

/// Opaque white, the background thumbnails are rendered on.
const int _white = 0xFFFFFFFF;

/// The PDF viewer's background when the app sets none: pdfrx's own grey.
const Color pdfViewerBackground = Color(0xFF9E9E9E);

/// The PDF viewer's background in a dark theme when the app sets none.
const Color pdfDarkViewerBackground = Color(0xFF212121);

/// pdfrx's default dark rendering: embedded images keep their colors.
const PdfDarkModeSettings _darkSettings = PdfDarkModeSettings();

/// The color behind PDF pages.
///
/// An explicit [background] wins. Otherwise a dark theme uses
/// [pdfDarkViewerBackground] and a light theme uses [pdfViewerBackground].
Color pdfCanvasColor(Color? background, {required bool darkMode}) =>
    background ?? (darkMode ? pdfDarkViewerBackground : pdfViewerBackground);

/// Renders PDF documents with pdfrx (PDFium).
class PdfRendererAdapter implements RendererAdapter {
  /// Creates the adapter. [initialize] prepares pdfrx before the first open;
  /// it defaults to `pdfrxFlutterInitialize`.
  const PdfRendererAdapter({this.initialize});

  /// Prepares pdfrx before the first open, or `null` for the default.
  final Future<void> Function()? initialize;

  @override
  DocumentFormat get format => DocumentFormat.pdf;

  @override
  DocumentCapabilities get capabilities => pdfCapabilities;

  @override
  Future<OpenedDocument> open(
    LoadedDocument document, {
    String? password,
  }) async {
    await (initialize ?? pdfrxFlutterInitialize)();
    // pdfrx calls the provider until it returns null, so hand the password
    // out once; a wrong password then fails instead of looping.
    final provider = password == null
        ? null
        : createSimplePasswordProvider(password);
    final PdfDocument pdf;
    try {
      pdf = await switch (document) {
        LoadedFile(:final path) => PdfDocument.openFile(
          path,
          passwordProvider: provider,
        ),
        LoadedBytes(:final bytes) => PdfDocument.openData(
          bytes,
          passwordProvider: provider,
          // Unique per content, without the path or URL.
          sourceName: 'document_viewer_plus:${document.cacheKey.hashCode}',
        ),
      };
    } on Object catch (error) {
      throw mapPdfOpenError(error, passwordGiven: password != null);
    }
    if (pdf.pages.isEmpty) {
      await pdf.dispose();
      throw const DocumentException(
        DocumentErrorCode.invalidFile,
        'The PDF has no pages.',
      );
    }
    return PdfOpenedDocument(pdf);
  }
}

/// Maps an error thrown while opening a PDF to a [DocumentException].
DocumentException mapPdfOpenError(Object error, {required bool passwordGiven}) {
  if (error is DocumentException) {
    return error;
  }
  if (error is PdfPasswordException) {
    return DocumentException(
      DocumentErrorCode.passwordRequired,
      passwordGiven
          ? 'The password is not correct.'
          : 'The PDF is encrypted and needs a password.',
      cause: error,
    );
  }
  if (isFileSystemError(error)) {
    return DocumentException(
      DocumentErrorCode.fileNotFound,
      'The file cannot be read.',
      cause: error,
    );
  }
  return DocumentException(
    DocumentErrorCode.invalidFile,
    'The file is not a valid PDF or is damaged.',
    cause: error,
  );
}

/// Maps pdfrx outline nodes to [DocumentOutlineEntry] values.
///
/// [PdfDest.pageNumber] is one-based. A missing destination, or a page
/// number outside `1..pageCount`, becomes a null page index.
List<DocumentOutlineEntry> outlineFromPdfNodes(
  List<PdfOutlineNode> nodes,
  int pageCount,
) => [
  for (final node in nodes)
    DocumentOutlineEntry(
      title: node.title,
      pageIndex: _outlinePageIndex(node.dest?.pageNumber, pageCount),
      children: outlineFromPdfNodes(node.children, pageCount),
    ),
];

int? _outlinePageIndex(int? pageNumber, int pageCount) {
  if (pageNumber == null || pageNumber < 1 || pageNumber > pageCount) {
    return null;
  }
  return pageNumber - 1;
}

/// An open pdfrx document.
class PdfOpenedDocument implements OpenedDocument, OcrDocument {
  /// Wraps [document].
  PdfOpenedDocument(this.document)
    : info = DocumentInfo(
        format: DocumentFormat.pdf,
        pageCount: document.pages.length,
        isEncrypted: document.isEncrypted,
        capabilities: pdfCapabilities,
      );

  /// The pdfrx document.
  final PdfDocument document;

  @override
  final DocumentInfo info;

  bool _disposed = false;

  @override
  Future<List<DocumentOutlineEntry>> loadOutline() async {
    if (_disposed) {
      return const [];
    }
    final nodes = await document.loadOutline();
    return outlineFromPdfNodes(nodes, document.pages.length);
  }

  @override
  Future<Uint8List> renderThumbnail({
    required int pageIndex,
    required int maxWidth,
    required int maxHeight,
    CancellationToken? cancellation,
  }) async {
    final pages = document.pages;
    if (pageIndex < 0 || pageIndex >= pages.length) {
      throw DocumentException(
        DocumentErrorCode.pageOutOfRange,
        'Page index $pageIndex is outside 0..${pages.length - 1}.',
      );
    }
    final page = pages[pageIndex];
    final size = fitInside(Size(page.width, page.height), maxWidth, maxHeight);
    final width = size.width.toInt();
    final height = size.height.toInt();
    final pdfToken = page.createCancellationToken();
    unawaited(cancellation?.whenCancelled.then((_) => pdfToken.cancel()));
    PdfImage? pixels;
    ui.Image? image;
    try {
      pixels = await page.render(
        width: width,
        height: height,
        fullWidth: width.toDouble(),
        fullHeight: height.toDouble(),
        backgroundColor: _white,
        cancellationToken: pdfToken,
      );
      cancellation?.throwIfCancelled();
      if (pixels == null) {
        throw const DocumentException(
          DocumentErrorCode.renderFailed,
          'The page could not be rendered.',
        );
      }
      image = await pixels.createImage();
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      if (png == null) {
        throw const DocumentException(
          DocumentErrorCode.renderFailed,
          'The page image could not be encoded.',
        );
      }
      return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
    } on DocumentException {
      rethrow;
    } on Object catch (error) {
      cancellation?.throwIfCancelled();
      throw DocumentException(
        DocumentErrorCode.renderFailed,
        'The page could not be rendered.',
        cause: error,
      );
    } finally {
      pixels?.dispose();
      image?.dispose();
    }
  }

  // Structured page text (characters with positions), loaded on demand.
  final Map<int, Future<_PageText>> _pageTexts = {};

  @override
  DocumentOcr? ocr;

  /// Where each match from [search] is on its page, for highlighting.
  final Map<DocumentSearchMatch, PdfRect> matchBounds = {};

  Future<_PageText> _pageText(int pageIndex) =>
      _pageTexts[pageIndex] ??= _readPageText(pageIndex);

  Future<_PageText> _readPageText(int pageIndex) async {
    final page = document.pages[pageIndex];
    final text = await page.loadStructuredText();
    final read = ocr;
    if (read == null || text.fullText.trim().isNotEmpty) {
      return _PageText(
        text.fullText,
        (start, end) => text.charRects.boundingRect(start: start, end: end),
      );
    }
    final size = fitInside(
      Size(page.width, page.height),
      _ocrPixels,
      _ocrPixels,
    );
    final result = await read(
      DocumentOcrPage(
        pageIndex: pageIndex,
        png: await renderThumbnail(
          pageIndex: pageIndex,
          maxWidth: _ocrPixels,
          maxHeight: _ocrPixels,
        ),
        width: size.width.toInt(),
        height: size.height.toInt(),
      ),
    );
    return _PageText(result.text, (start, end) {
      final bounds = ocrBounds(result, start, end);
      return bounds?.toPdfRect(page: page, scaledPageSize: size);
    });
  }

  Future<List<_PageText>> _allPageTexts(CancellationToken? cancellation) async {
    final texts = <_PageText>[];
    for (var i = 0; i < document.pages.length; i++) {
      cancellation?.throwIfCancelled();
      try {
        texts.add(await _pageText(i));
      } on Object catch (error) {
        unawaited(_pageTexts.remove(i));
        throw DocumentException(
          DocumentErrorCode.renderFailed,
          'The text of page $i could not be read.',
          cause: error,
        );
      }
    }
    cancellation?.throwIfCancelled();
    return texts;
  }

  @override
  Future<List<String>> extractText({CancellationToken? cancellation}) async => [
    for (final page in await _allPageTexts(cancellation)) page.text,
  ];

  @override
  Future<List<DocumentSearchMatch>> search(
    String query, {
    bool caseSensitive = false,
    int? maxMatches,
    CancellationToken? cancellation,
  }) async {
    final texts = await _allPageTexts(cancellation);
    final matches = findMatches(
      [for (final page in texts) page.text],
      query,
      caseSensitive: caseSensitive,
      maxMatches: maxMatches,
    );
    for (final match in matches) {
      final bounds = texts[match.pageIndex].boundsOf(match.start, match.end);
      if (bounds != null) {
        matchBounds[match] = bounds;
      }
    }
    return matches;
  }

  @override
  OpenedDocument withPageSize(DocumentPageSize? pageSize) => this;

  @override
  Widget buildViewer(ViewerBinding binding) =>
      _PdfDocumentView(opened: this, binding: binding);

  @override
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _pageTexts.clear();
    matchBounds.clear();
    await document.dispose();
  }
}

/// The longest side, in pixels, of the picture given to an OCR engine:
/// about 200 dots per inch for a letter page.
const int _ocrPixels = 2200;

/// The text of a page and where each stretch of it is.
class _PageText {
  const _PageText(this.text, this.boundsOf);

  final String text;
  final PdfRect? Function(int start, int end) boundsOf;
}

/// The area of the words of [result] that [start, end) of its text covers,
/// in pixels of the page picture, or null when it covers none.
Rect? ocrBounds(DocumentOcrResult result, int start, int end) {
  var from = 0;
  Rect? bounds;
  for (final word in result.words) {
    final at = result.text.indexOf(word.text, from);
    if (at < 0) {
      continue;
    }
    from = at + word.text.length;
    if (at < end && from > start) {
      bounds = bounds?.expandToInclude(word.bounds) ?? word.bounds;
    }
  }
  return bounds;
}

/// pdfrx's own zoom limits unless the app set [ViewerBinding.minZoom] or
/// [ViewerBinding.maxZoom]. Without a minimum the page may shrink only until
/// it fits the viewer.
PdfViewerSizeDelegateProvider? pdfSizeDelegate(ViewerBinding binding) {
  final min = binding.minZoom;
  final max = binding.maxZoom;
  if (min == null && max == null) {
    return null;
  }
  return PdfViewerSizeDelegateProviderLegacy(
    minScale: min,
    maxScale: max == null || min == null ? max : math.max(max, min),
    useAlternativeFitScaleAsMinScale: min == null,
  );
}

/// The share of the view, from its start, at which the current page is
/// read: the page under that line is the current page.
const double _currentPageLine = 0.3;

/// How close, in document pixels, the view must be to an end of the
/// document to count as being there.
const double _endSlack = 1;

/// The one-based number of the current page for a view showing [visible]
/// of a document of [document] size whose pages are at [pages], scrolling
/// along [axis].
///
/// The page under a line 30% into the view is current. When the view has
/// scrolled to the end of the document, the last page is current, even if
/// it is too short to reach that line; when everything fits, the first is.
int? pdfCurrentPage(Rect visible, List<Rect> pages, Size document, Axis axis) {
  if (pages.isEmpty) {
    return null;
  }
  final horizontal = axis == Axis.horizontal;
  final start = horizontal ? visible.left : visible.top;
  final end = horizontal ? visible.right : visible.bottom;
  final length = horizontal ? document.width : document.height;
  if (start > _endSlack && end >= length - _endSlack) {
    return pages.length;
  }
  final line = start + (end - start) * _currentPageLine;
  var current = 0;
  for (var i = 0; i < pages.length; i++) {
    final pageStart = horizontal ? pages[i].left : pages[i].top;
    if (pageStart <= line) {
      current = i;
    }
  }
  return current + 1;
}

/// Space kept around a search match scrolled into view, in document points.
const double _matchMargin = 48;

class _PdfDocumentView extends StatefulWidget {
  const _PdfDocumentView({required this.opened, required this.binding});

  final PdfOpenedDocument opened;
  final ViewerBinding binding;

  PdfDocument get document => opened.document;

  @override
  State<_PdfDocumentView> createState() => _PdfDocumentViewState();
}

class _PdfDocumentViewState extends State<_PdfDocumentView>
    implements ViewerDelegate {
  final PdfViewerController _controller = PdfViewerController();
  late PdfDocumentRef _ref = _refFor(widget.document);
  bool _attached = false;
  double? _lastZoom;

  /// Highlight rectangles per zero-based page; `true` marks the current match.
  Map<int, List<(PdfRect, bool)>> _highlights = const {};

  // Kept stable so PdfViewer does not see new params on every build.
  late final List<PdfViewerPagePaintCallback> _paintCallbacks = [_paintMatches];

  // pdfrx prints the key's source name when it loads a document, and the
  // default source name is the file path. Use a neutral name; the document
  // object itself keeps the key unique.
  static PdfDocumentRef _refFor(PdfDocument document) => PdfDocumentRefDirect(
    document,
    autoDispose: false,
    key: PdfDocumentRefKey(_refSourceName, [document]),
  );

  static const String _refSourceName = 'document_viewer_plus';

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onTransformChanged);
  }

  @override
  void didUpdateWidget(_PdfDocumentView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.document, widget.document)) {
      _ref = _refFor(widget.document);
    }
    if (!identical(oldWidget.binding, widget.binding) && _attached) {
      oldWidget.binding.onDetach(this);
      widget.binding.onAttach(this);
    }
    if (oldWidget.binding.scrollDirection != widget.binding.scrollDirection &&
        _controller.isReady) {
      // pdfrx lays the pages out again: bring the page back into view.
      final page = _controller.pageNumber;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && page != null && _controller.isReady) {
          unawaited(_controller.goToPage(pageNumber: page));
        }
      });
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_onTransformChanged);
    if (_attached) {
      widget.binding.onDetach(this);
    }
    super.dispose();
  }

  void _onTransformChanged() {
    if (!_controller.isReady) {
      return;
    }
    final zoom = _controller.currentZoom;
    if (zoom != _lastZoom) {
      _lastZoom = zoom;
      widget.binding.onZoomChanged(zoom);
    }
    widget.binding.onScroll?.call();
  }

  // A method, not a closure, so the params stay equal between builds.
  void _onTextSelectionChange(PdfTextSelection selection) {
    if (mounted) {
      unawaited(_reportSelection(selection));
    }
  }

  int _selections = 0;

  Future<void> _reportSelection(PdfTextSelection selection) async {
    final generation = ++_selections;
    final text = selection.hasSelectedText && selection.isCopyAllowed
        ? await selection.getSelectedText()
        : '';
    // A later selection has its own report.
    if (mounted && generation == _selections) {
      widget.binding.onSelectionChanged?.call(text);
    }
  }

  void _onViewerReady(PdfDocument document, PdfViewerController controller) {
    if (!mounted) {
      return;
    }
    _attached = true;
    widget.binding.onAttach(this);
    _onTransformChanged();
  }

  // A method, not a closure, so the params stay equal between builds.
  int? _currentPage(
    Rect visible,
    List<Rect> pages,
    PdfViewerController controller,
  ) => pdfCurrentPage(
    visible,
    pages,
    controller.documentSize,
    widget.binding.scrollDirection,
  );

  void _onPageChanged(int? pageNumber) {
    if (mounted && pageNumber != null) {
      widget.binding.onPageChanged(pageNumber - 1);
    }
  }

  @override
  Future<void> goToPage(int pageIndex) =>
      _controller.goToPage(pageNumber: pageIndex + 1);

  bool get _horizontal => widget.binding.scrollDirection == Axis.horizontal;

  @override
  double get pageOffset {
    final page = _controller.isReady ? _controller.pageNumber : null;
    if (page == null) {
      return 0;
    }
    final view = _controller.visibleRect;
    final area = _controller.layout.pageLayouts[page - 1];
    return _horizontal
        ? (view.left - area.left) / area.width
        : (view.top - area.top) / area.height;
  }

  @override
  Future<void> restore(int pageIndex, double pageOffset, double? zoom) {
    final area = _controller.layout.pageLayouts[pageIndex];
    final scale = zoom ?? _controller.currentZoom;
    final view = _controller.viewSize / scale;
    return _controller.goTo(
      _controller.calcMatrixFor(
        _horizontal
            ? Offset(
                area.left + pageOffset * area.width + view.width / 2,
                area.center.dy,
              )
            : Offset(
                area.center.dx,
                area.top + pageOffset * area.height + view.height / 2,
              ),
        zoom: scale,
      ),
      duration: Duration.zero,
    );
  }

  @override
  Future<void> setZoom(double zoom) =>
      _controller.setZoom(_controller.centerPosition, zoom);

  @override
  Future<void> zoomIn() => _controller.zoomUp();

  @override
  Future<void> zoomOut() => _controller.zoomDown();

  @override
  void showSearchMatches(List<DocumentSearchMatch> matches, int? currentIndex) {
    final highlights = <int, List<(PdfRect, bool)>>{};
    for (var i = 0; i < matches.length; i++) {
      final bounds = widget.opened.matchBounds[matches[i]];
      if (bounds != null) {
        (highlights[matches[i].pageIndex] ??= []).add((
          bounds,
          i == currentIndex,
        ));
      }
    }
    _highlights = highlights;
    if (_controller.isReady) {
      _controller.invalidate();
    }
  }

  @override
  Future<void> goToMatch(DocumentSearchMatch match) async {
    final bounds = widget.opened.matchBounds[match];
    if (bounds == null) {
      return goToPage(match.pageIndex);
    }
    // Scroll just enough to show the match, keeping the user's zoom.
    final pageRect = _controller.layout.pageLayouts[match.pageIndex];
    final rect = bounds
        .toRect(
          page: widget.document.pages[match.pageIndex],
          scaledPageSize: pageRect.size,
        )
        .translate(pageRect.left, pageRect.top);
    await _controller.ensureVisible(rect, margin: _matchMargin);
  }

  // Links to other documents or apps go to the binding; links to a place in
  // this document scroll there.
  late final PdfLinkHandlerParams _linkHandler = PdfLinkHandlerParams(
    onLinkTap: _onLinkTap,
  );

  void _onLinkTap(PdfLink link) {
    final url = link.url;
    final dest = link.dest;
    if (url != null) {
      widget.binding.onLinkTap?.call(url);
    } else if (dest != null) {
      unawaited(_controller.goToDest(dest));
    }
  }

  // A stable tear-off, so PdfViewer params do not change between builds;
  // the builder itself is read from the current binding.
  List<Widget> _pageOverlays(
    BuildContext context,
    Rect pageRect,
    PdfPage page,
  ) {
    final overlay = widget.binding.pageOverlayBuilder?.call(
      context,
      DocumentPageOverlay(pageIndex: page.pageNumber - 1, size: pageRect.size),
    );
    return overlay == null ? const [] : [Positioned.fill(child: overlay)];
  }

  void _paintMatches(ui.Canvas canvas, Rect pageRect, PdfPage page) {
    final rects = _highlights[page.pageNumber - 1];
    if (rects == null) {
      return;
    }
    final binding = widget.binding;
    for (final (bounds, current) in rects) {
      final rect = bounds
          .toRect(page: page, scaledPageSize: pageRect.size)
          .translate(pageRect.left, pageRect.top);
      canvas.drawRect(
        rect,
        Paint()
          ..color = current
              ? binding.activeSearchHighlightColor
              : binding.searchHighlightColor,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final background = widget.binding.backgroundColor;
    final overlays = widget.binding.pageOverlayBuilder == null
        ? null
        : _pageOverlays;
    return PdfViewer(
      _ref,
      // pdfrx compares text-selection params without the enabled flag, so
      // the key is what recreates the viewer when selection is toggled.
      key: ValueKey<bool>(widget.binding.enableTextSelection),
      controller: _controller,
      initialPageNumber: widget.binding.initialPageIndex + 1,
      params: PdfViewerParams(
        backgroundColor: pdfCanvasColor(
          background,
          darkMode: widget.binding.darkMode,
        ),
        // Keeps embedded images and inverts text and graphics.
        darkMode: widget.binding.darkMode ? _darkSettings : null,
        layoutStrategy: SequentialPagesLayout(
          scrollDirection: widget.binding.scrollDirection,
        ),
        sizeDelegateProvider: pdfSizeDelegate(widget.binding),
        calculateCurrentPageNumber: _currentPage,
        onViewerReady: _onViewerReady,
        onPageChanged: _onPageChanged,
        pagePaintCallbacks: _paintCallbacks,
        pageOverlaysBuilder: overlays,
        linkHandlerParams: _linkHandler,
        textSelectionParams: PdfTextSelectionParams(
          enabled: widget.binding.enableTextSelection,
          onTextSelectionChange: _onTextSelectionChange,
        ),
      ),
    );
  }
}

/// Runs [action], which may use PDFium itself, while pdfrx does not.
///
/// On Windows `printing` draws the pages with the same PDFium library, on
/// another thread. PDFium must not run on two threads at once. Elsewhere
/// printing does not use PDFium and nothing waits.
Future<T> whilePdfiumIsIdle<T>(Future<T> Function() action) =>
    defaultTargetPlatform == TargetPlatform.windows && !kIsWeb
    ? PdfrxEntryFunctions.instance.suspendPdfiumWorkerDuringAction(action)
    : action();
