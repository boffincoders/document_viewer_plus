import 'package:flutter/foundation.dart';

/// The text layer of a document, one entry per page.
///
/// ```dart
/// final text = await DocumentRenderer.extractText(DocumentSource.file(path));
/// print(text.pages.first);
/// ```
///
/// Scanned PDFs without a text layer give empty pages; check [hasText].
@immutable
class DocumentText {
  /// Creates document text from [pages].
  DocumentText(List<String> pages) : pages = List.unmodifiable(pages);

  /// The text of each page, in page order (index 0 is the first page).
  final List<String> pages;

  /// All pages joined with blank lines.
  String get fullText => pages.join('\n\n');

  /// Whether any page contains non-whitespace text.
  bool get hasText => pages.any((page) => page.trim().isNotEmpty);

  @override
  bool operator ==(Object other) =>
      other is DocumentText && listEquals(other.pages, pages);

  @override
  int get hashCode => Object.hashAll(pages);

  @override
  String toString() => 'DocumentText(${pages.length} pages)';
}

/// One occurrence of a search query in a document.
///
/// ```dart
/// final matches = await DocumentRenderer.search(source, 'invoice');
/// for (final match in matches) {
///   print('Page ${match.pageIndex + 1}: ${match.context}');
/// }
/// ```
@immutable
class DocumentSearchMatch {
  /// Creates a match.
  const DocumentSearchMatch({
    required this.pageIndex,
    required this.start,
    required this.end,
    required this.text,
    required this.context,
  });

  /// The zero-based page that contains the match.
  final int pageIndex;

  /// The start offset of the match in the page's text (inclusive).
  final int start;

  /// The end offset of the match in the page's text (exclusive).
  final int end;

  /// The matched text as it appears in the document.
  final String text;

  /// The match with some surrounding text, on one line, for result lists.
  final String context;

  @override
  bool operator ==(Object other) =>
      other is DocumentSearchMatch &&
      other.pageIndex == pageIndex &&
      other.start == start &&
      other.end == end &&
      other.text == text &&
      other.context == context;

  @override
  int get hashCode => Object.hash(pageIndex, start, end, text, context);

  @override
  String toString() =>
      'DocumentSearchMatch(page: $pageIndex, $start..$end, "$text")';
}

/// The number of characters of context on each side of a search match.
const int searchContextLength = 40;

/// Finds [query] in [pages] and returns matches in page order.
///
/// Whitespace in the query matches any run of whitespace in the text, so a
/// phrase still matches across line breaks.
List<DocumentSearchMatch> findMatches(
  List<String> pages,
  String query, {
  bool caseSensitive = false,
  int? maxMatches,
}) {
  final pattern = searchPattern(query, caseSensitive: caseSensitive);
  if (pattern == null) {
    return const [];
  }
  final matches = <DocumentSearchMatch>[];
  for (var pageIndex = 0; pageIndex < pages.length; pageIndex++) {
    final text = pages[pageIndex];
    for (final match in pattern.allMatches(text)) {
      if (match.end == match.start) {
        continue;
      }
      matches.add(
        DocumentSearchMatch(
          pageIndex: pageIndex,
          start: match.start,
          end: match.end,
          text: text.substring(match.start, match.end),
          context: contextAround(text, match.start, match.end),
        ),
      );
      if (maxMatches != null && matches.length >= maxMatches) {
        return matches;
      }
    }
  }
  return matches;
}

/// The regular expression used for [query], or `null` for a blank query.
RegExp? searchPattern(String query, {bool caseSensitive = false}) {
  final words = query.trim().split(RegExp(r'\s+'));
  if (words.length == 1 && words.single.isEmpty) {
    return null;
  }
  return RegExp(
    words.map(RegExp.escape).join(r'\s+'),
    caseSensitive: caseSensitive,
    unicode: true,
  );
}

/// [text] around `start..end` on one line, with ellipses where cut.
String contextAround(String text, int start, int end) {
  final from = (start - searchContextLength).clamp(0, text.length);
  final to = (end + searchContextLength).clamp(0, text.length);
  final snippet = text
      .substring(from, to)
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return '${from > 0 ? '…' : ''}$snippet${to < text.length ? '…' : ''}';
}
