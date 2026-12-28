import 'dart:math' as math;

import 'package:flutter/painting.dart';

import 'xlsx_paint.dart';
import 'xlsx_reference.dart';
import 'xlsx_workbook.dart';

/// The view's width of a default column (64 pixels in Excel), in points at
/// 100% zoom. Other widths scale with it.
const double xlsxCellWidth = 112;

/// The view's height of a default row (15 points in Excel), in points at
/// 100% zoom. Other heights scale with it.
const double xlsxCellHeight = 32;

/// The cell font size at 100% zoom, for text that sets none.
const double xlsxCellFont = 13;

/// The size of text at 100% zoom that is one point in Excel, whose default
/// is 11 points.
const double xlsxFontScale = xlsxCellFont / 11;

/// The size at 100% zoom of a pixel in charts, shapes and their text, which
/// keeps that text in step with the cells'.
const double xlsxObjectScale = xlsxFontScale * 3 / 4;

/// The width of one step of a cell's indent, at 100% zoom.
const double xlsxIndent = 12;

/// The space between a cell's border and its text, at 100% zoom.
const double xlsxCellPaddingX = 4;

/// The space above and below a cell's text, at 100% zoom.
const double xlsxCellPaddingY = 2;

const double _widthScale = xlsxCellWidth / xlsxDefaultColumnWidth;
const double _heightScale = xlsxCellHeight / xlsxDefaultRowHeight;

/// The height of a pixel: rows are sized in points, drawings in pixels.
const double _pixelHeightScale = _heightScale * 3 / 4;

/// The height of a line of text, as a multiple of its font size.
const double _textLine = 1.2;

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
    fontSize: xlsxFontSize(cell) * zoom,
    height: _textLine,
    color: style.color ?? (cell.linked ? _linkColor : _defaultTextColor),
    fontWeight: style.bold ? FontWeight.w700 : FontWeight.w400,
    fontStyle: style.italic ? FontStyle.italic : FontStyle.normal,
    decoration: TextDecoration.combine([
      if (cell.linked || style.underline) TextDecoration.underline,
      if (style.strike) TextDecoration.lineThrough,
    ]),
    decorationColor:
        style.color ?? (cell.linked ? _linkColor : _defaultTextColor),
  );
}

/// The font size of [cell] at 100% zoom.
double xlsxFontSize(XlsxCell cell) {
  final size = cell.style.fontSize;
  return size == null ? xlsxCellFont : size * xlsxFontScale;
}

