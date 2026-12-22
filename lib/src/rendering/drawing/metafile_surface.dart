import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/painting.dart'
    show
        FontWeight,
        Alignment,
        LinearGradient,
        TextDecoration,
        TextDirection,
        TextPainter,
        TextSpan,
        TextStyle;

import '../office/bitmap_file.dart';
import '../office/office_raster.dart';
import 'font_fallback.dart';

/// How lines are drawn. A [width] of zero is the thinnest line there is.
typedef MetafilePen = ({Color color, double width, int style});

/// How areas are filled. A null [color] leaves them empty.
typedef MetafileBrush = ({Color? color});

/// The letters of text. A negative [height] is that of the letters, a
/// positive one that of the line.
typedef MetafileFont = ({
  String? name,
  double height,
  bool bold,
  bool italic,
  bool underline,
  bool strike,

  /// Tenths of a degree against the clock.
  int angle,
});

/// A picture inside a metafile, decoded after the rest has been read.
final class MetafileBitmap {
  /// Creates a picture from [file], which is [width] by [height] pixels.
  MetafileBitmap(this.file, this.width, this.height);

  /// A picture file.
  final Uint8List file;

  /// The width in pixels.
  final int width;

  /// The height in pixels.
  final int height;

  /// The decoded picture, once it is.
  Image? image;

  /// Decodes the picture.
  Future<void> decode() async {
    image = await decodeOfficeImage(
      file,
      width: math.min(width, _largestBitmap),
      height: math.min(height, _largestBitmap),
    );
  }
}

/// The settings that a metafile changes as it goes, and can save.
final class MetafileState {
  /// The start of the drawing's own coordinates.
  Offset windowOrigin = Offset.zero;

  /// The size of the drawing's own coordinates.
  Size windowExtent = const Size(1, 1);

  /// Where [windowOrigin] goes.
  Offset viewportOrigin = Offset.zero;

  /// The size [windowExtent] goes to.
  Size viewportExtent = const Size(1, 1);

  /// The scale of coordinates with a fixed unit, or null for that of the
  /// window and the viewport.
  Offset? fixedScale;

  /// Whether both directions have the same scale.
  bool uniform = false;

  /// Turns, moves and scales before all else.
  List<double> world = metafileIdentity;

  /// The current pen.
  MetafilePen? pen = (color: _black, width: 0, style: 0);

  /// The current brush.
  MetafileBrush brush = (color: _white);

  /// The current font.
  MetafileFont font = metafileFont;

  /// The color of text.
  Color textColor = _black;

  /// The color behind text and hatches.
  Color background = _white;

  /// Whether [background] is drawn.
  bool opaque = true;

  /// How text is placed at its point.
  int textAlign = 0;

  /// Whether areas that cross themselves are filled throughout.
  bool winding = false;

  /// Whether drawing has no effect.
  bool silent = false;

  /// The current position, in the drawing's own coordinates.
  Offset position = Offset.zero;

  /// What is left of the picture to draw in.
  Path? clip;

  /// A copy to come back to.
  MetafileState copy() => MetafileState()
    ..windowOrigin = windowOrigin
    ..windowExtent = windowExtent
    ..viewportOrigin = viewportOrigin
    ..viewportExtent = viewportExtent
    ..fixedScale = fixedScale
    ..uniform = uniform
    ..world = world
    ..pen = pen
    ..brush = brush
    ..font = font
    ..textColor = textColor
    ..background = background
    ..opaque = opaque
    ..textAlign = textAlign
    ..winding = winding
    ..silent = silent
    ..position = position
    ..clip = clip;
}

/// Collects what a WMF or EMF picture draws, to draw it at any size.
final class MetafileSurface {
  /// The current settings.
  MetafileState state = MetafileState();
  final List<MetafileState> _saved = [];
  final List<void Function(Canvas canvas)> _commands = [];
  final List<TextPainter> _texts = [];

  /// The pictures to decode.
  final List<MetafileBitmap> bitmaps = [];

  int _pixelsLeft = _mostDecodedPixels;
  int _clipsLeft = _mostClips;

  /// The outline being made, while one is.
  Path? path;

  /// Whether the drawing has become too large to go on with.
  bool get full => _commands.length >= _mostCommands;

