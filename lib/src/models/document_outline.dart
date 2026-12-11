import 'package:flutter/foundation.dart';

/// One entry in a document outline, such as a PDF bookmark.
///
/// [pageIndex] is zero-based. It is null when the entry has no destination,
/// or the destination is outside the document. [children] are the nested
/// entries, in order. Formats without an outline, and PDF files without
/// bookmarks, produce an empty list.
///
/// ```dart
/// const entry = DocumentOutlineEntry(
///   title: 'Chapter 1',
///   pageIndex: 3,
///   children: [DocumentOutlineEntry(title: 'Overview', pageIndex: 4)],
/// );
/// ```
@immutable
class DocumentOutlineEntry {
  /// Creates an outline entry.
  const DocumentOutlineEntry({
    required this.title,
    this.pageIndex,
    this.children = const [],
  }) : assert(
         pageIndex == null || pageIndex >= 0,
         'pageIndex cannot be negative',
       );

  /// The title shown for this entry.
  final String title;

  /// The zero-based page this entry opens, or null when it has none.
  final int? pageIndex;

  /// Nested entries, in reading order.
  final List<DocumentOutlineEntry> children;

  @override
  bool operator ==(Object other) =>
      other is DocumentOutlineEntry &&
      other.title == title &&
      other.pageIndex == pageIndex &&
      listEquals(other.children, children);

  @override
  int get hashCode => Object.hash(title, pageIndex, Object.hashAll(children));

  @override
  String toString() =>
      'DocumentOutlineEntry($title, page: $pageIndex, children: $children)';
}
