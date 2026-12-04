import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import '../models/document_exception.dart';
import '../models/document_source.dart';
import '../rendering/cancellation.dart';
import '../rendering/rendering_engine.dart';
import 'default_states.dart';
import 'document_viewer.dart';

/// Builds what a [DocumentThumbnail] shows once the page is rendered.
///
/// [image] is the default widget (the PNG fitted into the box); wrap it to
/// decorate the thumbnail, or use [png] to show something else entirely.
///
/// ```dart
/// DocumentThumbnail(
///   source: source,
///   width: 120,
///   height: 160,
///   thumbnailBuilder: (context, image, png) => DecoratedBox(
///     decoration: BoxDecoration(border: Border.all()),
///     child: image,
///   ),
/// )
/// ```
typedef DocumentThumbnailBuilder = Widget Function(
  BuildContext context,
  Widget image,
  Uint8List png,
);

/// Shows a cached preview image of one page of a document.
///
/// ```dart
/// DocumentThumbnail.file(
///   path: '/documents/report.pdf',
///   width: 120,
///   height: 160,
/// );
/// ```
///
/// The page is rendered at [width] x [height] logical pixels times the device
/// pixel ratio, preserving its aspect ratio, and cached in memory and on disk.
/// Rendering is cancelled when the widget is removed or its source changes,
/// so thumbnails in scrolling lists do not waste work.
class DocumentThumbnail extends StatefulWidget {
  /// Shows a thumbnail of [source].
  const DocumentThumbnail({
    super.key,
    required this.source,
    required this.width,
    required this.height,
    this.pageIndex = 0,
    this.password,
    this.fit = BoxFit.contain,
    this.thumbnailBuilder,
    this.loadingBuilder,
    this.errorBuilder,
    this.semanticLabel,
  }) : assert(width > 0 && height > 0, 'width and height must be positive'),
       assert(pageIndex >= 0, 'pageIndex cannot be negative');

  /// Shows a thumbnail of the local file at [path].
  DocumentThumbnail.file({
    Key? key,
    required String path,
    required double width,
    required double height,
    int pageIndex = 0,
    String? password,
    BoxFit fit = BoxFit.contain,
    DocumentThumbnailBuilder? thumbnailBuilder,
    DocumentLoadingBuilder? loadingBuilder,
    DocumentErrorBuilder? errorBuilder,
    String? semanticLabel,
  }) : this(
         key: key,
         source: DocumentSource.file(path),
         width: width,
         height: height,
         pageIndex: pageIndex,
         password: password,
         fit: fit,
         thumbnailBuilder: thumbnailBuilder,
         loadingBuilder: loadingBuilder,
         errorBuilder: errorBuilder,
         semanticLabel: semanticLabel,
       );

  /// Shows a thumbnail of a document in memory.
  DocumentThumbnail.bytes({
    Key? key,
    required Uint8List bytes,
    String? name,
    required double width,
    required double height,
    int pageIndex = 0,
    String? password,
    BoxFit fit = BoxFit.contain,
    DocumentThumbnailBuilder? thumbnailBuilder,
    DocumentLoadingBuilder? loadingBuilder,
    DocumentErrorBuilder? errorBuilder,
    String? semanticLabel,
  }) : this(
         key: key,
         source: DocumentSource.bytes(bytes, name: name),
         width: width,
         height: height,
         pageIndex: pageIndex,
         password: password,
         fit: fit,
         thumbnailBuilder: thumbnailBuilder,
         loadingBuilder: loadingBuilder,
         errorBuilder: errorBuilder,
         semanticLabel: semanticLabel,
       );

