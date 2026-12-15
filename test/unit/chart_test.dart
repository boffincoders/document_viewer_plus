import 'dart:ui';

import 'package:document_viewer_plus/src/rendering/drawing/chart_data.dart';
import 'package:document_viewer_plus/src/rendering/drawing/chart_painter.dart';
import 'package:document_viewer_plus/src/rendering/ooxml/xml_tree.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers.dart';

const _palette = {'accent1': Color(0xFF112233), 'tx1': Color(0xFF000000)};

String _cache(List<Object?> values, {String kind = 'num', String? format}) =>
    '<c:${kind}Ref><c:f>Data!A1</c:f><c:${kind}Cache>'
    '${format == null ? '' : '<c:formatCode>$format</c:formatCode>'}'
    '<c:ptCount val="${values.length}"/>'
    '${[for (final (i, value) in values.indexed)
      if (value != null) '<c:pt idx="$i"><c:v>$value</c:v></c:pt>'].join()}'
    '</c:${kind}Cache></c:${kind}Ref>';

String _series(
  int index,
  List<num?> values, {
  String? color,
  String extra = '',
  String tag = 'val',
  List<num>? x,
}) =>
    '<c:ser><c:idx val="$index"/>'
    '<c:tx>${_cache(['Series $index'], kind: 'str')}</c:tx>'
    '${color == null ? '' : '<c:spPr><a:solidFill><a:srgbClr val="$color"/></a:solidFill></c:spPr>'}'
    '$extra'
    '${x == null ? '<c:cat>${_cache(['North', 'South', 'East'], kind: 'str')}</c:cat>' : '<c:xVal>${_cache(x)}</c:xVal>'}'
    '<c:$tag>${_cache(values)}</c:$tag></c:ser>';

const _axes =
    '<c:catAx><c:axId val="1"/><c:title><c:tx><c:rich><a:p><a:r><a:t>Region'
    '</a:t></a:r></a:p></c:rich></c:tx></c:title></c:catAx>'
    '<c:valAx><c:axId val="2"/><c:majorGridlines/><c:numFmt formatCode="0%" '
    'sourceLinked="0"/><c:title><c:tx><c:rich><a:p><a:r><a:t>Share</a:t></a:r>'
    '</a:p></c:rich></c:tx></c:title></c:valAx>';

ChartData? _parse(
  String plots, {
  String legend = 'b',
  String axes = _axes,
  String title = 'Rainfall',
  String root = '',
  List<ChartCell> Function(String reference)? resolve,
}) => ChartData.parse(
  parseXmlTree(
    '<c:chartSpace xmlns:c="c" xmlns:a="a"><c:chart>'
    '${title.isEmpty ? '' : '<c:title><c:tx><c:rich><a:p><a:r><a:t>$title</a:t></a:r></a:p></c:rich></c:tx></c:title>'}'
    '<c:plotArea>$plots$axes</c:plotArea>'
    '${legend.isEmpty ? '' : '<c:legend><c:legendPos val="$legend"/></c:legend>'}'
    '</c:chart>$root</c:chartSpace>',
  ),
  palette: _palette,
  resolve: resolve,
);

const _ids = '<c:axId val="1"/><c:axId val="2"/>';

