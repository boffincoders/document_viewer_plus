import 'dart:ui';

import '../ooxml/xml_tree.dart';
import '../xlsx/xlsx_number_format.dart';
import 'drawing_color.dart';

/// The most points read from one chart series.
const int chartMaxPoints = 5000;

/// Font sizes in DrawingML are hundredths of a point; a point is 4/3 pixels.
const double chartFontUnit = 75;

/// The theme's accent colors in the order charts use them, for a file
/// without a theme.
const List<Color> chartDefaultColors = [
  Color(0xFF4472C4),
  Color(0xFFED7D31),
  Color(0xFFA5A5A5),
  Color(0xFFFFC000),
  Color(0xFF5B9BD5),
  Color(0xFF70AD47),
];

/// How a series is drawn.
enum ChartKind {
  /// Upright bars.
  column,

  /// Bars lying on their side.
  bar,

  /// Points joined by a line.
  line,

  /// A filled line.
  area,

  /// Slices of a circle.
  pie,

  /// Slices of a ring.
  doughnut,

  /// Points placed by x and y.
  scatter,

  /// Values on spokes around a centre.
  radar,
}

/// How the series of one plot share an axis.
enum ChartStacking {
  /// Each series starts from zero.
  none,

  /// Series add up.
  stacked,

  /// Series add up to 100%.
  percent,
}

/// What a chart writes next to its points.
enum ChartLabel {
  /// Nothing.
  none,

  /// The value.
  value,

  /// The share of the whole, for pies and doughnuts.
  percent,

  /// The category and the share of the whole.
  categoryPercent,
}

/// One series of numbers.
class ChartSeries {
  /// Creates a series.
  const ChartSeries({
    required this.name,
    required this.values,
    required this.color,
    this.xValues = const [],
    this.pointColors = const {},
    this.lineWidth,
    this.showLine = true,
    this.showMarkers = false,
    this.smooth = false,
    this.label = ChartLabel.none,
  });

  /// The name shown in the legend.
  final String name;

  /// The values; null where the file has none.
  final List<double?> values;

  /// The x positions of a scatter series.
  final List<double?> xValues;

  /// The series color.
  final Color color;

  /// Colors of single points, by index.
  final Map<int, Color> pointColors;

  /// The line width in pixels, or null for the default.
  final double? lineWidth;

  /// Whether the points are joined.
  final bool showLine;

  /// Whether the points are marked.
  final bool showMarkers;

  /// Whether the line is curved.
  final bool smooth;

  /// What is written next to the points.
  final ChartLabel label;
}

/// Series drawn in the same way. A combined chart has several plots.
class ChartPlot {
  /// Creates a plot.
  const ChartPlot({
    required this.kind,
    required this.series,
    this.stacking = ChartStacking.none,
    this.gapWidth = 1.5,
    this.overlap = 0,
    this.holeSize = 0.5,
    this.secondary = false,
  });

  /// How the series are drawn.
  final ChartKind kind;

  /// The series.
  final List<ChartSeries> series;

  /// How the series share the axis.
  final ChartStacking stacking;

  /// The space between groups of bars, in bar widths.
  final double gapWidth;

  /// How far bars of a group cover each other: 1 fully, -1 a bar apart.
  final double overlap;

  /// A doughnut's hole, as a share of its size.
  final double holeSize;

  /// Whether the plot uses the axis on the right.
  final bool secondary;
}

/// A value axis.
class ChartAxis {
  /// Creates an axis.
  const ChartAxis({
    this.min,
    this.max,
    this.visible = true,
    this.gridlines = true,
    this.title = '',
    this.format,
  });

  /// The smallest value the file sets, or null.
  final double? min;

  /// The largest value the file sets, or null.
  final double? max;

  /// Whether the axis has labels.
  final bool visible;

  /// Whether lines cross the plot at each label.
  final bool gridlines;

  /// The axis title, or empty.
  final String title;

  /// The number format of the labels, or null for the source's.
  final String? format;
}

/// Where the legend goes.
enum ChartLegend {
  /// There is none.
  none,

  /// Above the plot.
  top,

  /// Below the plot.
  bottom,

  /// On the left.
  left,

  /// On the right.
  right,
}

