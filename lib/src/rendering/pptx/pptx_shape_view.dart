import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../drawing/metafile_picture.dart';
import '../drawing/svg_picture.dart';
import '../office/office_raster.dart';
import '../office/office_view.dart';
import 'pptx_model.dart';
import 'pptx_paint.dart';
import 'pptx_text.dart';

/// A picture decoded at about the size it is drawn, [size].
Widget pptxPicture(Uint8List bytes, Size size, double pixelRatio) {
  if (looksLikeSvg(bytes)) {
    return _SvgView(bytes: bytes);
  }
  if (looksLikeMetafile(bytes)) {
    return _MetafileView(bytes: bytes);
  }
  return Image(
    image: ResizeImage(
      MemoryImage(bytes),
      width: _decodeSize(size.width * pixelRatio),
      height: _decodeSize(size.height * pixelRatio),
      policy: ResizeImagePolicy.fit,
    ),
    fit: BoxFit.fill,
    gaplessPlayback: true,
    errorBuilder: (context, error, stackTrace) => const SizedBox.shrink(),
  );
}

/// An SVG picture, read once however often the page is drawn.
class _SvgView extends StatefulWidget {
  const _SvgView({required this.bytes});

  final Uint8List bytes;

  @override
  State<_SvgView> createState() => _SvgViewState();
}

class _SvgViewState extends State<_SvgView> {
  late SvgPicture? _picture = SvgPicture.parse(widget.bytes);

  @override
  void didUpdateWidget(_SvgView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.bytes, widget.bytes)) {
      _picture = SvgPicture.parse(widget.bytes);
    }
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: PptxPaintWith(
      _picture,
      1,
      (canvas, size) => _picture?.paint(canvas, Offset.zero & size),
    ),
  );
}

/// A WMF or EMF picture, read once however often the page is drawn.
class _MetafileView extends StatefulWidget {
  const _MetafileView({required this.bytes});

  final Uint8List bytes;

  @override
  State<_MetafileView> createState() => _MetafileViewState();
}

class _MetafileViewState extends State<_MetafileView> {
  MetafilePicture? _picture;

  /// Goes up when the pictures inside are ready, to draw again.
  double _version = 1;

  @override
  void initState() {
    super.initState();
    _read();
  }

