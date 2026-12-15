import 'package:document_viewer_plus/src/rendering/drawing/chart_data.dart';
import 'package:document_viewer_plus/src/rendering/pptx/pptx_deck.dart';
import 'package:document_viewer_plus/src/rendering/xlsx/xlsx_workbook.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers.dart';

void main() {
  test('slides keep lists, charts, shapes, tables and diagrams', () {
    final deck = PptxDeck.parse(fixtureBytes('features.pptx'));
    expect(deck.slides.map((slide) => slide.title), [
      'Text, lists and links',
      'Charts',
      'Shapes, groups and pictures',
      'Tables and diagrams',
    ]);
    final [text, charts, shapes, tables] = deck.slides;
    expect(text.text, isNot(contains('Hidden shape')));
    expect(text.shapes.any((shape) => shape.slideLink == 1), isTrue);
    final bullets = [
      for (final shape in text.shapes)
        for (final paragraph
            in shape.body?.paragraphs ?? const <PptxParagraph>[])
          if (paragraph.bullet != null) paragraph.bullet!.text,
    ];
    expect(bullets, ['•', '▪', '1.', '2.', 'a)', 'I.']);
    expect(
      [
        for (final shape in charts.shapes)
          if (shape.chart != null) shape.chart!.plots.single.kind,
      ],
      [ChartKind.column, ChartKind.line, ChartKind.doughnut, ChartKind.bar],
    );
    expect(
      shapes.shapes.where((shape) => shape.imageBytes != null),
      hasLength(2),
    );
    expect(tables.text, contains('Closed for repairs'));
    expect(tables.text, contains('Sail'));
    final table = tables.shapes.firstWhere((shape) => shape.table != null);
    expect(table.table!.rows[2][1].columnSpan, 2);
  });

  test('sheets keep charts, rules, notes, links and frozen panes', () {
    final book = XlsxWorkbook.parse(fixtureBytes('features.xlsx'));
    expect(book.sheets.map((sheet) => sheet.name), ['Sales', 'Formats']);
    final [sales, formats] = book.sheets;
    expect((sales.frozenRows, sales.frozenColumns), (1, 1));
    expect(sales.gridlines, isFalse);
    expect(sales.rows[6][1].extras.note, contains('Best month'));
    expect(sales.rows[1][1].extras.bar, isNotNull);
    expect(sales.rows[1][3].extras.icon, isNotNull);
    expect([
      for (var r = 1; r < 4; r++) sales.rows[r][4].extras.sparkline!.kind,
    ], XlsxSparklineKind.values);
    expect(sales.objects, hasLength(4));
    final chart = sales.shapes
        .expand((shapes) => shapes)
        .firstWhere((shape) => shape.chart != null)
        .chart!;
    expect(chart.categories.first, 'Jan');
    expect(chart.plots.single.series.first.values.first, 12);
    expect(formats.merges.single.right, 5);
    expect(formats.rows[8][0].link, Uri.parse('https://example.com/ports'));
    expect(formats.rows[8][2].sheetLink, 0);
    expect(formats.rows[8][4].text, '-42.50');
  });
}