  /// Whether nothing is drawn.
  bool get isEmpty => _commands.isEmpty;

  /// Draws everything on [canvas].
  void paint(Canvas canvas) {
    for (final command in _commands) {
      command(canvas);
    }
  }

  /// Frees the texts and pictures.
  void dispose() {
    for (final text in _texts) {
      text.dispose();
    }
    _texts.clear();
    _commands.clear();
    for (final bitmap in bitmaps) {
      bitmap.image?.dispose();
      bitmap.image = null;
    }
  }

  // Settings -----------------------------------------------------------------

  /// Keeps the current settings for [restore].
  void save() {
    if (_saved.length < _mostSaved) {
      _saved.add(state.copy());
    }
  }

  /// Goes back to settings saved before: the last for -1, or those of a
  /// number counted from one.
  void restore(int which) {
    final index = which < 0 ? _saved.length + which : which - 1;
    if (index >= 0 && index < _saved.length) {
      state = _saved[index];
      _saved.removeRange(index, _saved.length);
    }
  }

  Offset get _scale {
    final fixed = state.fixedScale;
    if (fixed != null) {
      return fixed;
    }
    double share(double view, double window) => window == 0 ? 1 : view / window;
    final x = share(state.viewportExtent.width, state.windowExtent.width);
    final y = share(state.viewportExtent.height, state.windowExtent.height);
    if (!state.uniform) {
      return Offset(x, y);
    }
    final least = math.min(x.abs(), y.abs());
    return Offset(least * x.sign, least * y.sign);
  }

  /// Where the drawing's own point [x], [y] is.
  Offset place(double x, double y) {
    final [a, b, c, d, e, f] = state.world;
    final scale = _scale;
    return Offset(
      (x * a + y * c + e - state.windowOrigin.dx) * scale.dx +
          state.viewportOrigin.dx,
      (x * b + y * d + f - state.windowOrigin.dy) * scale.dy +
          state.viewportOrigin.dy,
    );
  }

  /// The length [value] has across.
  double width(double value) {
    final [a, b, _, _, _, _] = state.world;
    return value * math.sqrt(a * a + b * b) * _scale.dx.abs();
  }

  /// The length [value] has down.
  double height(double value) {
    final [_, _, c, d, _, _] = state.world;
    return value * math.sqrt(c * c + d * d) * _scale.dy.abs();
  }

  /// The rectangle between two of the drawing's own points.
  Rect rect(double left, double top, double right, double bottom) =>
      Rect.fromPoints(place(left, top), place(right, bottom));

  /// Leaves only what is in [area] to draw in.
  void clipTo(Path area) {
    if (_clipsLeft-- <= 0) {
      return;
    }
    final now = state.clip;
    state.clip = now == null
        ? area
        : Path.combine(PathOperation.intersect, now, area);
  }

  /// Leaves [area] out of what is drawn in.
  void clipOut(Path area) {
    if (_clipsLeft-- <= 0) {
      return;
    }
    state.clip = Path.combine(
      PathOperation.difference,
      state.clip ?? (Path()..addRect(_everywhere)),
      area,
    );
  }

  void _add(void Function(Canvas canvas) draw) {
    if (state.silent || full) {
      return;
    }
    final clip = state.clip;
    _commands.add(
      clip == null
          ? draw
          : (canvas) {
              canvas
                ..save()
                ..clipPath(clip);
              draw(canvas);
              canvas.restore();
            },
    );
  }

  // Shapes -------------------------------------------------------------------

  /// Draws [shape], or adds it to the outline being made.
  void draw(Path shape, {bool fill = true, bool stroke = true}) {
    final making = path;
    if (making != null) {
      making.addPath(shape, Offset.zero);
      return;
    }
    final color = state.brush.color;
    if (fill && color != null) {
      shape.fillType = state.winding
          ? PathFillType.nonZero
          : PathFillType.evenOdd;
      final paint = Paint()..color = color;
      _add((canvas) => canvas.drawPath(shape, paint));
    }
    final pen = state.pen;
    if (stroke && pen != null) {
      final width = this.width(pen.width);
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..color = pen.color
        ..strokeWidth = width
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round;
      final dashes = _dashes[pen.style & _penStyle];
      final unit = math.max(width, this.width(1));
      _add(
        (canvas) => canvas.drawPath(
          dashes == null ? shape : _dashed(shape, dashes, unit),
          paint,
        ),
      );
    }
  }

