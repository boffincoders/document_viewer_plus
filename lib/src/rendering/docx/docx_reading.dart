import 'dart:math' as math;

import 'package:flutter/painting.dart';

import '../pptx/pptx_model.dart';
import 'docx_blocks.dart';
import 'docx_laid.dart';
import 'docx_layout.dart';
import 'docx_lines.dart';
import 'docx_model.dart';

/// The most space kept above or below a paragraph.
const double _mostSpace = 48;

/// The most a column of a table grows to hold its longest word.
const double _mostWord = 160;

/// The most of a line a hanging indent may take.
const double _mostHanging = 1 / 3;

/// The least height of a drawing on its own, which a line across has not.
const double _leastDrawing = 12;

/// Room for rounding in the width of a word.
const double _wordSlack = 1;

/// The share of a page from which a drawing behind the text is its
/// background.
const double _pageShare = 0.7;

/// The width parts are measured at when only their text is needed.
const double _textWidth = 600;

/// How long parts are measured before the app may draw a frame.
const Duration _slice = Duration(milliseconds: 8);

/// A block of a [DocxReadingPart]. The shapes are placed from its top left
/// corner and are drawn at [scale], which is below 1 for what is too wide.
typedef DocxReadingBlock = ({
  double top,
  double scale,
  Size size,
  List<PptxShape> shapes,
});

/// A part of a Word document laid out in one column.
class DocxReadingPart {
  /// Creates a part.
  const DocxReadingPart({
    required this.size,
    required this.blocks,
    required this.text,
    required this.marks,
  });

  /// The width of the column and the height of the part.
  final Size size;

  /// The contents, from top to bottom.
  final List<DocxReadingBlock> blocks;

  /// The text, which is the same at every width.
  final String text;

  /// How far down the part each bookmark is. See [DocxReading.markOf].
  final Map<int, double> marks;

  /// How far down the part the character at [offset] of [text] is.
  double topOf(int offset) {
    for (final block in blocks) {
      for (final shape in block.shapes) {
        if (offset >= shape.start && offset < shape.end) {
          return block.top +
              (shape.rect.top + _lineOf(shape, offset)) * block.scale;
        }
      }
    }
    return 0;
  }

  static double _lineOf(PptxShape shape, int offset) {
    final paragraph = shape.body?.paragraphs.firstOrNull;
    if (paragraph == null || paragraph.start < 0) {
      return 0;
    }
    // A box counts as one character where text is measured, whatever text
    // it stands for.
    var left = offset - paragraph.start;
    var at = 0;
    for (final run in paragraph.runs) {
      final length = run.text.length;
      if (left < length) {
        at += run.box == null ? left : 0;
        break;
      }
      left -= length;
      at += run.box == null ? length : 1;
    }
    return docxCaretTop(paragraph, shape.rect.width, at);
  }
}

typedef _Item = ({DocxBlock block, double width, double height});

/// A Word document in one column of any width, without pages.
///
/// The column is cut into parts where the pages start, so a part holds what
/// begins on the page with the same index. Headers, footers and the empty
/// room of pages are left out.
///
/// ```dart
/// final file = parseDocx(bytes);
/// final reading = DocxReading(file, await layoutDocx(file));
/// final top = reading.layout(0, 320); // For a column 320 pixels wide.
/// ```
class DocxReading {
  /// Creates the column of [file], whose pages are [pages].
  DocxReading(this.file, this.pages)
    : _parts = List.generate(pages.pages.length, (_) => []) {
    var part = 0;
    for (final section in file.sections) {
      final width = math.max(
        1.0,
        section.size.width - section.margins.left - section.margins.right,
      );
      for (final block in section.blocks) {
        for (final (piece, start) in _cut(block, part)) {
          part = start;
          _parts[part].add((
            block: piece,
            width: width,
            height: section.size.height,
          ));
        }
      }
    }
    for (var i = 0; i < _parts.length; i++) {
      _find(_parts[i].map((item) => item.block), i);
    }
    _find(file.endnotes.expand((note) => note), _parts.length - 1);
  }

  /// The document.
  final DocxFile file;

  /// Its pages.
  final DocxPages pages;

  final List<List<_Item>> _parts;
  final Map<int, int> _partOf = {};

  /// The number of parts, which is the number of pages.
  int get length => _parts.length;

  /// The bookmark of the heading at [index] of [DocxPages.headings]. The
  /// bookmarks of the document are not negative.
  static int markOf(int index) => -index - 1;

  /// The part [bookmark] is in, or null.
  int? partOf(int bookmark) => _partOf[bookmark];

