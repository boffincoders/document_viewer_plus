import 'dart:math' as math;

import 'package:flutter/painting.dart' show TextAlign;

import '../../models/document_exception.dart';
import '../xlsx/xlsx_workbook.dart';

/// The most rows, columns and cells kept from a CSV file.
const int csvMaxRows = 100000;

/// The most columns kept from a CSV file.
const int csvMaxColumns = 1000;

/// The most cells kept from a CSV file.
const int csvMaxCells = 1000000;

/// How much of the file is read to find its separator.
const int _sampleLength = 8192;

/// The width of a column: this much for each character, between limits.
const double _characterWidth = 7;
const double _columnPadding = 12;
const double _widestColumn = 320;

final RegExp _numeric = RegExp(
  r'^\s*[-+(]?\s*[$€£¥₹]?\s*\d[\d,. ]*(?:[eE][-+]?\d+)?\s*%?\)?\s*$',
);

/// The character that separates the values of [text]: a comma, semicolon,
/// tab or vertical bar, whichever splits its first lines most evenly.
///
/// ```dart
/// csvSeparator('a;b\n1,5;2'); // ';'
/// ```
String csvSeparator(String text) {
  final sample = text.length > _sampleLength
      ? text.substring(0, _sampleLength)
      : text;
  var best = ',';
  var bestScore = 0.0;
  for (final separator in const [',', ';', '\t', '|']) {
    final rows = parseCsv(sample, separator: separator);
    // The last row of the sample may be cut short.
    final whole = sample.length < text.length && rows.length > 1
        ? rows.sublist(0, rows.length - 1)
        : rows;
    final counts = <int, int>{};
    for (final row in whole) {
      counts.update(row.length, (count) => count + 1, ifAbsent: () => 1);
    }
    for (final MapEntry(key: columns, value: count) in counts.entries) {
      // Agreement between rows counts most, then the number of columns.
      final score = columns < 2
          ? 0.0
          : count / whole.length + math.min(columns, 100) / 1000;
      if (score > bestScore) {
        bestScore = score;
        best = separator;
      }
    }
  }
  return best;
}

/// Splits [text] into rows of values. A value in double quotes may contain
/// the [separator], line breaks and, doubled, quotes. Blank lines at the end
/// are left out.
///
/// ```dart
/// parseCsv('a,"b, c"\n1,2'); // [[a, b, c], [1, 2]]
/// ```
List<List<String>> parseCsv(String text, {String separator = ','}) {
  final rows = <List<String>>[];
  var row = <String>[];
  var cells = 0;
  final value = StringBuffer();
  final split = separator.codeUnitAt(0);
  var quoted = false;

  void endRow() {
    row.add(value.toString());
    value.clear();
    cells += row.length;
    if (rows.length >= csvMaxRows ||
        row.length > csvMaxColumns ||
        cells > csvMaxCells) {
      throw const DocumentException(
        DocumentErrorCode.tooLarge,
        'The CSV file has too many rows or columns.',
      );
    }
    rows.add(row);
    row = [];
  }

  for (var i = 0; i < text.length; i++) {
    final code = text.codeUnitAt(i);
    if (quoted) {
      if (code != _quote) {
        value.writeCharCode(code);
      } else if (i + 1 < text.length && text.codeUnitAt(i + 1) == _quote) {
        value.writeCharCode(_quote);
        i++;
      } else {
        quoted = false;
      }
    } else if (code == _quote && value.isEmpty) {
      quoted = true;
    } else if (code == split) {
      row.add(value.toString());
      value.clear();
    } else if (code == _newLine) {
      endRow();
    } else {
      value.writeCharCode(code);
    }
  }
  if (value.isNotEmpty || row.isNotEmpty) {
    endRow();
  }
  while (rows.isNotEmpty && rows.last.every((value) => value.trim().isEmpty)) {
    rows.removeLast();
  }
  return rows;
}

const int _quote = 0x22;
const int _newLine = 0x0A;

/// A workbook with one sheet that holds the values of the CSV file [text],
/// with columns wide enough for them.
XlsxWorkbook csvWorkbook(String text) {
  // Excel lets a file name its separator in the first line.
  final named = RegExp(r'^sep=(.)\n').firstMatch(text);
  final body = named == null ? text : text.substring(named.end);
  final rows = parseCsv(body, separator: named?.group(1) ?? csvSeparator(body));
  final widths = <int>[];
  for (final row in rows) {
    for (var c = 0; c < row.length; c++) {
      if (c >= widths.length) {
        widths.add(0);
      }
      final longest = row[c]
          .split('\n')
          .fold(0, (most, line) => math.max(most, line.length));
      widths[c] = math.max(widths[c], longest);
    }
  }
  final buffer = StringBuffer();
  final cells = <List<XlsxCell>>[];
  for (var r = 0; r < rows.length; r++) {
    final row = <XlsxCell>[];
    for (var c = 0; c < rows[r].length; c++) {
      final value = rows[r][c];
      final numeric = value.isNotEmpty && _numeric.hasMatch(value);
      final cell = XlsxCell(
        text: value,
        start: buffer.length,
        end: buffer.length + value.length,
        // Not marked as a number: a CSV value is shown as written, never as
        // `###`.
        style: numeric
            ? _right
            : value.contains('\n')
            ? _lines
            : XlsxCellStyle.plain,
      );
      buffer.write(value);
      if (c + 1 < rows[r].length) {
        buffer.write('\t');
      }
      row.add(cell);
    }
    buffer.writeln();
    cells.add(row);
  }
  return XlsxWorkbook([
    XlsxSheet(
      name: '',
      rows: cells,
      text: buffer.toString(),
      columnWidths: [
        for (final width in widths)
          (width * _characterWidth + _columnPadding).clamp(
            xlsxDefaultColumnWidth,
            _widestColumn,
          ),
      ],
    ),
  ]);
}

const XlsxCellStyle _right = XlsxCellStyle(align: TextAlign.right);
const XlsxCellStyle _lines = XlsxCellStyle(wrap: true);
