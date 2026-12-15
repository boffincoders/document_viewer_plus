import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../drawing/svg_path.dart';
import 'xlsx_model.dart';

/// The color of the lines between cells.
const Color xlsxGridColor = Color(0xFFE0E0E0);

/// The size of an icon next to the text of a cell, at 100% zoom.
const double xlsxIconSize = 13;

/// The space between an icon and the text, at 100% zoom.
const double xlsxIconGap = 4;

/// The size of the red corner of a cell with a note, at 100% zoom.
const double _noteSize = 6;

/// The space around a data bar and a sparkline, at 100% zoom.
const double _barInset = 2;
const double _sparklineInset = 4;

/// The thinnest border drawn, in logical pixels.
const double _thinnest = 0.6;

const Color _noteColor = Color(0xFFD32F2F);

/// The text rotation that stands for letters stacked on each other.
const int _stacked = 255;

/// Whether the letters of a cell with [style] stand on each other.
bool xlsxIsStacked(XlsxCellStyle style) => style.rotation == _stacked;

/// How far the text of a cell with [style] is turned clockwise, in radians.
///
/// Excel stores 1 to 90 for text that rises and 91 to 180 for text that
/// falls.
///
/// ```dart
/// canvas.rotate(xlsxTextAngle(cell.style));
/// ```
double xlsxTextAngle(XlsxCellStyle style) {
  if (xlsxIsStacked(style)) {
    return 0;
  }
  final degrees = style.rotation <= 90 ? -style.rotation : style.rotation - 90;
  return degrees * math.pi / 180;
}

/// The size of the box around text of [size] turned by [angle] radians.
Size xlsxTurnedSize(Size size, double angle) {
  final cos = math.cos(angle).abs();
  final sin = math.sin(angle).abs();
  return Size(
    size.width * cos + size.height * sin,
    size.width * sin + size.height * cos,
  );
}

/// Draws everything about a cell but its text: fill, data bar, icon, small
/// chart, gridlines and border.
///
/// ```dart
/// xlsxPaintCell(canvas, rect, cell, zoom: 1, borders: cell.style.borders);
/// ```
void xlsxPaintCell(
  Canvas canvas,
  Rect rect,
  XlsxCell cell, {
  required double zoom,
  required XlsxBorders borders,
  Color? highlight,
  bool gridlines = true,
}) {
  final style = cell.style;
  final fill = highlight ?? style.fill;
  if (fill != null) {
    canvas.drawRect(rect, Paint()..color = fill);
  }
  final extras = cell.extras;
  final bar = extras.bar;
  if (bar != null) {
    final room = rect.deflate(_barInset * zoom);
    canvas.drawRect(
      Rect.fromLTRB(
        room.left + room.width * bar.from,
        room.top,
        room.left + room.width * bar.to,
        room.bottom,
      ),
      Paint()..color = bar.color,
    );
  }
  if (extras.sparkline case final XlsxSparkline sparkline) {
    _sparkline(canvas, rect.deflate(_sparklineInset * zoom), sparkline, zoom);
  }
  if (extras.icon case final XlsxIcon icon) {
    final size = math.min(xlsxIconSize * zoom, rect.height);
    _icon(
      canvas,
      Rect.fromCenter(
        center: Offset(
          rect.left + xlsxIconGap * zoom + size / 2,
          rect.center.dy,
        ),
        width: size,
        height: size,
      ),
      icon,
    );
  }
  if (gridlines && style.fill == null) {
    final line = Paint()
      ..color = xlsxGridColor
      ..strokeWidth = 1;
    canvas
      ..drawLine(rect.topRight, rect.bottomRight, line)
      ..drawLine(rect.bottomLeft, rect.bottomRight, line);
  }
  _edge(canvas, rect.topLeft, rect.bottomLeft, borders.left, zoom);
  _edge(canvas, rect.topLeft, rect.topRight, borders.top, zoom);
  _edge(canvas, rect.topRight, rect.bottomRight, borders.right, zoom);
  _edge(canvas, rect.bottomLeft, rect.bottomRight, borders.bottom, zoom);
  if (borders.diagonalDown) {
    _edge(canvas, rect.topLeft, rect.bottomRight, borders.diagonal, zoom);
  }
  if (borders.diagonalUp) {
    _edge(canvas, rect.bottomLeft, rect.topRight, borders.diagonal, zoom);
  }
  if (extras.note != null) {
    final size = math.min(_noteSize * zoom, rect.height);
    canvas.drawPath(
      Path()
        ..moveTo(rect.right - size, rect.top)
        ..lineTo(rect.right, rect.top)
        ..lineTo(rect.right, rect.top + size)
        ..close(),
      Paint()..color = _noteColor,
    );
  }
}

