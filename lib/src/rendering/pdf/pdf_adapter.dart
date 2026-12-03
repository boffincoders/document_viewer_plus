import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../models/document_exception.dart';
import '../../models/document_format.dart';
import '../../models/document_info.dart';
import '../cancellation.dart';
import '../renderer_adapter.dart';
import '../source_loader.dart';

/// PDF capabilities: fixed pages, zoom and thumbnails of any page.
const DocumentCapabilities pdfCapabilities = DocumentCapabilities(
  pagination: true,
  zoom: true,
  thumbnails: true,
  anyPageThumbnail: true,
);

/// Opaque white, the background thumbnails are rendered on.
const int _white = 0xFFFFFFFF;

/// Renders PDF documents with pdfrx (PDFium).
class PdfRendererAdapter implements RendererAdapter {
  /// Creates the adapter. [initialize] prepares pdfrx before the first open;
  /// it defaults to `pdfrxFlutterInitialize`.
  const PdfRendererAdapter({this.initialize});

  /// Prepares pdfrx before the first open, or `null` for the default.
  final Future<void> Function()? initialize;

  @override
  DocumentFormat get format => DocumentFormat.pdf;

  @override
  DocumentCapabilities get capabilities => pdfCapabilities;

  @override
  Future<OpenedDocument> open(
    LoadedDocument document, {
    String? password,
  }) async {
    await (initialize ?? pdfrxFlutterInitialize)();
    // pdfrx calls the provider until it returns null, so hand the password
    // out once; a wrong password then fails instead of looping.
    final provider = password == null
        ? null
        : createSimplePasswordProvider(password);
    final PdfDocument pdf;
    try {
      pdf = await switch (document) {
        LoadedFile(:final path) => PdfDocument.openFile(
          path,
          passwordProvider: provider,
        ),
        LoadedBytes(:final bytes) => PdfDocument.openData(
          bytes,
          passwordProvider: provider,
          // Unique per content, without the path or URL.
          sourceName: 'document_viewer_plus:${document.cacheKey.hashCode}',
        ),
      };
    } on Object catch (error) {
      throw mapPdfOpenError(error, passwordGiven: password != null);
    }
    if (pdf.pages.isEmpty) {
      await pdf.dispose();
      throw const DocumentException(
        DocumentErrorCode.invalidFile,
        'The PDF has no pages.',
      );
    }
    return PdfOpenedDocument(pdf);
  }
}

/// Maps an error thrown while opening a PDF to a [DocumentException].
DocumentException mapPdfOpenError(Object error, {required bool passwordGiven}) {
  if (error is DocumentException) {
    return error;
  }
  if (error is PdfPasswordException) {
    return DocumentException(
      DocumentErrorCode.passwordRequired,
      passwordGiven
          ? 'The password is not correct.'
          : 'The PDF is encrypted and needs a password.',
      cause: error,
    );
  }
  if (error is FileSystemException) {
    return DocumentException(
      DocumentErrorCode.fileNotFound,
      'The file cannot be read.',
      cause: error,
    );
  }
  return DocumentException(
    DocumentErrorCode.invalidFile,
    'The file is not a valid PDF or is damaged.',
    cause: error,
  );
}

/// An open pdfrx document.
class PdfOpenedDocument implements OpenedDocument {
  /// Wraps [document].
  PdfOpenedDocument(this.document)
    : info = DocumentInfo(
        format: DocumentFormat.pdf,
        pageCount: document.pages.length,
        isEncrypted: document.isEncrypted,
        capabilities: pdfCapabilities,
      );

  /// The pdfrx document.
  final PdfDocument document;

  @override
  final DocumentInfo info;

  bool _disposed = false;

