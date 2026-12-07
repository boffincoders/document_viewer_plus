import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../models/document_overlay.dart';
import '../../models/document_text.dart';
import '../renderer_adapter.dart';

/// The smallest zoom for a PowerPoint, Excel or Word page.
const double officeMinZoom = 0.25;

/// The largest zoom for a PowerPoint, Excel or Word page.
const double officeMaxZoom = 5;

/// Each zoom step multiplies or divides the zoom by this factor.
const double officeZoomStep = 1.25;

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

  /// The on-screen size of a page at [zoom] inside [view].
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
  double _zoom = 1;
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
    _zoom = _clamp(1);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      widget.binding.onAttach(this);
      widget.binding.onZoomChanged(_zoom);
    });
  }

  @override
  void dispose() {
    widget.binding.onDetach(this);
    _pages.dispose();
    super.dispose();
  }

  @override
  Future<void> goToPage(int pageIndex) async {
    if (!mounted) {
      return;
    }
    final last = widget.pageCount - 1;
    final index = pageIndex.clamp(0, last);
    if (_pages.hasClients) {
      _pages.jumpToPage(index);
    }
    widget.binding.onPageChanged(index);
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
        return Listener(
          onPointerDown: _pointerDown,
          onPointerMove: _pointerMove,
          onPointerUp: _pointerEnd,
          onPointerCancel: _pointerEnd,
          child: ColoredBox(
            color: background,
            child: PageView.builder(
              controller: _pages,
              itemCount: widget.pageCount,
              onPageChanged: widget.binding.onPageChanged,
              itemBuilder: (context, index) {
                final size = widget.pageSize(index, _zoom, constraints.biggest);
                final overlay = widget.binding.pageOverlayBuilder?.call(
                  context,
                  DocumentPageOverlay(pageIndex: index, size: size),
                );
                final page = SizedBox(
                  width: size.width,
                  height: size.height,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      widget.pageBuilder(context, _details(index)),
                      ?overlay,
                    ],
                  ),
                );
                return SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SingleChildScrollView(
                    child: SizedBox(
                      width: math.max(constraints.maxWidth, size.width),
                      height: math.max(constraints.maxHeight, size.height),
                      child: Align(alignment: Alignment.topCenter, child: page),
                    ),
                  ),
                );
              },
            ),
          ),
        );
      },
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

/// The largest size with the aspect ratio of [page] that fits in the view
/// at [zoom]. [viewWidth] is the width available to the page.
Size officeFittedSize(Size page, double viewWidth, double zoom) {
  final width = math.max(1.0, viewWidth * zoom);
  final height = page.width == 0
      ? width
      : math.max(1.0, width * page.height / page.width);
  return Size(width, height);
}