void main() {
  group('reading a chart', () {
    test('keeps series, categories, title, legend and axes', () {
      final chart = _parse(
        '<c:barChart><c:barDir val="col"/><c:grouping val="stacked"/>'
        '${_series(0, [4, 7, null], color: 'C00000')}${_series(1, [1, 2, 3])}'
        '<c:gapWidth val="50"/><c:overlap val="100"/>$_ids</c:barChart>',
        root:
            '<c:txPr><a:p><a:pPr><a:defRPr sz="1500"><a:solidFill>'
            '<a:schemeClr val="tx1"/></a:solidFill></a:defRPr></a:pPr></a:p></c:txPr>',
      )!;
      final plot = chart.plots.single;
      expect(plot.kind, ChartKind.column);
      expect(plot.stacking, ChartStacking.stacked);
      expect(plot.gapWidth, 0.5);
      expect(plot.overlap, 1);
      expect(plot.series.first.values, [4, 7, null]);
      expect(plot.series.first.color, const Color(0xFFC00000));
      expect(chart.categories, ['North', 'South', 'East']);
      expect(chart.legend, ChartLegend.bottom);
      expect(chart.valueAxis.format, '0%');
      expect(chart.valueAxis.title, 'Share');
      expect(chart.categoryAxis.title, 'Region');
      expect(chart.fontSize, 20);
      expect(chart.textColor, const Color(0xFF000000));
      expect(chart.text, 'Rainfall\nNorth\nSouth\nEast\nSeries 0\nSeries 1');
    });

    test('tells the kinds of charts apart', () {
      const kinds = {
        'barChart': ChartKind.column,
        'lineChart': ChartKind.line,
        'areaChart': ChartKind.area,
        'pieChart': ChartKind.pie,
        'doughnutChart': ChartKind.doughnut,
        'radarChart': ChartKind.radar,
      };
      for (final MapEntry(:key, :value) in kinds.entries) {
        final chart = _parse('<c:$key>${_series(0, [1, 2, 3])}$_ids</c:$key>');
        expect(chart!.plots.single.kind, value, reason: key);
      }
      final bar = _parse(
        '<c:barChart><c:barDir val="bar"/>${_series(0, [1])}</c:barChart>',
      );
      expect(bar!.plots.single.kind, ChartKind.bar);
    });

    test('a chart without its values reads them from the sheet', () {
      final chart = _parse(
        '<c:lineChart><c:ser><c:idx val="0"/>'
        '<c:val><c:numRef><c:f>Data!B2:B3</c:f></c:numRef></c:val></c:ser>'
        '$_ids</c:lineChart>',
        resolve: (reference) {
          expect(reference, 'Data!B2:B3');
          return [(text: '5', value: 5), (text: '8', value: 8)];
        },
      )!;
      expect(chart.plots.single.series.single.values, [5, 8]);
      expect(chart.plots.single.series.single.color, const Color(0xFF112233));
    });

    test('a second value axis goes on the right', () {
      final chart = _parse(
        '<c:barChart>${_series(0, [1, 2, 3])}$_ids</c:barChart>'
        '<c:lineChart>${_series(1, [100, 200, 300])}'
        '<c:axId val="3"/><c:axId val="4"/></c:lineChart>',
        axes:
            '$_axes<c:catAx><c:axId val="3"/></c:catAx><c:valAx>'
            '<c:axId val="4"/><c:scaling><c:max val="400"/><c:min val="50"/>'
            '</c:scaling><c:delete val="1"/></c:valAx>',
      )!;
      expect(chart.plots.map((plot) => plot.secondary), [false, true]);
      expect(chart.secondaryAxis.min, 50);
      expect(chart.secondaryAxis.max, 400);
      expect(chart.secondaryAxis.visible, isFalse);
    });

    test('one unnamed series gives the chart its title', () {
      final chart = ChartData.parse(
        parseXmlTree(
          '<c:chartSpace><c:chart><c:title/><c:plotArea><c:pieChart>'
          '${_series(0, [3, 4])}<c:dLbls><c:showPercent val="1"/>'
          '<c:showCatName val="1"/></c:dLbls></c:pieChart></c:plotArea>'
          '</c:chart></c:chartSpace>',
        ),
        palette: const {},
      )!;
      expect(chart.title, 'Series 0');
      expect(
        chart.plots.single.series.single.label,
        ChartLabel.categoryPercent,
      );
    });

    test('dates in the categories are written as dates', () {
      final chart = _parse(
        '<c:lineChart><c:ser><c:cat>${_cache([45000], format: 'yyyy-mm-dd')}'
        '</c:cat><c:val>${_cache([1])}</c:val></c:ser></c:lineChart>',
      )!;
      expect(chart.categories, ['2023-03-15']);
    });

    test('nothing to draw gives null', () {
      expect(ChartData.parse(null, palette: const {}), isNull);
      expect(_parse('<c:surfaceChart/>'), isNull);
      expect(_parse('<c:barChart/>'), isNull);
    });

    test('colors repeat darker after the sixth series', () {
      expect(chartAccent(const {}, 6), isNot(chartAccent(const {}, 0)));
      expect(chartAccent(_palette, 0), const Color(0xFF112233));
    });
  });

  test('axis scales use round numbers', () {
    expect(chartScale(12, 87, fromZero: true), (min: 0, max: 100, step: 20));
    expect(chartScale(95, 100, fromZero: false).min, greaterThan(0));
    expect(chartScale(0, 0, fromZero: true).max, greaterThan(0));
    expect(chartScale(0, 10, fromZero: true, min: 5, max: 9), (
      min: 5,
      max: 9,
      step: 1,
    ));
    expect(chartScale(0, 10, fromZero: true, min: 20).max, greaterThan(20));
    final empty = chartScale(double.infinity, -double.infinity, fromZero: true);
    expect(empty.min.isFinite && empty.max.isFinite, isTrue);
  });

  group('painting', () {
    Future<Set<int>> colors(ChartData chart, {double scale = 1}) =>
        paintedColors(
          const Size(420, 300),
          (canvas) => paintChart(
            canvas,
            const Rect.fromLTWH(0, 0, 420, 300),
            chart,
            scale: scale,
          ),
        );
    const label = '<c:dLbls><c:showVal val="1"/></c:dLbls>';
    const marker = '<c:marker><c:symbol val="circle"/></c:marker>';
    final charts = {
      'columns':
          '<c:barChart>${_series(0, [4, -7, null], color: 'C00001', extra: label)}'
          '${_series(1, [1, 2, 3], color: '00C001')}$_ids</c:barChart>',
      'stacked bars':
          '<c:barChart><c:barDir val="bar"/><c:grouping val="stacked"/>'
          '${_series(0, [4, 7, 2], color: 'C00001', extra: label)}'
          '${_series(1, [1, 2, 3], color: '00C001')}<c:overlap val="100"/>$_ids</c:barChart>',
      'percent columns':
          '<c:barChart><c:grouping val="percentStacked"/>'
          '${_series(0, [4, 7, 2], color: 'C00001')}'
          '${_series(1, [1, 2, 3], color: '00C001')}$_ids</c:barChart>',
      'areas':
          '<c:areaChart><c:grouping val="stacked"/>'
          '${_series(0, [4, 7, 2], color: 'C00001')}'
          '${_series(1, [1, 2, 3], color: '00C001')}$_ids</c:areaChart>',
      'smooth lines':
          '<c:lineChart>'
          '${_series(0, [4, 7, 2], color: 'C00001', extra: '$marker$label<c:smooth val="1"/>')}'
          '${_series(1, [1, null, 3], color: '00C001', extra: marker)}$_ids</c:lineChart>',
      'radar':
          '<c:radarChart>'
          '${_series(0, [4, 7, 2], color: 'C00001', extra: marker)}'
          '${_series(1, [1, 2, 3], color: '00C001', extra: marker)}$_ids</c:radarChart>',
      'scatter':
          '<c:scatterChart>'
          '${_series(0, [4, 7, 2], color: 'C00001', tag: 'yVal', x: [1, 2, 4], extra: marker)}'
          '${_series(1, [1, 2, 3], color: '00C001', tag: 'yVal', x: [1, 2, 4], extra: marker)}$_ids</c:scatterChart>',
    };
    for (final MapEntry(:key, :value) in charts.entries) {
      for (final legend in ['t', 'b', 'l', 'r']) {
        test('$key with the legend at $legend', () async {
          final painted = await colors(_parse(value, legend: legend)!);
          expect(painted, containsAll([0xFFC00001, 0xFF00C001]));
        });
      }
    }

    for (final kind in ['pieChart', 'doughnutChart']) {
      for (final show in ['showPercent', 'showVal', 'showCatName']) {
        test('$kind with $show', () async {
          final chart = _parse(
            '<c:$kind>'
            '${_series(0, [4, 7, 2], extra: '<c:dPt><c:idx val="0"/><c:spPr>'
                '<a:solidFill><a:srgbClr val="C00001"/></a:solidFill></c:spPr>'
                '</c:dPt><c:dLbls><c:$show val="1"/><c:showPercent val="1"/></c:dLbls>')}'
            '<c:holeSize val="60"/></c:$kind>',
          )!;
          expect(await colors(chart), contains(0xFFC00001));
        });
      }
    }

    test('two axes, and text that grows with the page', () async {
      final chart = _parse(
        '<c:barChart>${_series(0, [1, 2, 3], color: 'C00001')}$_ids</c:barChart>'
        '<c:lineChart>${_series(1, [100, 200, 300], extra: '<c:spPr><a:ln w="38100">'
            '<a:solidFill><a:srgbClr val="00C001"/></a:solidFill></a:ln></c:spPr>')}'
        '<c:axId val="3"/><c:axId val="4"/></c:lineChart>',
        axes:
            '$_axes<c:catAx><c:axId val="3"/></c:catAx><c:valAx>'
            '<c:axId val="4"/></c:valAx>',
      )!;
      expect(
        await colors(chart, scale: 2),
        containsAll([0xFFC00001, 0xFF00C001]),
      );
    });

    test('space too small for a chart paints nothing', () async {
      final chart = _parse(
        '<c:barChart>${_series(0, [1], color: 'C00001')}$_ids</c:barChart>',
      )!;
      final painted = await paintedColors(
        const Size(10, 10),
        (canvas) => paintChart(canvas, Rect.zero, chart),
      );
      expect(painted, isNot(contains(0xFFC00001)));
    });
  });
}
