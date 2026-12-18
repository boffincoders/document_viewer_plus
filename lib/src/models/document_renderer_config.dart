import 'package:flutter/foundation.dart';

import 'document_ocr.dart';

/// Limits for loading, rendering and caching documents.
///
/// Apply it once at startup with `DocumentRenderer.configure`:
///
/// ```dart
/// DocumentRenderer.configure(
///   const DocumentRendererConfig(diskCacheBytes: 0), // memory cache only
/// );
/// ```
@immutable
class DocumentRendererConfig {
  /// Creates a configuration. Every limit must be positive, except the cache
  /// sizes, where `0` disables that cache.
  const DocumentRendererConfig({
    this.maxDocumentBytes = defaultMaxDocumentBytes,
    this.connectTimeout = defaultConnectTimeout,
    this.downloadTimeout = defaultDownloadTimeout,
    this.memoryCacheBytes = defaultMemoryCacheBytes,
    this.diskCacheBytes = defaultDiskCacheBytes,
    this.maxConcurrentRenders = defaultMaxConcurrentRenders,
    this.ocr,
    this.docxWithoutWebView = false,
  }) : assert(maxDocumentBytes > 0, 'maxDocumentBytes must be positive'),
       assert(memoryCacheBytes >= 0, 'memoryCacheBytes cannot be negative'),
       assert(diskCacheBytes >= 0, 'diskCacheBytes cannot be negative'),
       assert(
         maxConcurrentRenders > 0,
         'maxConcurrentRenders must be positive',
       );

  /// Default [maxDocumentBytes]: 100 MiB.
  static const int defaultMaxDocumentBytes = 100 * 1024 * 1024;

  /// Default [connectTimeout]: 15 seconds.
  static const Duration defaultConnectTimeout = Duration(seconds: 15);

  /// Default [downloadTimeout]: 2 minutes.
  static const Duration defaultDownloadTimeout = Duration(minutes: 2);

  /// Default [memoryCacheBytes]: 32 MiB of encoded PNG thumbnails.
  static const int defaultMemoryCacheBytes = 32 * 1024 * 1024;

  /// Default [diskCacheBytes]: 100 MiB of encoded PNG thumbnails.
  static const int defaultDiskCacheBytes = 100 * 1024 * 1024;

  /// Default [maxConcurrentRenders]: 2.
  static const int defaultMaxConcurrentRenders = 2;

  /// The largest document, in bytes, that is downloaded or read into memory.
  /// Larger documents fail with `DocumentErrorCode.tooLarge`.
  final int maxDocumentBytes;

  /// How long to wait for a network connection.
  final Duration connectTimeout;

  /// How long a whole download may take.
  final Duration downloadTimeout;

  /// The memory thumbnail cache size in bytes. `0` disables it.
  final int memoryCacheBytes;

  /// The disk thumbnail cache size in bytes, stored in the app's private
  /// cache directory. `0` disables it.
  final int diskCacheBytes;

  /// How many thumbnails may render at the same time.
  final int maxConcurrentRenders;

  /// Reads the text of PDF pages that have none, such as scans, or `null`
  /// for no OCR.
  ///
  /// The package has no OCR engine of its own. When this is set, text
  /// extraction, search and summaries give it a picture of each page
  /// without text and use what it returns. Results are kept while the
  /// document is open.
  ///
  /// ```dart
  /// DocumentRenderer.configure(
  ///   DocumentRendererConfig(
  ///     ocr: (page) async => DocumentOcrResult(await myOcrEngine(page.png)),
  ///   ),
  /// );
  /// ```
  final DocumentOcr? ocr;

  /// Whether Word documents are drawn by Flutter instead of in a WebView.
  ///
  /// Windows and Linux always draw them with Flutter. On Android, iOS,
  /// macOS and the web the default is a local web page; set this to `true`
  /// to use the same renderer everywhere. Equations, text in columns and
  /// text around pictures are simplified there.
  ///
  /// ```dart
  /// DocumentRenderer.configure(
  ///   const DocumentRendererConfig(docxWithoutWebView: true),
  /// );
  /// ```
  final bool docxWithoutWebView;

  @override
  bool operator ==(Object other) =>
      other is DocumentRendererConfig &&
      other.maxDocumentBytes == maxDocumentBytes &&
      other.connectTimeout == connectTimeout &&
      other.downloadTimeout == downloadTimeout &&
      other.memoryCacheBytes == memoryCacheBytes &&
      other.diskCacheBytes == diskCacheBytes &&
      other.maxConcurrentRenders == maxConcurrentRenders &&
      other.ocr == ocr &&
      other.docxWithoutWebView == docxWithoutWebView;

  @override
  int get hashCode => Object.hash(
    maxDocumentBytes,
    connectTimeout,
    downloadTimeout,
    memoryCacheBytes,
    diskCacheBytes,
    maxConcurrentRenders,
    ocr,
    docxWithoutWebView,
  );
}
