import 'package:flutter/foundation.dart';

/// A place in a document, to come back to later.
///
/// Read it from `DocumentController.position` or
/// `DocumentViewer.onPositionChanged`, store it as JSON, and pass it to
/// `DocumentViewer.initialPosition` the next time the document opens.
///
/// ```dart
/// final saved = jsonEncode(controller.position!.toJson());
///
/// final position = DocumentPosition.fromJson(
///   jsonDecode(saved) as Map<String, Object?>,
/// );
/// DocumentViewer.file(path: path, initialPosition: position);
/// ```
@immutable
class DocumentPosition {
  /// Creates a position on the zero-based page [pageIndex].
  const DocumentPosition({
    required this.pageIndex,
    this.pageOffset = 0,
    this.zoom,
    this.rotation,
  }) : assert(pageIndex >= 0, 'pageIndex cannot be negative'),
       assert(
         rotation == null || (rotation >= 0 && rotation < 4),
         'rotation must be 0, 1, 2 or 3',
       );

  /// Reads a position written by [toJson]. Missing or damaged values fall
  /// back to the first page, the top of the page and the default zoom.
  factory DocumentPosition.fromJson(Map<String, Object?> json) {
    final page = json['page'];
    final offset = json['offset'];
    final zoom = json['zoom'];
    final rotation = json['rotation'];
    return DocumentPosition(
      pageIndex: page is int && page >= 0 ? page : 0,
      pageOffset: offset is num && offset.isFinite ? offset.toDouble() : 0,
      zoom: zoom is num && zoom.isFinite && zoom > 0 ? zoom.toDouble() : null,
      rotation: rotation is int && rotation >= 0 && rotation < 4
          ? rotation
          : null,
    );
  }

  /// The zero-based page.
  final int pageIndex;

  /// How far down the page the top of the view is, as a share of the page's
  /// height. Slightly negative when the page starts below the top.
  final double pageOffset;

  /// The zoom level, or `null` for the viewer's own.
  final double? zoom;

  /// How far the pages are turned, in clockwise quarter turns from 0 to 3,
  /// or `null` to leave them as they are. See `DocumentController.rotation`.
  final int? rotation;

  /// The position as JSON values.
  Map<String, Object?> toJson() => {
    'page': pageIndex,
    'offset': pageOffset,
    'zoom': ?zoom,
    'rotation': ?rotation,
  };

  @override
  bool operator ==(Object other) =>
      other is DocumentPosition &&
      other.pageIndex == pageIndex &&
      other.pageOffset == pageOffset &&
      other.zoom == zoom &&
      other.rotation == rotation;

  @override
  int get hashCode => Object.hash(pageIndex, pageOffset, zoom, rotation);

  @override
  String toString() =>
      'DocumentPosition(pageIndex: $pageIndex, pageOffset: $pageOffset, '
      'zoom: $zoom, rotation: $rotation)';
}