  void _find(Iterable<DocxBlock> blocks, int part) {
    for (final block in blocks) {
      switch (block) {
        case DocxParagraph():
          for (final bookmark in _marks(block)) {
            _partOf.putIfAbsent(bookmark, () => part);
          }
        case DocxTable():
          for (final cell in block.rows.expand((row) => row.cells)) {
            _find(cell.blocks, part);
          }
      }
    }
  }

  List<int> _marks(DocxParagraph paragraph) => [
    ...paragraph.bookmarks,
    if (pages.titles[paragraph] case final int index) markOf(index),
  ];

  /// [block] with the part it is in, which is [part] or a later one. A table
  /// that goes on over pages is divided between its rows.
  Iterable<(DocxBlock, int)> _cut(DocxBlock block, int part) sync* {
    if (block is! DocxTable) {
      yield (block, math.max(part, _start([block]) ?? part));
      return;
    }
    var at = part;
    var from = 0;
    for (var r = 0; r < block.rows.length; r++) {
      final cells = block.rows[r].cells;
      final start = _start(cells.expand((cell) => cell.blocks)) ?? at;
      if (start <= at || cells.any((cell) => cell.merge == DocxMerge.covered)) {
        continue;
      }
      if (r > from) {
        yield (_rows(block, block.rows.sublist(from, r)), at);
      }
      at = start;
      from = r;
    }
    yield (from == 0 ? block : _rows(block, block.rows.sublist(from)), at);
  }

  int? _start(Iterable<DocxBlock> blocks) {
    for (final block in blocks) {
      final start = switch (block) {
        DocxParagraph() => pages.starts[block],
        DocxTable() => _start(
          block.rows.expand((row) => row.cells).expand((cell) => cell.blocks),
        ),
      };
      if (start != null) {
        return start;
      }
    }
    return null;
  }

  static DocxTable _rows(DocxTable table, List<DocxRow> rows) => DocxTable(
    columns: table.columns,
    rows: rows,
    share: table.share,
    align: table.align,
  );

  List<String>? _text;

  /// The text of every part. It is read in short pieces, so that the app
  /// stays responsive; [check] runs between them and may throw to stop.
  Future<List<String>> text({void Function()? check}) async {
    if (_text case final text?) {
      return text;
    }
    final found = <String>[];
    final clock = Stopwatch()..start();
    for (var i = 0; i < length; i++) {
      check?.call();
      found.add(layout(i, _textWidth).text);
      if (clock.elapsed > _slice) {
        await Future<void>.delayed(Duration.zero);
        clock.reset();
      }
    }
    return _text = found;
  }

  static bool _isFilled(List<_Item> part) => part.isNotEmpty;

  /// Lays the part at [index] out in a column [width] wide.
  DocxReadingPart layout(int index, double width) {
    final layout = _PartLayout(this, index, width);
    if (_parts.take(index).lastWhere(_isFilled, orElse: () => const []) case [
      ...,
      final item,
    ]) {
      layout.follow(item.block);
    }
    for (final item in _parts[index]) {
      layout.add(item);
    }
    layout.addNotes();
    if (index == length - 1 && file.endnotes.isNotEmpty) {
      layout.addRule();
      file.endnotes.forEach(layout.addNote);
    }
    return layout.finish();
  }
}

/// Lays out one part.
final class _PartLayout {
  _PartLayout(this.reading, int index, this.width)
    : measurer = DocxMeasurer(
        reading.file,
        number: reading.pages.pages[index].number,
        total: reading.length,
      );

  final DocxReading reading;
  final double width;
  final DocxMeasurer measurer;

  final StringBuffer _text = StringBuffer();
  final List<DocxReadingBlock> _blocks = [];
  final Map<int, double> _marks = {};
  final Set<int> _notes = {};
  double _y = 0;

  /// How much the indents of the section shrink.
  double _shrink = 1;

  /// The height of the page the blocks were made for.
  double _page = 1;

  DocxBlock? _before;

  /// Whether nothing but empty paragraphs came last.
  bool _blank = true;

  /// Keeps the space below [block], which ends the part before.
  void follow(DocxBlock block) => _before = switch (block) {
    DocxParagraph() => _paragraph(block, const []),
    DocxTable() => block,
  };

  void add(_Item item) {
    _page = item.height;
    _shrink = math.min(1, width / item.width);
    final block = item.block;
    if (block is DocxTable) {
      _blank = false;
      _put(_table(block));
      return;
    }
    final paragraph = block as DocxParagraph;
    final (:above, :rest) = _unfold(paragraph);
    final blank = above.isEmpty && _isBlank(paragraph);
    if (blank && _blank) {
      // Rows of empty paragraphs only fill pages.
      for (final mark in reading._marks(paragraph)) {
        _marks.putIfAbsent(mark, () => _y);
      }
      return;
    }
    _blank = blank;
    above.forEach(_put);
    if (rest != null) {
      _put(rest);
    }
  }

