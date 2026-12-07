import 'dart:typed_data';
import 'dart:ui' as ui;

import '../../models/document_exception.dart';

/// Paints [paint] into a PNG of [width] by [height] pixels.
Future<Uint8List> rasterize(
  double width,
  double height,
  void Function(ui.Canvas canvas, ui.Size size) paint,
) async {
  final pixelsWide = width.isFinite ? width.ceil() : 1;
  final pixelsHigh = height.isFinite ? height.ceil() : 1;
  final wide = pixelsWide < 1 ? 1 : pixelsWide;
  final high = pixelsHigh < 1 ? 1 : pixelsHigh;
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  final size = ui.Size(wide.toDouble(), high.toDouble());
  paint(canvas, size);
  final picture = recorder.endRecording();
  try {
    final image = await picture.toImage(wide, high);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) {
        throw const DocumentException(
          DocumentErrorCode.renderFailed,
          'The page image could not be created.',
        );
      }
      return data.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  } finally {
    picture.dispose();
  }
}

/// Draws [text] inside [rect], clipped to it.
void paintOfficeText(
  ui.Canvas canvas,
  String text,
  ui.Rect rect, {
  double fontSize = 12,
  ui.Color color = const ui.Color(0xFF222222),
  bool bold = false,
}) {
  if (text.isEmpty || rect.width <= 0 || rect.height <= 0) {
    return;
  }
  final builder =
      ui.ParagraphBuilder(
          ui.ParagraphStyle(fontSize: fontSize, maxLines: 40, ellipsis: '…'),
        )
        ..pushStyle(
          ui.TextStyle(
            color: color,
            fontSize: fontSize,
            fontWeight: bold ? ui.FontWeight.w700 : ui.FontWeight.w400,
          ),
        )
        ..addText(text);
  final paragraph = builder.build()
    ..layout(ui.ParagraphConstraints(width: rect.width));
  canvas
    ..save()
    ..clipRect(rect)
    ..drawParagraph(paragraph, rect.topLeft)
    ..restore();
}

/// Decodes a picture embedded in a presentation at [width] by [height]
/// pixels. Returns null when the bytes are not an image the engine can
/// decode.
Future<ui.Image?> decodeOfficeImage(
  Uint8List bytes, {
  required int width,
  required int height,
}) async {
  try {
    final codec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: width < 1 ? 1 : width,
      targetHeight: height < 1 ? 1 : height,
    );
    try {
      final frame = await codec.getNextFrame();
      return frame.image;
    } finally {
      codec.dispose();
    }
  } on Object {
    return null;
  }
}
