import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import '../../models/document_info.dart';
import '../../models/document_outline.dart';
import '../../models/document_overlay.dart';
import '../../models/document_page_size.dart';
import '../../models/document_text.dart';
import '../cancellation.dart';
import '../office/heading_outline.dart';
import '../office/office_pinch.dart';
import '../office/office_selection.dart';
import '../office/office_view.dart';
import '../pptx/pptx_shape_view.dart';
import '../renderer_adapter.dart';
import 'docx_reading.dart';

/// The smallest and largest text size, as a multiple of the document's.
const double docxReadingMinZoom = 0.5;

/// See [docxReadingMinZoom].
const double docxReadingMaxZoom = 4;

/// The space around the text.
const double _padding = 16;

/// The widest and narrowest column, at the document's own text size.
const double _widestColumn = 640;
const double _narrowestColumn = 80;

/// A pinch changes the text size in steps of one part in this many, because
/// every step lays the text out again.
const double _pinchSteps = 20;

/// The share of the view's height, from its top, at which a search match is
/// shown and the current page is read.
const double _readingLine = 0.3;

/// A Word document in reading mode.
class DocxReadingDocument implements ReadingDocument {
  /// Shows [reading], the text of [paged].
  DocxReadingDocument(this.paged, this.content)
    : info = DocumentInfo(
        format: paged.info.format,
        pageCount: content.length,
        capabilities: paged.info.capabilities,
      );

  @override
  final OpenedDocument paged;

  /// The text in one column.
  final DocxReading content;

  @override
  final DocumentInfo info;

  late final List<DocumentOutlineEntry> _outline = headingOutline(
    content.pages.headings,
  );

  bool _disposed = false;

  @override
  Future<Uint8List> renderThumbnail({
    required int pageIndex,
    required int maxWidth,
    required int maxHeight,
    CancellationToken? cancellation,
  }) => paged.renderThumbnail(
    pageIndex: pageIndex,
    maxWidth: maxWidth,
    maxHeight: maxHeight,
    cancellation: cancellation,
  );

  @override
  Future<List<String>> extractText({CancellationToken? cancellation}) =>
      content.text(
        check: () {
          cancellation?.throwIfCancelled();
          if (_disposed) {
            throw cancelledException;
          }
        },
      );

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
  Future<List<DocumentOutlineEntry>> loadOutline() async => _outline;

  /// The bookmark of [entry], or null when it is not from [loadOutline].
  int? markOf(DocumentOutlineEntry entry) {
    var index = 0;
    int? find(List<DocumentOutlineEntry> entries) {
      for (final other in entries) {
        if (identical(other, entry)) {
          return index;
        }
        index++;
        if (find(other.children) case final found?) {
          return found;
        }
      }
      return null;
    }

    final found = find(_outline);
    return found == null ? null : DocxReading.markOf(found);
  }

  @override
  Widget buildViewer(ViewerBinding binding) =>
      _DocxReadingView(document: this, binding: binding);

  @override
  Future<void> dispose() async {
    _disposed = true;
    await paged.dispose();
  }
}

class _DocxReadingView extends StatefulWidget {
  const _DocxReadingView({required this.document, required this.binding});

  final DocxReadingDocument document;
  final ViewerBinding binding;

  @override
  State<_DocxReadingView> createState() => _DocxReadingViewState();
}

/// A place in the document that stays the same when the text is laid out
/// again: a share of the way down a block.
typedef _Place = ({int part, int block, double share});

