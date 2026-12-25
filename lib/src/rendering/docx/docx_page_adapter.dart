import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../../models/document_exception.dart';
import '../../models/document_format.dart';
import '../../models/document_info.dart';
import '../../models/document_outline.dart';
import '../../models/document_page_size.dart';
import '../../models/document_text.dart';
import '../background_parse.dart';
import '../cancellation.dart';
import '../office/heading_outline.dart';
import '../office/office_raster.dart';
import '../office/office_view.dart';
import '../pptx/pptx_shape_view.dart';
import '../renderer_adapter.dart';
import '../source_loader.dart';
import 'docx_adapter.dart' show docxCapabilities;
import 'docx_layout.dart';
import 'docx_reader.dart';
import 'docx_reading.dart';
import 'docx_reading_view.dart';

/// Renders DOCX documents with Flutter alone, on every platform.
///
/// `DocxRendererAdapter` draws them in a web page instead, where there is
/// one.
class DocxPageAdapter implements RendererAdapter {
  /// Creates the adapter.
  const DocxPageAdapter();

  @override
  DocumentFormat get format => DocumentFormat.docx;

  @override
  DocumentCapabilities get capabilities => docxCapabilities;

  @override
  Future<OpenedDocument> open(
    LoadedDocument document, {
    String? password,
  }) async {
    final file = await parseInBackground(document, parseDocx);
    return DocxPagesDocument(file, await layoutDocx(file));
  }
}

/// An open Word document, laid out on pages.
class DocxPagesDocument implements OpenedDocument, ReflowableDocument {
  /// Creates an open document of [format], DOCX unless it says otherwise.
  /// [content] are the pages of [file].
  DocxPagesDocument(
    this.file,
    this.content, {
    DocumentFormat format = DocumentFormat.docx,
  }) : info = DocumentInfo(
         format: format,
         pageCount: content.pages.length,
         capabilities: docxCapabilities,
       );

  /// The document.
  final DocxFile file;

  /// The pages.
  final DocxPages content;

  late final DocxReading _reading = DocxReading(file, content);

  bool _disposed = false;

  @override
  final DocumentInfo info;

  @override
  Future<Uint8List> renderThumbnail({
    required int pageIndex,
    required int maxWidth,
    required int maxHeight,
    CancellationToken? cancellation,
  }) async {
    final count = content.pages.length;
    if (pageIndex < 0 || pageIndex >= count) {
      throw DocumentException(
        DocumentErrorCode.pageOutOfRange,
        'Page index $pageIndex is outside 0..${count - 1}.',
      );
    }
    void check() {
      cancellation?.throwIfCancelled();
      if (_disposed) {
        throw const DocumentException(
          DocumentErrorCode.renderFailed,
          'The page image could not be created.',
        );
      }
    }

    check();
    final page = content.pages[pageIndex];
    final fitted = fitInside(page.size, maxWidth, maxHeight);
    final scale = fitted.width / page.size.width;
    var images = const <ui.Image?>[];
    try {
      images = await decodePptxPictures(
        page.shapes,
        (shape) => shape.rect.size * scale,
        fitted,
        check,
      );
      return await rasterize(fitted.width, fitted.height, (canvas, size) {
        canvas
          ..drawRect(Offset.zero & size, ui.Paint()..color = content.background)
          // Text is laid out at its full size and drawn smaller, so that
          // lines end where they do in the viewer.
          ..scale(scale);
        for (var i = 0; i < page.shapes.length; i++) {
          final shape = page.shapes[i];
          paintPptxObject(canvas, shape, shape.rect, images[i], 1);
        }
      });
    } finally {
      for (final image in images) {
        image?.dispose();
      }
    }
  }

  @override
  Future<List<String>> extractText({CancellationToken? cancellation}) async {
    cancellation?.throwIfCancelled();
    return [for (final page in content.pages) page.text];
  }

  @override
  Future<List<DocumentSearchMatch>> search(
    String query, {
    bool caseSensitive = false,
    int? maxMatches,
    CancellationToken? cancellation,
  }) async => findMatches(
    await extractText(cancellation: cancellation),
    query,
    caseSensitive: caseSensitive,
    maxMatches: maxMatches,
  );

  @override
  OpenedDocument withPageSize(DocumentPageSize? pageSize) => this;

  @override
  Future<ReadingDocument> reading() async =>
      DocxReadingDocument(this, _reading);

  @override
  Future<List<DocumentOutlineEntry>> loadOutline() async =>
      headingOutline(content.headings);

  @override
  Widget buildViewer(ViewerBinding binding) =>
      _DocxPagesView(content: content, binding: binding);

  @override
  Future<void> dispose() async {
    _disposed = true;
  }
}

class _DocxPagesView extends StatelessWidget {
  _DocxPagesView({required this.content, required this.binding})
    : _widest = content.pages.fold(
        1,
        (most, page) => math.max(most, page.size.width),
      );

  final DocxPages content;
  final ViewerBinding binding;

  /// The width of the widest page, which fills the view at zoom 1. Others
  /// keep their size next to it.
  final double _widest;

  @override
  Widget build(BuildContext context) => OfficePageView(
    binding: binding,
    pageCount: content.pages.length,
    pageSize: (index, zoom, view) {
      final size = content.pages[index].size;
      final width = view.width.isFinite && view.width > 0
          ? view.width
          : _widest;
      return officeFittedSize(size, width * size.width / _widest, zoom);
    },
    pageBuilder: (context, details) => _DocxPageView(
      page: content.pages[details.index],
      background: content.background,
      details: details,
    ),
  );
}

/// One page, laid out at its own size and scaled as a whole, so that lines
/// end where they were measured at every zoom.
class _DocxPageView extends StatelessWidget {
  const _DocxPageView({
    required this.page,
    required this.background,
    required this.details,
  });

  final DocxPage page;
  final Color background;
  final OfficePageDetails details;

  @override
  Widget build(BuildContext context) {
    final current = page.shapes.indexWhere(
      (shape) =>
          shape.end > shape.start &&
          officeCurrentHit(
            details.matches,
            details.currentMatch,
            details.index,
            shape.start,
            shape.end,
          ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final media = MediaQuery.maybeOf(context) ?? const MediaQueryData();
        final scale = constraints.maxWidth / page.size.width;
        return ClipRect(
          child: ColoredBox(
            color: background,
            child: FittedBox(
              alignment: Alignment.topLeft,
              fit: BoxFit.fill,
              child: SizedBox.fromSize(
                size: page.size,
                // Pictures are decoded for the size they appear at.
                child: MediaQuery(
                  data: media.copyWith(
                    devicePixelRatio: media.devicePixelRatio * scale,
                  ),
                  child: Stack(
                    children: [
                      for (var i = 0; i < page.shapes.length; i++)
                        PptxShapeView(
                          shape: page.shapes[i],
                          rect: page.shapes[i].rect,
                          details: details,
                          scale: 1,
                          current: i == current,
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
