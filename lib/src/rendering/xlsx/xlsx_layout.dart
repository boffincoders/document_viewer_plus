import 'dart:math' as math;

import 'package:flutter/painting.dart';

import 'xlsx_workbook.dart';

/// The view's width of a default column (64 pixels in Excel), in points at
/// 100% zoom. Other widths scale with it.
const double xlsxCellWidth = 112;

/// The view's height of a default row (15 points in Excel), in points at
/// 100% zoom. Other heights scale with it.
const double xlsxCellHeight = 32;

/// The cell font size at 100% zoom.
const double xlsxCellFont = 13;

/// The space between a cell's border and its text, at 100% zoom.
const double xlsxCellPaddingX = 4;

/// The space above and below a cell's text, at 100% zoom.
const double xlsxCellPaddingY = 2;

const double _widthScale = xlsxCellWidth / xlsxDefaultColumnWidth;
const double _heightScale = xlsxCellHeight / xlsxDefaultRowHeight;

/// Extra height for wrapped rows, so text measured at 100% still fits when
/// rounding differs at other zooms.
const double _wrapSlack = 2;

/// The text style of [cell] at [zoom], with no inherited font so that
/// measuring and drawing agree.
///
/// ```dart
/// final style = xlsxCellTextStyle(cell, 1.5);
/// ```
TextStyle xlsxCellTextStyle(XlsxCell cell, double zoom) {
  final style = cell.style;
  return TextStyle(
    inherit: false,
    fontSize: xlsxCellFont * zoom,
    height: 1.2,
    color: cell.link != null ? _linkColor : style.color ?? _defaultTextColor,
    fontWeight: style.bold ? FontWeight.w700 : FontWeight.w400,
    fontStyle: style.italic ? FontStyle.italic : FontStyle.normal,
    decoration: cell.link != null || style.underline
        ? TextDecoration.underline
        : null,
    decorationColor: cell.link != null
        ? _linkColor
        : style.color ?? _defaultTextColor,
  );
}

const Color _linkColor = Color(0xFF0563C1);

const Color _defaultTextColor = Color(0xFF222222);

/// Where a sheet's cells go at 100% zoom: column and row positions from
/// the file's widths and heights, rows grown to fit wrapped text, and how
/// far long text runs into empty neighbours.
class XlsxLayout {
  /// Lays out [sheet].
  ///
  /// ```dart
  /// final layout = XlsxLayout(sheet);
  /// final width = layout.width;
  /// ```
  XlsxLayout(this.sheet) {
    final columns = _columnsWithRunOver();
    _columnLefts = List<double>.filled(columns + 1, 0);
    for (var c = 0; c < columns; c++) {
      _columnLefts[c + 1] =
          _columnLefts[c] + sheet.columnWidth(c) * _widthScale;
    }
    final rows = sheet.rows.length;
    _rowTops = List<double>.filled(rows + 1, 0);
    for (var r = 0; r < rows; r++) {
      _rowTops[r + 1] = _rowTops[r] + _rowHeight(r);
    }
  }

  /// The sheet laid out.
  final XlsxSheet sheet;

  /// The sheet's columns, plus any that the last text of a row runs into.
  int _columnsWithRunOver() {
    var columns = sheet.columnCount;
    for (final cells in sheet.rows) {
      if (cells.isEmpty) {
        continue;
      }
      final last = cells.length - 1;
      final cell = cells[last];
      final style = cell.style;
      if (cell.text.isEmpty ||
          cell.numeric ||
          style.wrap ||
          style.align == TextAlign.right) {
        continue;
      }
      var room = sheet.columnWidth(last) * _widthScale - 2 * xlsxCellPaddingX;
      // No glyph is wider than the font size, so short text cannot run over.
      if (cell.text.length * xlsxCellFont <= room) {
        continue;
      }
      final needed = textWidth(cell);
      var next = last + 1;
      while (room < needed && next < xlsxMaxColumns) {
        room += sheet.columnWidth(next) * _widthScale;
        next++;
      }
      columns = math.max(columns, next);
    }
    return columns;
  }

  late final List<double> _columnLefts;
  late final List<double> _rowTops;
  final Map<int, List<int>> _owners = {};
  final Map<XlsxCell, double> _widths = Map.identity();

  /// The width of all columns.
  double get width => _columnLefts.last;

  /// The height of all rows.
  double get height => _rowTops.last;

  /// The left edge of [column]; [columnCount] gives the right edge of the
  /// last column.
  double columnLeft(int column) => _columnLefts[column];

  /// The width of [column].
  double columnWidth(int column) =>
      _columnLefts[column + 1] - _columnLefts[column];

  /// The top edge of [row]; the row count gives the bottom of the last row.
  double rowTop(int row) => _rowTops[row];

  /// The height of [row].
  double rowHeight(int row) => _rowTops[row + 1] - _rowTops[row];