/// The parts are measured only when they are shown. The scroll view can
/// begin at any of them, [_anchor], so that going far ahead does not need
/// everything before it.
class _DocxReadingViewState extends State<_DocxReadingView>
    implements ViewerDelegate, OutlineViewer {
  final GlobalKey _currentKey = GlobalKey(debugLabel: 'reading-current-match');
  final Key _center = UniqueKey();
  final ScrollController _scroll = ScrollController();

  /// The parts laid out so far, for [_view], [_textScale] and [_zoom].
  final Map<int, DocxReadingPart> _layouts = {};
  Size _view = Size.zero;
  double _textScale = 1;
  double _zoom = 1;

  /// The part whose top is at scroll offset 0.
  int _anchor = 0;
  int _current = 0;
  List<DocumentSearchMatch> _matches = const [];
  int? _currentMatch;

  DocxReading get _content => widget.document.content;

  @override
  void initState() {
    super.initState();
    _anchor = _current = widget.binding.initialPageIndex.clamp(
      0,
      _content.length - 1,
    );
    _zoom = _clamp(1);
    _scroll.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        // The last parts may be too short to begin the view with.
        _show(_anchor, 0);
        widget.binding.onAttach(this);
        widget.binding.onZoomChanged(_zoom);
      }
    });
  }

  @override
  void dispose() {
    widget.binding.onDetach(this);
    _scroll.dispose();
    super.dispose();
  }

  // Sizes.

  double get _room => math.max(1, _view.width - 2 * _padding);

  /// The size of a pixel of the document.
  double get _scale => math.min(_zoom * _textScale, _room / _narrowestColumn);

  DocxReadingPart _layoutOf(int part) => _layouts[part] ??= _content.layout(
    part,
    math.min(_room / _scale, _widestColumn),
  );

  double _above(int part) => part == 0 ? _padding : 0;

  double _heightOf(int part) =>
      _above(part) +
      _layoutOf(part).size.height * _scale +
      (part == _content.length - 1 ? _padding : 0);

  /// The part at [offset] of the scroll view, and how far down it that is.
  (int, double) _at(double offset) {
    var part = _anchor;
    var within = offset;
    while (within < 0 && part > 0) {
      part--;
      within += _heightOf(part);
    }
    while (part < _content.length - 1 && within >= _heightOf(part)) {
      within -= _heightOf(part);
      part++;
    }
    return (part, within);
  }

  /// The scroll offset of the top of [part].
  double _topOf(int part) {
    var top = 0.0;
    for (var i = _anchor; i < part; i++) {
      top += _heightOf(i);
    }
    for (var i = part; i < _anchor; i++) {
      top -= _heightOf(i);
    }
    return top;
  }

  _Place _placeAt(double offset) {
    final (part, within) = _at(offset);
    final layout = _layoutOf(part);
    final y = (within - _above(part)) / _scale;
    final blocks = layout.blocks;
    final next = blocks.indexWhere((block) => block.top > y);
    final block = math.max(0, (next < 0 ? blocks.length : next) - 1);
    final (top, height) = _extent(layout, block);
    return (
      part: part,
      block: block,
      share: height <= 0 ? 0 : math.max(0, (y - top) / height),
    );
  }

  /// Where [block] starts and how far it is to the next one.
  static (double, double) _extent(DocxReadingPart layout, int block) {
    final blocks = layout.blocks;
    if (blocks.isEmpty) {
      return (0, layout.size.height);
    }
    final top = blocks[block].top;
    final end = block + 1 < blocks.length
        ? blocks[block + 1].top
        : layout.size.height;
    return (top, end - top);
  }

  (int, double) _find(_Place place) {
    final (top, height) = _extent(_layoutOf(place.part), place.block);
    final y = top + height * place.share;
    return (place.part, y <= 0 ? 0 : _above(place.part) + y * _scale);
  }

  /// [within] of [part] as a place the scroll view can begin at: inside a
  /// part and, where possible, with the view filled below it.
  (int, double) _settled(int part, double within) {
    var at = part;
    var y = within;
    while (y < 0 && at > 0) {
      at--;
      y += _heightOf(at);
    }
    y = math.max(0, y);
    while (at < _content.length - 1 && y >= _heightOf(at)) {
      y -= _heightOf(at);
      at++;
    }
    var below = -y;
    for (var i = at; i < _content.length && below < _view.height; i++) {
      below += _heightOf(i);
    }
    var missing = _view.height - below;
    while (missing > 0) {
      if (y >= missing) {
        y -= missing;
        break;
      }
      missing -= y;
      y = 0;
      if (at == 0) {
        break;
      }
      at--;
      y = _heightOf(at);
    }
    return (at, y);
  }

  /// Lays the text out for a new [view] or [textScale], with the same text
  /// at the top. Runs while the scroll view is about to be laid out.
  void _resize(Size view, double textScale) {
    if (view == _view && textScale == _textScale) {
      return;
    }
    final known = !_view.isEmpty && _scroll.hasClients;
    final place = known ? _placeAt(_scroll.offset) : null;
    final same = view.width == _view.width && textScale == _textScale;
    _view = view;
    _textScale = textScale;
    if (same) {
      return;
    }
    _layouts.clear();
    if (place != null && !view.isEmpty) {
      final (part, within) = _find(place);
      final (anchor, offset) = _settled(part, within);
      _anchor = anchor;
      _scroll.position.correctPixels(offset);
    }
  }

  /// Shows [within] of [part] at the top of the view.
  void _show(int part, double within) {
    if (!mounted || !_scroll.hasClients || _view.isEmpty) {
      return;
    }
    final (anchor, offset) = _settled(part, within);
    final position = _scroll.position;
    if (anchor == _anchor) {
      position.jumpTo(offset);
    } else {
      // Ends a scroll that is still going on.
      position.jumpTo(position.pixels);
      setState(() {
        _anchor = anchor;
        position.correctPixels(offset);
      });
    }
    widget.binding.onScroll?.call();
  }

  void _setCurrent(int part) {
    _current = part;
    widget.binding.onPageChanged(part);
  }

  void _onScroll() {
    if (!_scroll.hasClients || _view.isEmpty) {
      return;
    }
    widget.binding.onScroll?.call();
    final position = _scroll.position;
    final part = position.pixels >= position.maxScrollExtent
        ? _content.length - 1
        : _at(position.pixels + _view.height * _readingLine).$1;
    if (part != _current) {
      _setCurrent(part);
    }
  }

  // Commands.

  @override
  Future<void> goToPage(int pageIndex) async {
    if (mounted) {
      final part = pageIndex.clamp(0, _content.length - 1);
      _show(part, 0);
      _setCurrent(part);
    }
  }

  @override
  double get pageOffset {
    if (!_scroll.hasClients || _view.isEmpty) {
      return 0;
    }
    final height = _heightOf(_current);
    return height <= 0 ? 0 : (_scroll.offset - _topOf(_current)) / height;
  }

  @override
  Future<void> restore(int pageIndex, double pageOffset, double? zoom) async {
    if (zoom != null) {
      _applyZoom(zoom);
    }
    if (mounted && !_view.isEmpty) {
      final part = pageIndex.clamp(0, _content.length - 1);
      _show(part, pageOffset * _heightOf(part));
      _setCurrent(part);
    }
  }

  @override
  Future<void> setZoom(double zoom) async => _applyZoom(zoom);

  @override
  Future<void> zoomIn() async => _applyZoom(_zoom * officeZoomStep);

  @override
  Future<void> zoomOut() async => _applyZoom(_zoom / officeZoomStep);

  double _clamp(double zoom) =>
      widget.binding.clampZoom(zoom, docxReadingMinZoom, docxReadingMaxZoom);

  void _applyZoom(double zoom) {
    final next = _clamp(zoom);
    if (mounted && next != _zoom) {
      final known = _scroll.hasClients && !_view.isEmpty;
      final place = known ? _placeAt(_scroll.offset) : null;
      setState(() {
        _zoom = next;
        _layouts.clear();
      });
      if (place != null) {
        final (part, within) = _find(place);
        _show(part, within);
      }
    }
    widget.binding.onZoomChanged(next);
  }

  @override
  void showSearchMatches(List<DocumentSearchMatch> matches, int? currentIndex) {
    setState(() {
      _matches = matches;
      _currentMatch = currentIndex;
    });
  }

  @override
  Future<void> goToMatch(DocumentSearchMatch match) async {
    if (!mounted || _view.isEmpty) {
      return;
    }
    final part = match.pageIndex.clamp(0, _content.length - 1);
    _goTo(part, _layoutOf(part).topOf(match.start), _readingLine);
  }

  @override
  bool goToEntry(DocumentOutlineEntry entry) {
    final mark = widget.document.markOf(entry);
    return mark != null && _goToMark(mark);
  }

  bool _goToMark(int mark) {
    final part = _content.partOf(mark);
    if (part == null || !mounted || _view.isEmpty) {
      return false;
    }
    _goTo(part, _layoutOf(part).marks[mark] ?? 0, 0);
    return true;
  }

  /// Shows [y] pixels of the document down [part] at the share [line] of the
  /// view's height.
  void _goTo(int part, double y, double line) {
    _show(part, _above(part) + y * _scale - _view.height * line);
    _setCurrent(part);
  }

  // Widgets.

  @override
  Widget build(BuildContext context) {
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    return LayoutBuilder(
      builder: (context, constraints) {
        _resize(constraints.biggest, textScale);
        return OfficePinch(
          zoom: () => _zoom,
          onZoom: (zoom) =>
              _applyZoom((zoom * _pinchSteps).round() / _pinchSteps),
          child: ColoredBox(
            color: _content.pages.background,
            child: OfficeSelectionArea(
              enabled: widget.binding.enableTextSelection,
              onChanged: widget.binding.onSelectionChanged,
              child: CustomScrollView(
                controller: _scroll,
                center: _center,
                slivers: [
                  SliverList.builder(
                    itemCount: _anchor,
                    itemBuilder: (context, index) =>
                        _part(context, _anchor - 1 - index),
                  ),
                  SliverList.builder(
                    key: _center,
                    itemCount: _content.length - _anchor,
                    itemBuilder: (context, index) =>
                        _part(context, _anchor + index),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _part(BuildContext context, int part) {
    final size = Size(_view.width, _heightOf(part));
    final layout = _layoutOf(part);
    final overlay = size.height <= 0
        ? null
        : widget.binding.pageOverlayBuilder?.call(
            context,
            DocumentPageOverlay(pageIndex: part, size: size),
          );
    return SizedBox.fromSize(
      key: ValueKey(part),
      size: size,
      child: Stack(
        children: [
          Positioned(
            top: _above(part),
            left: (_view.width - layout.size.width * _scale) / 2,
            width: layout.size.width * _scale,
            height: layout.size.height * _scale,
            child: OfficeSelectionPage(
              child: _PartView(
                layout: layout,
                details: OfficePageDetails(
                  index: part,
                  zoom: _zoom,
                  matches: _matches,
                  currentMatch: _currentMatch,
                  // Links inside the document hold a bookmark.
                  goToPage: (mark) async => _goToMark(mark),
                  onLinkTap: widget.binding.onLinkTap,
                  highlightColor: widget.binding.searchHighlightColor,
                  activeHighlightColor:
                      widget.binding.activeSearchHighlightColor,
                  currentKey: _currentKey,
                ),
              ),
            ),
          ),
          if (overlay != null)
            Positioned.fill(child: SelectionContainer.disabled(child: overlay)),
        ],
      ),
    );
  }
}

/// One part, laid out at the document's own size and scaled as a whole, so
/// that lines end where they were measured.
class _PartView extends StatelessWidget {
  const _PartView({required this.layout, required this.details});

  final DocxReadingPart layout;
  final OfficePageDetails details;

  @override
  Widget build(BuildContext context) {
    if (layout.size.isEmpty) {
      return const SizedBox.shrink();
    }
    var marked = false;
    List<Widget> views(DocxReadingBlock block, Offset origin) => [
      for (final shape in block.shapes)
        PptxShapeView(
          shape: shape,
          rect: shape.rect.shift(origin),
          details: details,
          scale: 1,
          // Only the first shape may carry the key of the current match.
          current:
              !marked &&
              (marked =
                  shape.end > shape.start &&
                  officeCurrentHit(
                    details.matches,
                    details.currentMatch,
                    details.index,
                    shape.start,
                    shape.end,
                  )),
        ),
    ];
    return _Scaled(
      size: layout.size,
      children: [
        for (final block in layout.blocks)
          if (block.scale == 1)
            ...views(block, Offset(0, block.top))
          else
            Positioned(
              left: 0,
              top: block.top,
              width: block.size.width * block.scale,
              height: block.size.height * block.scale,
              child: _Scaled(
                size: block.size,
                children: views(block, Offset.zero),
              ),
            ),
      ],
    );
  }
}

/// [children] placed in [size] and scaled to the room there is.
class _Scaled extends StatelessWidget {
  const _Scaled({required this.size, required this.children});

  final Size size;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final media = MediaQuery.maybeOf(context) ?? const MediaQueryData();
      final scale = constraints.maxWidth / size.width;
      return FittedBox(
        alignment: Alignment.topLeft,
        fit: BoxFit.fill,
        child: SizedBox.fromSize(
          size: size,
          // Pictures are decoded for the size they appear at.
          child: MediaQuery(
            data: media.copyWith(
              devicePixelRatio: media.devicePixelRatio * scale,
            ),
            child: Stack(clipBehavior: Clip.none, children: children),
          ),
        ),
      );
    },
  );
}