  @override
  void didUpdateWidget(_MetafileView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.bytes, widget.bytes)) {
      _picture?.dispose();
      _read();
    }
  }

  @override
  void dispose() {
    _picture?.dispose();
    super.dispose();
  }

  void _read() {
    final picture = _picture = MetafilePicture.parse(widget.bytes);
    if (picture != null && picture.needsDecoding) {
      picture.decode().then((_) {
        if (mounted && identical(picture, _picture)) {
          setState(() => _version++);
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: PptxPaintWith(
      _picture,
      _version,
      (canvas, size) => _picture?.paint(canvas, Offset.zero & size),
    ),
  );
}

/// Draws with [draw], again only when [subject] or [scale] changes.
class PptxPaintWith extends CustomPainter {
  /// Creates a painter.
  const PptxPaintWith(this.subject, this.scale, this.draw);

  /// What is drawn.
  final Object? subject;

  /// The size it is drawn at.
  final double scale;

  /// Draws [subject].
  final void Function(Canvas canvas, Size size) draw;

  @override
  void paint(Canvas canvas, Size size) => draw(canvas, size);

  @override
  bool shouldRepaint(PptxPaintWith oldDelegate) =>
      !identical(oldDelegate.subject, subject) || oldDelegate.scale != scale;
}

class _OutlineClipper extends CustomClipper<Path> {
  const _OutlineClipper(this.shape);

  final PptxShape shape;

  @override
  Path getClip(Size size) => pptxOutline(shape, size);

  @override
  bool shouldReclip(_OutlineClipper oldClipper) =>
      !identical(oldClipper.shape, shape);
}

/// A shape of a slide or worksheet, placed in a stack.
class PptxShapeView extends StatelessWidget {
  /// Creates the view of [shape] at [rect].
  const PptxShapeView({
    super.key,
    required this.shape,
    required this.rect,
    required this.details,
    required this.scale,
    required this.current,
  });

  /// The shape.
  final PptxShape shape;

  /// The bounds in the stack the shape is in.
  final Rect rect;

  /// The page the shape is on.
  final OfficePageDetails details;

  /// The size of a pixel of the document, for text and lines.
  final double scale;

  /// Whether the shape holds the current search match.
  final bool current;

  @override
  Widget build(BuildContext context) {
    final size = rect.size;
    final pixelRatio = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1;
    final hit =
        shape.end > shape.start &&
        officeHit(details.matches, details.index, shape.start, shape.end);
    final marks = hit ? _marks() : const <PptxMark>[];
    final body = shape.body;
    final chart = shape.chart;
    final bytes = shape.imageBytes;
    Widget box = Stack(
      key: current
          ? details.currentKey
          : hit
          ? const ValueKey('office-hit')
          : null,
      fit: StackFit.expand,
      clipBehavior: Clip.none,
      children: [
        if (chart != null)
          Semantics(
            label: chart.text,
            child: CustomPaint(painter: _painter(paintPptxShape)),
          )
        else if (shape.fillStyle != null || shape.shadow != null)
          CustomPaint(painter: _painter(paintPptxShape)),
        if (bytes != null) _clippedPicture(bytes, size, pixelRatio),
        if (shape.line != null || shape.geometry.startsWith('actionButton'))
          CustomPaint(painter: _painter(paintPptxLine)),
        if (chart != null && hit)
          ColoredBox(
            color: current
                ? details.activeHighlightColor
                : details.highlightColor,
          ),
        if (shape.table case final PptxTable table) _table(table, marks),
        if (body != null) _text(body, marks),
      ],
    );
    final onTap = _tap(shape.link, shape.slideLink);
    if (onTap != null) {
      box = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: box,
      );
    }
    if (shape.rotation != 0) {
      box = Transform.rotate(angle: shape.rotation, child: box);
    }
    return Positioned(
      left: rect.left,
      top: rect.top,
      width: rect.width,
      height: rect.height,
      child: box,
    );
  }

  PptxPaintWith _painter(
    void Function(Canvas canvas, PptxShape shape, Size size, double scale) draw,
  ) => PptxPaintWith(
    shape,
    scale,
    (canvas, size) => draw(canvas, shape, size, scale),
  );

  /// The search matches in this shape, with the current one last so that
  /// its color wins.
  List<PptxMark> _marks() {
    final at = details.currentMatch;
    final active = at == null || at < 0 || at >= details.matches.length
        ? null
        : details.matches[at];
    return [
      for (final match in details.matches)
        if (match.pageIndex == details.index &&
            match != active &&
            match.start < shape.end &&
            match.end > shape.start)
          (start: match.start, end: match.end, color: details.highlightColor),
      if (active != null && active.pageIndex == details.index)
        (
          start: active.start,
          end: active.end,
          color: details.activeHighlightColor,
        ),
    ];
  }

  VoidCallback? _tap(Uri? link, int? slide) {
    final open = details.onLinkTap;
    if (slide != null) {
      return () => details.goToPage(slide);
    }
    return link == null || open == null ? null : () => open(link);
  }

  Widget _clippedPicture(Uint8List bytes, Size size, double pixelRatio) {
    final whole = pptxPictureRect(shape, size);
    final picture = Stack(
      children: [
        Positioned.fromRect(
          rect: whole,
          child: pptxPicture(bytes, whole.size, pixelRatio),
        ),
      ],
    );
    return shape.geometry == 'rect' && shape.outline == null
        ? ClipRect(child: picture)
        : ClipPath(clipper: _OutlineClipper(shape), child: picture);
  }

  Widget _text(PptxText text, List<PptxMark> marks) {
    final view = PptxTextView(
      text: text,
      scale: scale,
      marks: marks,
      onLink: (run) => _tap(run.link, run.slideLink)?.call(),
    );
    return text.quarterTurns == 0
        ? view
        : RotatedBox(quarterTurns: text.quarterTurns, child: view);
  }

  Widget _table(PptxTable table, List<PptxMark> marks) {
    final layout = PptxTableLayout(table, scale);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: CustomPaint(
            painter: PptxPaintWith(
              table,
              scale,
              (canvas, size) => layout.paint(canvas),
            ),
          ),
        ),
        for (final (cell, rect) in layout.cells)
          if (!cell.text.isEmpty)
            Positioned.fromRect(rect: rect, child: _text(cell.text, marks)),
      ],
    );
  }
}

