import 'dart:typed_data';

import '../models/document_format.dart';
import '../models/document_info.dart';
import '../models/document_outline.dart';
import '../models/document_renderer_config.dart';
import '../models/document_source.dart';
import '../models/document_text.dart';
import '../summary/document_summarizer.dart';
import 'rendering_engine.dart';

/// Generates thumbnails and reads document information without a widget.
///
/// ```dart
/// final png = await DocumentRenderer.thumbnail(
///   source: DocumentSource.file(path),
///   pageIndex: 0,
///   maxWidth: 300,
///   maxHeight: 400,
/// );
/// ```
///
/// Results are cached in memory and in the app's private cache directory.
/// Every failure is a `DocumentException`.
abstract final class DocumentRenderer {
  /// Returns a PNG thumbnail of the zero-based page [pageIndex] that fits
  /// inside [maxWidth] x [maxHeight] pixels, preserving the aspect ratio.
  ///
  /// Repeated requests are answered from the cache. Identical requests made
  /// at the same time share a single render. [password] opens encrypted
  /// documents.
  static Future<Uint8List> thumbnail({
    required DocumentSource source,
    int pageIndex = 0,
    int maxWidth = 300,
    int maxHeight = 400,
    String? password,
  }) => RenderingEngine.instance.thumbnail(
    source,
    pageIndex: pageIndex,
    maxWidth: maxWidth,
    maxHeight: maxHeight,
    password: password,
  );

  /// Opens [source] and returns its format, page count and capabilities.
  static Future<DocumentInfo> inspect(
    DocumentSource source, {
    String? password,
  }) => RenderingEngine.instance.inspect(source, password: password);

  /// Opens [source] and returns the text of each page.
  ///
  /// ```dart
  /// final text = await DocumentRenderer.extractText(source);
  /// if (!text.hasText) {
  ///   // A scanned document without a text layer; OCR is not included.
  /// }
  /// ```
  static Future<DocumentText> extractText(
    DocumentSource source, {
    String? password,
  }) => RenderingEngine.instance.extractText(source, password: password);

  /// Opens [source] and finds every occurrence of [query], in page order.
  ///
  /// Matching ignores case unless [caseSensitive] is `true`; whitespace in
  /// the query matches any whitespace, including line breaks. Stops after
  /// [maxMatches] when given. A blank query returns no matches.
  ///
  /// ```dart
  /// final matches = await DocumentRenderer.search(source, 'net revenue');
  /// print('${matches.length} matches');
  /// ```
  static Future<List<DocumentSearchMatch>> search(
    DocumentSource source,
    String query, {
    bool caseSensitive = false,
    int? maxMatches,
    String? password,
  }) => RenderingEngine.instance.search(
    source,
    query,
    caseSensitive: caseSensitive,
    maxMatches: maxMatches,
    password: password,
  );

  /// Opens [source] and returns its outline.
  ///
  /// PDF bookmarks have a title, a zero-based page and nested entries. A
  /// PDF without bookmarks, and every other format, returns an empty list.
  ///
  /// ```dart
  /// final outline = await DocumentRenderer.outline(source);
  /// final first = outline.firstOrNull;
  /// if (first?.pageIndex != null) {
  ///   await controller.goToPage(first!.pageIndex!);
  /// }
  /// ```
  static Future<List<DocumentOutlineEntry>> outline(
    DocumentSource source, {
    String? password,
  }) => RenderingEngine.instance.outline(source, password: password);

  /// Opens [source] and returns an extractive summary: the [maxSentences]
  /// most representative sentences, in reading order, with their pages and
  /// the document's keywords. Runs on the device; nothing is uploaded.
  ///
  /// Throws a `DocumentException` with `DocumentErrorCode.noText` for
  /// documents without a text layer.
  ///
  /// ```dart
  /// final summary = await DocumentRenderer.summarize(source, maxSentences: 3);
  /// for (final sentence in summary.sentences) {
  ///   print('p. ${sentence.pageIndex! + 1}: ${sentence.text}');
  /// }
  /// ```
  static Future<DocumentSummary> summarize(
    DocumentSource source, {
    int maxSentences = DocumentSummarizer.defaultMaxSentences,
    DocumentSummarizer summarizer = const DocumentSummarizer(),
    String? password,
  }) => RenderingEngine.instance.summarize(
    source,
    maxSentences: maxSentences,
    summarizer: summarizer,
    password: password,
  );

  /// Whether documents of [format] can be displayed on this platform. DOCX
  /// needs a WebView and is false where the app has none.
  ///
  /// ```dart
  /// DocumentRenderer.isSupported(DocumentFormat.pdf); // true
  /// DocumentRenderer.isSupported(DocumentFormat.docx); // true with a WebView
  /// DocumentRenderer.isSupported(DocumentFormat.pptx); // true
  /// ```
  static bool isSupported(DocumentFormat format) =>
      RenderingEngine.instance.adapterFor(format) != null;

  /// The capabilities for [format], or [DocumentCapabilities.none] when the
  /// format is not supported.
  static DocumentCapabilities capabilitiesOf(DocumentFormat format) =>
      RenderingEngine.instance.adapterFor(format)?.capabilities ??
      DocumentCapabilities.none;

  /// The active limits.
  static DocumentRendererConfig get config => RenderingEngine.instance.config;

  /// Replaces the limits for loading, rendering and caching. Takes effect for
  /// new requests; lowering a cache size evicts entries.
  static void configure(DocumentRendererConfig config) =>
      RenderingEngine.instance.config = config;

  /// Deletes every cached thumbnail, in memory and on disk.
  static Future<void> clearCache() => RenderingEngine.instance.clearCache();
}
