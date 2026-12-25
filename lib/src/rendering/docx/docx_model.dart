import 'dart:ui';

import '../pptx/pptx_model.dart';

/// The space between default tab stops, half an inch, in pixels.
const double docxDefaultTab = 48;

/// A Word document as plain data. Lengths are pixels at 96 to the inch.
class DocxFile {
  /// Creates a document.
  const DocxFile({
    required this.sections,
    this.footnotes = const [],
    this.endnotes = const [],
    this.background = const Color(0xFFFFFFFF),
    this.defaultTab = docxDefaultTab,
    this.hasSavedBreaks = false,
    this.oddAndEven = false,
  });

  /// The sections; at least one.
  final List<DocxSection> sections;

  /// The notes at the foot of pages, in the order they are referred to.
  final List<List<DocxBlock>> footnotes;

  /// The notes at the end of the document, in order.
  final List<List<DocxBlock>> endnotes;

  /// The color of the pages.
  final Color background;

  /// The space between tab stops where a paragraph sets none.
  final double defaultTab;

  /// Whether Word saved where its pages started.
  final bool hasSavedBreaks;

  /// Whether even pages have a header and footer of their own.
  final bool oddAndEven;
}

/// Which pages a header or footer is for.
enum DocxPageKind {
  /// The first page of a section.
  first,

  /// Even pages.
  even,

  /// All other pages.
  ordinary,
}

/// A stretch of the document with one page layout.
class DocxSection {
  /// Creates a section.
  const DocxSection({
    required this.blocks,
    required this.size,
    required this.margins,
    this.headerDistance = 48,
    this.footerDistance = 48,
    this.headers = const {},
    this.footers = const {},
    this.titlePage = false,
    this.continuous = false,
    this.firstNumber,
    this.numberFormat = 'decimal',
  });

  /// The contents.
  final List<DocxBlock> blocks;

  /// The page size.
  final Size size;

  /// The space between the edge of the page and the text.
  final PptxInsets margins;

  /// The space above the header.
  final double headerDistance;

  /// The space below the footer.
  final double footerDistance;

  /// The headers, with those of earlier sections where this one has none.
  final Map<DocxPageKind, List<DocxBlock>> headers;

  /// The footers, with those of earlier sections where this one has none.
  final Map<DocxPageKind, List<DocxBlock>> footers;

  /// Whether the first page has a header and footer of its own.
  final bool titlePage;

  /// Whether the section goes on where the one before it ended.
  final bool continuous;

  /// The number of the first page, when numbering starts again.
  final int? firstNumber;

  /// How page numbers are written, as Word names it.
  final String numberFormat;
}

/// A paragraph or a table.
sealed class DocxBlock {
  const DocxBlock();
}

/// The lines and color around a paragraph.
class DocxBox {
  /// Creates a box.
  const DocxBox({this.fill, this.borders = const [null, null, null, null]});

  /// The color behind the text, or null.
  final Color? fill;

  /// The left, top, right and bottom lines with their distance to the text.
  final List<({PptxLine line, double space})?> borders;

  /// Whether nothing is drawn.
  bool get isEmpty => fill == null && borders.every((line) => line == null);

  /// Whether [other] looks the same, so that the two join up.
  bool matches(DocxBox other) {
    if (fill != other.fill) {
      return false;
    }
    for (var i = 0; i < borders.length; i++) {
      if (borders[i]?.line.color != other.borders[i]?.line.color ||
          borders[i]?.line.width != other.borders[i]?.line.width) {
        return false;
      }
    }
    return true;
  }
}

/// How text lines up at a tab stop.
enum DocxTabAlign {
  /// The text starts at the stop.
  left,

  /// The middle of the text is at the stop.
  center,

  /// The text ends at the stop.
  right,
}

/// A tab stop: its place, how text lines up there and whether a dotted line
/// leads to it.
typedef DocxTabStop = ({double at, DocxTabAlign align, bool leader});

/// The layout of a paragraph.
class DocxFormat {
  /// Creates a format.
  const DocxFormat({
    this.align = TextAlign.left,
    this.left = 0,
    this.right = 0,
    this.firstLine = 0,
    this.before = 0,
    this.after = 0,
    this.lineHeight = 1,
    this.exactLine,
    this.leastLine,
    this.style = '',
    this.contextual = false,
    this.keepNext = false,
    this.keepLines = false,
    this.pageBreakBefore = false,
    this.widowControl = true,
    this.tabs = const [],
    this.box = const DocxBox(),
    this.rightToLeft = false,
  });

  /// How the lines are aligned.
  final TextAlign align;

  /// The margin on the left, or on the right in right-to-left text.
  final double left;

  /// The margin on the other side.
  final double right;