  void addNotes() {
    if (_notes.isEmpty) {
      return;
    }
    final notes = _notes.toList();
    addRule();
    for (final index in notes) {
      if (reading.file.footnotes.elementAtOrNull(index) case final note?) {
        addNote(note);
      }
    }
  }

  void addRule() {
    _draw(DocxNoteLine(), docxNoteLineRoom, 1);
    _y += docxNoteLineRoom;
    _before = null;
  }

  void addNote(List<DocxBlock> note) {
    for (final block in note) {
      _put(switch (block) {
        DocxParagraph() => _paragraph(block, block.inlines),
        DocxTable() => _table(block),
      });
    }
  }

  DocxReadingPart finish() => DocxReadingPart(
    size: Size(width, _y),
    blocks: _blocks,
    text: _text.toString(),
    marks: _marks,
  );

  static bool _isBlank(DocxParagraph paragraph) =>
      paragraph.label == null &&
      paragraph.format.box.isEmpty &&
      paragraph.inlines.every(
        (part) => switch (part) {
          DocxText(:final run) => run.text.trim().isEmpty,
          DocxTab() || DocxPageBreak() => true,
          _ => false,
        },
      );

  /// Places [block] below the others. A table or a drawing on its own that
  /// needs more than the width is drawn smaller as a whole.
  void _put(DocxBlock block) {
    final gap = docxGap(_before, block);
    _before = block;
    var scale = 1.0;
    final DocxLaid laid;
    if (block is DocxTable) {
      final least = _leastColumns(block);
      final sum = least.fold(0.0, (total, column) => total + column);
      scale = math.min(1, width / math.max(sum, 1));
      laid = measurer.table(block, width / scale, least: least);
    } else {
      final only = (block as DocxParagraph).inlines.singleOrNull;
      if (only is DocxDrawing) {
        scale = math.min(1, width / math.max(only.size.width, 1));
      }
      laid = measurer.block(block, width / scale);
    }
    _draw(laid, gap, scale);
  }

  void _draw(DocxLaid laid, double gap, double scale) {
    _y += gap;
    final size = Size(width / scale, laid.height);
    final canvas = DocxCanvas(
      size,
      Offset.zero & size,
      // The viewer looks up where in the column a bookmark is.
      (bookmark) => reading.partOf(bookmark) == null ? null : bookmark,
      text: _text,
    );
    laid.draw(canvas, Offset.zero);
    for (final MapEntry(key: mark, value: top) in canvas.marks.entries) {
      _marks.putIfAbsent(mark, () => _y + top * scale);
    }
    for (final paragraph in laid.paragraphs) {
      _notes.addAll(paragraph.notes);
    }
    _blocks.add((top: _y, scale: scale, size: size, shapes: canvas.shapes));
    _y += size.height * scale;
  }

  /// Takes the drawings out of [paragraph] that stand beside its text or
  /// hold text themselves, whatever the width: the order of the text must
  /// not change with it. [rest] is null when nothing else was in it.
  ({List<DocxBlock> above, DocxBlock? rest}) _unfold(DocxParagraph paragraph) {
    final above = <DocxBlock>[];
    final kept = <DocxInline>[];
    for (final part in paragraph.inlines) {
      if (part is! DocxDrawing || part.float == null && !_holdsText(part)) {
        kept.add(part);
      } else if (!_isBackground(part)) {
        above.add(_alone(part, paragraph));
      }
    }
    final changed = kept.length < paragraph.inlines.length;
    final rest = _paragraph(paragraph, kept);
    return (
      above: above,
      rest: changed && _isBlank(rest) && rest.bookmarks.isEmpty ? null : rest,
    );
  }

  static bool _holdsText(DocxDrawing drawing) =>
      drawing.shapes.any((shape) => shape.blocks.isNotEmpty);

  bool _isBackground(DocxDrawing drawing) =>
      (drawing.float?.behind ?? false) &&
      drawing.size.height > _page * _pageShare;

