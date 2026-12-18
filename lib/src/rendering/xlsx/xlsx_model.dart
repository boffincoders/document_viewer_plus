import 'dart:math' as math;
import 'dart:ui';

import '../pptx/pptx_model.dart';
import 'xlsx_reference.dart';

/// Excel's default column width, in pixels at 100% (8.43 characters of the
/// default font).
const double xlsxDefaultColumnWidth = 64;

/// The base column width Excel's default width of 64 pixels comes from.
const double xlsxDefaultBaseWidth = 8;

/// The width of a digit in Excel's default font (Calibri 11), in pixels:
/// the unit of column widths in the file.
const double _digitWidth = 7;

/// Column widths in the file include this much padding, in 1/256 of a
/// character, rounded as Excel does.
const double _widthPadding = 128 / 7;
const double _widthUnits = 256;

/// A column width in characters, as the file stores it, in pixels.
double xlsxColumnPixels(double characters) =>
    (((_widthUnits * characters + _widthPadding.truncate()) / _widthUnits) *
            _digitWidth)
        .truncateToDouble();

/// Excel's default row height, in points.
const double xlsxDefaultRowHeight = 15;

/// A cell's vertical alignment.
enum XlsxVerticalAlign {
  /// At the top of the cell.
  top,

  /// In the middle of the cell.
  center,

  /// At the bottom of the cell, Excel's default.
  bottom,
}

/// One line of a cell's border.
class XlsxEdge {
  /// Creates a line.
  const XlsxEdge({
    required this.color,
    this.width = 1,
    this.dashes = const [],
    this.twice = false,
  });

  /// The color.
  final Color color;

  /// The width in pixels at 100%.
  final double width;

  /// The lengths of dashes and gaps, or empty for a solid line.
  final List<double> dashes;

  /// Whether the line is two thin lines.
  final bool twice;
}

/// The border of a cell, with null where there is no line.
class XlsxBorders {
  /// Creates a border.
  const XlsxBorders({
    this.left,
    this.top,
    this.right,
    this.bottom,
    this.diagonal,
    this.diagonalUp = false,
    this.diagonalDown = false,
  });

  /// The line on the left.
  final XlsxEdge? left;

  /// The line on top.
  final XlsxEdge? top;

  /// The line on the right.
  final XlsxEdge? right;

  /// The line at the bottom.
  final XlsxEdge? bottom;

  /// The line across the cell, where [diagonalUp] or [diagonalDown] is set.
  final XlsxEdge? diagonal;

  /// Whether a line runs from the bottom left to the top right.
  final bool diagonalUp;

  /// Whether a line runs from the top left to the bottom right.
  final bool diagonalDown;

  /// No border.
  static const XlsxBorders none = XlsxBorders();

  /// This border with the lines [other] has in place of its own.
  XlsxBorders over(XlsxBorders other) => identical(other, none)
      ? this
      : XlsxBorders(
          left: other.left ?? left,
          top: other.top ?? top,
          right: other.right ?? right,
          bottom: other.bottom ?? bottom,
          diagonal: other.diagonal ?? diagonal,
          diagonalUp: other.diagonalUp || diagonalUp,
          diagonalDown: other.diagonalDown || diagonalDown,
        );
}

/// How a cell is drawn: its font, fill, border and alignment.
class XlsxCellStyle {
  /// Creates a style.
  ///
  /// ```dart
  /// const heading = XlsxCellStyle(bold: true, fill: Color(0xFFDDEBF7));
  /// ```
  const XlsxCellStyle({
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.strike = false,
    this.color,
    this.fontSize,
    this.fill,
    this.borders = XlsxBorders.none,
    this.align,
    this.wrap = false,
    this.verticalAlign = XlsxVerticalAlign.bottom,
    this.rotation = 0,
    this.indent = 0,
  });

  /// Whether the text is bold.
  final bool bold;

  /// Whether the text is italic.
  final bool italic;

  /// Whether the text is underlined.
  final bool underline;

  /// Whether the text is struck through.
  final bool strike;

  /// The text color, or null for the viewer's default.
  final Color? color;

  /// The font size in points, or null for the viewer's default.
  final double? fontSize;

  /// The background, or null for none.
  final Color? fill;

  /// The lines around the cell.
  final XlsxBorders borders;

  /// The horizontal alignment the cell sets, or null for none, which the
  /// viewer draws on the left.
  final TextAlign? align;

  /// Whether long text wraps onto more lines instead of running into the
  /// next cells.
  final bool wrap;

  /// Where the text sits between the top and bottom of the cell.
  final XlsxVerticalAlign verticalAlign;

