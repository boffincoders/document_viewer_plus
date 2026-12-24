import 'dart:ui' show Color;

import 'package:flutter/foundation.dart';

/// Marked text on a page of a document.
///
/// The package draws highlights and lets the user change them, but does not
/// store them or write them into the file. Save them from
/// `DocumentViewer.onHighlightsChanged` and pass them back as
/// `DocumentViewer.initialHighlights`:
///
/// ```dart
/// final saved = jsonEncode([for (final h in highlights) h.toJson()]);
///
/// final highlights = [
///   for (final json in jsonDecode(saved) as List)
///     DocumentHighlight.fromJson(json as Map<String, Object?>),
/// ];
/// DocumentViewer.file(path: path, initialHighlights: highlights);
/// ```
@immutable
class DocumentHighlight {
  /// Marks the text from [start] to [end] on the zero-based page
  /// [pageIndex].
  const DocumentHighlight({
    required this.pageIndex,
    required this.start,
    required this.end,
    this.color = yellow,
    this.text = '',
  }) : assert(pageIndex >= 0, 'pageIndex cannot be negative'),
       assert(start >= 0, 'start cannot be negative'),
       assert(end >= start, 'end cannot be before start');

  /// Reads a highlight written by [toJson]. A damaged place gives an empty
  /// highlight, which the viewer leaves out; a damaged color becomes
  /// [yellow].
  factory DocumentHighlight.fromJson(Map<String, Object?> json) {
    final page = json['page'];
    final start = json['start'];
    final end = json['end'];
    final color = json['color'];
    final text = json['text'];
    final marks =
        page is int &&
        start is int &&
        end is int &&
        page >= 0 &&
        start >= 0 &&
        end > start;
    return DocumentHighlight(
      pageIndex: marks ? page : 0,
      start: marks ? start : 0,
      end: marks ? end : 0,
      color: color is int ? Color(color) : yellow,
      text: text is String ? text : '',
    );
  }

  /// The default highlight color.
  static const Color yellow = Color(0x66FFC107);

  /// The colors the viewer offers unless the app picks others.
  static const List<Color> defaultColors = [
    yellow,
    Color(0x6666BB6A),
    Color(0x6642A5F5),
    Color(0x66EC407A),
    Color(0x66AB47BC),
  ];

  /// The zero-based page.
  final int pageIndex;

  /// Where the highlight starts in the text of the page, as in
  /// `DocumentSearchMatch.start`.
  final int start;

  /// Where the highlight ends in the text of the page (exclusive).
  final int end;

  /// The color painted over the text. Use a translucent color, or the text
  /// under it cannot be read.
  final Color color;

  /// The marked text, or an empty string when the document does not allow
  /// copying.
  final String text;

  /// Whether nothing is marked.
  bool get isEmpty => end <= start;

  /// This highlight in another [color].
  DocumentHighlight withColor(Color color) => DocumentHighlight(
    pageIndex: pageIndex,
    start: start,
    end: end,
    color: color,
    text: text,
  );

  /// The highlight as JSON values.
  Map<String, Object?> toJson() => {
    'page': pageIndex,
    'start': start,
    'end': end,
    'color': color.toARGB32(),
    'text': text,
  };

  @override
  bool operator ==(Object other) =>
      other is DocumentHighlight &&
      other.pageIndex == pageIndex &&
      other.start == start &&
      other.end == end &&
      other.color == color &&
      other.text == text;

  @override
  int get hashCode => Object.hash(pageIndex, start, end, color, text);

  // Without the text: highlights may end up in logs.
  @override
  String toString() =>
      'DocumentHighlight(page $pageIndex, $start..$end, $color)';
}
