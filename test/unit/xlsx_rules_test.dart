import 'package:document_viewer_plus/src/rendering/ooxml/xml_tree.dart';
import 'package:document_viewer_plus/src/rendering/xlsx/xlsx_conditional.dart';
import 'package:document_viewer_plus/src/rendering/xlsx/xlsx_formula.dart';
import 'package:document_viewer_plus/src/rendering/xlsx/xlsx_model.dart';
import 'package:document_viewer_plus/src/rendering/xlsx/xlsx_reference.dart';
import 'package:document_viewer_plus/src/rendering/xlsx/xlsx_styles.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

const List<List<Object?>> _grid = [
  [1.0, 'yes', true],
  [2.0, 'No', null],
  [3.0, 'yes', '#N/A'],
  [4.0, ' pad ', -2.5],
];

Object? _at(String? sheet, int row, int column) => sheet == 'Other'
    ? 99.0
    : row < _grid.length && column < _grid[row].length
    ? _grid[row][column]
    : null;

Object? _eval(String formula, {int rows = 0, int columns = 0}) =>
    xlsxEvaluate(formula, _at, rows: rows, columns: columns, row: rows);

final _styles = XlsxStyles.read(
  parseXmlTree(
    '<styleSheet><dxfs><dxf><fill><patternFill>'
    '<bgColor rgb="FFFFC7CE"/></patternFill></fill></dxf></dxfs></styleSheet>',
  ),
  const {},
);

const _hit = Color(0xFFFFC7CE);

XlsxConditionalFormats _rules(String rules, {String range = 'A1:A4'}) =>
    XlsxConditionalFormats(
      parseXmlTree(
        '<worksheet><conditionalFormatting sqref="$range">$rules'
        '</conditionalFormatting></worksheet>',
      )!,
      _styles,
      _at,
      rowCount: 4,
      columnCount: 3,
    );

/// The rows of [column] that the one rule with [attributes] fills.
List<int> _hits(String attributes, {String formulas = '', int column = 0}) {
  final letter = xlsxColumnName(column);
  final rules = _rules(
    '<cfRule priority="1" dxfId="0" $attributes>$formulas</cfRule>',
    range: '${letter}1:${letter}4',
  );
  return [
    for (var row = 0; row < 4; row++)
      if (rules.at(row, column)?.style.fill == _hit) row,
  ];
}

