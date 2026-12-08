import 'package:document_viewer_plus/src/rendering/xlsx/xlsx_number_format.dart';
import 'package:document_viewer_plus/src/rendering/xlsx/xlsx_workbook.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers.dart';

void main() {
  group('XLSX number formats', () {
    String? format(num value, String code, {bool date1904 = false}) =>
        xlsxFormatNumber(value, code, date1904: date1904);

    test('the workbook shows cells as Excel does', () {
      final sheet = XlsxWorkbook.parse(fixtureBytes('formats.xlsx'))
          .sheets
          .first;
      expect(sheet.rows.first.map((cell) => cell.text), [
        '01/01/17',
        '100.00',
        '€1,234.50',
        '11:00',
        '10.00%',
        '1,234,567',
        '(1,234.50)',
        '2-Jan-17',
        '0.3',
      ]);
      // Text keeps its value whatever the cell's number format.
      expect(sheet.rows[1].first.text, 'Due');
      expect(sheet.text, contains('€1,234.50'));
    });

    test('built-in formats', () {
      expect(xlsxBuiltInFormat(0), 'General');
      expect(xlsxBuiltInFormat(14), 'm/d/yyyy');
      expect(xlsxBuiltInFormat(164), isNull);
    });

    test('General, text and fractions fall back to the plain number', () {
      expect(format(1.5, 'General'), isNull);
      expect(format(1.5, '@'), isNull);
      expect(format(1.5, '# ?/?'), isNull);
      expect(format(double.nan, '0.00'), isNull);
    });

    test('decimals, thousands and rounding', () {
      expect(format(3.14159, '0.00'), '3.14');
      expect(format(2.5, '0'), '3');
      expect(format(1234567.891, '#,##0.00'), '1,234,567.89');
      expect(format(0.5, '#.##'), '.5');
      expect(format(7, '000'), '007');
      expect(format(1234567, '#,##0,'), '1,235');
      expect(format(-3.5, '0.0'), '-3.5');
    });

    test('sections for negatives and zero', () {
      expect(format(-1234.5, '#,##0.00;(#,##0.00)'), '(1,234.50)');
      expect(format(0, '0.00;-0.00;"zero"'), 'zero');
      expect(format(5, '0.00;-0.00;"zero"'), '5.00');
      expect(format(-5, '0;[Red]-0'), '-5');
    });

    test('percent, currency and accounting', () {
      expect(format(0.256, '0%'), '26%');
      expect(format(0.1234, '0.00%'), '12.34%');
      expect(format(1234.5, r'$#,##0.00_);($#,##0.00)'), r'$1,234.50 ');
      expect(format(-1234.5, r'$#,##0.00_);($#,##0.00)'), r'($1,234.50)');
      expect(format(99.5, '[\$€-407] #,##0.00'), '€ 99.50');
      expect(format(12, r'#,##0.00 \€'), '12.00 €');
      expect(
        format(
          0,
          r'_("$"* #,##0.00_);_("$"* \(#,##0.00\);_("$"* "-"??_);_(@_)',
        ),
        r' $- ',
      );
    });

    test('scientific notation', () {
      expect(format(12345, '0.00E+00'), '1.23E+04');
      expect(format(0.000123, '0.0E+0'), '1.2E-4');
      expect(format(9.999, '0.00E+00'), '1.00E+01');
      expect(format(0, '0.00E+00'), '0.00E+00');
    });

    test('dates', () {
      expect(format(42736, 'mm/dd/yy'), '01/01/17');
      expect(format(42736, 'm/d/yyyy'), '1/1/2017');
      expect(format(42736, 'dddd, mmmm d, yyyy'), 'Sunday, January 1, 2017');
      expect(format(42736, 'ddd d mmm'), 'Sun 1 Jan');
      expect(format(42736, 'mmmmm'), 'J');
      expect(format(1, 'yyyy-mm-dd'), '1900-01-01');
      expect(format(59, 'yyyy-mm-dd'), '1900-02-28');
      expect(format(60, 'yyyy-mm-dd'), '1900-02-29');
      expect(format(61, 'yyyy-mm-dd'), '1900-03-01');
      expect(format(0, 'yyyy-mm-dd', date1904: true), '1904-01-01');
      expect(format(-1, 'yyyy-mm-dd'), isNull);
    });

    test('times', () {
      expect(format(0.75, 'h:mm'), '18:00');
      expect(format(0.75, 'h:mm AM/PM'), '6:00 PM');
      expect(format(0, 'h:mm AM/PM'), '12:00 AM');
      expect(format(0.5, 'hh:mm a/p'), '12:00 P');
      expect(format(0.5 / 24, 'h:mm:ss'), '0:30:00');
      expect(format(1.25, '[h]:mm'), '30:00');
      expect(format(0.0006, 'mm:ss.0'), '00:51.8');
      expect(format(42736.75, 'm/d/yyyy h:mm'), '1/1/2017 18:00');
      // Rounds to the nearest second instead of showing 10:59.
      expect(format(0.4583333, 'h:mm'), '11:00');
      expect(format(1 / 24 / 60 * 90, '[mm]:ss'), '90:00');
      expect(format(1 / 24 / 60 / 60 * 75, '[ss]'), '75');
    });
  });
}