/// A chart read from a DrawingML chart part.
class ChartData {
  /// Creates a chart.
  const ChartData({
    required this.plots,
    required this.categories,
    this.title = '',
    this.legend = ChartLegend.none,
    this.valueAxis = const ChartAxis(),
    this.secondaryAxis = const ChartAxis(),
    this.categoryAxis = const ChartAxis(gridlines: false),
    this.accents = chartDefaultColors,
    this.fontSize,
    this.textColor,
  });

  /// The plots, in painting order.
  final List<ChartPlot> plots;

  /// The category names along the axis, or the slices of a pie.
  final List<String> categories;

  /// The title, or empty.
  final String title;

  /// Where the legend goes.
  final ChartLegend legend;

  /// The axis the values are measured on.
  final ChartAxis valueAxis;

  /// The axis on the right, for plots that use it.
  final ChartAxis secondaryAxis;

  /// The axis of the categories, or of the x values of a scatter chart.
  final ChartAxis categoryAxis;

  /// The theme's colors for slices the file does not color itself.
  final List<Color> accents;

  /// The text size in pixels the file sets for the whole chart, or null.
  final double? fontSize;

  /// The text color the file sets for the whole chart, or null.
  final Color? textColor;

  /// The title and the names in the chart, for search and text extraction.
  String get text => [
    if (title.isNotEmpty) title,
    ...categories.where((name) => name.isNotEmpty),
    for (final plot in plots)
      for (final series in plot.series)
        if (series.name.isNotEmpty) series.name,
  ].join('\n');

  /// Reads the chart part [root], or returns null when it has nothing this
  /// package draws.
  ///
  /// [palette] holds the theme colors by name. [resolve] reads the cells of
  /// a reference such as `Sheet1!$A$2:$A$5`, for workbooks that store a
  /// chart without its values.
  static ChartData? parse(
    XmlNode? root, {
    required Map<String, Color> palette,
    List<ChartCell> Function(String reference)? resolve,
  }) {
    final chart = root?.child('chart');
    final area = chart?.child('plotArea');
    if (chart == null || area == null) {
      return null;
    }
    return _ChartReader(palette, resolve).read(root!, chart, area);
  }
}

/// A cell a chart refers to: its text, and its number when it has one.
typedef ChartCell = ({String text, double? value});

final class _ChartReader {
  _ChartReader(this.palette, this.resolve);

  final Map<String, Color> palette;
  final List<ChartCell> Function(String reference)? resolve;
  List<String> _categories = const [];

  ChartData? read(XmlNode root, XmlNode chart, XmlNode area) {
    final axes = {
      for (final node in area.children)
        if (node.name.endsWith('Ax')) node.value('axId'): node,
    };
    final plots = <ChartPlot>[];
    XmlNode? valueAxis;
    XmlNode? secondaryAxis;
    XmlNode? categoryAxis;
    var seen = 0;
    for (final node in area.children) {
      final kind = _kind(node);
      if (kind == null) {
        continue;
      }
      final own = [for (final id in node.all('axId')) ?axes[id['val']]];
      // A scatter chart has two value axes; the first one is the x axis.
      final value = own.where((axis) => axis.name == 'valAx').lastOrNull;
      final right = valueAxis != null && value != null && value != valueAxis;
      if (right) {
        secondaryAxis = value;
      } else {
        valueAxis ??= value;
        categoryAxis ??= own.where((axis) => axis != value).firstOrNull;
      }
      final series = [
        for (final entry in node.all('ser')) _series(entry, node, kind, seen++),
      ];
      if (series.isEmpty) {
        continue;
      }
      plots.add(
        ChartPlot(
          kind: kind,
          series: series,
          stacking: switch (node.value('grouping')) {
            'stacked' => ChartStacking.stacked,
            'percentStacked' => ChartStacking.percent,
            _ => ChartStacking.none,
          },
          gapWidth: _percent(node.value('gapWidth'), 1.5),
          overlap: _percent(node.value('overlap'), 0),
          holeSize: _percent(node.value('holeSize'), 0.5),
          secondary: right,
        ),
      );
    }
    if (plots.isEmpty) {
      return null;
    }
    final text = root.at(['txPr', 'p', 'pPr', 'defRPr']);
    final size = double.tryParse(text?['sz'] ?? '');
    final first = plots.first;
    final titleNode = chart.child('title');
    // Excel and PowerPoint title a chart of one series with its name.
    final automatic =
        chart.value('autoTitleDeleted') != '1' &&
        plots.length == 1 &&
        first.series.length == 1 &&
        titleNode != null;
    final title = _richText(titleNode);
    return ChartData(
      plots: plots,
      categories: _categories,
      title: title.isEmpty && automatic ? first.series.single.name : title,
      legend: _legend(chart.child('legend')),
      valueAxis: _axis(valueAxis),
      secondaryAxis: _axis(secondaryAxis),
      categoryAxis: _axis(categoryAxis),
      accents: [for (var i = 0; i < chartDefaultColors.length; i++) accent(i)],
      fontSize: size == null ? null : size / chartFontUnit,
      textColor: drawingColor(text?.child('solidFill'), palette),
    );
  }

