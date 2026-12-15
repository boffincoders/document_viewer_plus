import '../../models/document_outline.dart';

/// A heading of a document and the zero-based page it is on.
typedef DocumentHeading = ({int level, String title, int page});

/// [headings] as an outline, with deeper ones inside those above them.
///
/// ```dart
/// headingOutline([
///   (level: 1, title: 'Plants', page: 0),
///   (level: 2, title: 'Trees', page: 1),
/// ]); // Plants, with Trees inside
/// ```
List<DocumentOutlineEntry> headingOutline(List<DocumentHeading> headings) =>
    _entries(headings, 0, headings.length);

List<DocumentOutlineEntry> _entries(
  List<DocumentHeading> headings,
  int from,
  int to,
) {
  final entries = <DocumentOutlineEntry>[];
  var at = from;
  while (at < to) {
    final heading = headings[at];
    var end = at + 1;
    while (end < to && headings[end].level > heading.level) {
      end++;
    }
    entries.add(
      DocumentOutlineEntry(
        title: heading.title,
        pageIndex: heading.page,
        children: _entries(headings, at + 1, end),
      ),
    );
    at = end;
  }
  return entries;
}
