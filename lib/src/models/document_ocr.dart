import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart';

/// Reads the text in the picture of a page. See
/// `DocumentRendererConfig.ocr`.
typedef DocumentOcr = Future<DocumentOcrResult> Function(DocumentOcrPage page);

/// The picture of a PDF page that has no text of its own, such as a scan.
@immutable
class DocumentOcrPage {
  /// Creates a page picture.
  const DocumentOcrPage({
    required this.pageIndex,
    required this.png,
    required this.width,
    required this.height,
  });

  /// The zero-based page.
  final int pageIndex;

  /// The page as a PNG picture.
  final Uint8List png;

  /// The width of the picture in pixels.
  final int width;

  /// The height of the picture in pixels.
  final int height;
}

/// The text an OCR engine found on a page.
@immutable
class DocumentOcrResult {
  /// Creates a result. Give [words] as well to have search matches
  /// highlighted on the page.
  const DocumentOcrResult(this.text, {this.words = const []});

  /// The text of the page, in reading order.
  final String text;

  /// The words of [text] in the same order, with their places.
  final List<DocumentOcrWord> words;
}

/// A word an OCR engine found.
@immutable
class DocumentOcrWord {
  /// Creates a word at [bounds].
  const DocumentOcrWord(this.text, this.bounds);

  /// The word, as it appears in [DocumentOcrResult.text].
  final String text;

  /// Where the word is, in pixels of [DocumentOcrPage.png].
  final Rect bounds;
}