  /// The number of columns.
  int get columnCount => _columnLefts.length - 1;

  /// The column at [x], clamped to the columns.
  int columnAt(double x) => _index(_columnLefts, x);

  /// The row at [y], clamped to the rows.
  int rowAt(double y) => _index(_rowTops, y);

  /// The column whose text covers [column] of [row]: [column] itself, an
  /// earlier or later column whose text runs over this empty cell, or -1
  /// for an empty cell nothing covers.
  int ownerOf(int row, int column) => _ownersOf(row)[column];

  /// The columns, start inclusive and end exclusive, that the text of
  /// [column] in [row] covers.
  (int, int) spanOf(int row, int column) {
    final owners = _ownersOf(row);
    var start = column;
    while (start > 0 && owners[start - 1] == column) {
      start--;
    }
    var end = column + 1;
    while (end < owners.length && owners[end] == column) {
      end++;
    }
    return (start, end);
  }

  double _rowHeight(int row) {
    final stated = sheet.rowHeight(row);
    if (stated != null) {
      return stated * _heightScale;
    }
    var height = sheet.defaultRowHeight * _heightScale;
    final cells = sheet.rows[row];
    for (var c = 0; c < cells.length; c++) {
      final cell = cells[c];
      final width = columnWidth(c) - 2 * xlsxCellPaddingX;
      if (!cell.style.wrap || cell.text.isEmpty || width <= 0) {
        continue;
      }
      final painter = TextPainter(
        text: TextSpan(text: cell.text, style: xlsxCellTextStyle(cell, 1)),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: width);
      height = math.max(
        height,
        painter.height + 2 * xlsxCellPaddingY + _wrapSlack,
      );
      painter.dispose();
    }
    return height;
  }

  /// For each column of [row], the column whose text covers it, or -1.
  List<int> _ownersOf(int row) => _owners.putIfAbsent(row, () {
    final cells = sheet.rows[row];
    final owners = List<int>.filled(columnCount, -1);
    bool empty(int c) => c >= cells.length || cells[c].text.isEmpty;
    for (var c = 0; c < cells.length; c++) {
      if (!empty(c)) {
        owners[c] = c;
      }
    }
    for (var c = 0; c < cells.length; c++) {
      final cell = cells[c];
      if (empty(c) || cell.numeric || cell.style.wrap) {
        continue;
      }
      var room = columnWidth(c) - 2 * xlsxCellPaddingX;
      final needed = textWidth(cell);
      if (needed <= room) {
        continue;
      }
      final align = cell.style.align;
      final toRight = align != TextAlign.right;
      final toLeft = align == TextAlign.right || align == TextAlign.center;
      var left = c - 1;
      var right = c + 1;
      // Center text grows on both sides; other text grows one way.
      while (room < needed) {
        final growRight =
            toRight &&
            right < columnCount &&
            empty(right) &&
            owners[right] == -1;
        final growLeft =
            toLeft && left >= 0 && empty(left) && owners[left] == -1;
        if (!growRight && !growLeft) {
          break;
        }
        if (growRight) {
          owners[right] = c;
          room += columnWidth(right);
          right++;
        }
        if (growLeft && room < needed) {
          owners[left] = c;
          room += columnWidth(left);
          left--;
        }
      }
    }
    return owners;
  });

  /// The width of [cell]'s text on one line at 100% zoom.
  double textWidth(XlsxCell cell) => _widths.putIfAbsent(cell, () {
    final painter = TextPainter(
      text: TextSpan(text: cell.text, style: xlsxCellTextStyle(cell, 1)),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  });
}

/// The index of the last edge at or before [value] in the ascending
/// [edges], clamped to the cells between them.
int _index(List<double> edges, double value) {
  var low = 0;
  var high = edges.length - 2;
  if (high < 0) {
    return 0;
  }
  while (low < high) {
    final middle = (low + high + 1) ~/ 2;
    if (edges[middle] <= value) {
      low = middle;
    } else {
      high = middle - 1;
    }
  }
  return low;
}

/// Where [sheet]'s pages start so that each page's cells fit in [width] ×
/// [height]: whole columns and rows, at least one of each per page.
///
/// ```dart
/// final breaks = xlsxPaperBreaks(XlsxLayout(sheet), 547, 758);
/// ```
XlsxPageBreaks xlsxPaperBreaks(XlsxLayout layout, double width, double height) {
  List<int> breaks(int count, double Function(int) size, double room) {
    final starts = <int>[0];
    var used = 0.0;
    for (var i = 0; i < count; i++) {
      final next = size(i);
      if (used > 0 && used + next > room) {
        starts.add(i);
        used = 0;
      }
      used += next;
    }
    return starts;
  }

  return (
    columns: breaks(layout.columnCount, layout.columnWidth, width),
    rows: breaks(layout.sheet.rows.length, layout.rowHeight, height),
  );
}