  /// How far the first line is moved in; negative for a hanging indent.
  final double firstLine;

  /// The space above.
  final double before;

  /// The space below.
  final double after;

  /// The line spacing as a multiple of single spacing.
  final double lineHeight;

  /// The height of every line, when it is fixed.
  final double? exactLine;

  /// The least height of a line.
  final double? leastLine;

  /// The style's name in the file.
  final String style;

  /// Whether there is no space next to a paragraph of the same style.
  final bool contextual;

  /// Whether the paragraph stays on the page of the next one.
  final bool keepNext;

  /// Whether the paragraph is not divided between pages.
  final bool keepLines;

  /// Whether the paragraph starts a page.
  final bool pageBreakBefore;

  /// Whether a single line may not be left on a page of its own.
  final bool widowControl;

  /// The tab stops, from left to right.
  final List<DocxTabStop> tabs;

  /// The color behind the paragraph and the lines around it.
  final DocxBox box;

  /// Whether the paragraph reads from right to left.
  final bool rightToLeft;

  /// This format with other places for the text and other space around it.
  DocxFormat placed({
    required TextAlign align,
    required double left,
    required double right,
    required double firstLine,
    required double before,
    required double after,
    required List<DocxTabStop> tabs,
  }) => DocxFormat(
    align: align,
    left: left,
    right: right,
    firstLine: firstLine,
    before: before,
    after: after,
    lineHeight: lineHeight,
    exactLine: exactLine,
    leastLine: leastLine,
    style: style,
    contextual: contextual,
    keepNext: keepNext,
    keepLines: keepLines,
    pageBreakBefore: pageBreakBefore,
    widowControl: widowControl,
    tabs: tabs,
    box: box,
    rightToLeft: rightToLeft,
  );
}

/// What follows the number or bullet of a list item.
enum DocxLabelEnd {
  /// A tab.
  tab,

  /// A space.
  space,

  /// Nothing.
  nothing,
}

/// The number or bullet of a list item.
typedef DocxLabel = ({PptxRun run, TextAlign align, DocxLabelEnd end});

/// A paragraph.
class DocxParagraph extends DocxBlock {
  /// Creates a paragraph.
  const DocxParagraph({
    required this.inlines,
    required this.mark,
    this.format = const DocxFormat(),
    this.label,
    this.heading = 0,
    this.bookmarks = const [],
  });

  /// The contents, in order.
  final List<DocxInline> inlines;

  /// The format of the end of the paragraph, which sets the height of an
  /// empty one.
  final PptxRun mark;

  /// The layout.
  final DocxFormat format;

  /// The number or bullet, or null.
  final DocxLabel? label;

  /// The level of a heading, from 1 to 9, or 0.
  final int heading;

  /// The numbers of the bookmarks in this paragraph.
  final List<int> bookmarks;
}

/// A part of a paragraph.
sealed class DocxInline {
  const DocxInline();
}

/// Text with one format. A link to a bookmark has the bookmark's number as
/// its slide.
class DocxText extends DocxInline {
  /// Creates text.
  const DocxText(this.run);

  /// The text and its format.
  final PptxRun run;
}

/// A tab.
class DocxTab extends DocxInline {
  /// Creates a tab. [align] is set for a tab that goes to the middle or the
  /// end of the line wherever the stops are.
  const DocxTab(this.run, {this.align});

  /// The format.
  final PptxRun run;

  /// Where the tab goes, or null for the next stop.
  final DocxTabAlign? align;
}

/// The start of a page inside a paragraph.
class DocxPageBreak extends DocxInline {
  /// Creates a break. [saved] is true where Word noted that a page started.
  const DocxPageBreak({required this.saved});

  /// Whether this only notes where a page started.
  final bool saved;
}

/// The number of the page, or of all pages.
class DocxPageNumber extends DocxInline {
  /// Creates a number.
  const DocxPageNumber(this.run, {required this.total});

  /// The format.
  final PptxRun run;

  /// Whether this is the number of pages.
  final bool total;
}

/// The mark that refers to a note.
class DocxNoteMark extends DocxInline {
  /// Creates a mark for the footnote at [index].
  const DocxNoteMark(this.run, this.index);

  /// The number as it is shown.
  final PptxRun run;

  /// The place in [DocxFile.footnotes].
  final int index;
}

/// A shape of a drawing, inside the drawing's bounds.
class DocxShape {
  /// Creates a shape.
  const DocxShape(
    this.shape, {
    this.blocks = const [],
    this.insets = pptxTextInsets,
    this.verticalAlign = -1,
    this.quarterTurns = 0,
  });

  /// What is drawn.
  final PptxShape shape;

  /// The text in the shape.
  final List<DocxBlock> blocks;