  ChartKind? _kind(XmlNode node) => switch (node.name) {
    'barChart' || 'bar3DChart' =>
      node.value('barDir') == 'bar' ? ChartKind.bar : ChartKind.column,
    'lineChart' || 'line3DChart' || 'stockChart' => ChartKind.line,
    'areaChart' || 'area3DChart' => ChartKind.area,
    'pieChart' || 'pie3DChart' || 'ofPieChart' => ChartKind.pie,
    'doughnutChart' => ChartKind.doughnut,
    'scatterChart' || 'bubbleChart' => ChartKind.scatter,
    'radarChart' => ChartKind.radar,
    _ => null,
  };

  ChartSeries _series(XmlNode node, XmlNode plot, ChartKind kind, int index) {
    final order = int.tryParse(node.value('idx') ?? '') ?? index;
    final shape = node.child('spPr');
    final line = shape?.child('ln');
    final lineColor = drawingColor(line?.child('solidFill'), palette);
    final fillColor = drawingColor(shape?.child('solidFill'), palette);
    final gradient = drawingColor(
      shape?.at(['gradFill', 'gsLst', 'gs']),
      palette,
    );
    final markerColor = drawingColor(
      node.at(['marker', 'spPr', 'solidFill']),
      palette,
    );
    final lines = kind == ChartKind.line || kind == ChartKind.radar;
    final color =
        (lines
            ? lineColor ?? fillColor
            : kind == ChartKind.scatter
            ? markerColor ?? lineColor ?? fillColor
            : fillColor ?? gradient) ??
        accent(order);
    final xValues = _cells(node.child('xVal'));
    final categories = _cells(node.child('cat'));
    if (_categories.length < categories.length) {
      _categories = [for (final cell in categories) cell.text];
    }
    final symbol = node.at(['marker', 'symbol'])?['val'];
    final width = double.tryParse(line?['w'] ?? '');
    return ChartSeries(
      name: _name(node.child('tx')),
      values: [
        for (final cell in _cells(node.child('val') ?? node.child('yVal')))
          cell.value,
      ],
      xValues: [for (final cell in xValues) cell.value],
      color: color,
      pointColors: {
        for (final point in node.all('dPt'))
          if (int.tryParse(point.value('idx') ?? '') case final int at)
            at: ?drawingColor(point.at(['spPr', 'solidFill']), palette),
      },
      lineWidth: width == null ? null : width / _emusPerPixel,
      showLine:
          line?.child('noFill') == null &&
          (kind != ChartKind.scatter || plot.value('scatterStyle') != 'marker'),
      showMarkers: switch (kind) {
        ChartKind.scatter => symbol != 'none',
        ChartKind.line =>
          symbol == null ? plot.value('marker') == '1' : symbol != 'none',
        ChartKind.radar => symbol != null && symbol != 'none',
        _ => false,
      },
      smooth: node.value('smooth') == '1',
      label: _label(
        node.child('dLbls') ?? plot.child('dLbls'),
        round: kind == ChartKind.pie || kind == ChartKind.doughnut,
      ),
    );
  }

  /// The color of the series or slice numbered [index].
  Color accent(int index) => chartAccent(palette, index);

