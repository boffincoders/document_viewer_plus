import 'dart:typed_data';

import '../models/document_format.dart';
import '../models/document_info.dart';
import '../models/document_renderer_config.dart';
import '../models/document_source.dart';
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

  /// Whether documents of [format] can be displayed in this version.
  ///
  /// ```dart
  /// DocumentRenderer.isSupported(DocumentFormat.pdf); // true
  /// DocumentRenderer.isSupported(DocumentFormat.docx); // false in 0.1.x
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