  /// The space around the text.
  final PptxInsets insets;

  /// Where the text sits: -1 at the top, 0 in the middle, 1 at the bottom.
  final double verticalAlign;

  /// How often the text is turned clockwise by 90 degrees.
  final int quarterTurns;
}

/// What the place of a floating drawing is measured from.
enum DocxOrigin {
  /// The edge of the page.
  page,

  /// The edge of the text.
  margin,

  /// The paragraph the drawing belongs to.
  paragraph,
}

/// One coordinate of a floating drawing: [offset] from [origin], or lined up
/// with it when [align] is -1 (start), 0 (middle) or 1 (end).
typedef DocxPlace = ({DocxOrigin origin, double offset, double? align});

/// How a floating drawing is placed.
class DocxFloat {
  /// Creates a placement.
  const DocxFloat({
    required this.x,
    required this.y,
    this.behind = false,
    this.clears = false,
    this.gap = 0,
  });

  /// The place across the page.
  final DocxPlace x;

  /// The place down the page.
  final DocxPlace y;

  /// Whether the text is drawn over the drawing.
  final bool behind;

  /// Whether text keeps clear of the drawing.
  final bool clears;

  /// The space kept free below the drawing.
  final double gap;
}

/// A picture, chart or drawing.
class DocxDrawing extends DocxInline {
  /// Creates a drawing.
  const DocxDrawing({
    required this.size,
    required this.shapes,
    required this.run,
    this.text = '',
    this.float,
  });

  /// The size.
  final Size size;

  /// The parts, in painting order.
  final List<DocxShape> shapes;

  /// The format of the text around it.
  final PptxRun run;

  /// The text of charts and diagrams, which the [shapes] refer to.
  final String text;

  /// The placement, or null for a drawing that stands in the line.
  final DocxFloat? float;
}

/// A table.
class DocxTable extends DocxBlock {
  /// Creates a table.
  const DocxTable({
    required this.columns,
    required this.rows,
    this.indent = 0,
    this.share,
    this.align = TextAlign.left,
  });

  /// The widths of the columns.
  final List<double> columns;

  /// The rows.
  final List<DocxRow> rows;

  /// How far the table is moved in.
  final double indent;

  /// The width as a share of the room there is, or null for the widths of
  /// the columns.
  final double? share;

  /// Where the table sits between the margins.
  final TextAlign align;
}

/// A row of a table.
class DocxRow {
  /// Creates a row.
  const DocxRow({
    required this.cells,
    this.height = 0,
    this.exact = false,
    this.header = false,
    this.whole = false,
  });

  /// The cells.
  final List<DocxCell> cells;

  /// The least height.
  final double height;

  /// Whether [height] is the height whatever the contents.
  final bool exact;

  /// Whether the row is repeated at the top of each page.
  final bool header;

  /// Whether the row is not divided between pages.
  final bool whole;
}

/// How a cell takes part in one merged down the table.
enum DocxMerge {
  /// The cell is not merged.
  none,

  /// The cell is the first of a merged one.
  start,

  /// The cell is covered by the one above.
  covered,
}

/// A cell of a table.
class DocxCell {
  /// Creates a cell.
  const DocxCell({
    required this.blocks,
    required this.column,
    this.span = 1,
    this.merge = DocxMerge.none,
    this.fill,
    this.borders = const [null, null, null, null],
    this.margins = const PptxInsets(7.2, 0, 7.2, 0),
    this.verticalAlign = -1,
    this.quarterTurns = 0,
  });

  /// The contents.
  final List<DocxBlock> blocks;

  /// The first column.
  final int column;

  /// How many columns the cell takes.
  final int span;

  /// Whether the cell is merged with those below or above.
  final DocxMerge merge;

  /// The background, or null.
  final Color? fill;

  /// The left, top, right and bottom lines.
  final List<PptxLine?> borders;

  /// The space around the contents.
  final PptxInsets margins;

  /// Where the contents sit: -1 at the top, 0 in the middle, 1 at the bottom.
  final double verticalAlign;

  /// How often the contents are turned clockwise by 90 degrees.
  final int quarterTurns;

  /// This cell as the first of a merged one, for the top of a page.
  DocxCell starting() => _copy(blocks, DocxMerge.start);

  /// This cell with other contents.
  DocxCell holding(List<DocxBlock> blocks) => _copy(blocks, merge);

  DocxCell _copy(List<DocxBlock> blocks, DocxMerge merge) => DocxCell(
    blocks: blocks,
    column: column,
    span: span,
    merge: merge,
    fill: fill,
    borders: borders,
    margins: margins,
    verticalAlign: verticalAlign,
    quarterTurns: quarterTurns,
  );
}
