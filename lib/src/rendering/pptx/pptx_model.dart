import 'dart:typed_data';
import 'dart:ui';

import '../drawing/chart_data.dart';

/// The default space between a shape's edge and its text, 0.1 by 0.05
/// inches, in pixels.
const PptxInsets pptxTextInsets = PptxInsets(9.6, 4.8, 9.6, 4.8);

/// The font size, in pixels, of text that sets none (18 points).
const double pptxDefaultFontSize = 24;

/// The text color of a presentation that defines no theme.
const Color pptxDefaultTextColor = Color(0xFF222222);

/// The space between the edges of a shape and its text, in slide pixels.
class PptxInsets {
  /// Creates insets.
  const PptxInsets(this.left, this.top, this.right, this.bottom);

  /// The space on the left.
  final double left;

  /// The space at the top.
  final double top;

  /// The space on the right.
  final double right;

  /// The space at the bottom.
  final double bottom;
}

/// A color, or a blend of several, that fills a shape.
class PptxFill {
  /// A plain fill, or a gradient when [colors] has more than one color.
  const PptxFill(
    this.colors, {
    this.stops = const [],
    this.angle = 0,
    this.radial = false,
  });

  /// The colors, at [stops].
  final List<Color> colors;

  /// Where each color sits, from 0 to 1.
  final List<double> stops;

  /// The direction of a linear gradient in radians, clockwise from the
  /// right.
  final double angle;

  /// Whether the gradient runs out from the middle.
  final bool radial;
}

/// A line around a shape, or the shape itself when it is a connector.
class PptxLine {
  /// Creates a line.
  const PptxLine({
    required this.color,
    required this.width,
    this.dashes = const [],
    this.startArrow = false,
    this.endArrow = false,
  });

  /// The color.
  final Color color;

  /// The width in slide pixels.
  final double width;

  /// The lengths of dashes and gaps in slide pixels; empty for solid.
  final List<double> dashes;

  /// Whether the line starts with an arrowhead.
  final bool startArrow;

  /// Whether the line ends with an arrowhead.
  final bool endArrow;
}

/// Text with one format.
class PptxRun {
  /// Creates a run.
  const PptxRun({
    required this.text,
    this.fontSize = pptxDefaultFontSize,
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.strike = false,
    this.color = pptxDefaultTextColor,
    this.highlight,
    this.letterSpacing = 0,
    this.font,
    this.raised = 0,
    this.capitals = false,
    this.link,
    this.slideLink,
    this.box,
  });

  /// The text.
  final String text;

  /// The font size in slide pixels.
  final double fontSize;

  /// Whether the text is bold.
  final bool bold;

  /// Whether the text is italic.
  final bool italic;

  /// Whether the text is underlined.
  final bool underline;

  /// Whether the text is struck through.
  final bool strike;

  /// The text color.
  final Color color;

  /// The color behind the text, or null.
  final Color? highlight;

  /// Extra space between letters, in slide pixels.
  final double letterSpacing;

  /// The font family, or null for the viewer's own.
  final String? font;

  /// Above 0 for superscript, below 0 for subscript.
  final int raised;

  /// Whether the text is shown in capitals.
  final bool capitals;

  /// An external link on this text.
  final Uri? link;

  /// The zero-based slide this text links to.
  final int? slideLink;

  /// Empty room in the line in place of the text, such as a tab or the place
  /// of a picture, in slide pixels.
  final Size? box;

  /// This run with other [text], and the room [box] in its place.
  PptxRun withText(String text, {Size? box}) => _copy(text, box, slideLink);

  /// This run as a link to [page], or without one.
  PptxRun toPage(int? page) => _copy(text, box, page);

  PptxRun _copy(String text, Size? box, int? slideLink) => PptxRun(
    text: text,
    fontSize: fontSize,
    bold: bold,
    italic: italic,
    underline: underline,
    strike: strike,
    color: color,
    highlight: highlight,
    letterSpacing: letterSpacing,
    font: font,
    raised: raised,
    capitals: capitals,
    link: link,
    slideLink: slideLink,
    box: box,
  );
}