  /// Shows a thumbnail of the document at [uri].
  DocumentThumbnail.network({
    Key? key,
    required Uri uri,
    Map<String, String> headers = const {},
    required double width,
    required double height,
    int pageIndex = 0,
    String? password,
    BoxFit fit = BoxFit.contain,
    DocumentThumbnailBuilder? thumbnailBuilder,
    DocumentLoadingBuilder? loadingBuilder,
    DocumentErrorBuilder? errorBuilder,
    String? semanticLabel,
  }) : this(
         key: key,
         source: DocumentSource.network(uri, headers: headers),
         width: width,
         height: height,
         pageIndex: pageIndex,
         password: password,
         fit: fit,
         thumbnailBuilder: thumbnailBuilder,
         loadingBuilder: loadingBuilder,
         errorBuilder: errorBuilder,
         semanticLabel: semanticLabel,
       );

  /// Where the document comes from.
  final DocumentSource source;

  /// The width in logical pixels.
  final double width;

  /// The height in logical pixels.
  final double height;

  /// The zero-based page to show.
  final int pageIndex;

  /// The password for encrypted documents.
  final String? password;

  /// How the image is inscribed into the box.
  final BoxFit fit;

  /// Builds the rendered thumbnail from the default image and the PNG
  /// bytes, or `null` to show the image as is. See
  /// [DocumentThumbnailBuilder].
  final DocumentThumbnailBuilder? thumbnailBuilder;

  /// Builds the loading state. Defaults to a small spinner.
  final DocumentLoadingBuilder? loadingBuilder;

  /// Builds the error state. Defaults to a short message.
  final DocumentErrorBuilder? errorBuilder;

  /// A label for screen readers, such as "First page of report.pdf".
  final String? semanticLabel;

  @override
  State<DocumentThumbnail> createState() => _DocumentThumbnailState();
}

class _DocumentThumbnailState extends State<DocumentThumbnail> {
  Uint8List? _png;
  DocumentException? _error;
  CancellationToken? _request;
  double? _pixelRatio;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final ratio = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1;
    if (ratio != _pixelRatio) {
      _pixelRatio = ratio;
      _request?.cancel();
      _render();
    }
  }

  @override
  void didUpdateWidget(DocumentThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.source != oldWidget.source ||
        widget.pageIndex != oldWidget.pageIndex ||
        widget.width != oldWidget.width ||
        widget.height != oldWidget.height ||
        widget.password != oldWidget.password) {
      _request?.cancel();
      _render();
    }
  }

  @override
  void dispose() {
    _request?.cancel();
    super.dispose();
  }

  void _render() {
    final token = _request = CancellationToken();
    final ratio = _pixelRatio ?? 1;
    _png = null;
    _error = null;
    unawaited(
      RenderingEngine.instance
          .thumbnail(
            widget.source,
            pageIndex: widget.pageIndex,
            maxWidth: (widget.width * ratio).ceil(),
            maxHeight: (widget.height * ratio).ceil(),
            password: widget.password,
            cancellation: token,
          )
          .then(
            (png) => _finish(token, png: png),
            onError: (Object error) => _finish(
              token,
              error: error is DocumentException
                  ? error
                  : DocumentException(
                      DocumentErrorCode.renderFailed,
                      'The thumbnail could not be created.',
                      cause: error,
                    ),
            ),
          ),
    );
  }

  void _finish(
    CancellationToken token, {
    Uint8List? png,
    DocumentException? error,
  }) {
    if (!mounted || !identical(token, _request) || token.isCancelled) {
      return;
    }
    setState(() {
      _png = png;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final png = _png;
    final error = _error;
    final Widget child;
    if (png != null) {
      final image = Image.memory(
        png,
        fit: widget.fit,
        width: widget.width,
        height: widget.height,
        gaplessPlayback: true,
        excludeFromSemantics: true,
      );
      child = widget.thumbnailBuilder?.call(context, image, png) ?? image;
    } else if (error != null) {
      child =
          widget.errorBuilder?.call(context, error) ??
          DefaultDocumentError(error: error);
    } else {
      child =
          widget.loadingBuilder?.call(context) ??
          const DefaultDocumentLoading(size: _spinnerSize);
    }
    return Semantics(
      image: true,
      label: widget.semanticLabel,
      child: SizedBox(width: widget.width, height: widget.height, child: child),
    );
  }

  static const double _spinnerSize = 20;
}
