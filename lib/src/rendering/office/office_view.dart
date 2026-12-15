import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../models/document_overlay.dart';
import '../../models/document_page_size.dart';
import '../../models/document_text.dart';
import '../renderer_adapter.dart';
import 'office_selection.dart';

/// The smallest zoom for a PowerPoint, Excel or Word page.
const double officeMinZoom = 0.25;

/// The largest zoom for a PowerPoint, Excel or Word page.
const double officeMaxZoom = 5;

/// Each zoom step multiplies or divides the zoom by this factor.
const double officeZoomStep = 1.25;

/// The space between pages, and before the first, in a vertical viewer.
const double officePageGap = 12;

/// The share of the view's height, from its top, at which a vertical viewer
/// reads the current page.
const double _currentPageLine = 0.3;

/// The color behind pages when the viewer sets none.
const Color officePageBackground = Color(0xFFE5E5E5);

/// What one page of an Office viewer needs in order to draw itself.
class OfficePageDetails {
  /// Creates the details for [index].
  const OfficePageDetails({
    required this.index,
    required this.zoom,
    required this.matches,
    required this.currentMatch,
    required this.goToPage,
    required this.onLinkTap,
    required this.highlightColor,
    required this.activeHighlightColor,
    required this.currentKey,
  });

  /// The zero-based page being drawn.
  final int index;

  /// The zoom level. 1 is the page's natural size.
  final double zoom;

  /// Every search match, including those on other pages.
  final List<DocumentSearchMatch> matches;

  /// The index into [matches] of the current match, or null.
  final int? currentMatch;

  /// Scrolls the viewer to a zero-based page.
  final Future<void> Function(int pageIndex) goToPage;

  /// Called for a link that may be opened, or null when links are off.
  final void Function(Uri uri)? onLinkTap;

  /// The color of a search match.
  final Color highlightColor;

  /// The color of the current search match.
  final Color activeHighlightColor;

  /// A key to hang on the current match so it can be scrolled into view.
  final Key currentKey;

  /// These details with [zoom] in place of the viewer's, for a page drawn
  /// at a fixed size and scaled as a whole.
  OfficePageDetails atZoom(double zoom) => OfficePageDetails(
    index: index,
    zoom: zoom,
    matches: matches,
    currentMatch: currentMatch,
    goToPage: goToPage,
    onLinkTap: onLinkTap,
    highlightColor: highlightColor,
    activeHighlightColor: activeHighlightColor,
    currentKey: currentKey,
  );
}

/// Builds one page.
typedef OfficePageBuilder = Widget Function(
  BuildContext context,
  OfficePageDetails details,
);

/// A paged viewer with pinch zoom, used for presentations, workbooks and
/// Word documents.
class OfficePageView extends StatefulWidget {
  /// Creates a viewer of [pageCount] pages.
  const OfficePageView({
    super.key,
    required this.binding,
    required this.pageCount,
    required this.pageSize,
    required this.pageBuilder,
  });

  /// The connection to the document controller.
  final ViewerBinding binding;

  /// How many pages the document has. At least one.
  final int pageCount;

  /// The on-screen size of a page at [zoom] inside [view]. A page may grow
  /// to [view]'s height; in a vertical viewer, where pages follow each other,
  /// that height is 0.
  final Size Function(int pageIndex, double zoom, Size view) pageSize;

  /// Builds the page itself, without its overlay.
  final OfficePageBuilder pageBuilder;

  @override
  State<OfficePageView> createState() => _OfficePageViewState();
}

