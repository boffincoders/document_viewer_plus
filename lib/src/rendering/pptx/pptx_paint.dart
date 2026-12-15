import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../drawing/chart_painter.dart';
import '../drawing/shape_geometry.dart';
import '../drawing/svg_path.dart';
import 'pptx_model.dart';
import 'pptx_text.dart';

/// The thinnest line drawn, in logical pixels.
const double _thinnestLine = 0.5;

/// An arrowhead's length, in line widths, and its least length.
const double _arrowScale = 3;
const double _smallestArrow = 4;

/// A blur radius is about twice the standard deviation the canvas takes.
const double _blurToSigma = 0.5;

/// The outline of [shape] filling [size].
Path pptxOutline(PptxShape shape, Size size) {
  final path =
      shape.outline?.call(size) ??
      presetShapePath(shape.geometry, size, adjust: shape.adjust);
  if (!shape.flipX && !shape.flipY) {
    return path;
  }
  final matrix = Matrix4.identity()
    ..translateByDouble(
      shape.flipX ? size.width : 0,
      shape.flipY ? size.height : 0,
      0,
      1,
    )
    ..scaleByDouble(shape.flipX ? -1 : 1, shape.flipY ? -1 : 1, 1, 1);
  return path.transform(matrix.storage);
}

/// A paint for [fill] over [rect].
Paint pptxFillPaint(PptxFill fill, Rect rect) {
  if (fill.colors.length < 2) {
    return Paint()..color = fill.colors.single;
  }
  if (fill.radial) {
    // The first color is in the middle.
    return Paint()
      ..shader = RadialGradient(
        radius: math.sqrt1_2,
        colors: fill.colors,
        stops: fill.stops,
      ).createShader(rect);
  }
  final across =
      (rect.width * math.cos(fill.angle)).abs() +
      (rect.height * math.sin(fill.angle)).abs();
  final reach = Offset.fromDirection(fill.angle, across / 2);
  return Paint()
    ..shader = LinearGradient(
      begin: _alignment(rect, -reach),
      end: _alignment(rect, reach),
      colors: fill.colors,
      stops: fill.stops,
    ).createShader(rect);
}

Alignment _alignment(Rect rect, Offset from) => Alignment(
  rect.width == 0 ? 0 : from.dx / rect.width * 2,
  rect.height == 0 ? 0 : from.dy / rect.height * 2,
);

/// Draws the shadow, fill, chart or table, and line of [shape] in [size],
/// but not its text or picture. Slide pixels are [scale] wide.
void paintPptxShape(Canvas canvas, PptxShape shape, Size size, double scale) {
  final chart = shape.chart;
  if (chart != null) {
    paintChart(canvas, Offset.zero & size, chart, scale: scale);
    return;
  }
  final path = pptxOutline(shape, size);
  final fill = shape.fillStyle;
  final shadow = shape.shadow;
  if (shadow != null && (fill != null || shape.imageBytes != null)) {
    canvas.drawPath(
      path.shift(shadow.offset * scale),
      Paint()
        ..color = shadow.color
        ..maskFilter = shadow.blur <= 0
            ? null
            : MaskFilter.blur(
                BlurStyle.normal,
                shadow.blur * scale * _blurToSigma,
              ),
    );
  }
  if (fill != null) {
    canvas.drawPath(path, pptxFillPaint(fill, Offset.zero & size));
  }
}

/// Draws the line of [shape] and anything that sits on top of its picture.
void paintPptxLine(Canvas canvas, PptxShape shape, Size size, double scale) {
  final icon = actionButtonIcon(shape.geometry, size);
  if (icon != null) {
    final color = shape.line?.color ?? pptxDefaultTextColor;
    canvas.drawPath(icon, Paint()..color = color);
  }
  final line = shape.line;
  if (line == null) {
    return;
  }
  final path = pptxOutline(shape, size);
  final width = math.max(line.width * scale, _thinnestLine);
  canvas.drawPath(
    dashedPath(path, [for (final length in line.dashes) length * scale]),
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeJoin = StrokeJoin.round
      ..color = line.color,
  );
  if (line.startArrow || line.endArrow) {
    final metrics = path.computeMetrics().toList();
    if (metrics.isEmpty) {
      return;
    }
    if (line.startArrow) {
      final tip = metrics.first.getTangentForOffset(0);
      if (tip != null) {
        _arrow(canvas, tip.position, -tip.vector, width, line.color);
      }
    }
    if (line.endArrow) {
      final tip = metrics.last.getTangentForOffset(metrics.last.length);
      if (tip != null) {
        _arrow(canvas, tip.position, tip.vector, width, line.color);
      }
    }
  }
}

