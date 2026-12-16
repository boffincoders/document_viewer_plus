import 'dart:ui';

import '../office/heading_outline.dart';
import '../pptx/pptx_model.dart';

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