  /// [drawing] as a block of its own.
  DocxBlock _alone(DocxDrawing drawing, DocxParagraph owner) {
    final align = switch (drawing.float?.x.align) {
      0 => TextAlign.center,
      1 => TextAlign.right,
      _ => TextAlign.left,
    };
    final only = drawing.shapes.length == 1 ? drawing.shapes.first : null;
    if (only != null &&
        only.blocks.isNotEmpty &&
        only.quarterTurns == 0 &&
        only.shape.rotation == 0 &&
        only.shape.imageBytes == null &&
        drawing.text.isEmpty &&
        drawing.size.width > width) {
      // A text box becomes a frame around text that fits the column.
      final line = only.shape.line;
      return DocxTable(
        columns: [width],
        rows: [
          DocxRow(
            cells: [
              DocxCell(
                blocks: _nested(only.blocks),
                column: 0,
                fill: only.shape.fillStyle?.colors.firstOrNull,
                borders: [line, line, line, line],
                margins: only.insets,
              ),
            ],
          ),
        ],
      );
    }
    return DocxParagraph(
      inlines: [
        DocxDrawing(
          size: Size(
            drawing.size.width,
            math.max(drawing.size.height, _leastDrawing),
          ),
          shapes: drawing.shapes,
          run: drawing.run,
          text: drawing.text,
        ),
      ],
      mark: owner.mark,
      format: DocxFormat(align: align),
    );
  }

  DocxParagraph _paragraph(DocxParagraph paragraph, List<DocxInline> inlines) {
    final format = paragraph.format;
    final hanging = format.firstLine < 0
        ? math.min(-format.firstLine, width * _mostHanging)
        : 0.0;
    double space(double value) => math.min(value, _mostSpace);
    return DocxParagraph(
      inlines: inlines,
      mark: paragraph.mark,
      label: paragraph.label,
      heading: paragraph.heading,
      bookmarks: reading._marks(paragraph),
      format: format.placed(
        // Stretched lines leave holes in a narrow column.
        align: format.align == TextAlign.justify
            ? (format.rightToLeft ? TextAlign.right : TextAlign.left)
            : format.align,
        left: math.max(0, (format.left - hanging) * _shrink) + hanging,
        right: math.max(0, format.right * _shrink),
        firstLine: hanging > 0 ? -hanging : format.firstLine * _shrink,
        before: space(format.before),
        after: space(format.after),
        tabs: _shrink == 1
            ? format.tabs
            : [
                for (final (:at, :align, :leader) in format.tabs)
                  (at: at * _shrink, align: align, leader: leader),
              ],
      ),
    );
  }

  /// Blocks inside a cell or a frame, where every drawing stands in line.
  List<DocxBlock> _nested(List<DocxBlock> blocks) => [
    for (final block in blocks)
      switch (block) {
        DocxTable() => _table(block),
        DocxParagraph() => _paragraph(block, [
          for (final part in block.inlines)
            if (part is DocxDrawing)
              DocxDrawing(
                size: part.size,
                shapes: part.shapes,
                run: part.run,
                text: part.text,
              )
            else
              part,
        ]),
      },
  ];

  DocxTable _table(DocxTable table) => DocxTable(
    columns: table.columns,
    share: table.share,
    align: table.align,
    rows: [
      for (final row in table.rows)
        DocxRow(
          // Narrower columns need higher rows.
          height: row.exact ? 0 : row.height,
          cells: [
            for (final cell in row.cells) cell.holding(_nested(cell.blocks)),
          ],
        ),
    ],
  );

  /// The width the longest word of each column of [table] needs.
  static List<double> _leastColumns(DocxTable table) {
    final least = List.filled(table.columns.length, 1.0);
    final longest = <int, (PptxRun, double)>{};
    for (final cell in table.rows.expand((row) => row.cells)) {
      if (cell.span != 1 ||
          cell.quarterTurns.isOdd ||
          cell.column >= least.length) {
        continue;
      }
      final around = cell.margins.left + cell.margins.right;
      for (final paragraph in cell.blocks.whereType<DocxParagraph>()) {
        final beside = around + paragraph.format.left + paragraph.format.right;
        least[cell.column] = math.max(least[cell.column], beside + 1);
        for (final text in paragraph.inlines.whereType<DocxText>()) {
          for (final word in text.run.text.split(_space)) {
            final size = word.length * text.run.fontSize;
            final most = longest[cell.column];
            if (word.isNotEmpty &&
                (most == null ||
                    size > most.$1.text.length * most.$1.fontSize)) {
              longest[cell.column] = (text.run.withText(word), beside);
            }
          }
        }
      }
    }
    for (final MapEntry(key: column, value: (word, beside))
        in longest.entries) {
      final needed = docxNaturalWidth(
        DocxParagraph(inlines: [DocxText(word)], mark: word),
      );
      least[column] = math.max(
        least[column],
        math.min(needed + _wordSlack, _mostWord) + beside,
      );
    }
    return least;
  }

  static final RegExp _space = RegExp(r'\s+');
}
