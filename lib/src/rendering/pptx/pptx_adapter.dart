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
import '../office/office_raster.dart';
import '../office/office_view.dart';
import '../renderer_adapter.dart';
import '../source_loader.dart';
import 'pptx_deck.dart';
import 'pptx_paint.dart';
import 'pptx_shape_view.dart';

/// PowerPoint capabilities: one page per slide, zoom, thumbnails and text.
const DocumentCapabilities pptxCapabilities = DocumentCapabilities(
  pagination: true,
  zoom: true,
  thumbnails: true,
  anyPageThumbnail: true,
  text: true,
  scrollDirection: Axis.horizontal,
);

/// Renders PPTX presentations. Each slide is a page.
class PptxRendererAdapter implements RendererAdapter {
  /// Creates the adapter.
  const PptxRendererAdapter();

  @override
  DocumentFormat get format => DocumentFormat.pptx;

  @override
  DocumentCapabilities get capabilities => pptxCapabilities;

  @override
  Future<OpenedDocument> open(
    LoadedDocument document, {
    String? password,
  }) async =>
      PptxOpenedDocument(await parseInBackground(document, PptxDeck.parse));
}

/// Renders PPT presentations, the format of PowerPoint 97-2003, like PPTX
/// presentations.
class PptRendererAdapter implements RendererAdapter {
  /// Creates the adapter.
  const PptRendererAdapter();

  @override
  DocumentFormat get format => DocumentFormat.ppt;

  @override
  DocumentCapabilities get capabilities => pptxCapabilities;

  @override
  Future<OpenedDocument> open(
    LoadedDocument document, {
    String? password,
  }) async => PptxOpenedDocument(
    await parseInBackground(document, PptxDeck.parsePpt),
    format: DocumentFormat.ppt,
  );
}

/// An open presentation.
class PptxOpenedDocument implements OpenedDocument {
  /// Creates an open presentation.
  PptxOpenedDocument(this.deck, {DocumentFormat format = DocumentFormat.pptx})
    : info = DocumentInfo(
        format: format,
        pageCount: deck.slides.length,
        capabilities: pptxCapabilities,
      );

  /// The parsed presentation.
  final PptxDeck deck;

  bool _disposed = false;

  @override
  final DocumentInfo info;

  /// Draws slide [pageIndex] into a PNG that fits [maxWidth] by [maxHeight].
  ///
  /// Pictures are decoded at the size they are drawn and released once the
  /// image is made, so a thumbnail never holds a full-size picture.
  @override
  Future<Uint8List> renderThumbnail({
    required int pageIndex,
    required int maxWidth,
    required int maxHeight,
    CancellationToken? cancellation,
  }) async {
    cancellation?.throwIfCancelled();
    _checkPage(pageIndex);
    _checkOpen();
    final slide = deck.slides[pageIndex];
    final fitted = fitInside(deck.size, maxWidth, maxHeight);
    final scale = fitted.width / deck.size.width;
    final images = <ui.Image?>[];
    ui.Image? backdrop;
    try {
      final backgroundBytes = slide.backgroundImage;
      if (backgroundBytes != null) {
        backdrop = await decodeOfficeImage(
          backgroundBytes,
          width: fitted.width.ceil(),
          height: fitted.height.ceil(),
        );
        cancellation?.throwIfCancelled();
        _checkOpen();
      }
      images.addAll(
        await decodePptxPictures(
          slide.shapes,
          (shape) => shape.rect.size * scale,
          fitted,
          () {
            cancellation?.throwIfCancelled();
            _checkOpen();
          },
        ),
      );
      return await rasterize(fitted.width, fitted.height, (canvas, size) {
        final page = ui.Offset.zero & size;
        canvas.drawRect(page, ui.Paint()..color = slide.background);
        final gradient = slide.backgroundFill;
        if (gradient != null) {
          canvas.drawRect(page, pptxFillPaint(gradient, page));
        }
        if (backdrop != null) {
          paintOfficeImage(canvas, backdrop, page);
        }
        for (var i = 0; i < slide.shapes.length; i++) {
          final shape = slide.shapes[i];
          paintPptxObject(
            canvas,
            shape,
            _scaled(shape.rect, scale),
            images[i],
            scale,
          );
        }
      });
    } finally {
      backdrop?.dispose();
      for (final image in images) {
        image?.dispose();
      }
    }
  }

  @override
  Future<List<String>> extractText({CancellationToken? cancellation}) async {
    cancellation?.throwIfCancelled();
    return [for (final slide in deck.slides) slide.text];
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
  Future<List<DocumentOutlineEntry>> loadOutline() async {
    final titles = [for (final slide in deck.slides) slide.title];
    return [
      for (var i = 0; i < titles.length; i++)
        if (titles[i].isNotEmpty)
          DocumentOutlineEntry(title: titles[i], pageIndex: i),
    ];
  }

  @override
  Widget buildViewer(ViewerBinding binding) =>
      _PptxView(deck: deck, binding: binding);

  @override
  Future<void> dispose() async {
    _disposed = true;
  }

  void _checkOpen() {
    if (_disposed) {
      throw const DocumentException(
        DocumentErrorCode.renderFailed,
        'The page image could not be created.',
      );
    }
  }

  void _checkPage(int pageIndex) {
    final count = deck.slides.length;
    if (pageIndex < 0 || pageIndex >= count) {
      throw DocumentException(
        DocumentErrorCode.pageOutOfRange,
        'Page index $pageIndex is outside 0..${count - 1}.',
      );
    }
  }
}

class _PptxView extends StatelessWidget {
  const _PptxView({required this.deck, required this.binding});

  final PptxDeck deck;
  final ViewerBinding binding;

  @override
  Widget build(BuildContext context) {
    return OfficePageView(
      binding: binding,
      pageCount: deck.slides.length,
      pageSize: (index, zoom, view) {
        final width = view.width.isFinite && view.width > 0
            ? view.width
            : deck.size.width;
        return officeFittedSize(deck.size, width, zoom);
      },
      pageBuilder: (context, details) =>
          _slide(deck.slides[details.index], details),
    );
  }

  Widget _slide(PptxSlide slide, OfficePageDetails details) {
    // The page is already sized to the fitted slide, so shapes scale from
    // the slide's own pixel size to that page.
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = deck.size.width == 0
            ? 1.0
            : constraints.maxWidth / deck.size.width;
        final pixelRatio = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1;
        final gradient = slide.backgroundFill;
        final background = slide.backgroundImage;
        final current = slide.shapes.indexWhere(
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
        return ClipRect(
          child: ColoredBox(
            color: slide.background,
            child: Stack(
              children: [
                if (gradient != null)
                  Positioned.fill(
                    child: CustomPaint(
                      painter: PptxPaintWith(
                        gradient,
                        scale,
                        (canvas, size) => canvas.drawRect(
                          Offset.zero & size,
                          pptxFillPaint(gradient, Offset.zero & size),
                        ),
                      ),
                    ),
                  ),
                if (background != null)
                  Positioned.fill(
                    child: pptxPicture(
                      background,
                      constraints.biggest,
                      pixelRatio,
                    ),
                  ),
                for (var i = 0; i < slide.shapes.length; i++)
                  PptxShapeView(
                    shape: slide.shapes[i],
                    rect: _scaled(slide.shapes[i].rect, scale),
                    details: details,
                    scale: scale,
                    current: i == current,
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

ui.Rect _scaled(ui.Rect rect, double scale) =>
    rect.topLeft * scale & rect.size * scale;