void _edge(Canvas canvas, Offset from, Offset to, XlsxEdge? edge, double zoom) {
  if (edge == null) {
    return;
  }
  final paint = Paint()
    ..style = PaintingStyle.stroke
    ..color = edge.color
    ..strokeWidth = math.max(_thinnest, edge.width * zoom);
  if (edge.twice) {
    // Two lines a third as wide, with a gap between them.
    final along = to - from;
    final length = math.max(along.distance, 1.0);
    final side = Offset(-along.dy, along.dx) / length * (edge.width * zoom / 2);
    paint.strokeWidth = math.max(_thinnest, edge.width * zoom / 3);
    canvas
      ..drawLine(from + side, to + side, paint)
      ..drawLine(from - side, to - side, paint);
    return;
  }
  if (edge.dashes.isEmpty) {
    canvas.drawLine(from, to, paint);
    return;
  }
  canvas.drawPath(
    dashedPath(
      Path()
        ..moveTo(from.dx, from.dy)
        ..lineTo(to.dx, to.dy),
      [for (final length in edge.dashes) length * zoom],
    ),
    paint,
  );
}

void _icon(Canvas canvas, Rect rect, XlsxIcon icon) {
  final fill = Paint()..color = icon.color;
  final size = rect.width;
  final center = rect.center;
  Path polygon(List<Offset> points) => Path()
    ..addPolygon([
      for (final point in points)
        rect.topLeft + Offset(point.dx * size, point.dy * size),
    ], true);
  switch (icon.kind) {
    case XlsxIconKind.arrow:
      canvas
        ..save()
        ..translate(center.dx, center.dy)
        // Down at the lowest level, up at the highest.
        ..rotate(math.pi * (1 - icon.level))
        ..translate(-center.dx, -center.dy)
        ..drawPath(
          polygon(const [
            Offset(0.5, 0.05),
            Offset(0.9, 0.5),
            Offset(0.65, 0.5),
            Offset(0.65, 0.95),
            Offset(0.35, 0.95),
            Offset(0.35, 0.5),
            Offset(0.1, 0.5),
          ]),
          fill,
        )
        ..restore();
    case XlsxIconKind.circle:
      canvas.drawCircle(center, size * 0.45, fill);
    case XlsxIconKind.flag:
      canvas.drawPath(
        polygon(const [
          Offset(0.15, 0.05),
          Offset(0.95, 0.32),
          Offset(0.27, 0.6),
          Offset(0.27, 0.98),
          Offset(0.15, 0.98),
        ]),
        fill,
      );
    case XlsxIconKind.symbol:
      canvas.drawCircle(center, size * 0.48, fill);
      final mark = Paint()
        ..color = const Color(0xFFFFFFFF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = size * 0.12;
      final path = Path();
      void line(List<Offset> points) =>
          path.addPath(_openLine(points, rect), Offset.zero);
      if (icon.level > 0.66) {
        line(const [Offset(0.26, 0.52), Offset(0.43, 0.7), Offset(0.74, 0.32)]);
      } else if (icon.level < 0.34) {
        line(const [Offset(0.3, 0.3), Offset(0.7, 0.7)]);
        line(const [Offset(0.7, 0.3), Offset(0.3, 0.7)]);
      } else {
        line(const [Offset(0.5, 0.2), Offset(0.5, 0.58)]);
        line(const [Offset(0.5, 0.68), Offset(0.5, 0.8)]);
      }
      canvas.drawPath(path, mark);
    case XlsxIconKind.rating:
      const bars = 4;
      final filled = (icon.level * bars).round();
      for (var i = 0; i < bars; i++) {
        final height = size * (i + 1) / bars;
        canvas.drawRect(
          Rect.fromLTWH(
            rect.left + size * i / bars,
            rect.bottom - height,
            size / bars * 0.75,
            height,
          ),
          Paint()..color = i < filled ? icon.color : xlsxGridColor,
        );
      }
    case XlsxIconKind.quarter:
      canvas
        ..drawArc(
          rect.deflate(size * 0.06),
          -math.pi / 2,
          2 * math.pi * icon.level,
          true,
          fill,
        )
        ..drawCircle(
          center,
          size * 0.44,
          Paint()
            ..color = icon.color
            ..style = PaintingStyle.stroke,
        );
    case XlsxIconKind.triangle:
      canvas.drawPath(
        polygon(
          icon.level > 0.66
              ? const [
                  Offset(0.5, 0.15),
                  Offset(0.95, 0.85),
                  Offset(0.05, 0.85),
                ]
              : icon.level < 0.34
              ? const [
                  Offset(0.05, 0.15),
                  Offset(0.95, 0.15),
                  Offset(0.5, 0.85),
                ]
              : const [
                  Offset(0.05, 0.4),
                  Offset(0.95, 0.4),
                  Offset(0.95, 0.6),
                  Offset(0.05, 0.6),
                ],
        ),
        fill,
      );
  }
}

/// An open line through [points], given as shares of [rect].
Path _openLine(List<Offset> points, Rect rect) => Path()
  ..addPolygon([
    for (final point in points)
      rect.topLeft + Offset(point.dx * rect.width, point.dy * rect.height),
  ], false);

void _sparkline(
  Canvas canvas,
  Rect rect,
  XlsxSparkline sparkline,
  double zoom,
) {
  final values = sparkline.values;
  final numbers = values.nonNulls;
  if (numbers.isEmpty || rect.isEmpty) {
    return;
  }
  var low = numbers.reduce(math.min);
  var high = numbers.reduce(math.max);
  final columns = sparkline.kind != XlsxSparklineKind.line;
  if (columns) {
    low = math.min(0, low);
    high = math.max(0, high);
  }
  final span = high - low;
  final step = rect.width / (columns ? values.length : values.length - 1);
  double y(double value) => span == 0
      ? rect.center.dy
      : rect.bottom - (value - low) / span * rect.height;
  if (!columns) {
    final path = Path();
    var drawing = false;
    final dot = Paint()..color = sparkline.color;
    for (var i = 0; i < values.length; i++) {
      final value = values[i];
      if (value == null) {
        drawing = false;
        continue;
      }
      final at = Offset(
        values.length < 2 ? rect.center.dx : rect.left + i * step,
        y(value),
      );
      if (drawing) {
        path.lineTo(at.dx, at.dy);
      } else {
        path.moveTo(at.dx, at.dy);
      }
      drawing = true;
      if (sparkline.markers || values.length < 2) {
        canvas.drawCircle(at, 2 * zoom, dot);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = 1.5 * zoom
        ..color = sparkline.color,
    );
    return;
  }
  for (var i = 0; i < values.length; i++) {
    final value = values[i];
    if (value == null || value == 0) {
      continue;
    }
    final (from, to) = sparkline.kind == XlsxSparklineKind.winLoss
        ? (rect.center.dy, value > 0 ? rect.top : rect.bottom)
        : (y(0), y(value));
    canvas.drawRect(
      Rect.fromLTRB(
        rect.left + (i + 0.1) * step,
        math.min(from, to),
        rect.left + (i + 0.9) * step,
        math.max(from, to),
      ),
      Paint()..color = value < 0 ? sparkline.negativeColor : sparkline.color,
    );
  }
}
