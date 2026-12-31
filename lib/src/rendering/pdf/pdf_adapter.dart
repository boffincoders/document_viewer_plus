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
import '../../models/document_highlight.dart';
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
  rotation: true,
  highlights: true,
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
    final PdfDocument pdf;
    try {
      pdf = await withClearPdfError(() {
        // pdfrx calls the provider until it returns null, so hand the password
        // out once; a wrong password then fails instead of looping.
        final provider = password == null
            ? null
            : createSimplePasswordProvider(password);
        return switch (document) {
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
      });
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

/// PDFium's code for a file that is not a PDF or is damaged.
const int _pdfFormatError = 3;

/// How often a PDF is opened before an unclear error is believed.
const int _openAttempts = 5;

/// Runs [open], again when it fails without a clear reason.
///
/// Windows keeps PDFium's error where other code can overwrite it before it
/// is read. A missing password then looks like some other error. Only a
/// damaged file and a missing password are clear answers.
Future<T> withClearPdfError<T>(Future<T> Function() open) async {
  for (var attempt = 1; ; attempt++) {
    try {
      return await open();
    } on PdfException catch (error) {
      final code = error.errorCode;
      if (error is PdfPasswordException ||
          code == null ||
          code == _pdfFormatError ||
          attempt == _openAttempts) {
        rethrow;
      }
    }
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
class PdfOpenedDocument
    implements OpenedDocument, OcrDocument, RotatableDocument {
  /// Wraps [document].
  PdfOpenedDocument(this.document)
    : _pages = document.pages,
      info = DocumentInfo(
        format: DocumentFormat.pdf,
        pageCount: document.pages.length,
        isEncrypted: document.isEncrypted,
        capabilities: pdfCapabilities,
      );

  /// The pdfrx document.
  final PdfDocument document;

  @override
  final DocumentInfo info;

  /// The pages as the file has them. [document] shows them turned; text and
  /// thumbnails come from these, so they never depend on the turn.
  final List<PdfPage> _pages;

  int _quarterTurns = 0;

  @override
  int get quarterTurns => _quarterTurns;

  @override
  set quarterTurns(int turns) {
    if (_disposed || turns == _quarterTurns) {
      return;
    }
    _quarterTurns = turns;
    final turn = PdfPageRotation.values[turns];
    document.pages = [for (final page in _pages) page.rotatedBy(turn)];
  }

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
    final pages = _pages;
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

  /// The text of each page read so far.
  final Map<int, Future<String>> _texts = {};

  /// The text of the pages used last, with the place of each character. That
  /// takes far more memory than the text alone.
  final Map<int, Future<_PageText>> _places = {};

  /// What [ocr] read. Reading a page again takes seconds, so all is kept.
  final Map<int, Future<_PageText>> _scans = {};

  @override
  DocumentOcr? ocr;

  /// Where [match] is on its page, or null when that is not known.
  Future<PdfRect?> boundsOf(DocumentSearchMatch match) async {
    if (_disposed || match.pageIndex >= _pages.length) {
      return null;
    }
    final page = await _pageText(match.pageIndex);
    return match.end <= page.text.length
        ? page.boundsOf(match.start, match.end)
        : null;
  }

  /// The lines of text [highlight] marks, or an empty list when the page or
  /// the text is not there.
  Future<List<PdfRect>> highlightLines(DocumentHighlight highlight) async {
    if (_disposed || highlight.pageIndex >= _pages.length) {
      return const [];
    }
    final page = await _pageText(highlight.pageIndex);
    final end = math.min(highlight.end, page.text.length);
    return highlight.start < end
        ? page.linesOf(highlight.start, end)
        : const [];
  }

  /// What [read] gives for [pageIndex], from [kept] when it is there. A page
  /// that could not be read is tried again the next time.
  static Future<T> _once<T>(
    Map<int, Future<T>> kept,
    int pageIndex,
    Future<T> Function(int pageIndex) read,
  ) {
    Future<T> start() async {
      try {
        return await read(pageIndex);
      } on Object {
        unawaited(kept.remove(pageIndex));
        rethrow;
      }
    }

    return kept[pageIndex] ??= start();
  }

  Future<String> _textOf(int pageIndex) => _once(_texts, pageIndex, _readText);

  Future<String> _readText(int pageIndex) async {
    final text = await _pages[pageIndex].loadSearchText() ?? '';
    return ocr == null || text.trim().isNotEmpty
        ? text
        : (await _once(_scans, pageIndex, _scan)).text;
  }

  Future<_PageText> _pageText(int pageIndex) {
    final page = _once(_places, pageIndex, _readPageText);
    // The page used last goes to the end; the first one is given up.
    unawaited(_places.remove(pageIndex));
    _places[pageIndex] = page;
    if (_places.length > _placesKept) {
      unawaited(_places.remove(_places.keys.first));
    }
    return page;
  }

  Future<_PageText> _readPageText(int pageIndex) async {
    final text = await _pages[pageIndex].loadStructuredText();
    if (ocr != null && text.fullText.trim().isEmpty) {
      return _once(_scans, pageIndex, _scan);
    }
    return _PageText(
      text.fullText,
      (start, end) => text.charRects.boundingRect(start: start, end: end),
      (start, end) => [
        for (final part in PdfPageTextRange(
          pageText: text,
          start: start,
          end: end,
        ).enumerateFragmentBoundingRects())
          if (part.bounds.isNotEmpty) part.bounds,
      ],
    );
  }

  /// Has [ocr] read a page without text.
  Future<_PageText> _scan(int pageIndex) async {
    final page = _pages[pageIndex];
    final size = fitInside(
      Size(page.width, page.height),
      _ocrPixels,
      _ocrPixels,
    );
    final result = await ocr!(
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
    PdfRect? area(int start, int end) => ocrBounds(
      result,
      start,
      end,
    )?.toPdfRect(page: page, scaledPageSize: size);
    return _PageText(result.text, area, (start, end) => [?area(start, end)]);
  }

  @override
  Future<List<String>> extractText({CancellationToken? cancellation}) async {
    final texts = <String>[];
    for (var i = 0; i < _pages.length; i++) {
      cancellation?.throwIfCancelled();
      try {
        texts.add(await _textOf(i));
      } on Object catch (error) {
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
  Widget buildViewer(ViewerBinding binding) =>
      _PdfDocumentView(opened: this, binding: binding);

  @override
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _texts.clear();
    _places.clear();
    _scans.clear();
    await document.dispose();
  }
}

/// The longest side, in pixels, of the picture given to an OCR engine:
/// about 200 dots per inch for a letter page.
const int _ocrPixels = 2200;

/// How many pages keep the place of each character. More are read again when
/// they come back into view.
const int _placesKept = 32;

/// The text of a page and where each stretch of it is.
class _PageText {
  const _PageText(this.text, this.boundsOf, this.linesOf);

  final String text;
  final PdfRect? Function(int start, int end) boundsOf;

  /// The areas of a stretch line by line, or word by word.
  final List<PdfRect> Function(int start, int end) linesOf;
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

/// The point [point] of a page after [quarterTurns] clockwise turns. Points
/// are shares of the page's width and height.
Offset turnPoint(Offset point, int quarterTurns) => switch (quarterTurns & 3) {
  1 => Offset(1 - point.dy, point.dx),
  2 => Offset(1 - point.dx, 1 - point.dy),
  3 => Offset(point.dy, 1 - point.dx),
  _ => point,
};

/// The zoom at which a page of [page] size fits a view of [view] size that
/// scrolls along [axis]: its width when scrolling down, all of it when
/// scrolling sideways.
double pdfFitZoom(Size page, Size view, Axis axis) => axis == Axis.vertical
    ? view.width / page.width
    : math.min(view.width / page.width, view.height / page.height);

/// The center of a view of [view] size, in document pixels, that shows
/// [spot] (a share of the page) of the page at [page] and scrolls along
/// [axis].
///
/// The page stays the current one: a page shorter than the view starts at
/// its start, and a longer one fills it.
Offset pdfViewCenter(Rect page, Offset spot, Size view, Axis axis) {
  double along(double pageStart, double pageLength, double share, double view) {
    final start = pageLength <= view
        ? pageStart
        : (pageStart + share * pageLength - view / 2).clamp(
            pageStart,
            pageStart + pageLength - view,
          );
    return start + view / 2;
  }

  return axis == Axis.vertical
      ? Offset(
          page.left + spot.dx * page.width,
          along(page.top, page.height, spot.dy, view.height),
        )
      : Offset(
          along(page.left, page.width, spot.dx, view.width),
          page.top + spot.dy * page.height,
        );
}

/// What the view showed before the pages turned.
typedef _HeldPlace = ({
  int page,
  Offset spot,
  double share,
  int turns,
  Size size,
  Offset center,
  double zoom,
});

/// The text menu's entry that highlights the selection.
const String _highlightLabel = 'Highlight';

/// How far beside a highlight a tap still counts, in logical pixels.
const double _touchRoom = 8;

/// How many frames pdfrx gets to lay turned pages out: it takes one, or two
/// when it is busy.
const int _layoutFrames = 5;

/// How far, as a share, a laid out page may differ from its own shape.
const double _shapeSlack = 0.01;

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
    implements ViewerDelegate, RotatingViewer, HighlightingViewer {
  final PdfViewerController _controller = PdfViewerController();
  late PdfDocumentRef _ref = _refFor(widget.document);
  bool _attached = false;
  double? _lastZoom;

  List<DocumentSearchMatch> _matches = const [];
  int? _currentMatch;

  /// The indexes in [_matches] of the matches on each zero-based page.
  final Map<int, List<int>> _pageMatches = {};

  /// Where the matches of [_pageMatches] are. A page is here from when it is
  /// first drawn; its list is empty until the places are found.
  final Map<int, List<PdfRect?>> _matchBounds = {};

  // Kept stable so PdfViewer does not see new params on every build.
  // Search matches go over the highlights.
  late final List<PdfViewerPagePaintCallback> _paintCallbacks = [
    _paintHighlights,
    _paintMatches,
  ];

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

  Axis get _axis => widget.binding.scrollDirection;

  bool get _horizontal => _axis == Axis.horizontal;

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

  /// The place to keep while the pages turn: the page, the point of the
  /// unturned page in the middle of the view, and the zoom as a share of the
  /// one that fits the page. Pages turned back in a view of the
  /// same size show the same center at the same zoom, exactly as before.
  _HeldPlace? _held;
  int _turns = 0;

  /// What the view showed after the last turn. While it still shows that, a
  /// further turn keeps the same place, so four turns end where they began.
  /// Null while the pages turn.
  Rect? _turnedView;

  _HeldPlace _place() {
    final page = (_controller.pageNumber ?? 1) - 1;
    final area = _controller.layout.pageLayouts[page];
    final center = _controller.visibleRect.center;
    final fit = pdfFitZoom(area.size, _controller.viewSize, _axis);
    return (
      page: page,
      spot: turnPoint(
        Offset(
          ((center.dx - area.left) / area.width).clamp(0, 1),
          ((center.dy - area.top) / area.height).clamp(0, 1),
        ),
        -widget.opened.quarterTurns,
      ),
      share: _controller.currentZoom / fit,
      turns: widget.opened.quarterTurns & 3,
      size: _controller.viewSize,
      center: center,
      zoom: _controller.currentZoom,
    );
  }

  @override
  Future<void> rotate(int quarterTurns) async {
    // A second turn before the first is laid out keeps the same place.
    final before = _held;
    final still = _turnedView == null || _turnedView == _controller.visibleRect;
    final held = before != null && still ? before : _place();
    _held = held;
    _turnedView = null;
    final turn = ++_turns;
    widget.opened.quarterTurns = quarterTurns;
    for (var i = 0; i < _layoutFrames; i++) {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || turn != _turns) {
        return;
      }
      if (_controller.isReady && _isLaidOut(held.page)) {
        break;
      }
    }
    if (!_controller.isReady) {
      _held = null;
      return;
    }
    final area = _controller.layout.pageLayouts[held.page];
    final size = _controller.viewSize;
    final back = quarterTurns & 3 == held.turns && size == held.size;
    final zoom = back
        ? held.zoom
        : math.max(
            _controller.minScale,
            math.min(
              _controller.maxScale,
              held.share * pdfFitZoom(area.size, size, _axis),
            ),
          );
    await _controller.goTo(
      _controller.calcMatrixFor(
        back
            ? held.center
            : pdfViewCenter(
                area,
                turnPoint(held.spot, quarterTurns),
                size / zoom,
                _axis,
              ),
        zoom: zoom,
      ),
      duration: Duration.zero,
    );
    if (mounted && turn == _turns && _controller.isReady) {
      _turnedView = _controller.visibleRect;
    }
  }

  /// Whether the layout already has the shape of the turned [page].
  bool _isLaidOut(int page) {
    final area = _controller.layout.pageLayouts[page];
    final size = widget.document.pages[page].size;
    final shape = size.width / size.height;
    return (area.width / area.height - shape).abs() < shape * _shapeSlack;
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
    if (!identical(matches, _matches)) {
      _matches = matches;
      _matchBounds.clear();
      _pageMatches.clear();
      for (final (index, match) in matches.indexed) {
        (_pageMatches[match.pageIndex] ??= []).add(index);
      }
    }
    _currentMatch = currentIndex;
    if (_controller.isReady) {
      _controller.invalidate();
    }
  }

  Future<void> _findMatches(int pageIndex, List<int> indexes) async {
    _matchBounds[pageIndex] = const [];
    final matches = _matches;
    final List<PdfRect?> bounds;
    try {
      bounds = [
        for (final index in indexes)
          await widget.opened.boundsOf(matches[index]),
      ];
    } on Object {
      // A page whose text cannot be read shows no matches.
      return;
    }
    // A later search has its own places.
    if (mounted && identical(matches, _matches)) {
      _matchBounds[pageIndex] = bounds;
      if (_controller.isReady) {
        _controller.invalidate();
      }
    }
  }

  List<DocumentHighlight> _marks = const [];

  /// Where each of [_marks] is on its page. A mark is here from when its
  /// page is first drawn; its list is empty until the text is read.
  final Map<DocumentHighlight, List<PdfRect>> _markLines = {};

  @override
  void showHighlights(List<DocumentHighlight> highlights) {
    _marks = highlights;
    _markLines.removeWhere((mark, _) => !highlights.contains(mark));
    if (_controller.isReady) {
      _controller.invalidate();
    }
  }

  @override
  Future<List<DocumentHighlight>> highlightsOfSelection(Color color) async {
    final selection = _controller.isReady
        ? _controller.textSelectionDelegate
        : null;
    if (selection == null || !selection.hasSelectedText) {
      return const [];
    }
    final copy = selection.isCopyAllowed;
    return [
      for (final range in await selection.getSelectedTextRanges())
        if (range.end > range.start)
          DocumentHighlight(
            pageIndex: range.pageNumber - 1,
            start: range.start,
            end: range.end,
            color: color,
            text: copy ? range.text : '',
          ),
    ];
  }

  @override
  Future<void> clearSelection() async {
    if (_controller.isReady) {
      await _controller.textSelectionDelegate.clearTextSelection();
    }
  }

  Future<void> _findLines(DocumentHighlight mark) async {
    _markLines[mark] = const [];
    final List<PdfRect> lines;
    try {
      lines = await widget.opened.highlightLines(mark);
    } on Object {
      // A page whose text cannot be read shows no highlights.
      return;
    }
    if (mounted && lines.isNotEmpty && _markLines.containsKey(mark)) {
      _markLines[mark] = lines;
      if (_controller.isReady) {
        _controller.invalidate();
      }
    }
  }

  void _paintHighlights(ui.Canvas canvas, Rect pageRect, PdfPage page) {
    for (final mark in _marks) {
      if (mark.pageIndex != page.pageNumber - 1) {
        continue;
      }
      final lines = _markLines[mark];
      if (lines == null) {
        unawaited(_findLines(mark));
        continue;
      }
      // One path, so that parts that touch are not painted twice.
      final path = Path();
      for (final line in lines) {
        path.addRect(line.toRectInDocument(page: page, pageRect: pageRect));
      }
      canvas.drawPath(path, Paint()..color = mark.color);
    }
  }

  /// The highlight at [position] of the laid out document; the newest one
  /// when they overlap.
  DocumentHighlight? _markAt(Offset position) {
    final hit = _controller.getPdfPageHitTestResult(
      position,
      useDocumentLayoutCoordinates: true,
    );
    if (hit == null) {
      return null;
    }
    final page = hit.page;
    final pageRect = _controller.layout.pageLayouts[page.pageNumber - 1];
    // Fingers are not exact: then look for one close by.
    for (final room in [0.0, _touchRoom / _controller.currentZoom]) {
      for (final mark in _marks.reversed) {
        if (mark.pageIndex == page.pageNumber - 1 &&
            (_markLines[mark] ?? const []).any(
              (line) => line
                  .toRectInDocument(page: page, pageRect: pageRect)
                  .inflate(room)
                  .contains(position),
            )) {
          return mark;
        }
      }
    }
    return null;
  }

  // Methods, not closures, so the params stay equal between builds.
  bool _onTap(
    BuildContext context,
    PdfViewerController controller,
    PdfViewerGeneralTapHandlerDetails details,
  ) {
    final onHighlightTap = widget.binding.onHighlightTap;
    if (onHighlightTap == null || details.type != PdfViewerGeneralTapType.tap) {
      return false;
    }
    final mark = _markAt(details.documentPosition);
    if (mark == null) {
      return false;
    }
    onHighlightTap(mark);
    return true;
  }

  void _addMenuItems(
    PdfViewerContextMenuBuilderParams params,
    List<ContextMenuButtonItem> items,
  ) {
    final onHighlight = widget.binding.onHighlightSelection;
    if (onHighlight != null && params.textSelectionDelegate.hasSelectedText) {
      items.add(
        ContextMenuButtonItem(
          label: _highlightLabel,
          onPressed: () {
            params.dismissContextMenu();
            onHighlight();
          },
        ),
      );
    }
  }

  /// Counts the calls of [goToMatch], so that a later one wins.
  int _moves = 0;

  @override
  Future<void> goToMatch(DocumentSearchMatch match) async {
    final move = ++_moves;
    PdfRect? bounds;
    try {
      bounds = await widget.opened.boundsOf(match);
    } on Object {
      // The page can still be shown.
    }
    if (!mounted || move != _moves || !_controller.isReady) {
      return;
    }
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
    // Overlays are part of the page: they turn with it, and the builder
    // always sees the page upright.
    final turns = widget.opened.quarterTurns;
    final size = pageRect.size;
    final overlay = widget.binding.pageOverlayBuilder?.call(
      context,
      DocumentPageOverlay(
        pageIndex: page.pageNumber - 1,
        size: turns.isOdd ? size.flipped : size,
      ),
    );
    return overlay == null
        ? const []
        : [
            Positioned.fill(
              child: RotatedBox(quarterTurns: turns, child: overlay),
            ),
          ];
  }

  void _paintMatches(ui.Canvas canvas, Rect pageRect, PdfPage page) {
    final pageIndex = page.pageNumber - 1;
    final indexes = _pageMatches[pageIndex];
    if (indexes == null) {
      return;
    }
    final places = _matchBounds[pageIndex];
    if (places == null) {
      unawaited(_findMatches(pageIndex, indexes));
      return;
    }
    final binding = widget.binding;
    for (final (i, bounds) in places.indexed) {
      if (bounds == null) {
        continue;
      }
      final rect = bounds
          .toRect(page: page, scaledPageSize: pageRect.size)
          .translate(pageRect.left, pageRect.top);
      canvas.drawRect(
        rect,
        Paint()
          ..color = indexes[i] == _currentMatch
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
        onGeneralTap: _onTap,
        customizeContextMenuItems: _addMenuItems,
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