  static Path _dashed(Path shape, List<double> dashes, double unit) {
    final result = Path();
    var made = 0;
    for (final line in shape.computeMetrics()) {
      var at = 0.0;
      for (var i = 0; at < line.length && made < _mostDashes; i++, made++) {
        final next = at + dashes[i % dashes.length] * unit;
        if (i.isEven) {
          result.addPath(line.extractPath(at, next), Offset.zero);
        }
        at = next;
      }
    }
    return result;
  }

  /// A line through [points], or an area when [close]d.
  void polygon(List<Offset> points, {required bool close}) {
    if (points.length >= 2) {
      draw(Path()..addPolygon(points, close), fill: close);
    }
  }

  /// Curves through [points]: one to start, then three for each curve.
  void curves(List<Offset> points) {
    if (points.isEmpty) {
      return;
    }
    final line = Path()..moveTo(points.first.dx, points.first.dy);
    for (var i = 1; i + 2 < points.length; i += 3) {
      line.cubicTo(
        points[i].dx,
        points[i].dy,
        points[i + 1].dx,
        points[i + 1].dy,
        points[i + 2].dx,
        points[i + 2].dy,
      );
    }
    draw(line, fill: false);
  }

  /// A line from the current position to [x], [y], the next position.
  void lineTo(double x, double y) {
    final from = place(state.position.dx, state.position.dy);
    final to = place(x, y);
    state.position = Offset(x, y);
    final making = path;
    if (making != null) {
      making.lineTo(to.dx, to.dy);
    } else {
      polygon([from, to], close: false);
    }
  }

  /// Makes [x], [y] the current position.
  void moveTo(double x, double y) {
    state.position = Offset(x, y);
    final to = place(x, y);
    path?.moveTo(to.dx, to.dy);
  }

  /// A part of the ellipse in [box], against the clock from the direction
  /// of [from] to that of [to]: open, or closed as a [pie] or a [chord].
  void arc(
    Rect box,
    Offset from,
    Offset to, {
    bool pie = false,
    bool chord = false,
  }) {
    if (box.isEmpty) {
      return;
    }
    double angle(Offset point) => math.atan2(
      (point.dy - box.center.dy) / box.height,
      (point.dx - box.center.dx) / box.width,
    );
    final start = angle(from);
    var sweep = angle(to) - start;
    if (sweep >= 0) {
      sweep -= 2 * math.pi;
    }
    final line = Path();
    if (pie) {
      line.moveTo(box.center.dx, box.center.dy);
    }
    line.arcTo(box, start, sweep, !pie);
    if (pie || chord) {
      line.close();
    }
    draw(line, fill: pie || chord);
  }

  /// Fills [area] with [color], without a line around it.
  void fillRect(Rect area, Color? color) {
    if (color != null) {
      final paint = Paint()..color = color;
      _add((canvas) => canvas.drawRect(area, paint));
    }
  }