void _arrow(
  Canvas canvas,
  Offset tip,
  Offset direction,
  double width,
  Color color,
) {
  final length = math.max(width * _arrowScale, _smallestArrow);
  final back = tip - direction * length;
  final side = Offset(-direction.dy, direction.dx) * (length / 2);
  canvas.drawPath(
    Path()..addPolygon([tip, back + side, back - side], true),
    Paint()..color = color,
  );
}

/// Where the cells of a table go: the rows grow to fit their text.
final class PptxTableLayout {
  /// Lays out [table] with slide pixels [scale] wide.
  PptxTableLayout(this.table, this.scale) {
    columns.add(0);
    for (final width in table.columnWidths) {
      columns.add(columns.last + width * scale);
    }
    rows.add(0);
    for (var r = 0; r < table.rows.length; r++) {
      var height = table.rowHeights[r] * scale;
      for (var c = 0; c < table.rows[r].length; c++) {
        final cell = table.rows[r][c];
        if (cell.covered || cell.rowSpan > 1 || cell.text.isEmpty) {
          continue;
        }
        final layout = PptxTextLayout(cell.text, _width(c, cell), scale);
        final insets = cell.text.insets;
        height = math.max(
          height,
          layout.height + (insets.top + insets.bottom) * scale,
        );
        layout.dispose();
      }
      rows.add(rows.last + height);
    }
  }

  /// The table.
  final PptxTable table;

  /// The size of a slide pixel.
  final double scale;

  /// The left edge of each column, and the right edge of the last.
  final List<double> columns = [];

  /// The top edge of each row, and the bottom edge of the last.
  final List<double> rows = [];

  double _width(int column, PptxCell cell) {
    final last = columns.length - 1;
    return columns[math.min(column + cell.columnSpan, last)] -
        columns[math.min(column, last)];
  }

  /// The bounds of the cell at [row] and [column].
  Rect rectOf(int row, int column) {
    final cell = table.rows[row][column];
    return Rect.fromLTRB(
      columns[math.min(column, columns.length - 1)],
      rows[row],
      columns[math.min(column + cell.columnSpan, columns.length - 1)],
      rows[math.min(row + cell.rowSpan, rows.length - 1)],
    );
  }

  /// Every cell that is drawn, with its bounds.
  Iterable<(PptxCell, Rect)> get cells sync* {
    for (var r = 0; r < table.rows.length; r++) {
      for (var c = 0; c < table.rows[r].length; c++) {
        final cell = table.rows[r][c];
        if (!cell.covered) {
          yield (cell, rectOf(r, c));
        }
      }
    }
  }

  /// Draws the backgrounds and lines of the cells.
  void paint(Canvas canvas) {
    for (final (cell, rect) in cells) {
      final fill = cell.fill;
      if (fill != null) {
        canvas.drawRect(rect, pptxFillPaint(fill, rect));
      }
    }
    for (final (cell, rect) in cells) {
      final edges = [
        (rect.topLeft, rect.bottomLeft),
        (rect.topLeft, rect.topRight),
        (rect.topRight, rect.bottomRight),
        (rect.bottomLeft, rect.bottomRight),
      ];
      for (var i = 0; i < edges.length; i++) {
        final line = cell.borders[i];
        if (line != null && line.width > 0) {
          canvas.drawLine(
            edges[i].$1,
            edges[i].$2,
            Paint()
              ..color = line.color
              ..strokeWidth = math.max(line.width * scale, _thinnestLine),
          );
        }
      }
    }
  }
}

/// The bounds of the whole picture of which [shape] shows a part, when the
/// shape is drawn in [size].
Rect pptxPictureRect(PptxShape shape, Size size) {
  final crop = shape.crop;
  final width = 1 - crop.left - crop.right;
  final height = 1 - crop.top - crop.bottom;
  if (width <= 0 || height <= 0) {
    return Offset.zero & size;
  }
  return Rect.fromLTWH(
    -crop.left / width * size.width,
    -crop.top / height * size.height,
    size.width / width,
    size.height / height,
  );
}
