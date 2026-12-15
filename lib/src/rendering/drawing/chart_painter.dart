import 'dart:math' as math;

import 'package:flutter/painting.dart';

import '../xlsx/xlsx_number_format.dart';
import 'chart_data.dart';
import 'drawing_color.dart';

/// The chart text size, in pixels, when the file sets none.
const double _defaultFont = 13;

/// Chart text never takes more than this share of the chart's shorter side.
const double _maxFontShare = 1 / 14;

const double _titleScale = 1.4;
const double _gap = 8;
const double _maxLegendShare = 0.35;
const double _lineWidth = 2.25;
const double _markerRadius = 3.5;
const Color _textColor = Color(0xFF595959);
const Color _gridColor = Color(0xFFD9D9D9);
const Color _axisColor = Color(0xFFBFBFBF);

/// About how many labels a value axis gets.
const int _targetSteps = 5;

/// Draws [chart] in [rect], which is [scale] times the size the file gives
/// it, so that text and lines grow with the page.
///
/// ```dart
/// paintChart(canvas, const Rect.fromLTWH(0, 0, 400, 240), chart);
/// ```
void paintChart(Canvas canvas, Rect rect, ChartData chart, {double scale = 1}) {
  if (rect.width <= 1 || rect.height <= 1 || !rect.isFinite) {
    return;
  }
  canvas
    ..save()
    ..clipRect(rect);
  _ChartPainter(canvas, chart, rect, scale)
    ..paint()
    ..dispose();
  canvas.restore();
}

/// A value axis from [min] to [max] with a label every [step].
typedef ChartScale = ({double min, double max, double step});

/// Round numbers covering [low] to [high], as spreadsheet programs pick
/// them. [fromZero] keeps zero on the axis.
///
/// ```dart
/// chartScale(12, 87, fromZero: true); // 0 to 100, a label every 20
/// ```
ChartScale chartScale(
  double low,
  double high, {
  required bool fromZero,
  double? min,
  double? max,
}) {
  var bottom = low.isFinite ? low : 0.0;
  var top = high.isFinite ? high : 1.0;
  if (fromZero || (bottom > 0 && top - bottom > top / 6)) {
    bottom = math.min(0, bottom);
    top = math.max(0, top);
  }
  if (top - bottom <= 0) {
    top = bottom + 1;
  }
  bottom = min ?? bottom;
  top = max ?? top;
  if (top <= bottom) {
    top = bottom + 1;
  }
  final raw = (top - bottom) / _targetSteps;
  final magnitude = math
      .pow(10, (math.log(raw) / math.ln10).floor())
      .toDouble();
  final step = [1, 2, 2.5, 5, 10]
      .map((n) => n * magnitude)
      .firstWhere(
        (value) => value >= raw * 0.999,
        orElse: () => 10 * magnitude,
      );
  return (
    min: min ?? (bottom / step + 1e-9).floorToDouble() * step,
    max: max ?? (top / step - 1e-9).ceilToDouble() * step,
    step: step,
  );
}

final class _ChartPainter {
  _ChartPainter(this.canvas, this.chart, this.rect, this.scale)
    : font = math.min(
        (chart.fontSize ?? _defaultFont) * scale,
        rect.shortestSide * _maxFontShare,
      ),
      color = chart.textColor ?? _textColor;

  final Canvas canvas;
  final ChartData chart;
  final Rect rect;
  final double scale;
  final double font;
  final Color color;

  /// Every text laid out, released once the chart is drawn.
  final List<TextPainter> _texts = [];

  double get gap => math.min(_gap * scale, rect.shortestSide / 20);

  bool get _round => switch (chart.plots.first.kind) {
    ChartKind.pie || ChartKind.doughnut => true,
    _ => false,
  };

  void paint() {
    var area = rect.deflate(gap);
    if (chart.title.isNotEmpty) {
      final title = _layout(
        chart.title,
        size: font * _titleScale,
        width: area.width,
        align: TextAlign.center,
      );
      _paintText(title, Offset(area.center.dx, area.top), centered: true);
      area = Rect.fromLTRB(
        area.left,
        area.top + title.height + gap,
        area.right,
        area.bottom,
      );
    }
    area = _paintLegend(area);
    if (area.width <= 1 || area.height <= 1) {
      return;
    }
    switch (chart.plots.first.kind) {
      case ChartKind.pie || ChartKind.doughnut:
        _paintRound(area, chart.plots.first);
      case ChartKind.radar:
        _paintRadar(area, chart.plots.first);
      case ChartKind.scatter:
        _paintScatter(area);
      default:
        _paintCartesian(area);
    }
  }

