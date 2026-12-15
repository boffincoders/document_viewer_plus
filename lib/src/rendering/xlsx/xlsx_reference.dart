/// A block of cells, zero-based, with both ends included.
typedef XlsxRange = ({int top, int left, int bottom, int right});

/// The highest row and column a range without one reaches, such as `A:A`.
const int _lastRow = 1048575;
const int _lastColumn = 16383;

final RegExp _cell = RegExp(r'^\$?([A-Za-z]{1,3})\$?(\d+)$');
final RegExp _column = RegExp(r'^\$?([A-Za-z]{1,3})$');
final RegExp _row = RegExp(r'^\$?(\d+)$');

/// The zero-based number of the column named [letters].
///
/// ```dart
/// xlsxColumnIndex('AA'); // 26
/// ```
int xlsxColumnIndex(String letters) {
  var column = 0;
  for (final code in letters.toUpperCase().codeUnits) {
    column = column * 26 + code - 0x40;
  }
  return column - 1;
}

/// The row and column of a cell such as `B3` or `$B$3`, or null.
({int row, int column})? xlsxCellRef(String reference) {
  final match = _cell.firstMatch(reference);
  final row = int.tryParse(match?.group(2) ?? '') ?? 0;
  return match == null || row < 1
      ? null
      : (row: row - 1, column: xlsxColumnIndex(match.group(1)!));
}

/// The cells of a range such as `B3`, `B3:D9`, `A:C` or `2:4`, or null.
XlsxRange? xlsxRange(String reference) {
  final ends = reference.split(':');
  if (ends.length > 2) {
    return null;
  }
  final (from, to) = (ends.first, ends.last);
  final start = xlsxCellRef(from);
  final end = xlsxCellRef(to);
  if (start != null && end != null) {
    return (
      top: start.row < end.row ? start.row : end.row,
      left: start.column < end.column ? start.column : end.column,
      bottom: start.row < end.row ? end.row : start.row,
      right: start.column < end.column ? end.column : start.column,
    );
  }
  final left = _column.firstMatch(from)?.group(1);
  final right = _column.firstMatch(to)?.group(1);
  if (left != null && right != null) {
    return (
      top: 0,
      left: xlsxColumnIndex(left),
      bottom: _lastRow,
      right: xlsxColumnIndex(right),
    );
  }
  final top = int.tryParse(_row.firstMatch(from)?.group(1) ?? '') ?? 0;
  final bottom = int.tryParse(_row.firstMatch(to)?.group(1) ?? '') ?? 0;
  return top < 1 || bottom < 1
      ? null
      : (top: top - 1, left: 0, bottom: bottom - 1, right: _lastColumn);
}

/// The ranges of a list such as `A1:B2 D4`, leaving out what is not one.
List<XlsxRange> xlsxRanges(String? list) => [
  for (final part in (list ?? '').split(' '))
    if (part.isNotEmpty) ?xlsxRange(part),
];

/// A reference such as `'My Sheet'!$A$1:$A$9`, split into the sheet's name,
/// or null for none, and the cells.
({String? sheet, XlsxRange range})? xlsxReference(String reference) {
  final mark = reference.lastIndexOf('!');
  final range = xlsxRange(reference.substring(mark + 1));
  if (range == null) {
    return null;
  }
  if (mark < 0) {
    return (sheet: null, range: range);
  }
  var sheet = reference.substring(0, mark);
  if (sheet.length > 1 && sheet.startsWith("'") && sheet.endsWith("'")) {
    sheet = sheet.substring(1, sheet.length - 1).replaceAll("''", "'");
  }
  return (sheet: sheet, range: range);
}