  @override
  Future<Uint8List> renderThumbnail({
    required int pageIndex,
    required int maxWidth,
    required int maxHeight,
    CancellationToken? cancellation,
  }) async {
    final pages = document.pages;
    if (pageIndex < 0 || pageIndex >= pages.length) {
      throw DocumentException(
        DocumentErrorCode.pageOutOfRange,
        'Page index $pageIndex is outside 0..${pages.length - 1}.',
      );
    }
    final page = pages[pageIndex];
    final size = fitInside(Size(page.width, page.height), maxWidth, maxHeight);
    final width = size.width.toInt();
    final height = size.height.toInt();
    final pdfToken = page.createCancellationToken();
    unawaited(cancellation?.whenCancelled.then((_) => pdfToken.cancel()));
    PdfImage? pixels;
    ui.Image? image;
    try {
      pixels = await page.render(
        width: width,
        height: height,
        fullWidth: width.toDouble(),
        fullHeight: height.toDouble(),
        backgroundColor: _white,
        cancellationToken: pdfToken,
      );
      cancellation?.throwIfCancelled();
      if (pixels == null) {
        throw const DocumentException(
          DocumentErrorCode.renderFailed,
          'The page could not be rendered.',
        );
      }
      image = await pixels.createImage();
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      if (png == null) {
        throw const DocumentException(
          DocumentErrorCode.renderFailed,
          'The page image could not be encoded.',
        );
      }
      return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
    } on DocumentException {
      rethrow;
    } on Object catch (error) {
      cancellation?.throwIfCancelled();
      throw DocumentException(
        DocumentErrorCode.renderFailed,
        'The page could not be rendered.',
        cause: error,
      );
    } finally {
      pixels?.dispose();
      image?.dispose();
    }
  }

  @override
  Widget buildViewer(ViewerBinding binding) =>
      _PdfDocumentView(document: document, binding: binding);

  @override
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    await document.dispose();
  }
}

class _PdfDocumentView extends StatefulWidget {
  const _PdfDocumentView({required this.document, required this.binding});

  final PdfDocument document;
  final ViewerBinding binding;

  @override
  State<_PdfDocumentView> createState() => _PdfDocumentViewState();
}

class _PdfDocumentViewState extends State<_PdfDocumentView>
    implements ViewerDelegate {
  final PdfViewerController _controller = PdfViewerController();
  late PdfDocumentRef _ref = _refFor(widget.document);
  bool _attached = false;
  double? _lastZoom;

  // pdfrx prints the key's source name when it loads a document, and the
  // default source name is the file path. Use a neutral name; the document
  // object itself keeps the key unique.
  static PdfDocumentRef _refFor(PdfDocument document) => PdfDocumentRefDirect(
    document,
    autoDispose: false,
    key: PdfDocumentRefKey(_refSourceName, [document]),
  );

  static const String _refSourceName = 'document_viewer_plus';

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onTransformChanged);
  }

  @override
  void didUpdateWidget(_PdfDocumentView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.document, widget.document)) {
      _ref = _refFor(widget.document);
    }
    if (!identical(oldWidget.binding, widget.binding) && _attached) {
      oldWidget.binding.onDetach(this);
      widget.binding.onAttach(this);
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_onTransformChanged);
    if (_attached) {
      widget.binding.onDetach(this);
    }
    super.dispose();
  }

  void _onTransformChanged() {
    if (!_controller.isReady) {
      return;
    }
    final zoom = _controller.currentZoom;
    if (zoom != _lastZoom) {
      _lastZoom = zoom;
      widget.binding.onZoomChanged(zoom);
    }
  }

  void _onViewerReady(PdfDocument document, PdfViewerController controller) {
    if (!mounted) {
      return;
    }
    _attached = true;
    widget.binding.onAttach(this);
    _onTransformChanged();
  }

  void _onPageChanged(int? pageNumber) {
    if (mounted && pageNumber != null) {
      widget.binding.onPageChanged(pageNumber - 1);
    }
  }

  @override
  Future<void> goToPage(int pageIndex) =>
      _controller.goToPage(pageNumber: pageIndex + 1);

  @override
  Future<void> setZoom(double zoom) =>
      _controller.setZoom(_controller.centerPosition, zoom);

  @override
  Future<void> zoomIn() => _controller.zoomUp();

  @override
  Future<void> zoomOut() => _controller.zoomDown();

  @override
  Widget build(BuildContext context) {
    final background = widget.binding.backgroundColor;
    return PdfViewer(
      _ref,
      controller: _controller,
      initialPageNumber: widget.binding.initialPageIndex + 1,
      params: background == null
          ? PdfViewerParams(
              onViewerReady: _onViewerReady,
              onPageChanged: _onPageChanged,
            )
          : PdfViewerParams(
              backgroundColor: background,
              onViewerReady: _onViewerReady,
              onPageChanged: _onPageChanged,
            ),
    );
  }
}