  /// The turn of the text as the file states it: 0 to 90 degrees upward,
  /// 91 to 180 for 1 to 90 degrees downward, or 255 for stacked letters.
  final int rotation;

  /// How many steps the text is indented.
  final int indent;

  /// A cell with no formatting.
  static const XlsxCellStyle plain = XlsxCellStyle();

  /// This style with everything [other] sets in place of its own.
  XlsxCellStyle over(XlsxCellStyle other) => XlsxCellStyle(
    bold: other.bold || bold,
    italic: other.italic || italic,
    underline: other.underline || underline,
    strike: other.strike || strike,
    color: other.color ?? color,
    fontSize: other.fontSize ?? fontSize,
    fill: other.fill ?? fill,
    borders: borders.over(other.borders),
    align: other.align ?? align,
    wrap: other.wrap || wrap,
    verticalAlign: other.verticalAlign == XlsxVerticalAlign.bottom
        ? verticalAlign
        : other.verticalAlign,
    rotation: other.rotation == 0 ? rotation : other.rotation,
    indent: other.indent == 0 ? indent : other.indent,
  );
}

/// The bar a conditional format draws in a cell.
typedef XlsxBar = ({double from, double to, Color color});

/// The kinds of pictures an icon set uses.
enum XlsxIconKind {
  /// An arrow that points from down to up as the level rises.
  arrow,

  /// A traffic light.
  circle,

  /// A flag.
  flag,

  /// A cross, an exclamation mark or a check mark.
  symbol,

  /// Bars, more of them filled at a higher level.
  rating,

  /// A circle, more of it filled at a higher level.
  quarter,

  /// A triangle that points down, a line, or one that points up.
  triangle,
}

/// An icon a conditional format draws in a cell. The level runs from 0, the
/// lowest, to 1.
typedef XlsxIcon = ({XlsxIconKind kind, double level, Color color});

/// The ways a sparkline shows its values.
enum XlsxSparklineKind {
  /// A line.
  line,

  /// Columns.
  column,

  /// Equal bars up for gains and down for losses.
  winLoss,
}

/// A small chart inside a cell.
class XlsxSparkline {
  /// Creates a sparkline.
  const XlsxSparkline({
    required this.kind,
    required this.values,
    required this.color,
    required this.negativeColor,
    this.markers = false,
  });

  /// How the values are shown.
  final XlsxSparklineKind kind;

  /// The values, with null for an empty cell.
  final List<double?> values;

  /// The color of the line or columns.
  final Color color;

  /// The color of columns below zero.
  final Color negativeColor;

  /// Whether each value of a line has a dot.
  final bool markers;
}

/// What a cell shows besides its text.
class XlsxExtras {
  /// Creates the extras of a cell.
  const XlsxExtras({
    this.bar,
    this.icon,
    this.hideText = false,
    this.sparkline,
    this.note,
  });

  /// A data bar, as shares of the cell's width.
  final XlsxBar? bar;

  /// An icon before the text.
  final XlsxIcon? icon;

  /// Whether a bar or icon stands in for the text.
  final bool hideText;

  /// A small chart.
  final XlsxSparkline? sparkline;

  /// The text of the cell's note or comment.
  final String? note;

  /// No extras.
  static const XlsxExtras none = XlsxExtras();

  /// These extras with the parts given here in place of their own.
  XlsxExtras copyWith({
    XlsxBar? bar,
    XlsxIcon? icon,
    bool? hideText,
    XlsxSparkline? sparkline,
    String? note,
  }) => XlsxExtras(
    bar: bar ?? this.bar,
    icon: icon ?? this.icon,
    hideText: hideText ?? this.hideText,
    sparkline: sparkline ?? this.sparkline,
    note: note ?? this.note,
  );
}

/// A cell in a worksheet.
class XlsxCell {
  /// Creates a cell whose text occupies [start, end) in the sheet text.
  const XlsxCell({
    required this.text,
    required this.start,
    required this.end,
    this.link,
    this.sheetLink,
    this.style = XlsxCellStyle.plain,
    this.numeric = false,
    this.extras = XlsxExtras.none,
  });

  /// The displayed value. Formulas use the cached result stored in the file.
  final String text;

  /// The start of [text] in [XlsxSheet.text].
  final int start;

  /// The end of [text] in [XlsxSheet.text], exclusive.
  final int end;

  /// An external link, when the cell has one that can be opened.
  final Uri? link;

  /// The zero-based sheet a link inside the workbook opens, or null.
  final int? sheetLink;

  /// The cell's font, fill and border.
  final XlsxCellStyle style;