  /// Fills [area] from [first] to [last], across or [down].
  void shade(Rect area, Color first, Color last, {required bool down}) {
    if (area.isEmpty) {
      return;
    }
    final paint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: down ? Alignment.bottomLeft : Alignment.topRight,
        colors: [first, last],
      ).createShader(area);
    _add((canvas) => canvas.drawRect(area, paint));
  }

  /// Fills [area] as [operation] says: with the brush, black or white.
  void blank(Rect area, int operation) {
    switch (operation) {
      case _copyBrush:
        fillRect(area, state.brush.color);
      case _blackness:
        fillRect(area, _black);
      case _whiteness:
        fillRect(area, _white);
    }
  }

  // Text ---------------------------------------------------------------------

  /// Draws [text] at the drawing's own point [x], [y]. [advance] is the
  /// width it has in the drawing, when that is stated, and [box] an area to
  /// fill first, or to draw in.
  void text(
    String text,
    double x,
    double y, {
    double advance = 0,
    Rect? box,
    bool fillBox = false,
    bool clipBox = false,
  }) {
    if (fillBox && box != null) {
      fillRect(box, state.background);
    }
    final words = text.replaceAll(_controls, '');
    if (words.isEmpty) {
      return;
    }
    final font = state.font;
    final size = font.height == 0
        ? _defaultFontSize
        : height(font.height.abs()) / (font.height > 0 ? _lineHeight : 1);
    if (size <= 0 || !size.isFinite) {
      return;
    }
    final painter = TextPainter(
      textDirection: TextDirection.ltr,
      text: TextSpan(
        text: words,
        style: TextStyle(
          color: state.textColor,
          fontFamily: font.name,
          fontFamilyFallback: fontFallback(font.name),
          fontSize: size,
          fontWeight: font.bold ? FontWeight.bold : FontWeight.normal,
          fontStyle: font.italic ? FontStyle.italic : FontStyle.normal,
          decoration: TextDecoration.combine([
            if (font.underline) TextDecoration.underline,
            if (font.strike) TextDecoration.lineThrough,
          ]),
        ),
      ),
    )..layout();
    _texts.add(painter);
    final stated = width(advance);
    // The device may have another font, so the text is fitted to its place.
    final stretch = stated <= 0 || painter.width <= 0
        ? 1.0
        : (stated / painter.width).clamp(_leastStretch, _mostStretch);
    final wide = painter.width * stretch;
    final align = state.textAlign;
    if (align & _fromPosition != 0) {
      x = state.position.dx;
      y = state.position.dy;
      if (advance > 0) {
        state.position = Offset(x + advance, y);
      }
    }
    final at = place(x, y);
    final left = switch (align & _acrossMask) {
      _center => -wide / 2,
      _right => -wide,
      _ => 0.0,
    };
    final top = switch (align & _downMask) {
      _baseline => -painter.computeDistanceToActualBaseline(
        TextBaseline.alphabetic,
      ),
      _bottom => -painter.height,
      _ => 0.0,
    };
    final back = state.opaque && !fillBox ? state.background : null;
    final turn = -font.angle * math.pi / 1800;
    _add((canvas) {
      canvas.save();
      if (clipBox && box != null) {
        canvas.clipRect(box);
      }
      canvas
        ..translate(at.dx, at.dy)
        ..rotate(turn)
        ..translate(left, top);
      if (back != null) {
        canvas.drawRect(
          Rect.fromLTWH(0, 0, wide, painter.height),
          Paint()..color = back,
        );
      }
      canvas.scale(stretch, 1);
      painter.paint(canvas, Offset.zero);
      canvas.restore();
    });
  }

  // Pictures -----------------------------------------------------------------

  /// Draws [from] of the bitmap [data] in [area], combined with what is
  /// there as [operation] says. [data] is a header, a palette and pixels.
  /// [from] counts up from the last row when [upwards].
  void bitmap(
    Uint8List data,
    Rect from,
    Rect area,
    int operation, {
    bool upwards = false,
  }) {
    if (data.length < _smallestBitmap || area.isEmpty) {
      return;
    }
    final (:width, :height) = bitmapSize(data);
    if (width <= 0 || height <= 0 || width > _mostPixels ~/ height) {
      return;
    }
    final size =
        math.min<int>(width, _largestBitmap) *
        math.min<int>(height, _largestBitmap);
    if (size > _pixelsLeft) {
      return;
    }
    _pixelsLeft -= size;
    final bitmap = MetafileBitmap(bitmapPicture(data), width, height);
    bitmaps.add(bitmap);
    final blend = switch (operation) {
      // Drawings cut a picture out with a mask, then put the picture in.
      _sourceAnd => BlendMode.multiply,
      _sourcePaint || _sourceInvert => BlendMode.plus,
      _ => BlendMode.srcOver,
    };
    final paint = Paint()
      ..blendMode = blend
      ..filterQuality = FilterQuality.medium;
    final whole = from.isEmpty
        ? Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble())
        : upwards
        ? Rect.fromLTRB(
            from.left,
            height - from.bottom,
            from.right,
            height - from.top,
          )
        : from;
    _add((canvas) {
      final image = bitmap.image;
      if (image != null) {
        final x = image.width / width;
        final y = image.height / height;
        canvas.drawImageRect(
          image,
          Rect.fromLTRB(
            whole.left * x,
            whole.top * y,
            whole.right * x,
            whole.bottom * y,
          ),
          area,
          paint,
        );
      }
    });
  }

  /// The brush made from the pattern [bitmap]: its colors, mixed.
  static MetafileBrush pattern(Uint8List bitmap) {
    if (bitmap.length < _smallestBitmap) {
      return (color: _silver);
    }
    final view = ByteData.sublistView(bitmap);
    final header = view.getUint32(0, Endian.little);
    final bits = view.getUint16(14, Endian.little);
    if (bits != 1 || header + 8 > bitmap.length) {
      return (color: _silver);
    }
    Color entry(int at) =>
        Color.fromARGB(0xFF, bitmap[at + 2], bitmap[at + 1], bitmap[at]);
    return (color: Color.lerp(entry(header), entry(header + 4), 0.5));
  }

  /// The brush of kind [style]: solid, empty or hatched.
  MetafileBrush brush(int style, int color) => switch (style) {
    0 => (color: metafileColor(color)),
    1 => (color: null),
    // Hatches are too fine to tell apart in a preview, so they are a tint.
    2 => (color: Color.lerp(state.background, metafileColor(color), _tint)),
    _ => (color: _silver),
  };
}

