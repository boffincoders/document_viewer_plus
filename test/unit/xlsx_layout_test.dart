import 'package:document_viewer_plus/src/rendering/xlsx/xlsx_layout.dart';
import 'package:document_viewer_plus/src/rendering/xlsx/xlsx_workbook.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers.dart';

XlsxSheet _layoutSheet() =>
    XlsxWorkbook.parse(fixtureBytes('formats.xlsx')).sheets[1];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('XLSX sizes', () {
    test('column widths and row heights come from the file', () {
      final sheet = _layoutSheet();
      expect(sheet.name, 'Layout');
      expect(sheet.columnWidth(0), 215); // 30.71 characters
      expect(sheet.columnWidth(1), 35); // 5 characters
      expect(sheet.columnWidth(2), xlsxDefaultColumnWidth);
      expect(sheet.columnWidth(3), 0); // hidden
      expect(sheet.columnWidth(9), xlsxDefaultColumnWidth);
      expect(sheet.rowHeight(0), isNull);
      expect(sheet.rowHeight(1), 40);
      expect(sheet.rowHeight(2), 0); // hidden
      expect(sheet.defaultRowHeight, xlsxDefaultRowHeight);
    });

    test('cells keep wrap, alignment and whether they are numbers', () {
      final rows = _layoutSheet().rows;
      expect(rows[0][1].numeric, isTrue);
      expect(rows[0][0].numeric, isFalse);
      expect(rows[1][0].style.verticalAlign, XlsxVerticalAlign.top);
      expect(rows[0][0].style.verticalAlign, XlsxVerticalAlign.bottom);
      expect(rows[4][2].style.wrap, isTrue);
      expect(rows[5][2].style.align, TextAlign.right);
    });

    test('a file without sizes uses the defaults', () {
      final sheet = XlsxWorkbook.parse(fixtureBytes('sample.xlsx')).sheets[0];
      expect(sheet.columnWidths, isEmpty);
      expect(sheet.columnWidth(0), xlsxDefaultColumnWidth);
      expect(XlsxLayout(sheet).rowHeight(0), xlsxCellHeight);
    });
  });

  group('XLSX layout', () {
    test('positions follow the widths and heights', () {
      final layout = XlsxLayout(_layoutSheet());
      const scale = xlsxCellWidth / xlsxDefaultColumnWidth;
      expect(layout.columnWidth(0), closeTo(215 * scale, 0.001));
      expect(layout.columnLeft(1), closeTo(215 * scale, 0.001));
      expect(layout.columnWidth(3), 0);
      expect(layout.rowHeight(0), xlsxCellHeight);
      expect(
        layout.rowHeight(1),
        closeTo(40 * xlsxCellHeight / xlsxDefaultRowHeight, 0.001),
      );
      expect(layout.rowHeight(2), 0);
      expect(layout.rowAt(0), 0);
      expect(layout.rowAt(layout.rowTop(3) + 1), 3);
      expect(layout.rowAt(-5), 0);
      expect(layout.rowAt(1e9), 5);
      expect(layout.columnAt(layout.columnLeft(2) + 1), 2);
      expect(layout.width, layout.columnLeft(layout.columnCount));
    });

    test('wrapped text makes its row taller', () {
      final layout = XlsxLayout(_layoutSheet());
      expect(layout.rowHeight(4), greaterThan(xlsxCellHeight * 2));
    });

    test('long text runs into empty cells until a value', () {
      final layout = XlsxLayout(_layoutSheet());
      // B4 runs over C4, the hidden D4 and E4, then stops at F4.
      expect(layout.ownerOf(3, 1), 1);
      expect(layout.ownerOf(3, 2), 1);
      expect(layout.ownerOf(3, 4), 1);
      expect(layout.ownerOf(3, 5), 5);
      expect(layout.spanOf(3, 1), (1, 5));
      // Short text and numbers stay in their cell.
      expect(layout.spanOf(0, 0), (0, 1));
      expect(layout.spanOf(0, 1), (1, 2));
      expect(layout.ownerOf(0, 2), -1);
      // Wrapped text never runs over.
      expect(layout.spanOf(4, 2), (2, 3));
    });

    test('right-aligned text runs to the left', () {
      final layout = XlsxLayout(_layoutSheet());
      expect(layout.ownerOf(5, 1), 2);
      expect(layout.spanOf(5, 2).$2, 3);
      expect(layout.spanOf(5, 2).$1, lessThan(2));
    });

    test('centered text grows on both sides', () {
      const style = XlsxCellStyle(align: TextAlign.center);
      const cell = XlsxCell(
        text: 'A centered heading that is long',
        start: 0,
        end: 31,
        style: style,
      );
      const sheet = XlsxSheet(
        name: 'Center',
        rows: [
          [XlsxCell.empty, XlsxCell.empty, cell],
        ],
        text: '',
        columnWidths: [64, 64, 64, 64, 64],
      );
      final layout = XlsxLayout(sheet);
      final (start, end) = layout.spanOf(0, 2);
      expect(start, lessThan(2));
      expect(end, greaterThan(3));
    });

    test('text in the last column runs past the used columns', () {
      const cell = XlsxCell(
        text: 'A note at the end of the row that is long',
        start: 0,
        end: 41,
      );
      const sheet = XlsxSheet(
        name: 'Notes',
        rows: [
          [XlsxCell(text: '1', start: 0, end: 1, numeric: true), cell],
        ],
        text: '',
      );
      final layout = XlsxLayout(sheet);
      expect(sheet.columnCount, 2);
      expect(layout.columnCount, greaterThan(2));
      expect(layout.spanOf(0, 1).$2, layout.columnCount);
    });

    test('the longest last text decides how far the columns go', () {
      int columnsOf(List<String> texts) => XlsxLayout(
        XlsxSheet(
          name: 'Notes',
          rows: [
            for (final text in texts)
              [XlsxCell(text: text, start: 0, end: text.length)],
          ],
          text: '',
        ),
      ).columnCount;
      final long = 'long ' * 20;
      final longer = 'longer ' * 40;
      final most = columnsOf([longer]);
      expect(columnsOf(['a']), 1);
      expect(columnsOf([long]), inExclusiveRange(1, most));
      expect(columnsOf(['a', long, longer, long, 'a']), most);
      expect(columnsOf([longer, long]), most);
      // Letters that join are measured as a whole.
      expect(columnsOf(['\u0633\u0644\u0627\u0645 ' * 20]), greaterThan(1));
    });

    test('paper breaks keep whole columns and rows per page', () {
      final layout = XlsxLayout(_layoutSheet());
      final first = layout.columnWidth(0);
      final breaks = xlsxPaperBreaks(layout, first + 1, layout.rowHeight(0));
      expect(breaks.columns.first, 0);
      expect(breaks.columns[1], 1);
      expect(breaks.rows.first, 0);
      // A row taller than the page still gets a page of its own.
      expect(breaks.rows, contains(1));
    });
  });
}