  ChartLabel _label(XmlNode? node, {required bool round}) {
    if (node == null) {
      return ChartLabel.none;
    }
    bool on(String name) =>
        node.value(name) == '1' ||
        node.all('dLbl').any((label) => label.value(name) == '1');
    if (round && on('showPercent')) {
      return node.value('showCatName') == '1' && node.child('dLbl') == null
          ? ChartLabel.categoryPercent
          : ChartLabel.percent;
    }
    return on('showVal') ? ChartLabel.value : ChartLabel.none;
  }

  String _name(XmlNode? node) {
    if (node == null) {
      return '';
    }
    final literal = node.child('v');
    if (literal != null) {
      return literal.text;
    }
    return _cells(node).map((cell) => cell.text).join(' ');
  }

  /// The points under [holder]: the values saved with the chart or, when
  /// there are none, the cells it refers to.
  List<ChartCell> _cells(XmlNode? holder) {
    if (holder == null) {
      return const [];
    }
    for (final source in holder.children) {
      final cache =
          source.child('numCache') ??
          source.child('strCache') ??
          source.child('multiLvlStrCache') ??
          (source.name.endsWith('Lit') ? source : null);
      final points = cache?.child('lvl') ?? cache;
      final stated = int.tryParse(cache?.value('ptCount') ?? '') ?? 0;
      final count = stated.clamp(0, chartMaxPoints);
      final found = <int, String>{
        for (final point in points?.all('pt') ?? const <XmlNode>[])
          if (int.tryParse(point['idx'] ?? '') case final int at)
            at: point.child('v')?.text ?? '',
      };
      if (found.isNotEmpty) {
        return [
          for (var i = 0; i < count; i++)
            (
              text: _shown(found[i] ?? '', cache?.child('formatCode')?.text),
              value: double.tryParse(found[i] ?? ''),
            ),
        ];
      }
      final reference = source.child('f')?.text;
      final read = resolve;
      if (reference != null && read != null) {
        final cells = read(reference);
        return cells.length > chartMaxPoints
            ? cells.sublist(0, chartMaxPoints)
            : cells;
      }
    }
    return const [];
  }

  ChartAxis _axis(XmlNode? node) {
    if (node == null) {
      return const ChartAxis(gridlines: false);
    }
    final scaling = node.child('scaling');
    final format = node.child('numFmt');
    return ChartAxis(
      min: double.tryParse(scaling?.value('min') ?? ''),
      max: double.tryParse(scaling?.value('max') ?? ''),
      visible:
          node.value('delete') != '1' && node.value('tickLblPos') != 'none',
      gridlines: node.child('majorGridlines') != null,
      title: _richText(node.child('title')),
      format: format?['sourceLinked'] == '1' ? null : format?['formatCode'],
    );
  }
}

/// The color charts give the series or slice numbered [index]: the theme's
/// accents in turn, darker on each further round.
Color chartAccent(Map<String, Color> palette, int index) {
  final count = chartDefaultColors.length;
  final base =
      palette['accent${index % count + 1}'] ??
      chartDefaultColors[index % count];
  final round = index ~/ count;
  return round == 0 ? base : tintedColor(base, round.isOdd ? -0.35 : 0.35);
}

const double _emusPerPixel = 9525;

/// [raw] as its number format shows it, such as a date for a day number.
String _shown(String raw, String? format) {
  final value = num.tryParse(raw);
  return value == null || format == null || format == 'General'
      ? raw
      : xlsxFormatNumber(value, format) ?? raw;
}

double _percent(String? value, double fallback) {
  final number = double.tryParse((value ?? '').replaceAll('%', ''));
  return number == null ? fallback : number / 100;
}

ChartLegend _legend(XmlNode? node) => node == null
    ? ChartLegend.none
    : switch (node.value('legendPos')) {
        't' => ChartLegend.top,
        'b' => ChartLegend.bottom,
        'l' => ChartLegend.left,
        _ => ChartLegend.right,
      };

/// The text of a title element, with its paragraphs on one line.
String _richText(XmlNode? node) {
  final rich = node?.at(['tx', 'rich']);
  if (rich == null) {
    final cached = node?.at(['tx', 'strRef', 'strCache', 'pt', 'v']);
    return cached?.text ?? '';
  }
  return [
    for (final paragraph in rich.all('p'))
      [for (final run in paragraph.descendants('t')) run.text].join(),
  ].where((line) => line.isNotEmpty).join(' ');
}
