import 'package:flutter/widgets.dart';

/// The page a [DocumentPageOverlayBuilder] decorates.
///
/// The overlay is laid out in a box exactly covering the page as drawn, so
/// it moves and scales with the page. Use [size] (or a `LayoutBuilder`) to
/// place content relative to the page. When the user turns the pages, the
/// overlay turns with them: [size] stays that of the upright page.
@immutable
class DocumentPageOverlay {
  /// Describes the zero-based page [pageIndex] drawn at [size].
  const DocumentPageOverlay({required this.pageIndex, required this.size});

  /// The zero-based index of the page.
  final int pageIndex;

  /// The page's size on screen in logical pixels, at the current zoom.
  final Size size;

  @override
  bool operator ==(Object other) =>
      other is DocumentPageOverlay &&
      other.pageIndex == pageIndex &&
      other.size == size;

  @override
  int get hashCode => Object.hash(pageIndex, size);

  @override
  String toString() => 'DocumentPageOverlay(page $pageIndex, $size)';
}

/// Builds a widget drawn over one page, or `null` for none.
///
/// ```dart
/// DocumentViewer(
///   source: source,
///   pageOverlayBuilder: (context, page) => page.pageIndex == 0
///       ? const Align(
///           alignment: Alignment.topRight,
///           child: Padding(
///             padding: EdgeInsets.all(8),
///             child: Text('DRAFT'),
///           ),
///         )
///       : null,
/// )
/// ```
typedef DocumentPageOverlayBuilder = Widget? Function(
  BuildContext context,
  DocumentPageOverlay page,
);