void main() {
  group('references', () {
    test('cells, ranges, columns and rows', () {
      expect(xlsxCellRef(r'$AB$12'), (row: 11, column: 27));
      expect(xlsxCellRef('A0'), isNull);
      expect(xlsxRange('C3:A1'), (top: 0, left: 0, bottom: 2, right: 2));
      expect(xlsxRange('B:C')!.left, 1);
      expect(xlsxRange('2:3')!.top, 1);
      expect(xlsxRange('A1:B2:C3'), isNull);
      expect(xlsxRange('nope!'), isNull);
      expect(xlsxRanges('A1 B2:B3 ?'), hasLength(2));
      expect(xlsxRanges(null), isEmpty);
    });

    test('sheet names may be quoted', () {
      expect(xlsxReference("'Bob''s data'!A1")!.sheet, "Bob's data");
      expect(xlsxReference('Data!A1:B2')!.range.right, 1);
      expect(xlsxReference('A1')!.sheet, isNull);
      expect(xlsxReference('Data!oops'), isNull);
    });

    test('column names', () {
      expect([0, 25, 26, 701, 702].map(xlsxColumnName), [
        'A',
        'Z',
        'AA',
        'ZZ',
        'AAA',
      ]);
    });
  });

  group('formulas', () {
    const results = <String, Object?>{
      '1+2*3': 7.0,
      '=(1+2)*3': 9.0,
      '-2+10/4': 0.5,
      '+5%': 0.05,
      '"a"&"b"&1': 'ab1',
      '"say ""hi"""': 'say "hi"',
      'A1<A2': true,
      'A1>=A2': false,
      'A1<>A2': true,
      'A2<=2': true,
      'B1="YES"': true,
      'C2=0': true,
      'TRUE()': true,
      'FALSE': false,
      'AND(A1=1,B1="yes")': true,
      'OR(A1=2,A2=2)': true,
      'NOT(A1=1)': false,
      'IF(A1>1,"big","small")': 'small',
      'IF(A1>1,"big")': false,
      'ISBLANK(C2)': true,
      'ISNUMBER(A1)': true,
      'ISTEXT(B1)': true,
      'ISERROR(C3)': true,
      'ISEVEN(A2)': true,
      'ISODD(A2)': false,
      'LEN(B1)': 3.0,
      'LEFT(B1)': 'y',
      'RIGHT(B1,2)': 'es',
      'UPPER(B1)': 'YES',
      'LOWER(B2)': 'no',
      'TRIM(B4)': 'pad',
      'ABS(C4)': 2.5,
      'MOD(-1,3)': 2.0,
      'ROW()': 1.0,
      'COLUMN()': 1.0,
      'SUM(A1:A4)': 10.0,
      'COUNT(A1:B4)': 4.0,
      'COUNTA(C1:C4)': 3.0,
      'COUNTIF(B1:B4,"yes")': 2.0,
      'MAX(A1:A4)': 4.0,
      'MIN(A1:A4)': 1.0,
      'AVERAGE(A1:A4)': 2.5,
      'Other!A1': 99.0,
    };
    for (final MapEntry(:key, :value) in results.entries) {
      test(key, () => expect(_eval(key), value));
    }

    test('anything not understood gives null', () {
      for (final formula in [
        'TODAY()', '1/0', 'MOD(1,0)', '(1', '1 2', 'A1:XFD1048576', //
        'B1+1', 'NAME', 'MAX(B1:B4)', 'AND("x")', '#', '', 'LEFT()', 'ROW(A1)',
      ]) {
        expect(_eval(formula), isNull, reason: formula);
      }
    });

    test('relative references move with the cell', () {
      expect(_eval('A1', rows: 2), 3.0);
      expect(_eval(r'A$1', rows: 2), 1.0);
      expect(_eval('A1', columns: 1), 'yes');
      expect(_eval(r'$A1', columns: 1), 1.0);
      expect(_eval('A1', rows: -1), isNull);
    });

    test('values order as numbers, text, then true and false', () {
      expect(xlsxCompare(5.0, 'a'), lessThan(0));
      expect(xlsxCompare('a', true), lessThan(0));
      expect(xlsxCompare(false, true), lessThan(0));
      expect(xlsxCompare(null, ''), 0);
    });
  });

  group('conditional formats', () {
    String f(String text) => '<formula>$text</formula>';

    test('compare the cell', () {
      List<int> cell(String operator, [String formulas = '']) => _hits(
        'type="cellIs" operator="$operator"',
        formulas: formulas.isEmpty ? f('2') : formulas,
      );
      expect(cell('lessThan'), [0]);
      expect(cell('lessThanOrEqual'), [0, 1]);
      expect(cell('greaterThan'), [2, 3]);
      expect(cell('greaterThanOrEqual'), [1, 2, 3]);
      expect(cell('equal'), [1]);
      expect(cell('notEqual'), [0, 2, 3]);
      expect(cell('between', f('2') + f('3')), [1, 2]);
      expect(cell('notBetween', f('2') + f('3')), [0, 3]);
    });

    test('look for text, blanks and errors', () {
      expect(_hits('type="containsText" text="E"', column: 1), [0, 2]);
      expect(_hits('type="notContainsText" text="e"', column: 1), [1, 3]);
      expect(_hits('type="beginsWith" text="n"', column: 1), [1]);
      expect(_hits('type="endsWith" text="s"', column: 1), [0, 2]);
      expect(_hits('type="containsBlanks"', column: 2), [1]);
      expect(_hits('type="notContainsBlanks"', column: 2), [0, 2, 3]);
      expect(_hits('type="containsErrors"', column: 2), [2]);
      expect(_hits('type="notContainsErrors"', column: 2), [0, 1, 3]);
    });

    test('rank, average and repeated values', () {
      expect(_hits('type="top10" rank="1"'), [3]);
      expect(_hits('type="top10" rank="2" bottom="1"'), [0, 1]);
      expect(_hits('type="top10" rank="50" percent="1"'), [2, 3]);
      expect(_hits('type="aboveAverage"'), [2, 3]);
      expect(_hits('type="aboveAverage" aboveAverage="0"'), [0, 1]);
      expect(_hits('type="duplicateValues"', column: 1), [0, 2]);
      expect(_hits('type="uniqueValues"', column: 1), [1, 3]);
    });

    test('a formula moves down the range', () {
      expect(_hits('type="expression"', formulas: f('MOD(A1,2)=0')), [1, 3]);
      expect(_hits('type="expression"', formulas: f('A1-1')), [1, 2, 3]);
      expect(_hits('type="timePeriod"'), isEmpty);
    });

    test('a rule that stops keeps later rules away', () {
      final rules = _rules(
        '<cfRule type="cellIs" operator="equal" priority="1" stopIfTrue="1">'
        '${f('1')}</cfRule>'
        '<cfRule type="expression" priority="2" dxfId="0">${f('TRUE')}</cfRule>',
      );
      expect(rules.at(0, 0)!.style.fill, isNull);
      expect(rules.at(1, 0)!.style.fill, _hit);
    });

    test('color scales blend between their limits', () {
      final rules = _rules(
        '<cfRule type="colorScale" priority="1"><colorScale>'
        '<cfvo type="min"/><cfvo type="percentile" val="50"/><cfvo type="max"/>'
        '<color rgb="FFFF0000"/><color rgb="FFFFFFFF"/><color rgb="FF0000FF"/>'
        '</colorScale></cfRule>',
      );
      expect(rules.at(0, 0)!.style.fill, const Color(0xFFFF0000));
      expect(rules.at(3, 0)!.style.fill, const Color(0xFF0000FF));
      expect(rules.at(1, 0)!.style.fill!.r, greaterThan(0.9));
    });

    test('data bars grow with the value and turn at zero', () {
      const bar =
          '<cfRule type="dataBar" priority="1"><dataBar showValue="0">'
          '<cfvo type="min"/><cfvo type="max"/><color rgb="FF638EC6"/>'
          '</dataBar></cfRule>';
      final up = _rules(bar);
      expect(up.at(0, 0)!.extras.bar!.to, closeTo(0.1, 0.001));
      expect(up.at(3, 0)!.extras.bar!.to, closeTo(0.9, 0.001));
      expect(up.at(0, 0)!.extras.hideText, isTrue);
      final both = _rules(bar, range: 'A1:C4');
      final negative = both.at(3, 2)!.extras.bar!;
      expect(negative.from, 0);
      expect(negative.to, greaterThan(0));
      expect(negative.color, isNot(both.at(3, 0)!.extras.bar!.color));
    });

    test('icon sets pick a picture by limit', () {
      XlsxIcon icon(String name, int row, [String more = '']) => _rules(
        '<cfRule type="iconSet" priority="1"><iconSet iconSet="$name" $more>'
        '<cfvo type="percent" val="0"/><cfvo type="percent" val="33"/>'
        '<cfvo type="percent" val="67"/></iconSet></cfRule>',
      ).at(row, 0)!.extras.icon!;
      expect(icon('3Arrows', 0).level, 0);
      expect(icon('3Arrows', 3).level, 1);
      expect(icon('3Arrows', 3, 'reverse="1"').level, 0);
      expect(icon('3Arrows', 0).kind, XlsxIconKind.arrow);
      expect(icon('3Flags', 0).kind, XlsxIconKind.flag);
      expect(icon('3Symbols', 0).kind, XlsxIconKind.symbol);
      expect(icon('4Rating', 0).kind, XlsxIconKind.rating);
      expect(icon('5Quarters', 0).kind, XlsxIconKind.quarter);
      expect(icon('3Triangles', 0).kind, XlsxIconKind.triangle);
      expect(icon('3TrafficLights1', 0).kind, XlsxIconKind.circle);
      expect(icon('3ArrowsGray', 0).color, icon('3ArrowsGray', 3).color);
    });
  });
}