/// One paragraph of a text box.
class PptxParagraph {
  /// Creates a paragraph. [start] is its place in the slide text.
  const PptxParagraph({
    required this.runs,
    required this.start,
    this.align = TextAlign.left,
    this.bullet,
    this.indent = 0,
    this.hanging = 0,
    this.spaceBefore = 0,
    this.spaceAfter = 0,
    this.lineHeight = 1,
    this.exactLineHeight,
    this.rightToLeft = false,
  });

  /// The runs; at least one, which may be empty.
  final List<PptxRun> runs;

  /// The offset of the first character in the slide text, or -1 for text
  /// that is drawn but not searched.
  final int start;

  /// How the lines are aligned.
  final TextAlign align;

  /// The bullet or number before the first line, or null.
  final PptxRun? bullet;

  /// The left margin of the text in slide pixels.
  final double indent;

  /// How far left of [indent] the bullet starts.
  final double hanging;

  /// The space above, in slide pixels.
  final double spaceBefore;

  /// The space below, in slide pixels.
  final double spaceAfter;

  /// The line spacing as a multiple of single spacing.
  final double lineHeight;

  /// The line spacing in slide pixels, when the file fixes it.
  final double? exactLineHeight;

  /// Whether the paragraph reads from right to left.
  final bool rightToLeft;

  /// The text of the runs.
  String get text => runs.map((run) => run.text).join();

  PptxParagraph _later(int characters) => PptxParagraph(
    runs: runs,
    start: start < 0 ? start : start + characters,
    align: align,
    bullet: bullet,
    indent: indent,
    hanging: hanging,
    spaceBefore: spaceBefore,
    spaceAfter: spaceAfter,
    lineHeight: lineHeight,
    exactLineHeight: exactLineHeight,
    rightToLeft: rightToLeft,
  );
}

/// The text in a shape or a table cell.
class PptxText {
  /// Creates a text body.
  const PptxText({
    required this.paragraphs,
    this.insets = pptxTextInsets,
    this.verticalAlign = -1,
    this.wrap = true,
    this.quarterTurns = 0,
  });

  /// The paragraphs, in order.
  final List<PptxParagraph> paragraphs;

  /// The space around the text.
  final PptxInsets insets;

  /// Where the text sits: -1 at the top, 0 in the middle, 1 at the bottom.
  final double verticalAlign;

  /// Whether long lines wrap at the shape's edge.
  final bool wrap;

  /// How many quarter turns clockwise the text is rotated.
  final int quarterTurns;

  /// Whether there is nothing to draw.
  bool get isEmpty => paragraphs.every((p) => p.text.trim().isEmpty);

  PptxText _later(int characters) => PptxText(
    paragraphs: [
      for (final paragraph in paragraphs) paragraph._later(characters),
    ],
    insets: insets,
    verticalAlign: verticalAlign,
    wrap: wrap,
    quarterTurns: quarterTurns,
  );
}

/// A cell of a table.
class PptxCell {
  /// Creates a cell whose text is at [start, end) in the slide text.
  const PptxCell({
    required this.text,
    required this.start,
    required this.end,
    this.fill,
    this.borders = const [null, null, null, null],
    this.columnSpan = 1,
    this.rowSpan = 1,
    this.covered = false,
  });

  /// The cell's text.
  final PptxText text;

  /// The start of the cell's text in the slide text.
  final int start;

  /// The end of the cell's text in the slide text, exclusive.
  final int end;

  /// The background, or null.
  final PptxFill? fill;

  /// The left, top, right and bottom lines.
  final List<PptxLine?> borders;

  /// How many columns the cell covers.
  final int columnSpan;

  /// How many rows the cell covers.
  final int rowSpan;

  /// Whether a merged cell covers this one.
  final bool covered;
}

/// A table on a slide.
class PptxTable {
  /// Creates a table.
  const PptxTable({
    required this.columnWidths,
    required this.rowHeights,
    required this.rows,
  });

  /// The column widths in slide pixels.
  final List<double> columnWidths;

  /// The least height of each row in slide pixels.
  final List<double> rowHeights;

  /// The cells of each row.
  final List<List<PptxCell>> rows;
}

/// One drawn object on a slide.
class PptxShape {
  /// Creates a shape. [text] occupies [start, end) in the slide text.
  const PptxShape({
    required this.rect,
    required this.text,
    required this.start,
    required this.end,
    this.geometry = 'rect',
    this.adjust = const {},
    this.outline,
    this.fillStyle,
    this.line,
    this.shadow,
    this.rotation = 0,
    this.flipX = false,
    this.flipY = false,
    this.body,
    this.imageBytes,
    this.crop = Rect.zero,
    this.chart,
    this.table,
    this.link,
    this.slideLink,
  });