/// The room [cell] leaves next to its text, on both sides together, at 100%
/// zoom.
double xlsxTextInset(XlsxCell cell) =>
    2 * xlsxCellPaddingX +
    cell.style.indent * xlsxIndent +
    (cell.extras.icon == null ? 0 : xlsxIconSize + xlsxIconGap);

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
    _readMerges();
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

  /// The merge each merged cell belongs to, by row and column.
  final Map<(int, int), XlsxRange> _merges = {};

  void _readMerges() {
    for (final merge in sheet.merges) {
      for (var r = merge.top; r <= merge.bottom; r++) {
        for (var c = merge.left; c <= merge.right; c++) {
          _merges[(r, c)] = merge;
        }
      }
    }
  }

  /// The merged cells that the one at [row] and [column] is part of, or null.
  XlsxRange? mergeAt(int row, int column) => _merges[(row, column)];

  /// The bounds of the cell at [row] and [column]: its merged cells, or the
  /// columns its text runs over.
  Rect rectOf(int row, int column) {
    final merge = mergeAt(row, column);
    if (merge != null) {
      return Rect.fromLTRB(
        columnLeft(merge.left),
        rowTop(merge.top),
        columnLeft(merge.right + 1),
        rowTop(merge.bottom + 1),
      );
    }
    final (start, end) = spanOf(row, column);
    return Rect.fromLTRB(
      columnLeft(start),
      rowTop(row),
      columnLeft(end),
      rowTop(row + 1),
    );
  }

  /// The bounds of [object].
  Rect objectRect(XlsxObject object) {
    final placed = object.rect;
    if (placed != null) {
      return placed;
    }
    Offset at(XlsxAnchor anchor) => Offset(
      columnLeft(math.min(anchor.column, columnCount)) +
          anchor.dx * _widthScale,
      rowTop(math.min(anchor.row, sheet.rows.length)) +
          anchor.dy * _pixelHeightScale,
    );
    final from = at(object.from);
    // An object with its own size keeps its proportions.
    return object.keepsSize
        ? from & object.size * _pixelHeightScale
        : Rect.fromPoints(from, at(object.to));
  }

  /// The lines around the cell at [row] and [column], with those that the
  /// cells next to it set on a shared edge.
  XlsxBorders bordersOf(int row, int column) {
    XlsxBorders? at(int r, int c) =>
        r >= 0 && c >= 0 && r < sheet.rows.length && c < sheet.rows[r].length
        ? sheet.rows[r][c].style.borders
        : null;
    final own = at(row, column) ?? XlsxBorders.none;
    final merge = mergeAt(row, column);
    final right = merge?.right ?? spanOf(row, column).$2 - 1;
    final bottom = merge?.bottom ?? row;
    return XlsxBorders(
      left: own.left ?? at(row, column - 1)?.right,
      top: own.top ?? at(row - 1, column)?.bottom,
      right:
          (right == column ? own.right : at(row, right)?.right) ??
          at(row, right + 1)?.left,
      bottom: own.bottom ?? at(bottom + 1, column)?.top,
      diagonal: own.diagonal,
      diagonalUp: own.diagonalUp,
      diagonalDown: own.diagonalDown,
    );
  }

  /// The sheet's columns, plus any that the last text of a row runs into.
  int _columnsWithRunOver() {
    var columns = sheet.columnCount;
    for (var r = 0; r < sheet.rows.length; r++) {
      final cells = sheet.rows[r];
      if (cells.isEmpty) {
        continue;
      }
      final last = cells.length - 1;
      final cell = cells[last];
      final style = cell.style;
      if (cell.text.isEmpty ||
          cell.numeric ||
          style.wrap ||
          style.rotation != 0 ||
          mergeAt(r, last) != null ||
          style.align == TextAlign.right) {
        continue;
      }
      final first = sheet.columnWidth(last) * _widthScale - xlsxTextInset(cell);
      int reach(double needed) {
        var room = first;
        var next = last + 1;
        while (room < needed && next < xlsxMaxColumns) {
          room += sheet.columnWidth(next) * _widthScale;
          next++;
        }
        return next;
      }

      // No glyph is wider than the font size. Measuring takes long in a
      // sheet with thousands of rows, so only text that may reach past the
      // columns found so far is measured.
      if (reach(cell.text.length * xlsxFontSize(cell)) <= columns ||
          reach(_mostWidth(cell)) <= columns) {
        continue;
      }
      columns = math.max(columns, reach(textWidth(cell)));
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
      final width = columnWidth(c) - xlsxTextInset(cell);
      if (cell.text.isEmpty || width <= 0 || mergeAt(row, c) != null) {
        continue;
      }
      final turned = cell.style.rotation != 0;
      if (!cell.style.wrap || turned) {
        // Larger text, and text that stands up, makes the row taller.
        height = math.max(
          height,
          turned
              ? textWidth(cell) + 2 * xlsxCellPaddingY
              : lineHeight(cell) + 2 * xlsxCellPaddingY,
        );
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
    bool empty(int c) =>
        mergeAt(row, c) == null &&
        (c >= cells.length ||
            (cells[c].text.isEmpty && cells[c].extras.sparkline == null));
    for (var c = 0; c < cells.length; c++) {
      if (!empty(c)) {
        owners[c] = c;
      }
    }
    for (var c = 0; c < cells.length; c++) {
      final cell = cells[c];
      if (empty(c) ||
          cell.numeric ||
          cell.style.wrap ||
          cell.style.rotation != 0 ||
          mergeAt(row, c) != null) {
        continue;
      }
      var room = columnWidth(c) - xlsxTextInset(cell);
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

  /// The height of one line of the text of [cell], at 100% zoom.
  double lineHeight(XlsxCell cell) => xlsxFontSize(cell) * _textLine;

  /// The widths of single characters: by font size, bold, italic and code.
  final Map<(double, bool, bool, int), double> _characters = {};

  /// A width that [cell]'s text does not exceed, much faster to find than
  /// [textWidth] in a sheet with thousands of rows. Only plain Latin text
  /// has one, because other scripts join their characters.
  double _mostWidth(XlsxCell cell) {
    final style = cell.style;
    final size = xlsxFontSize(cell);
    var width = 0.0;
    for (final code in cell.text.codeUnits) {
      if (code < _firstPlain || code > _lastPlain) {
        return double.infinity;
      }
      width += _characters.putIfAbsent((
        size,
        style.bold,
        style.italic,
        code,
      ), () => _measure(String.fromCharCode(code), xlsxCellTextStyle(cell, 1)));
    }
    return width * _kerningRoom;
  }

  /// The width of [cell]'s text on one line at 100% zoom.
  double textWidth(XlsxCell cell) => _widths.putIfAbsent(
    cell,
    () => _measure(cell.text, xlsxCellTextStyle(cell, 1)),
  );
}

/// The printable characters of ASCII.
const int _firstPlain = 0x20;
const int _lastPlain = 0x7E;

/// Room for fonts that move some pairs of characters apart.
const double _kerningRoom = 1.05;

double _measure(String text, TextStyle style) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
    maxLines: 1,
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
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