/// The pen of [style], which may draw nothing.
MetafilePen? metafilePen(int style, double width, int color) =>
    style & _penStyle == _noPen
    ? null
    : (color: metafileColor(color), width: width, style: style);

/// The color of a red, green and blue byte, from the lowest.
Color metafileColor(int value) =>
    Color.fromARGB(0xFF, value & 0xFF, value >> 8 & 0xFF, value >> 16 & 0xFF);

/// The objects every drawing can use without making them, by number.
Object? metafileStock(int index) => switch (index) {
  0 => (color: _white),
  1 => (color: _silver),
  2 => (color: const Color(0xFF808080)),
  3 => (color: const Color(0xFF404040)),
  4 => (color: _black),
  5 => (color: null),
  6 => (color: _white, width: 0.0, style: 0),
  7 => (color: _black, width: 0.0, style: 0),
  8 => const MetafileNoPen(),
  >= 10 && <= 17 => metafileFont,
  _ => null,
};

/// A pen that draws nothing, among the objects of a drawing.
final class MetafileNoPen {
  /// Creates the pen.
  const MetafileNoPen();
}

/// The font of a drawing that names none.
const MetafileFont metafileFont = (
  name: null,
  height: 0,
  bold: false,
  italic: false,
  underline: false,
  strike: false,
  angle: 0,
);

/// Coordinates left as they are.
const List<double> metafileIdentity = [1, 0, 0, 1, 0, 0];

/// Copies a picture over what is there.
const int metafileCopy = 0x00CC0020;

const Color _black = Color(0xFF000000);
const Color _white = Color(0xFFFFFFFF);
const Color _silver = Color(0xFFC0C0C0);
const double _tint = 0.35;
const Rect _everywhere = Rect.fromLTRB(-1e7, -1e7, 1e7, 1e7);
const int _mostCommands = 200000;
const int _mostSaved = 1000;
const int _mostDashes = 20000;
const int _largestBitmap = 4096;
const int _mostPixels = 100000000;
const int _mostDecodedPixels = 1 << 26;
const int _smallestBitmap = 40;
const int _mostClips = 5000;
const int _penStyle = 0x0F;
const int _noPen = 5;
const Map<int, List<double>> _dashes = {
  1: [6, 3],
  2: [1.5, 2.5],
  3: [6, 3, 1.5, 3],
  4: [6, 3, 1.5, 3, 1.5, 3],
};

const int _copyBrush = 0x00F00021;
const int _blackness = 0x00000042;
const int _whiteness = 0x00FF0062;
const int _sourceAnd = 0x008800C6;
const int _sourcePaint = 0x00EE0086;
const int _sourceInvert = 0x00660046;

const double _defaultFontSize = 12;

/// How much higher a line is than its letters.
const double _lineHeight = 1.15;
const double _leastStretch = 0.4;
const double _mostStretch = 2.5;
const int _fromPosition = 1;
const int _acrossMask = 6;
const int _right = 2;
const int _center = 6;
const int _downMask = 24;
const int _bottom = 8;
const int _baseline = 24;
final RegExp _controls = RegExp(r'[\u0000-\u001F]');