  /// The shape bounds in slide pixels, before rotation.
  final Rect rect;

  /// The shape's text, with a newline between paragraphs and a tab between
  /// table cells.
  final String text;

  /// The start of [text] in [PptxSlide.text]. Equal to [end] for shapes
  /// from the slide's layout or master, which are drawn but not searched.
  final int start;

  /// The end of [text] in [PptxSlide.text], exclusive.
  final int end;

  /// The name of the preset outline, such as `roundRect`.
  final String geometry;

  /// Adjustments of the preset outline, by name.
  final Map<String, double> adjust;

  /// The shape's own outline for a size, when it is not a preset one.
  final Path? Function(Size size)? outline;

  /// The fill, or null for none.
  final PptxFill? fillStyle;

  /// The outline's line, or null for none.
  final PptxLine? line;

  /// The shadow's color, offset and blur, or null for none.
  final ({Color color, Offset offset, double blur})? shadow;

  /// The clockwise rotation around the middle, in radians.
  final double rotation;

  /// Whether the outline is mirrored left to right.
  final bool flipX;

  /// Whether the outline is mirrored top to bottom.
  final bool flipY;

  /// The formatted text, or null when the shape has none.
  final PptxText? body;

  /// A picture's bytes, when the shape is a picture.
  final Uint8List? imageBytes;

  /// The share of the picture cut off at each side.
  final Rect crop;

  /// A chart, when the shape is one.
  final ChartData? chart;

  /// A table, when the shape is one.
  final PptxTable? table;

  /// An external link.
  final Uri? link;

  /// The zero-based slide a link inside the presentation points at.
  final int? slideLink;

  /// The color of a plain fill, or null for none or a gradient.
  Color? get fill =>
      fillStyle?.colors.length == 1 ? fillStyle!.colors.single : null;

  /// This shape with the bounds [rect], turned by [rotation] more, with its
  /// text [characters] further on in the text of the page. [link] replaces its link.
  PptxShape placed(
    Rect rect, {
    int characters = 0,
    double rotation = 0,
    Uri? link,
  }) => PptxShape(
    rect: rect,
    text: text,
    start: start + characters,
    end: end + characters,
    geometry: geometry,
    adjust: adjust,
    outline: outline,
    fillStyle: fillStyle,
    line: line,
    shadow: shadow,
    rotation: this.rotation + rotation,
    flipX: flipX,
    flipY: flipY,
    body: body?._later(characters),
    imageBytes: imageBytes,
    crop: crop,
    chart: chart,
    table: table,
    link: link ?? this.link,
    slideLink: slideLink,
  );

  PptxRun? get _firstRun => body?.paragraphs.expand((p) => p.runs).firstOrNull;

  /// The font size in pixels of the first text.
  double get fontSize => _firstRun?.fontSize ?? pptxDefaultFontSize;

  /// Whether the first text is bold.
  bool get bold => _firstRun?.bold ?? false;

  /// The color of the first text.
  Color get color => _firstRun?.color ?? pptxDefaultTextColor;

  /// The alignment of the first paragraph.
  TextAlign get textAlign =>
      body?.paragraphs.firstOrNull?.align ?? TextAlign.left;

  /// Where the text sits: -1 at the top, 0 in the middle, 1 at the bottom.
  double get verticalAlign => body?.verticalAlign ?? -1;
}

/// One slide, which the viewer treats as a page.
class PptxSlide {
  /// Creates a slide.
  const PptxSlide({
    required this.shapes,
    required this.text,
    this.title = '',
    this.background = const Color(0xFFFFFFFF),
    this.backgroundFill,
    this.backgroundImage,
  });

  /// The shapes in painting order, those of the master and layout first.
  final List<PptxShape> shapes;

  /// The slide text, with a newline between shapes.
  final String text;

  /// The text of the slide's title, or empty.
  final String title;

  /// The slide background color.
  final Color background;

  /// A gradient drawn over [background], or null.
  final PptxFill? backgroundFill;

  /// A picture stretched over the whole slide, drawn over [background].
  final Uint8List? backgroundImage;
}