  void dispose() {
    for (final text in _texts) {
      text.dispose();
    }
  }

  // ---- Text ---------------------------------------------------------------

  TextPainter _layout(
    String text, {
    double? size,
    Color? color,
    bool bold = false,
    double width = double.infinity,
    TextAlign align = TextAlign.left,
  }) => _register(
    TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontSize: size ?? font,
          color: color ?? this.color,
          fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
        ),
      ),
      textDirection: TextDirection.ltr,
      textAlign: align,
      maxLines: 2,
      ellipsis: '…',
    )..layout(maxWidth: math.max(1, width)),
  );

  TextPainter _register(TextPainter text) {
    _texts.add(text);
    return text;
  }

  void _paintText(TextPainter text, Offset at, {bool centered = false}) =>
      text.paint(canvas, centered ? at.translate(-text.width / 2, 0) : at);

  // ---- Legend -------------------------------------------------------------

  /// The names and colors of the legend.
  List<(String, Color)> get _entries => _round
      ? [
          for (var i = 0; i < chart.categories.length; i++)
            (chart.categories[i], _sliceColor(chart.plots.first.series[0], i)),
        ]
      : [
          for (final plot in chart.plots)
            for (final series in plot.series) (series.name, series.color),
        ];

  /// Draws the legend and returns the space left for the plot.
  Rect _paintLegend(Rect area) {
    final entries = [
      for (final entry in _entries)
        if (entry.$1.isNotEmpty) entry,
    ];
    if (chart.legend == ChartLegend.none || entries.isEmpty) {
      return area;
    }
    final swatch = font * 0.7;
    final side =
        chart.legend == ChartLegend.left || chart.legend == ChartLegend.right;
    final labels = [
      for (final (name, _) in entries)
        _layout(
          name,
          width:
              (side ? area.width * _maxLegendShare : area.width) - swatch - gap,
        ),
    ];
    void entry(int i, double x, double y) {
      canvas.drawRect(
        Rect.fromLTWH(x, y + (labels[i].height - swatch) / 2, swatch, swatch),
        Paint()..color = entries[i].$2,
      );
      _paintText(labels[i], Offset(x + swatch + gap / 2, y));
    }

    if (side) {
      final width =
          swatch + gap / 2 + labels.map((l) => l.width).reduce(math.max);
      final height = labels.fold<double>(0, (sum, l) => sum + l.height);
      final x = chart.legend == ChartLegend.left
          ? area.left
          : area.right - width;
      var y = math.max(area.top, area.center.dy - height / 2);
      for (var i = 0; i < entries.length; i++) {
        final next = y + labels[i].height;
        if (next > area.bottom + 1) {
          break;
        }
        entry(i, x, y);
        y = next;
      }
      return chart.legend == ChartLegend.left
          ? Rect.fromLTRB(
              area.left + width + gap,
              area.top,
              area.right,
              area.bottom,
            )
          : Rect.fromLTRB(
              area.left,
              area.top,
              area.right - width - gap,
              area.bottom,
            );
    }
    // Rows of entries, each row centred.
    final rows = <List<int>>[[]];
    var used = 0.0;
    double widthOf(int i) => swatch + gap / 2 + labels[i].width + gap * 1.5;
    for (var i = 0; i < entries.length; i++) {
      if (used + widthOf(i) > area.width && rows.last.isNotEmpty) {
        rows.add([]);
        used = 0;
      }
      rows.last.add(i);
      used += widthOf(i);
    }
    final line = labels.first.height;
    final most = math.max(1, (area.height * _maxLegendShare / line).floor());
    final shown = rows.take(most).toList();
    final height = shown.length * line;
    var y = chart.legend == ChartLegend.top ? area.top : area.bottom - height;
    for (final row in shown) {
      final width = row.fold<double>(0, (sum, i) => sum + widthOf(i));
      var x = area.center.dx - (width - gap * 1.5) / 2;
      for (final i in row) {
        entry(i, x, y);
        x += widthOf(i);
      }
      y += line;
    }
    return chart.legend == ChartLegend.top
        ? Rect.fromLTRB(
            area.left,
            area.top + height + gap,
            area.right,
            area.bottom,
          )
        : Rect.fromLTRB(
            area.left,
            area.top,
            area.right,
            area.bottom - height - gap,
          );
  }

  // ---- Pies and doughnuts -------------------------------------------------

  /// Slices take the colors the file gives them, or the theme's in turn:
  /// the first color is the series' own.
  Color _sliceColor(ChartSeries series, int index) {
    final own = series.pointColors[index];
    if (own != null) {
      return own;
    }
    final count = chart.accents.length;
    return index == 0
        ? series.color
        : tintedColor(chart.accents[index % count], index < count ? 0 : -0.35);
  }

  void _paintRound(Rect area, ChartPlot plot) {
    final outer = area.shortestSide / 2;
    final hole = plot.kind == ChartKind.doughnut ? plot.holeSize : 0.0;
    final rings = plot.kind == ChartKind.doughnut ? plot.series.length : 1;
    final band = outer * (1 - hole) / rings;
    for (var ring = 0; ring < rings; ring++) {
      final series = plot.series[ring];
      final total = series.values.fold<double>(
        0,
        (sum, value) => sum + math.max(0, value ?? 0),
      );
      if (total <= 0) {
        continue;
      }
      final inside = outer * hole + band * ring;
      final outside = inside + band;
      var angle = -math.pi / 2;
      for (var i = 0; i < series.values.length; i++) {
        final share = math.max(0, series.values[i] ?? 0) / total;
        final sweep = share * 2 * math.pi;
        if (sweep <= 0) {
          continue;
        }
        final path = _slice(area.center, inside, outside, angle, sweep);
        canvas
          ..drawPath(path, Paint()..color = _sliceColor(series, i))
          ..drawPath(
            path,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = scale
              ..color = const Color(0xFFFFFFFF),
          );
        _sliceLabel(
          area.center,
          hole == 0 ? outer * 0.65 : (inside + outside) / 2,
          angle + sweep / 2,
          series,
          i,
          share.toDouble(),
        );
        angle += sweep;
      }
    }
  }

  void _sliceLabel(
    Offset center,
    double radius,
    double angle,
    ChartSeries series,
    int index,
    double share,
  ) {
    final percent = '${(share * 100).round()}%';
    final name = index < chart.categories.length ? chart.categories[index] : '';
    final text = switch (series.label) {
      ChartLabel.none => '',
      ChartLabel.value => _number(series.values[index] ?? 0, null),
      ChartLabel.percent => percent,
      ChartLabel.categoryPercent => '$name\n$percent',
    };
    if (text.isEmpty) {
      return;
    }
    final fill = _sliceColor(series, index);
    final label = _layout(
      text,
      align: TextAlign.center,
      color: fill.computeLuminance() > 0.4
          ? const Color(0xFF262626)
          : const Color(0xFFFFFFFF),
    );
    final at = center + Offset(math.cos(angle), math.sin(angle)) * radius;
    _paintText(label, at.translate(0, -label.height / 2), centered: true);
  }

  // ---- Radar --------------------------------------------------------------

  void _paintRadar(Rect area, ChartPlot plot) {
    final count = _count([plot]);
    if (count < 3) {
      return;
    }
    final (low, high) = _range([plot]);
    final axis = chartScale(
      low,
      high,
      fromZero: true,
      min: chart.valueAxis.min,
      max: chart.valueAxis.max,
    );
    final labels = [for (var i = 0; i < count; i++) _layout(_category(i))];
    final margin = labels.map((label) => label.width).reduce(math.max);
    final radius = math.max(
      1.0,
      math.min(
        area.width / 2 - math.min(margin + gap / 2, area.width / 4),
        area.height / 2 - labels.first.height,
      ),
    );
    Offset spoke(int i, double distance) {
      final angle = -math.pi / 2 + i * 2 * math.pi / count;
      return area.center +
          Offset(math.cos(angle), math.sin(angle)) * radius * distance;
    }

    final grid = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = scale
      ..color = _gridColor;
    final size = axis.max - axis.min;
    for (
      var value = axis.min + axis.step;
      value <= axis.max + axis.step / 2;
      value += axis.step
    ) {
      canvas.drawPath(
        Path()..addPolygon([
          for (var i = 0; i < count; i++) spoke(i, (value - axis.min) / size),
        ], true),
        grid,
      );
    }
    for (var i = 0; i < count; i++) {
      canvas.drawLine(area.center, spoke(i, 1), grid);
      final at = spoke(i, 1);
      final label = labels[i];
      final side = (at.dx - area.center.dx) / radius;
      final up = (at.dy - area.center.dy) / radius;
      _paintText(
        label,
        at.translate(
          side.abs() < 0.1
              ? -label.width / 2
              : side > 0
              ? gap / 2
              : -label.width - gap / 2,
          (up - 1) * label.height / 2,
        ),
      );
    }
    for (final series in plot.series) {
      final points = [
        for (var i = 0; i < count; i++)
          spoke(
            i,
            (((i < series.values.length ? series.values[i] : null) ??
                        axis.min) -
                    axis.min) /
                size,
          ),
      ];
      canvas.drawPath(Path()..addPolygon(points, true), _linePaint(series));
      if (series.showMarkers) {
        _markers(points, series.color);
      }
    }
  }

  // ---- Axes ---------------------------------------------------------------

  Iterable<ChartPlot> _plotsOn({required bool secondary}) =>
      chart.plots.where((plot) => plot.secondary == secondary);

  int _count(Iterable<ChartPlot> plots) {
    var count = chart.categories.length;
    for (final plot in plots) {
      for (final series in plot.series) {
        count = math.max(count, series.values.length);
      }
    }
    return count;
  }

  String _category(int index) => index < chart.categories.length
      ? chart.categories[index]
      : '${index + 1}';

  /// The lowest and highest values drawn, with stacked series added up.
  (double, double) _range(Iterable<ChartPlot> plots) {
    var low = double.infinity;
    var high = double.negativeInfinity;
    void see(double value) {
      low = math.min(low, value);
      high = math.max(high, value);
    }

    for (final plot in plots) {
      if (plot.stacking == ChartStacking.none) {
        for (final series in plot.series) {
          series.values.nonNulls.forEach(see);
        }
        continue;
      }
      for (var i = 0; i < _count([plot]); i++) {
        var above = 0.0;
        var below = 0.0;
        for (final series in plot.series) {
          final value = _stackValue(plot, series, i);
          if (value > 0) {
            above += value;
          } else {
            below += value;
          }
        }
        see(above);
        see(below);
      }
    }
    return (low, high);
  }

  double _stackValue(ChartPlot plot, ChartSeries series, int index) {
    final value =
        (index < series.values.length ? series.values[index] : null) ?? 0;
    if (plot.stacking != ChartStacking.percent) {
      return value;
    }
    final total = plot.series.fold<double>(
      0,
      (sum, other) =>
          sum +
          ((index < other.values.length ? other.values[index] : null) ?? 0)
              .abs(),
    );
    return total == 0 ? 0 : value / total;
  }

  ChartScale _scaleOf(Iterable<ChartPlot> plots, ChartAxis axis) {
    final (low, high) = _range(plots);
    if (plots.any((plot) => plot.stacking == ChartStacking.percent)) {
      return (min: low < 0 ? -1 : 0, max: 1, step: 0.2);
    }
    return chartScale(
      low,
      high,
      fromZero: plots.any(
        (plot) =>
            plot.kind != ChartKind.line || plot.stacking != ChartStacking.none,
      ),
      min: axis.min,
      max: axis.max,
    );
  }

  String _axisLabel(double value, Iterable<ChartPlot> plots, ChartAxis axis) =>
      plots.any((plot) => plot.stacking == ChartStacking.percent)
      ? '${(value * 100).round()}%'
      : _number(value, axis.format);

  /// Every label of [axis], lowest first.
  List<(double, TextPainter)> _valueLabels(
    ChartScale axis,
    String Function(double value) text,
  ) => [
    for (var i = 0; axis.min + i * axis.step <= axis.max + axis.step / 2; i++)
      (axis.min + i * axis.step, _layout(text(axis.min + i * axis.step))),
  ];

  Rect _axisTitles(Rect area, {required bool sideways}) {
    var left = area.left;
    var bottom = area.bottom;
    final (below, beside) = sideways
        ? (chart.valueAxis.title, chart.categoryAxis.title)
        : (chart.categoryAxis.title, chart.valueAxis.title);
    if (below.isNotEmpty) {
      final text = _layout(below, width: area.width);
      bottom -= text.height;
      _paintText(text, Offset(area.center.dx, bottom), centered: true);
    }
    if (beside.isNotEmpty) {
      final text = _layout(beside, width: area.height);
      canvas
        ..save()
        ..translate(left, area.center.dy + text.width / 2)
        ..rotate(-math.pi / 2);
      left += text.height;
      _paintText(text, Offset.zero);
      canvas.restore();
    }
    return Rect.fromLTRB(left, area.top, area.right, bottom);
  }

  void _paintCartesian(Rect whole) {
    final sideways = chart.plots.first.kind == ChartKind.bar;
    final area = _axisTitles(whole, sideways: sideways);
    final primary = _plotsOn(secondary: false);
    final second = _plotsOn(secondary: true);
    final axis = _scaleOf(primary, chart.valueAxis);
    final count = _count(chart.plots);
    if (count == 0) {
      return;
    }
    final labels = chart.valueAxis.visible
        ? _valueLabels(axis, (v) => _axisLabel(v, primary, chart.valueAxis))
        : <(double, TextPainter)>[];
    final names = chart.categoryAxis.visible
        ? [for (var i = 0; i < count; i++) _layout(_category(i))]
        : <TextPainter>[];
    double widest(Iterable<TextPainter> texts) =>
        texts.fold<double>(0, (most, text) => math.max(most, text.width));
    final valueWidth = widest(labels.map((label) => label.$2));
    final nameWidth = math.min(widest(names), area.width * 0.4);
    final rightScale = second.isEmpty
        ? null
        : _scaleOf(second, chart.secondaryAxis);
    final rightLabels = rightScale == null || !chart.secondaryAxis.visible
        ? <(double, TextPainter)>[]
        : _valueLabels(
            rightScale,
            (v) => _axisLabel(v, second, chart.secondaryAxis),
          );
    final below = sideways ? labels.isNotEmpty : names.isNotEmpty;
    final line = font * 1.4;
    final plot = Rect.fromLTRB(
      area.left + (sideways ? nameWidth : valueWidth) + gap / 2,
      area.top + line / 2,
      area.right -
          (rightLabels.isEmpty
              ? (sideways ? valueWidth / 2 : 0)
              : widest(rightLabels.map((label) => label.$2)) + gap / 2),
      area.bottom - (below ? line + gap / 2 : 0),
    );
    if (plot.width <= 1 || plot.height <= 1) {
      return;
    }
    double along(double value, ChartScale scale) {
      final share = (value - scale.min) / (scale.max - scale.min);
      return sideways
          ? plot.left + share * plot.width
          : plot.bottom - share * plot.height;
    }

    _valueAxis(plot, labels, sideways, (value) => along(value, axis));
    for (final (value, text) in rightLabels) {
      _paintText(
        text,
        Offset(
          plot.right + gap / 2,
          along(value, rightScale!) - text.height / 2,
        ),
      );
    }
    _categoryNames(plot, names, count, sideways: sideways);
    final zero = along(math.max(axis.min, math.min(0, axis.max)), axis);
    for (final group in chart.plots) {
      final scale = group.secondary ? rightScale ?? axis : axis;
      double at(double value) => along(value, scale);
      switch (group.kind) {
        case ChartKind.bar || ChartKind.column:
          _bars(group, plot, count, at, sideways: sideways);
        case ChartKind.area:
          _areas(group, plot, count, at);
        default:
          _lines(group, plot, count, at);
      }
    }
    final edge = Paint()
      ..color = _axisColor
      ..strokeWidth = scale;
    if (sideways) {
      canvas.drawLine(Offset(zero, plot.top), Offset(zero, plot.bottom), edge);
    } else {
      canvas.drawLine(Offset(plot.left, zero), Offset(plot.right, zero), edge);
    }
  }

  void _valueAxis(
    Rect plot,
    List<(double, TextPainter)> labels,
    bool sideways,
    double Function(double value) at,
  ) {
    final grid = Paint()
      ..color = _gridColor
      ..strokeWidth = scale;
    var last = double.negativeInfinity;
    for (final (value, text) in labels) {
      final position = at(value);
      if (chart.valueAxis.gridlines) {
        canvas.drawLine(
          sideways ? Offset(position, plot.top) : Offset(plot.left, position),
          sideways
              ? Offset(position, plot.bottom)
              : Offset(plot.right, position),
          grid,
        );
      }
      if (!sideways) {
        _paintText(
          text,
          Offset(plot.left - gap / 2 - text.width, position - text.height / 2),
        );
        continue;
      }
      // Labels along the bottom leave out those that would touch.
      if (position - text.width / 2 < last) {
        continue;
      }
      last = position + text.width / 2 + gap / 2;
      _paintText(text, Offset(position, plot.bottom + gap / 2), centered: true);
    }
  }

  void _categoryNames(
    Rect plot,
    List<TextPainter> names,
    int count, {
    required bool sideways,
  }) {
    if (names.isEmpty) {
      return;
    }
    final slot = (sideways ? plot.height : plot.width) / count;
    final need = sideways
        ? names.first.height
        : names.map((name) => name.width).reduce(math.max) + gap / 2;
    final every = math.max(1, (need / slot).ceil());
    for (var i = 0; i < names.length; i++) {
      final text = names[i];
      if (i % every != 0) {
        continue;
      }
      final middle = (i + 0.5) * slot;
      if (sideways) {
        // Bars are listed from the bottom up, as in the file's program.
        _paintText(
          text,
          Offset(
            plot.left - gap / 2 - text.width,
            plot.bottom - middle - text.height / 2,
          ),
        );
      } else {
        _paintText(
          text,
          Offset(plot.left + middle, plot.bottom + gap / 2),
          centered: true,
        );
      }
    }
  }

  // ---- Bars, lines and areas ----------------------------------------------

  void _bars(
    ChartPlot plot,
    Rect area,
    int count,
    double Function(double value) at, {
    required bool sideways,
  }) {
    final stacked = plot.stacking != ChartStacking.none;
    final series = plot.series;
    final slot = (sideways ? area.height : area.width) / count;
    final side = stacked ? 1 : series.length;
    final overlap = stacked ? 0.0 : plot.overlap.clamp(-1, 1).toDouble();
    final units = side - (side - 1) * overlap + plot.gapWidth;
    final bar = slot / units;
    for (var i = 0; i < count; i++) {
      var above = 0.0;
      var below = 0.0;
      for (var s = 0; s < series.length; s++) {
        final value = stacked
            ? _stackValue(plot, series[s], i)
            : i < series[s].values.length
            ? series[s].values[i]
            : null;
        if (value == null) {
          continue;
        }
        final from = !stacked
            ? 0.0
            : value >= 0
            ? above
            : below;
        final to = from + value;
        if (value >= 0) {
          above = to;
        } else {
          below = to;
        }
        final start =
            slot * i +
            bar * plot.gapWidth / 2 +
            (stacked ? 0 : s * bar * (1 - overlap));
        final a = at(from);
        final b = at(to);
        final box = sideways
            ? Rect.fromLTRB(
                math.min(a, b),
                area.bottom - start - bar,
                math.max(a, b),
                area.bottom - start,
              )
            : Rect.fromLTRB(
                area.left + start,
                math.min(a, b),
                area.left + start + bar,
                math.max(a, b),
              );
        canvas.drawRect(
          box.intersect(area),
          Paint()..color = series[s].pointColors[i] ?? series[s].color,
        );
        if (series[s].label == ChartLabel.value) {
          _barLabel(box, value, stacked: stacked, sideways: sideways);
        }
      }
    }
  }

  void _barLabel(
    Rect box,
    double value, {
    required bool stacked,
    required bool sideways,
  }) {
    final text = _layout(_number(value, chart.valueAxis.format));
    final at = stacked
        ? box.center.translate(-text.width / 2, -text.height / 2)
        : sideways
        ? Offset(
            value >= 0 ? box.right + gap / 4 : box.left - text.width - gap / 4,
            box.center.dy - text.height / 2,
          )
        : Offset(
            box.center.dx - text.width / 2,
            value >= 0 ? box.top - text.height : box.bottom,
          );
    _paintText(text, at);
  }

  /// The points of [series] left to right; null where there is no value.
  List<Offset?> _points(
    ChartPlot plot,
    ChartSeries series,
    List<double> base,
    Rect area,
    int count,
    double Function(double value) at, {
    required bool edgeToEdge,
  }) {
    final slot = area.width / (edgeToEdge ? math.max(1, count - 1) : count);
    return [
      for (var i = 0; i < count; i++)
        if (plot.stacking == ChartStacking.none &&
            (i >= series.values.length || series.values[i] == null))
          null
        else
          Offset(
            area.left + slot * (edgeToEdge ? i : i + 0.5),
            at(
              plot.stacking == ChartStacking.none
                  ? series.values[i]!
                  : base[i] += _stackValue(plot, series, i),
            ),
          ),
    ];
  }

  /// Whether areas share the plot with bars or lines, whose points sit in
  /// the middle of their slots.
  bool get _edgeToEdge =>
      chart.plots.every((plot) => plot.kind == ChartKind.area);

  void _areas(
    ChartPlot plot,
    Rect area,
    int count,
    double Function(double value) at,
  ) {
    final base = List<double>.filled(count, 0);
    for (final series in plot.series) {
      final floor = [for (final value in base) at(value)];
      final points = _points(
        plot,
        series,
        base,
        area,
        count,
        at,
        edgeToEdge: _edgeToEdge,
      );
      final slot = area.width / (_edgeToEdge ? math.max(1, count - 1) : count);
      double x(int i) => area.left + slot * (_edgeToEdge ? i : i + 0.5);
      final outline = [
        for (var i = 0; i < count; i++) points[i] ?? Offset(x(i), floor[i]),
        for (var i = count - 1; i >= 0; i--) Offset(x(i), floor[i]),
      ];
      canvas.drawPath(
        Path()..addPolygon(outline, true),
        Paint()..color = series.color,
      );
    }
  }

  void _lines(
    ChartPlot plot,
    Rect area,
    int count,
    double Function(double value) at,
  ) {
    final base = List<double>.filled(count, 0);
    for (final series in plot.series) {
      final points = _points(
        plot,
        series,
        base,
        area,
        count,
        at,
        edgeToEdge: false,
      );
      if (series.showLine) {
        canvas.drawPath(
          _linePath(points, smooth: series.smooth),
          _linePaint(series),
        );
      }
      if (series.showMarkers) {
        _markers(points.nonNulls, series.color);
      }
      if (series.label == ChartLabel.value) {
        for (var i = 0; i < count; i++) {
          final point = points[i];
          if (point != null && i < series.values.length) {
            final text = _layout(
              _number(series.values[i] ?? 0, chart.valueAxis.format),
            );
            _paintText(
              text,
              point.translate(0, -text.height - _markerRadius * scale),
              centered: true,
            );
          }
        }
      }
    }
  }

  void _paintScatter(Rect whole) {
    final area = _axisTitles(whole, sideways: false);
    final all = [for (final plot in chart.plots) ...plot.series];
    double x(ChartSeries series, int i) =>
        (i < series.xValues.length ? series.xValues[i] : null) ?? i + 1.0;
    var low = double.infinity;
    var high = double.negativeInfinity;
    for (final series in all) {
      for (var i = 0; i < series.values.length; i++) {
        low = math.min(low, x(series, i));
        high = math.max(high, x(series, i));
      }
    }
    final across = chartScale(
      low,
      high,
      fromZero: false,
      min: chart.categoryAxis.min,
      max: chart.categoryAxis.max,
    );
    final (bottom, top) = _range(chart.plots);
    final up = chartScale(
      bottom,
      top,
      fromZero: false,
      min: chart.valueAxis.min,
      max: chart.valueAxis.max,
    );
    final labels = _valueLabels(up, (v) => _number(v, chart.valueAxis.format));
    final below = _valueLabels(
      across,
      (v) => _number(v, chart.categoryAxis.format),
    );
    final line = font * 1.4;
    final plot = Rect.fromLTRB(
      area.left +
          labels.fold<double>(0, (most, l) => math.max(most, l.$2.width)) +
          gap / 2,
      area.top + line / 2,
      area.right - below.last.$2.width / 2,
      area.bottom - line - gap / 2,
    );
    if (plot.width <= 1 || plot.height <= 1) {
      return;
    }
    Offset at(double x, double y) => Offset(
      plot.left + (x - across.min) / (across.max - across.min) * plot.width,
      plot.bottom - (y - up.min) / (up.max - up.min) * plot.height,
    );
    _valueAxis(plot, labels, false, (value) => at(across.min, value).dy);
    var last = double.negativeInfinity;
    for (final (value, text) in below) {
      final position = at(value, up.min);
      if (position.dx - text.width / 2 < last) {
        continue;
      }
      last = position.dx + text.width / 2 + gap / 2;
      _paintText(text, position.translate(0, gap / 2), centered: true);
    }
    canvas.drawLine(
      plot.bottomLeft,
      plot.bottomRight,
      Paint()
        ..color = _axisColor
        ..strokeWidth = scale,
    );
    for (final series in all) {
      final points = [
        for (var i = 0; i < series.values.length; i++)
          series.values[i] == null ? null : at(x(series, i), series.values[i]!),
      ];
      if (series.showLine) {
        canvas.drawPath(
          _linePath(points, smooth: series.smooth),
          _linePaint(series),
        );
      }
      if (series.showMarkers) {
        _markers(points.nonNulls, series.color);
      }
    }
  }

  Paint _linePaint(ChartSeries series) => Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = (series.lineWidth ?? _lineWidth) * scale
    ..strokeJoin = StrokeJoin.round
    ..strokeCap = StrokeCap.round
    ..color = series.color;

  void _markers(Iterable<Offset> points, Color color) {
    final paint = Paint()..color = color;
    for (final point in points) {
      canvas.drawCircle(point, _markerRadius * scale, paint);
    }
  }
}