class _OfficePageViewState extends State<OfficePageView>
    implements ViewerDelegate {
  final GlobalKey _currentKey = GlobalKey(debugLabel: 'office-current-match');
  final Map<int, Offset> _pointers = {};
  late final PageController _pages;
  final ScrollController _list = ScrollController();

  /// How each page of the pager is scrolled down.
  final Map<int, ScrollController> _pageScrolls = {};
  double _zoom = 1;
  int _current = 0;
  Size _view = Size.zero;

  /// Page sizes and offsets in the vertical list, for [_listZoom] and
  /// [_listWidth]. [_offsets] holds the top of page i, gaps included, for
  /// every page measured so far.
  final List<Size> _sizes = [];
  final List<double> _offsets = [];
  double _listZoom = 0;
  double _listWidth = 0;
  double _pinchStartZoom = 1;
  double? _pinchStartDistance;
  List<DocumentSearchMatch> _matches = const [];
  int? _currentMatch;

  @override
  void initState() {
    super.initState();
    final last = widget.pageCount - 1;
    final initial = widget.binding.initialPageIndex.clamp(0, last);
    _pages = PageController(initialPage: initial);
    _current = initial;
    _list.addListener(_onListScroll);
    _zoom = _clamp(1);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      if (_vertical && initial > 0) {
        _jumpInList(initial);
      }
      widget.binding.onAttach(this);
      widget.binding.onZoomChanged(_zoom);
    });
  }

  @override
  void didUpdateWidget(OfficePageView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.binding.scrollDirection != widget.binding.scrollDirection) {
      // The new scroll view starts at the top: bring the page back.
      final page = _current;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(goToPage(page));
        }
      });
    }
  }

  @override
  void dispose() {
    widget.binding.onDetach(this);
    _pages.dispose();
    _list.dispose();
    for (final scroll in _pageScrolls.values) {
      scroll.dispose();
    }
    super.dispose();
  }

  bool get _vertical => widget.binding.scrollDirection == Axis.vertical;

  void _setCurrent(int index) {
    _current = index;
    widget.binding.onPageChanged(index);
  }

  /// Forgets measured sizes when the zoom or width they were measured at
  /// changed.
  void _checkSizes() {
    if (_listZoom != _zoom || _listWidth != _view.width) {
      _listZoom = _zoom;
      _listWidth = _view.width;
      _sizes.clear();
      _offsets.clear();
    }
  }

  /// The size of page [index] in the vertical list.
  Size _sizeOf(int index) {
    _checkSizes();
    while (_sizes.length <= index) {
      final next = _sizes.length;
      final top = next == 0
          ? officePageGap
          : _offsets[next - 1] + _sizes[next - 1].height + officePageGap;
      _sizes.add(widget.pageSize(next, _zoom, Size(_view.width, 0)));
      _offsets.add(top);
    }
    return _sizes[index];
  }

  /// The scroll offset of the top of page [index] in the vertical list.
  double _offsetOf(int index) {
    _sizeOf(index);
    return _offsets[index];
  }

  /// The page under the current-page line of the vertical list.
  int _pageAt(double offset) {
    final line = offset + _view.height * _currentPageLine;
    var index = 0;
    while (index + 1 < widget.pageCount && _offsetOf(index + 1) <= line) {
      index++;
    }
    return index;
  }

  void _onListScroll() {
    if (!_list.hasClients || _view.isEmpty) {
      return;
    }
    widget.binding.onScroll?.call();
    final position = _list.position;
    // At the end of the list the last page is in view, even when it is too
    // short to reach the current-page line.
    final page = position.pixels >= position.maxScrollExtent
        ? widget.pageCount - 1
        : _pageAt(position.pixels);
    if (page != _current) {
      _setCurrent(page);
    }
  }

  void _jumpInList(int index, [double withinPage = 0]) {
    if (!_list.hasClients) {
      return;
    }
    final position = _list.position;
    final target = _offsetOf(index) - officePageGap + withinPage;
    _list.jumpTo(target.clamp(0, position.maxScrollExtent).toDouble());
  }

  @override
  Future<void> goToPage(int pageIndex) async {
    if (!mounted) {
      return;
    }
    final last = widget.pageCount - 1;
    final index = pageIndex.clamp(0, last);
    if (_vertical) {
      _jumpInList(index);
    } else if (_pages.hasClients) {
      _pages.jumpToPage(index);
    }
    _setCurrent(index);
  }

  ScrollController _scrollOf(int index) =>
      _pageScrolls[index] ??= ScrollController()
        ..addListener(() => widget.binding.onScroll?.call());

  @override
  double get pageOffset {
    if (_vertical) {
      return _list.hasClients && !_view.isEmpty
          ? (_list.offset + officePageGap - _offsetOf(_current)) /
                _sizeOf(_current).height
          : 0;
    }
    final scroll = _scrollOf(_current);
    if (!scroll.hasClients) {
      return 0;
    }
    final position = scroll.position;
    return position.pixels /
        (position.maxScrollExtent + position.viewportDimension);
  }

  @override
  Future<void> restore(int pageIndex, double pageOffset, double? zoom) async {
    if (zoom != null) {
      _applyZoom(zoom);
    }
    final page = pageIndex.clamp(0, widget.pageCount - 1);
    await goToPage(page);
    // The page has its new size after the next frame.
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (!mounted) {
          return;
        }
        if (_vertical) {
          _jumpInList(page, pageOffset * _sizeOf(page).height);
          return;
        }
        final scroll = _scrollOf(page);
        if (scroll.hasClients) {
          final position = scroll.position;
          scroll.jumpTo(
            (pageOffset *
                    (position.maxScrollExtent + position.viewportDimension))
                .clamp(0, position.maxScrollExtent)
                .toDouble(),
          );
        }
      })
      ..scheduleFrame();
  }

  @override
  Future<void> setZoom(double zoom) async {
    _applyZoom(zoom);
  }

  @override
  Future<void> zoomIn() async => _applyZoom(_zoom * officeZoomStep);

  @override
  Future<void> zoomOut() async => _applyZoom(_zoom / officeZoomStep);

  @override
  void showSearchMatches(List<DocumentSearchMatch> matches, int? currentIndex) {
    setState(() {
      _matches = matches;
      _currentMatch = currentIndex;
    });
  }

  @override
  Future<void> goToMatch(DocumentSearchMatch match) async {
    await goToPage(match.pageIndex);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _currentKey.currentContext;
      if (target != null) {
        Scrollable.ensureVisible(target);
      }
    });
  }

  double _clamp(double zoom) =>
      widget.binding.clampZoom(zoom, officeMinZoom, officeMaxZoom);

  void _applyZoom(double zoom) {
    final next = _clamp(zoom);
    if (!mounted || next == _zoom) {
      widget.binding.onZoomChanged(next);
      return;
    }
    if (_vertical && _list.hasClients && !_view.isEmpty) {
      // Keep the same part of the current page in view.
      final page = _current;
      final fromTop = _list.offset - (_offsetOf(page) - officePageGap);
      final scale = next / _zoom;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _jumpInList(page, fromTop * scale);
        }
      });
    }
    setState(() => _zoom = next);
    widget.binding.onZoomChanged(next);
  }

  void _pointerDown(PointerDownEvent event) {
    _pointers[event.pointer] = event.position;
    _beginPinch();
  }

  void _pointerMove(PointerMoveEvent event) {
    if (!_pointers.containsKey(event.pointer)) {
      return;
    }
    _pointers[event.pointer] = event.position;
    final start = _pinchStartDistance;
    if (_pointers.length < 2 || start == null || start == 0) {
      return;
    }
    _applyZoom(_pinchStartZoom * _pointerDistance() / start);
  }

  void _pointerEnd(PointerEvent event) {
    _pointers.remove(event.pointer);
    _beginPinch();
  }

  void _beginPinch() {
    if (_pointers.length >= 2) {
      _pinchStartZoom = _zoom;
      _pinchStartDistance = _pointerDistance();
    } else {
      _pinchStartDistance = null;
    }
  }

  double _pointerDistance() {
    final points = _pointers.values.toList();
    if (points.length < 2) {
      return 0;
    }
    return (points[0] - points[1]).distance;
  }

  @override
  Widget build(BuildContext context) {
    final background = widget.binding.backgroundColor ?? officePageBackground;
    return LayoutBuilder(
      builder: (context, constraints) {
        _view = constraints.biggest;
        return Listener(
          onPointerDown: _pointerDown,
          onPointerMove: _pointerMove,
          onPointerUp: _pointerEnd,
          onPointerCancel: _pointerEnd,
          child: ColoredBox(
            color: background,
            child: OfficeSelectionArea(
              enabled: widget.binding.enableTextSelection,
              onChanged: widget.binding.onSelectionChanged,
              child: _vertical ? _buildList() : _buildPager(constraints),
            ),
          ),
        );
      },
    );
  }

  /// One page after another, scrolling vertically.
  Widget _buildList() {
    return ListView.builder(
      controller: _list,
      padding: const EdgeInsets.only(top: officePageGap),
      itemCount: widget.pageCount,
      itemExtentBuilder: (index, _) => _sizeOf(index).height + officePageGap,
      itemBuilder: (context, index) {
        final size = _sizeOf(index);
        final page = Padding(
          padding: const EdgeInsets.only(bottom: officePageGap),
          child: _page(context, index, size),
        );
        if (size.width <= _view.width) {
          return Align(alignment: Alignment.topCenter, child: page);
        }
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: page,
        );
      },
    );
  }

  /// One page at a time, swiping horizontally.
  Widget _buildPager(BoxConstraints constraints) {
    return PageView.builder(
      controller: _pages,
      itemCount: widget.pageCount,
      onPageChanged: _setCurrent,
      itemBuilder: (context, index) {
        final size = widget.pageSize(index, _zoom, constraints.biggest);
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SingleChildScrollView(
            controller: _scrollOf(index),
            child: SizedBox(
              width: math.max(constraints.maxWidth, size.width),
              height: math.max(constraints.maxHeight, size.height),
              child: Align(
                alignment: Alignment.topCenter,
                child: _page(context, index, size),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _page(BuildContext context, int index, Size size) {
    final overlay = widget.binding.pageOverlayBuilder?.call(
      context,
      DocumentPageOverlay(pageIndex: index, size: size),
    );
    return SizedBox(
      width: size.width,
      height: size.height,
      child: Stack(
        fit: StackFit.expand,
        children: [
          OfficeSelectionPage(
            child: widget.pageBuilder(context, _details(index)),
          ),
          if (overlay != null) SelectionContainer.disabled(child: overlay),
        ],
      ),
    );
  }

  OfficePageDetails _details(int index) => OfficePageDetails(
    index: index,
    zoom: _zoom,
    matches: _matches,
    currentMatch: _currentMatch,
    goToPage: goToPage,
    onLinkTap: widget.binding.onLinkTap,
    highlightColor: widget.binding.searchHighlightColor,
    activeHighlightColor: widget.binding.activeSearchHighlightColor,
    currentKey: _currentKey,
  );
}

/// Whether [start, end) overlaps a search match on [page].
bool officeHit(
  List<DocumentSearchMatch> matches,
  int page,
  int start,
  int end,
) {
  for (final match in matches) {
    if (match.pageIndex == page && match.start < end && match.end > start) {
      return true;
    }
  }
  return false;
}

/// Whether [start, end) overlaps the current search match.
bool officeCurrentHit(
  List<DocumentSearchMatch> matches,
  int? current,
  int page,
  int start,
  int end,
) {
  if (current == null || current < 0 || current >= matches.length) {
    return false;
  }
  final match = matches[current];
  return match.pageIndex == page && match.start < end && match.end > start;
}

/// The on-screen size of a [paper] page at [zoom]: as wide as [view] at
/// zoom 1.
Size officePaperSize(DocumentPageSize paper, Size view, double zoom) =>
    officeFittedSize(Size(paper.width, paper.height), view.width, zoom);

/// [child] laid out on a [paper] page at one logical pixel per point, then
/// scaled to the page's on-screen size. Laying out at a fixed size keeps
/// text breaking where the pages were measured, at every zoom.
Widget officePaperPage(DocumentPageSize paper, Widget child) => FittedBox(
  alignment: Alignment.topLeft,
  child: SizedBox(
    width: paper.width,
    height: paper.height,
    child: ColoredBox(color: const Color(0xFFFFFFFF), child: child),
  ),
);

/// The largest size with the aspect ratio of [page] that fits in the view
/// at [zoom]. [viewWidth] is the width available to the page.
Size officeFittedSize(Size page, double viewWidth, double zoom) {
  final width = math.max(1.0, viewWidth * zoom);
  final height = page.width == 0
      ? width
      : math.max(1.0, width * page.height / page.width);
  return Size(width, height);
}
