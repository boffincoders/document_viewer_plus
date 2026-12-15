import 'dart:math' as math;
import 'dart:ui';

import '../office/heading_outline.dart';
import '../pptx/pptx_model.dart';
import '../pptx/pptx_paint.dart';
import '../pptx/pptx_text.dart';

/// The font size of ordinary text, at 100% zoom.
const double flowFontSize = 16;

/// The font of code.
const String flowCodeFont = 'monospace';

/// The text color.
const Color flowTextColor = Color(0xFF24292F);

/// The space between blocks of text, at 100% zoom.
const double flowBlockGap = 14;

/// How far each level of a quote or list is moved to the right.
const double flowIndent = 26;

/// A page takes a new heading only while it is shorter than this, and any
/// block only while it is shorter than [_fullPage], in characters.
const int _shortPage = 1500;
const int _fullPage = 4000;

const Color _codeFill = Color(0xFFF3F4F6);
const Color _lineColor = Color(0xFFD0D7DE);
const Color _headerFill = Color(0xFFF3F4F6);
const double _quoteBar = 4;
const PptxInsets _codeInsets = PptxInsets(12, 10, 12, 10);
const PptxInsets _cellInsets = PptxInsets(10, 6, 10, 6);
const PptxInsets _noInsets = PptxInsets(0, 0, 0, 0);
const double _narrowestColumn = 56;

/// A part of a text or Markdown document.
sealed class FlowBlock {
  const FlowBlock({this.indent = 0, this.quote = 0, this.gap = flowBlockGap});

  /// How far from the left edge the block starts, without its quote.
  final double indent;

  /// How many quotes the block is in.
  final int quote;

  /// The space above, at 100% zoom.
  final double gap;
}

/// A paragraph, heading, list item or block of code.
final class FlowText extends FlowBlock {
  /// Creates a paragraph.
  const FlowText(
    this.paragraph, {
    this.code = false,
    this.heading = 0,
    super.indent,
    super.quote,
    super.gap,
  });

  /// The text.
  final PptxParagraph paragraph;

  /// Whether the text is a block of code.
  final bool code;

  /// The level of a heading, from 1 to 6, or 0.
  final int heading;
}

/// A table.
final class FlowTable extends FlowBlock {
  /// Creates a table. The first of [rows] is its header.
  const FlowTable(this.rows, {super.indent, super.quote, super.gap});

  /// The cells of each row.
  final List<List<PptxParagraph>> rows;
}

/// A line across the page.
final class FlowRule extends FlowBlock {
  /// Creates a line.
  const FlowRule({super.indent, super.quote, super.gap});
}

/// One page of a text or Markdown document: a stretch of it that is laid out
/// and scrolled to on its own.
class FlowPage {
  /// Creates a page.
  const FlowPage(this.blocks, this.text);

  /// The blocks, in order.
  final List<FlowBlock> blocks;

  /// The text, with a newline after each block.
  final String text;

  /// The shapes that draw this page in [width], with a pixel [scale] wide,
  /// and the height they take.
  ({List<PptxShape> shapes, double height}) layout(double width, double scale) {
    final shapes = <PptxShape>[];
    var y = 0.0;
    for (final block in blocks) {
      if (shapes.isNotEmpty) {
        y += block.gap * scale;
      }
      final left = (block.indent + block.quote * flowIndent) * scale;
      final room = math.max(1.0, width - left);
      final top = y;
      switch (block) {
        case FlowText(:final paragraph, :final code):
          final body = PptxText(
            paragraphs: [paragraph],
            insets: code ? _codeInsets : _noInsets,
          );
          final measured = PptxTextLayout(body, room, scale);
          final height =
              measured.height + (body.insets.top + body.insets.bottom) * scale;
          measured.dispose();
          shapes.add(
            PptxShape(
              rect: Rect.fromLTWH(left, y, room, height),
              text: paragraph.text,
              start: paragraph.start,
              end: paragraph.start + paragraph.text.length,
              body: body,
              fillStyle: code ? const PptxFill([_codeFill]) : null,
            ),
          );
          y += height;
        case FlowTable():
          final shape = _table(block, Offset(left, y), room, scale);
          shapes.add(shape);
          y += shape.rect.height;
        case FlowRule():
          final height = math.max(1.0, 2 * scale);
          shapes.add(_box(Rect.fromLTWH(left, y, room, height), _lineColor));
          y += height;
      }
      for (var level = 0; level < block.quote; level++) {
        // The bar joins up with that of the block above.
        shapes.add(
          _box(
            Rect.fromLTWH(
              (block.indent + level * flowIndent) * scale,
              top,
              _quoteBar * scale,
              y - top,
            ),
            _lineColor,
          ),
        );
      }
    }
    return (shapes: shapes, height: y);
  }
}

PptxShape _box(Rect rect, Color color) => PptxShape(
  rect: rect,
  text: '',
  start: 0,
  end: 0,
  fillStyle: PptxFill([color]),
);