/// A line through [points], broken where one is missing.
Path _linePath(List<Offset?> points, {required bool smooth}) {
  final path = Path();
  Offset? before;
  for (final point in points) {
    if (point == null) {
      before = null;
      continue;
    }
    if (before == null) {
      path.moveTo(point.dx, point.dy);
    } else if (smooth) {
      final middle = (before.dx + point.dx) / 2;
      path.cubicTo(middle, before.dy, middle, point.dy, point.dx, point.dy);
    } else {
      path.lineTo(point.dx, point.dy);
    }
    before = point;
  }
  return path;
}

Path _slice(
  Offset center,
  double inner,
  double outer,
  double start,
  double sweep,
) {
  final outside = Rect.fromCircle(center: center, radius: outer);
  final whole = sweep >= 2 * math.pi - 1e-6;
  if (whole) {
    return Path()
      ..fillType = PathFillType.evenOdd
      ..addOval(outside)
      ..addOval(Rect.fromCircle(center: center, radius: inner));
  }
  if (inner <= 0) {
    return Path()
      ..moveTo(center.dx, center.dy)
      ..arcTo(outside, start, sweep, false)
      ..close();
  }
  return Path()
    ..arcTo(outside, start, sweep, true)
    ..arcTo(
      Rect.fromCircle(center: center, radius: inner),
      start + sweep,
      -sweep,
      false,
    )
    ..close();
}

/// [value] with the number format [code], or with as few digits as it needs.
String _number(double value, String? code) {
  if (code != null && code != 'General') {
    final text = xlsxFormatNumber(value, code);
    if (text != null) {
      return text;
    }
  }
  // Labels are sums of steps, so drop the binary noise.
  final rounded = double.parse(value.toStringAsPrecision(10));
  return rounded == rounded.roundToDouble() && rounded.abs() < 1e15
      ? rounded.toInt().toString()
      : '$rounded';
}