/// Decodes the pictures of [shapes] for drawing them at [sizes], with null
/// where a shape has none or has one that needs no decoding.
///
/// The caller disposes the result. [check] may throw to stop early.
Future<List<ui.Image?>> decodePptxPictures(
  List<PptxShape> shapes,
  Size Function(PptxShape shape) sizes,
  Size limit,
  void Function() check,
) async {
  final images = <ui.Image?>[];
  try {
    for (final shape in shapes) {
      final data = shape.imageBytes;
      final whole = pptxPictureRect(shape, sizes(shape));
      final width = math.min(whole.width, limit.width).ceil();
      final height = math.min(whole.height, limit.height).ceil();
      images.add(
        data == null || looksLikeSvg(data)
            ? null
            : looksLikeMetafile(data)
            ? await _metafileImage(data, width, height)
            : await decodeOfficeImage(data, width: width, height: height),
      );
      check();
    }
  } on Object {
    for (final image in images) {
      image?.dispose();
    }
    rethrow;
  }
  return images;
}

Future<ui.Image?> _metafileImage(Uint8List data, int width, int height) async {
  final picture = MetafilePicture.parse(data);
  if (picture == null || width <= 0 || height <= 0) {
    picture?.dispose();
    return null;
  }
  try {
    await picture.decode();
    return await picture.toImage(width, height);
  } finally {
    picture.dispose();
  }
}

/// Draws the whole of [shape] in [rect], with its decoded picture [image].
void paintPptxObject(
  Canvas canvas,
  PptxShape shape,
  Rect rect,
  ui.Image? image,
  double scale,
) {
  final size = rect.size;
  final center = rect.center;
  canvas
    ..save()
    ..translate(center.dx, center.dy)
    ..rotate(shape.rotation)
    ..translate(-size.width / 2, -size.height / 2);
  paintPptxShape(canvas, shape, size, scale);
  final data = shape.imageBytes;
  if (data != null) {
    final whole = pptxPictureRect(shape, size);
    canvas
      ..save()
      ..clipPath(pptxOutline(shape, size));
    if (image != null) {
      paintOfficeImage(canvas, image, whole);
    } else {
      SvgPicture.parse(data)?.paint(canvas, whole);
    }
    canvas.restore();
  }
  paintPptxLine(canvas, shape, size, scale);
  final table = shape.table;
  if (table != null) {
    final layout = PptxTableLayout(table, scale)..paint(canvas);
    for (final (cell, rect) in layout.cells) {
      _paintText(canvas, cell.text, rect, scale);
    }
  }
  final body = shape.body;
  if (body != null) {
    _paintText(canvas, body, Offset.zero & size, scale);
  }
  canvas.restore();
}

void _paintText(Canvas canvas, PptxText text, Rect rect, double scale) {
  if (text.isEmpty) {
    return;
  }
  final turned = text.quarterTurns.isOdd;
  final box = turned
      ? Rect.fromCenter(
          center: Offset.zero,
          width: rect.height,
          height: rect.width,
        )
      : Rect.fromCenter(
          center: Offset.zero,
          width: rect.width,
          height: rect.height,
        );
  canvas
    ..save()
    ..translate(rect.center.dx, rect.center.dy)
    ..rotate(text.quarterTurns * math.pi / 2);
  PptxTextLayout(text, box.width, scale)
    ..paint(canvas, box)
    ..dispose();
  canvas.restore();
}

/// Draws the whole of [image] in [rect].
void paintOfficeImage(Canvas canvas, ui.Image image, Rect rect) {
  canvas.drawImageRect(
    image,
    Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
    rect,
    Paint(),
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
