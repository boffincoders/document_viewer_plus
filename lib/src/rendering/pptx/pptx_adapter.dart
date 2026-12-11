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
import '../../platform/platform.dart';
import '../cancellation.dart';
import '../office/office_raster.dart';
import '../office/office_view.dart';
import '../renderer_adapter.dart';
import '../source_loader.dart';
import 'pptx_deck.dart';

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
  }) async {
    final bytes = await _bytes(document);
    return PptxOpenedDocument(PptxDeck.parse(bytes));
  }
}

/// An open presentation.
class PptxOpenedDocument implements OpenedDocument {
  /// Creates an open presentation.
  PptxOpenedDocument(this.deck)
    : info = DocumentInfo(
        format: DocumentFormat.pptx,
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
    final rects = [
      for (final shape in slide.shapes)
        ui.Rect.fromLTWH(
          shape.rect.left * scale,
          shape.rect.top * scale,
          shape.rect.width * scale,
          shape.rect.height * scale,
        ),
    ];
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
      for (var i = 0; i < slide.shapes.length; i++) {
        final data = slide.shapes[i].imageBytes;
        images.add(
          data == null
              ? null
              : await decodeOfficeImage(
                  data,
                  width: math.min(rects[i].width, fitted.width).ceil(),
                  height: math.min(rects[i].height, fitted.height).ceil(),
                ),
        );
        cancellation?.throwIfCancelled();
        _checkOpen();
      }
      return await rasterize(fitted.width, fitted.height, (canvas, size) {
        canvas.drawRect(
          ui.Offset.zero & size,
          ui.Paint()..color = slide.background,
        );
        if (backdrop != null) {
          _drawImage(canvas, backdrop, ui.Offset.zero & size);
        }
        for (var i = 0; i < slide.shapes.length; i++) {
          final shape = slide.shapes[i];
          final rect = rects[i];
          final fill = shape.fill;
          if (fill != null) {
            canvas.drawRect(rect, ui.Paint()..color = fill);
          }
          final image = images[i];
          if (image != null) {
            _drawImage(canvas, image, rect);
          }
          paintOfficeText(
            canvas,
            shape.text,
            _textArea(rect, scale),
            fontSize: shape.fontSize * scale,
            color: shape.color,
            bold: shape.bold,
            textAlign: shape.textAlign,
            verticalAlign: shape.verticalAlign,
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
  Future<List<DocumentOutlineEntry>> loadOutline() async => const [];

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
        final scaleX = deck.size.width == 0
            ? 1.0
            : constraints.maxWidth / deck.size.width;
        final scaleY = deck.size.height == 0
            ? 1.0
            : constraints.maxHeight / deck.size.height;
        final pixelRatio = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1;
        var usedCurrentKey = false;
        final backgroundBytes = slide.backgroundImage;
        return ColoredBox(
          color: slide.background,
          child: Stack(
            children: [
              if (backgroundBytes != null)
                Positioned.fill(
                  child: Image(
                    image: ResizeImage(
                      MemoryImage(backgroundBytes),
                      width: _decodeSize(constraints.maxWidth * pixelRatio),
                      height: _decodeSize(constraints.maxHeight * pixelRatio),
                      policy: ResizeImagePolicy.fit,
                    ),
                    fit: BoxFit.fill,
                    gaplessPlayback: true,
                    errorBuilder: (context, error, stackTrace) =>
                        const SizedBox.shrink(),
                  ),
                ),
              for (final shape in slide.shapes)
                _shape(
                  shape,
                  details,
                  scaleX,
                  scaleY,
                  pixelRatio,
                  usedKey: usedCurrentKey,
                  claimKey: () => usedCurrentKey = true,
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _shape(
    PptxShape shape,
    OfficePageDetails details,
    double scaleX,
    double scaleY,
    double pixelRatio, {
    required bool usedKey,
    required void Function() claimKey,
  }) {
    final current =
        !usedKey &&
        shape.end > shape.start &&
        officeCurrentHit(
          details.matches,
          details.currentMatch,
          details.index,
          shape.start,
          shape.end,
        );
    if (current) {
      claimKey();
    }
    final hit =
        shape.end > shape.start &&
        officeHit(details.matches, details.index, shape.start, shape.end);
    final box = Container(
      key: current
          ? details.currentKey
          : hit
          ? const ValueKey('office-hit')
          : null,
      color: current
          ? details.activeHighlightColor
          : hit
          ? details.highlightColor
          : shape.fill,
      alignment: shape.imageBytes == null
          ? Alignment(_horizontal(shape.textAlign), shape.verticalAlign)
          : Alignment.center,
      padding: shape.imageBytes == null
          ? EdgeInsets.symmetric(
              horizontal: pptxTextInset.width * scaleX,
              vertical: pptxTextInset.height * scaleY,
            )
          : null,
      child: _shapeBody(shape, scaleX, scaleY, pixelRatio),
    );
    final open = details.onLinkTap;
    final link = shape.link;
    VoidCallback? onTap;
    if (shape.slideLink != null) {
      final target = shape.slideLink!;
      onTap = () => details.goToPage(target);
    } else if (link != null && open != null) {
      onTap = () => open(link);
    }
    return Positioned(
      left: shape.rect.left * scaleX,
      top: shape.rect.top * scaleY,
      width: shape.rect.width * scaleX,
      height: shape.rect.height * scaleY,
      child: onTap == null ? box : GestureDetector(onTap: onTap, child: box),
    );
  }

  /// A picture when the shape has one, otherwise its text. A picture that
  /// cannot be decoded falls back to the text.
  Widget _shapeBody(
    PptxShape shape,
    double scaleX,
    double scaleY,
    double pixelRatio,
  ) {
    final bytes = shape.imageBytes;
    if (bytes == null) {
      return _shapeText(shape, scaleX);
    }
    return Image(
      image: ResizeImage(
        MemoryImage(bytes),
        width: _decodeSize(shape.rect.width * scaleX * pixelRatio),
        height: _decodeSize(shape.rect.height * scaleY * pixelRatio),
        policy: ResizeImagePolicy.fit,
      ),
      fit: BoxFit.fill,
      gaplessPlayback: true,
      errorBuilder: (context, error, stackTrace) => _shapeText(shape, scaleX),
    );
  }

  Widget _shapeText(PptxShape shape, double scaleX) {
    return Text(
      shape.text,
      textAlign: shape.textAlign,
      style: TextStyle(
        fontSize: shape.fontSize * scaleX,
        fontWeight: shape.bold ? FontWeight.w700 : FontWeight.w400,
        color: shape.color,
      ),
    );
  }
}

/// Where text aligned by [align] sits across its shape, from -1 to 1.
double _horizontal(TextAlign align) => switch (align) {
  TextAlign.center => 0,
  TextAlign.right || TextAlign.end => 1,
  _ => -1,
};

/// The part of [rect] text is drawn in once the shape's insets, in slide
/// pixels scaled by [scale], are taken off.
ui.Rect _textArea(ui.Rect rect, double scale) {
  final dx = math.min(pptxTextInset.width * scale, rect.width / 2);
  final dy = math.min(pptxTextInset.height * scale, rect.height / 2);
  return ui.Rect.fromLTRB(
    rect.left + dx,
    rect.top + dy,
    rect.right - dx,
    rect.bottom - dy,
  );
}

void _drawImage(ui.Canvas canvas, ui.Image image, ui.Rect rect) {
  canvas.drawImageRect(
    image,
    ui.Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
    rect,
    ui.Paint(),
  );
}

/// The most pixels a picture is decoded to along either side.
const int _maxDecodePixels = 4096;

/// A decode size of at least [pixels], rounded up to a power of two so that
/// small zoom changes reuse the same decoded picture.
int _decodeSize(double pixels) {
  if (!pixels.isFinite || pixels <= 1) {
    return 1;
  }
  var size = 1;
  while (size < pixels && size < _maxDecodePixels) {
    size *= 2;
  }
  return size;
}

Future<Uint8List> _bytes(LoadedDocument document) => switch (document) {
  LoadedBytes(:final bytes) => Future.value(bytes),
  LoadedFile(:final path) => readFileBytes(path),
};