PptxShape _table(FlowTable block, Offset at, double room, double scale) {
  final columns = block.rows.fold(0, (most, row) => math.max(most, row.length));
  PptxText text(PptxParagraph paragraph, {required bool wrap}) =>
      PptxText(paragraphs: [paragraph], insets: _cellInsets, wrap: wrap);
  final widths = List<double>.filled(columns, _narrowestColumn);
  for (final row in block.rows) {
    for (var c = 0; c < row.length; c++) {
      final measured = PptxTextLayout(text(row[c], wrap: false), room, 1);
      widths[c] = math.max(widths[c], measured.width);
      measured.dispose();
    }
  }
  // Columns too wide for the page share what is left once the narrow ones
  // have what they need.
  final most = room / scale;
  if (widths.fold<double>(0, (sum, width) => sum + width) > most) {
    final order = [for (var c = 0; c < columns; c++) c]
      ..sort((a, b) => widths[a].compareTo(widths[b]));
    var left = most;
    for (var i = 0; i < columns; i++) {
      final share = math.max(left / (columns - i), _narrowestColumn / 2);
      widths[order[i]] = math.min(widths[order[i]], share);
      left -= widths[order[i]];
    }
  }
  const line = PptxLine(color: _lineColor, width: 1);
  final table = PptxTable(
    columnWidths: widths,
    rowHeights: List.filled(block.rows.length, 0),
    rows: [
      for (final (r, row) in block.rows.indexed)
        [
          for (final paragraph in row)
            PptxCell(
              text: text(paragraph, wrap: true),
              start: paragraph.start,
              end: paragraph.start + paragraph.text.length,
              fill: r == 0 ? const PptxFill([_headerFill]) : null,
              borders: const [line, line, line, line],
            ),
        ],
    ],
  );
  final layout = PptxTableLayout(table, scale);
  final cells = block.rows.expand((row) => row);
  return PptxShape(
    rect: at & Size(layout.columns.last, layout.rows.last),
    text: cells.map((cell) => cell.text).join('\t'),
    start: cells.first.start,
    end: cells.last.start + cells.last.text.length,
    table: table,
  );
}

/// Collects blocks into pages.
final class FlowBuilder {
  /// The finished pages.
  final List<FlowPage> pages = [];

  /// The headings, with the page each is on.
  final List<DocumentHeading> headings = [];

  final List<FlowBlock> _blocks = [];
  StringBuffer _text = StringBuffer();

  /// The index of the page being filled.
  int get page => pages.length;

  /// Where the next block starts in the text of its page.
  int get offset => _text.length;

  /// Starts a new page when this one is long enough for a block to begin
  /// the next. A top-level [heading] does so sooner.
  void prepare({bool heading = false}) {
    if (_text.length > (heading ? _shortPage : _fullPage)) {
      endPage();
    }
  }

  /// Adds [block] and the [text] it shows.
  void add(FlowBlock block, String text) {
    _blocks.add(block);
    _text.writeln(text);
  }

  /// Ends the current page if it has anything on it.
  void endPage() {
    if (_blocks.isNotEmpty) {
      pages.add(FlowPage(List.of(_blocks), _text.toString()));
      _blocks.clear();
      _text = StringBuffer();
    }
  }

  /// Ends the document.
  FlowDocument finish() {
    endPage();
    return FlowDocument(
      pages.isEmpty ? const [FlowPage([], '')] : pages,
      headings,
    );
  }
}

/// The most lines and characters of one block of plain text.
const int _blockLines = 20;
const int _blockLength = 2000;

/// A text or Markdown document, ready to lay out.
class FlowDocument {
  /// Creates a document.
  const FlowDocument(this.pages, this.headings);

  /// Plain [text], with its line breaks kept.
  factory FlowDocument.plain(String text) {
    final builder = FlowBuilder();
    final lines = <String>[];
    var length = 0;
    var blank = 0;
    void flush() {
      if (lines.isEmpty) {
        return;
      }
      builder.prepare();
      final block = lines.join('\n');
      builder.add(
        FlowText(
          PptxParagraph(
            runs: [
              PptxRun(
                text: block,
                fontSize: flowFontSize,
                color: flowTextColor,
              ),
            ],
            start: builder.offset,
          ),
          gap: blank * flowFontSize * 1.2,
        ),
        block,
      );
      lines.clear();
      length = 0;
      blank = 0;
    }

    for (var line in text.replaceAll('\t', '    ').split('\n')) {
      if (line.contains('\f')) {
        // A form feed starts a new page.
        flush();
        builder.endPage();
        line = line.replaceAll('\f', '');
      }
      if (line.trim().isEmpty) {
        flush();
        blank++;
        continue;
      }
      while (line.length > _blockLength) {
        final space = line.lastIndexOf(' ', _blockLength);
        final cut = space > 0 ? space + 1 : _blockLength;
        lines.add(line.substring(0, cut));
        flush();
        line = line.substring(cut);
      }
      lines.add(line);
      length += line.length;
      if (lines.length >= _blockLines || length > _blockLength) {
        flush();
      }
    }
    flush();
    return builder.finish();
  }

  /// The pages; at least one.
  final List<FlowPage> pages;

  /// The headings, in order.
  final List<DocumentHeading> headings;
}