  /// Whether the cell holds a number, date or time. Numbers never run into
  /// the next cells, as in Excel.
  final bool numeric;

  /// Bars, icons, small charts and notes.
  final XlsxExtras extras;

  /// Whether the cell has a link of either kind.
  bool get linked => link != null || sheetLink != null;

  /// An empty cell.
  static const XlsxCell empty = XlsxCell(text: '', start: 0, end: 0);

  /// This cell with its text at [start] and, for a page of a split
  /// workbook, its link to another sheet changed to [sheetLink].
  XlsxCell movedTo(int start, {int? sheetLink}) => XlsxCell(
    text: text,
    start: start,
    end: start + text.length,
    link: link,
    sheetLink: sheetLink ?? this.sheetLink,
    style: style,
    numeric: numeric,
    extras: extras,
  );
}

/// A picture, chart or shape that floats over the cells.
class XlsxObject {
  /// Creates an object whose corners are in cells.
  const XlsxObject({
    required this.from,
    required this.to,
    required this.size,
    required this.build,
    this.keepsSize = false,
    this.rect,
  });

  /// The top-left corner: a cell and the distance into it in pixels.
  final XlsxAnchor from;

  /// The bottom-right corner.
  final XlsxAnchor to;

  /// The size in pixels at 100%.
  final Size size;

  /// Makes the shapes, with positions in [size], and adds their text to the
  /// sheet's text.
  final List<PptxShape> Function(StringBuffer text) build;

  /// Whether the object keeps its own size rather than the cells'.
  final bool keepsSize;

  /// The bounds on a page of a split workbook, or null for a whole sheet,
  /// where they follow from the corners.
  final Rect? rect;

  /// This object at [rect] on a page of a split workbook.
  XlsxObject placed(Rect rect) => XlsxObject(
    from: from,
    to: to,
    size: size,
    build: build,
    keepsSize: keepsSize,
    rect: rect,
  );
}

/// A point in a cell: the distances from its top-left corner are in pixels
/// at 100%.
typedef XlsxAnchor = ({int row, int column, double dx, double dy});

/// One worksheet, which the viewer treats as a page.
class XlsxSheet {
  /// Creates a sheet.
  const XlsxSheet({
    required this.name,
    required this.rows,
    required this.text,
    this.columnWidths = const [],
    this.rowHeights = const [],
    this.defaultColumnWidth = xlsxDefaultColumnWidth,
    this.defaultRowHeight = xlsxDefaultRowHeight,
    this.merges = const [],
    this.objects = const [],
    this.shapes = const [],
    this.leastColumns = 1,
    this.gridlines = true,
    this.frozenRows = 0,
    this.frozenColumns = 0,
  });

  /// The sheet name.
  final String name;

  /// The used rows. Each row is dense from column A.
  final List<List<XlsxCell>> rows;

  /// The sheet text: one line per row and a tab between cells, then the
  /// text of charts and shapes.
  final String text;

  /// The widths the file sets for the first columns, in pixels at 100%;
  /// 0 for a hidden column. Later columns use [defaultColumnWidth].
  final List<double> columnWidths;

  /// The heights the file sets for the rows, in points; 0 for a hidden row
  /// and null where the file sets none.
  final List<double?> rowHeights;

  /// The width of columns the file does not size, in pixels at 100%.
  final double defaultColumnWidth;

  /// The height of rows the file does not size, in points.
  final double defaultRowHeight;

  /// The merged cells. The top-left cell of each holds its text.
  final List<XlsxRange> merges;

  /// The pictures, charts and shapes, in painting order.
  final List<XlsxObject> objects;

  /// The contents of each of [objects].
  final List<List<PptxShape>> shapes;

  /// The fewest columns that cover every merge and object.
  final int leastColumns;

  /// Whether the lines between cells show.
  final bool gridlines;

  /// The rows at the top that stay in view while scrolling.
  final int frozenRows;

  /// The columns on the left that stay in view while scrolling.
  final int frozenColumns;

  /// The number of columns: the widest row, and at least [leastColumns].
  int get columnCount => rows.fold<int>(
    leastColumns,
    (widest, row) => math.max(widest, row.length),
  );

  /// The width of [column], in pixels at 100%.
  ///
  /// ```dart
  /// sheet.columnWidth(0); // 64 unless the file sizes column A
  /// ```
  double columnWidth(int column) =>
      column < columnWidths.length ? columnWidths[column] : defaultColumnWidth;

  /// The height the file sets for [row] in points, or null for none.
  double? rowHeight(int row) =>
      row < rowHeights.length ? rowHeights[row] : null;
}
