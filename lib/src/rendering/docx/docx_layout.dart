import 'dart:math' as math;

import 'package:flutter/painting.dart';

import '../office/heading_outline.dart';
import '../pptx/pptx_model.dart';
import 'docx_blocks.dart';
import 'docx_laid.dart';
import 'docx_lines.dart';
import 'docx_model.dart';
import 'docx_styles.dart';

/// How long pages are laid out before the app may draw a frame.
const Duration _slice = Duration(milliseconds: 8);

/// How much taller than its paper a page may become to hold what Word put on
/// it, as a share of the height. Other fonts need slightly more room.
const double _mostGrowth = 0.25;

/// The least height left for text between a header and a footer.
const double _leastText = 48;

/// The difference that still counts as a fit.
const double _cornerSlack = 0.01;

/// The most of the page a drawing may take and still push text away.
const double _mostBlocked = 0.7;

/// A page of a Word document, ready to be drawn.
class DocxPage {
  /// Creates a page.
  const DocxPage({
    required this.size,
    required this.shapes,
    required this.text,
    this.number = '',
  });

  /// The size in pixels.
  final Size size;

  /// What is on the page, in painting order.
  final List<PptxShape> shapes;

  /// The text, which the shapes refer to by place.
  final String text;

  /// The page number as it is shown.
  final String number;
}

/// The pages of a Word document.
class DocxPages {
  /// Creates pages.
  const DocxPages({
    required this.pages,
    required this.headings,
    required this.background,
    this.starts = const {},
    this.titles = const {},
  });

  /// The pages; at least one.
  final List<DocxPage> pages;

  /// The headings with the page each is on.
  final List<DocumentHeading> headings;

  /// The color of the pages.
  final Color background;

  /// The page each paragraph starts on.
  final Map<DocxParagraph, int> starts;

  /// The place in [headings] of each paragraph that is one.
  final Map<DocxParagraph, int> titles;
}

/// Lays [file] out on pages.
///
/// Pages start where Word saved that they do, at page breaks, and where the
/// text reaches the end of the page. The work is done in short pieces so
/// that the app stays responsive; [check] runs between them and may throw to
/// stop.
///
/// ```dart
/// final pages = await layoutDocx(parseDocx(bytes));
/// print(pages.pages.length);
/// ```
Future<DocxPages> layoutDocx(DocxFile file, {void Function()? check}) async {
  final first = _Paginator(file, total: 1, check: check);
  await first.run();
  var result = first;
  if (first.usesTotal && first.pageCount != 1) {
    // The text holds the number of pages, which is known only now.
    result = _Paginator(file, total: first.pageCount, check: check);
    await result.run();
  }
  return result.finish();
}

/// A block on a page.
typedef _Placed = ({DocxLaid laid, Offset at});

/// A page that is being filled.
final class _Sheet {
  _Sheet({
    required this.section,
    required this.number,
    required this.header,
    required this.top,
    required this.bottom,
    required this.footerHeight,
  }) : y = top;

  final DocxSection section;

  /// The page number as it is shown.
  final String number;
  final DocxPageKind header;

  /// Where the text begins and ends.
  final double top;
  final double bottom;
  final double footerHeight;

  /// Where the next block goes.
  double y;

  final List<_Placed> placed = [];
  final List<int> notes = [];
  double notesHeight = 0;

  /// The areas that drawings take away from the text.
  final List<(double, double)> blocked = [];

  /// The drawings that [blocked] counts.
  final Set<DocxDrawing> drawings = Set.identity();

  bool get isFresh => placed.isEmpty;
}

/// Divides a document into pages.
final class _Paginator {
  _Paginator(this.file, {required int total, this.check})
    : measurer = DocxMeasurer(file, number: '1', total: total);

  final DocxFile file;
  final void Function()? check;
  final DocxMeasurer measurer;

  final List<_Sheet> _sheets = [];
  final Map<int, int> _bookmarks = {};
  final List<DocumentHeading> _headings = [];
  final Map<int, DocxLaid> _notes = {};
  final Stopwatch _clock = Stopwatch()..start();

  /// Whether the breaks Word saved still match what is laid out.
  late bool _trusted = file.hasSavedBreaks;

  int _number = 0;

  bool get usesTotal => measurer.usesTotal;
  int get pageCount => _sheets.length;
  _Sheet get _sheet => _sheets.last;

  Future<void> run() async {
    for (var s = 0; s < file.sections.length; s++) {
      final section = file.sections[s];
      if (s == 0 ||
          !section.continuous ||
          section.size != _sheet.section.size) {
        _number = section.firstNumber ?? _number + 1;
        _open(section, first: true);
      }
      await _blocks(section, section.blocks);
    }
    if (file.endnotes.isNotEmpty) {
      final section = file.sections.last;
      _place(section, DocxNoteLine(), gap: docxNoteLineRoom);
      for (final note in file.endnotes) {
        await _blocks(section, note);
      }
    }
  }

  Future<void> _pause() async {
    check?.call();
    if (_clock.elapsed > _slice) {
      await Future<void>.delayed(Duration.zero);
      _clock.reset();
      check?.call();
    }
  }

  static double _width(DocxSection section) => math.max(
    1,
    section.size.width - section.margins.left - section.margins.right,
  );

  void _open(DocxSection section, {required bool first}) {
    final kind = first && section.titlePage
        ? DocxPageKind.first
        : file.oddAndEven && _number.isEven
        ? DocxPageKind.even
        : DocxPageKind.ordinary;
    final number = docxNumber(_number, section.numberFormat);
    measurer
      ..number = number
      ..tallest = double.infinity;
    final width = _width(section);
    final total = measurer.usesTotal;
    final header = measurer.stack(section.headers[kind] ?? const [], width);
    final footer = measurer.stack(section.footers[kind] ?? const [], width);
    // Headers and footers are laid out again once all pages are known.
    measurer.usesTotal = total;
    final top = math.max(
      section.margins.top,
      header.height == 0 ? 0.0 : section.headerDistance + header.height,
    );
    final below = math.max(
      section.margins.bottom,
      footer.height == 0 ? 0.0 : section.footerDistance + footer.height,
    );
    final bottom = math.max(top + _leastText, section.size.height - below);
    measurer.tallest = bottom - top;
    _sheets.add(
      _Sheet(
        section: section,
        number: number,
        header: kind,
        top: top,
        bottom: bottom,
        footerHeight: math.max(section.size.height - bottom, 0),
      ),
    );
  }

  void _newPage(DocxSection section) {
    _number++;
    _open(section, first: false);
  }

  Future<void> _blocks(DocxSection section, List<DocxBlock> blocks) async {
    final width = _width(section);
    // Measured ahead to keep headings with the text below them.
    final ahead = <int, DocxLaid>{};
    DocxLaid measure(int at) => ahead.putIfAbsent(
      at,
      () => measurer.block(
        blocks[at],
        width,
        before: at == 0 ? null : blocks[at - 1],
        after: blocks.elementAtOrNull(at + 1),
      ),
    );
    DocxBlock? before;
    for (var i = 0; i < blocks.length; i++) {
      await _pause();
      final block = blocks[i];
      final gap = docxGap(before, block);
      switch (block) {
        case DocxTable():
          _table(section, block, measure(i) as DocxLaidTable, gap);
        case DocxParagraph():
          if (block.format.pageBreakBefore && !_sheet.isFresh) {
            _newPage(section);
          }
          final breaks = block.inlines.any((part) => part is DocxPageBreak);
          if (breaks) {
            _broken(section, block, width, gap);
          } else {
            if (block.format.keepNext && !_trusted) {
              _keep(section, blocks, i, measure, gap);
            }
            _place(section, measure(i), gap: gap);
          }
      }
      ahead.remove(i);
      before = block;
    }
  }

  /// Starts a page when the paragraphs from [at] that belong together do not
  /// fit on this one.
  void _keep(
    DocxSection section,
    List<DocxBlock> blocks,
    int at,
    DocxLaid Function(int at) measure,
    double gap,
  ) {
    var height = gap;
    var i = at;
    while (i < blocks.length) {
      final block = blocks[i];
      if (i > at) {
        height += docxGap(blocks[i - 1], block);
      }
      if (height > _sheet.bottom - _sheet.top) {
        return;
      }
      if (block is! DocxParagraph || !block.format.keepNext) {
        final laid = measure(i);
        height += switch (laid) {
          DocxLaidParagraph() => laid.leastHeight,
          DocxLaidTable() => laid.rows.firstOrNull?.height ?? 0,
          _ => laid.height,
        };
        break;
      }
      height += measure(i).height;
      i++;
    }
    if (!_sheet.isFresh &&
        height <= _sheet.bottom - _sheet.top &&
        _sheet.y + height > _limit) {
      _newPage(section);
    }
  }

  /// Places a paragraph that pages start in.
  void _broken(
    DocxSection section,
    DocxParagraph block,
    double width,
    double gap,
  ) {
    final parts = <List<DocxInline>>[[]];
    final kinds = <bool>[];
    for (final inline in block.inlines) {
      if (inline is DocxPageBreak) {
        kinds.add(inline.saved);
        parts.add([]);
      } else {
        parts.last.add(inline);
      }
    }
    var started = false;
    for (var i = 0; i < parts.length; i++) {
      if (i > 0) {
        final saved = kinds[i - 1];
        // A break in the text always starts a page; a saved one only notes
        // that one started.
        if (!saved || !_sheet.isFresh) {
          _newPage(section);
        }
        _trusted = file.hasSavedBreaks;
      }
      if (parts[i].isEmpty) {
        continue;
      }
      _place(
        section,
        DocxLaidParagraph(
          measurer,
          block,
          parts[i],
          width,
          continued: started,
          above: started ? 0 : null,
          joinsBelow: i + 1 < parts.length,
        ),
        // Word drops the space above where its page ended by itself.
        gap: started || (i > 0 && kinds[i - 1]) ? 0 : gap,
      );
      started = true;
    }
    if (!started) {
      // The break may still carry a bookmark.
      _note(block, _sheets.length - 1);
    }
  }

  void _table(
    DocxSection section,
    DocxTable table,
    DocxLaidTable laid,
    double gap,
  ) {
    var rest = laid;
    var space = gap;
    var done = 0;
    for (var r = 0; r < table.rows.length; r++) {
      final starts = table.rows[r].cells.any(
        (cell) => _startsPage(cell.blocks.firstOrNull),
      );
      if (!starts || (r == 0 && _sheet.isFresh)) {
        continue;
      }
      if (r > done) {
        final (above, below) = rest.splitAbove(r - done);
        _place(section, above, gap: space);
        rest = below;
        space = 0;
        done = r;
      }
      if (!_sheet.isFresh) {
        _newPage(section);
      }
      _trusted = file.hasSavedBreaks;
    }
    _place(section, rest, gap: space);
  }

  static bool _startsPage(DocxBlock? block) =>
      block is DocxParagraph && block.inlines.firstOrNull is DocxPageBreak;

  /// The lowest place text may reach on this page.
  double get _limit {
    final room = _sheet.bottom - _sheet.notesHeight;
    return _trusted ? room + (_sheet.bottom - _sheet.top) * _mostGrowth : room;
  }

  /// Puts [laid] on the page, and what does not fit on the next ones.
  void _place(DocxSection section, DocxLaid laid, {required double gap}) {
    var rest = laid;
    // Space above a paragraph counts only where it did not move to a new
    // page by itself.
    var space = gap;
    while (true) {
      _block(rest);
      final top = _clear(_sheet.y + space, rest.height);
      final notes = _noteRoom(rest);
      if (top + rest.height <= _limit - notes + _cornerSlack) {
        _put(section, rest, top);
        return;
      }
      _trusted = false;
      final limit = _limit - notes;
      if (top + rest.height <= limit + _cornerSlack) {
        _put(section, rest, top);
        return;
      }
      final whole =
          rest is DocxLaidParagraph &&
          rest.paragraph.format.keepLines &&
          !_sheet.isFresh &&
          rest.height <= _sheet.bottom - _sheet.top;
      final parts = whole ? null : rest.split(limit - top);
      if (parts != null) {
        _put(section, parts.$1, top);
        rest = parts.$2;
      } else if (_sheet.isFresh) {
        // Nothing can be divided: the page grows to hold it.
        _put(section, rest, top);
        return;
      }
      _newPage(section);
      space = 0;
    }
  }

  /// Keeps text clear of the drawings of [laid] that have a fixed place.
  void _block(DocxLaid laid) {
    final sheet = _sheet;
    final section = sheet.section;
    for (final paragraph in laid.paragraphs) {
      for (final drawing in paragraph.blocking) {
        final float = drawing.float!;
        final height = drawing.size.height;
        if (height > section.size.height * _mostBlocked ||
            !sheet.drawings.add(drawing)) {
          continue;
        }
        final top = docxPlaced(
          float.y,
          height,
          page: section.size.height,
          before: section.margins.top,
          after: section.margins.bottom,
          own: sheet.y,
        );
        sheet.blocked
          ..add((top, top + height + float.gap))
          ..sort((a, b) => a.$1.compareTo(b.$1));
      }
    }
  }

  /// The first place from [top] where [height] is clear of drawings.
  double _clear(double top, double height) {
    var y = top;
    for (final (from, to) in _sheet.blocked) {
      if (y < to && y + height > from) {
        y = to;
      }
    }
    return y;
  }

  void _put(DocxSection section, DocxLaid laid, double top) {
    final sheet = _sheet;
    sheet
      ..placed.add((laid: laid, at: Offset(section.margins.left, top)))
      ..y = top + laid.height;
    final page = _sheets.length - 1;
    for (final paragraph in laid.paragraphs) {
      if (!paragraph.continued) {
        _note(paragraph.paragraph, page);
      }
      for (final index in paragraph.notes) {
        if (!sheet.notes.contains(index)) {
          sheet.notesHeight +=
              _noteOf(index).height +
              (sheet.notes.isEmpty ? docxNoteLineRoom : 0);
          sheet.notes.add(index);
        }
      }
    }
  }

  void _note(DocxParagraph paragraph, int page) {
    _starts.putIfAbsent(paragraph, () => page);
    for (final bookmark in paragraph.bookmarks) {
      _bookmarks.putIfAbsent(bookmark, () => page);
    }
    if (paragraph.heading > 0 && _titled.add(paragraph)) {
      final title = paragraph.inlines
          .map(
            (part) => switch (part) {
              DocxText(:final run) => run.text,
              DocxTab() => ' ',
              _ => '',
            },
          )
          .join()
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (title.isNotEmpty) {
        _titles[paragraph] = _headings.length;
        _headings.add((level: paragraph.heading, title: title, page: page));
      }
    }
  }

  final Set<DocxParagraph> _titled = Set.identity();
  final Map<DocxParagraph, int> _titles = Map.identity();
  final Map<DocxParagraph, int> _starts = Map.identity();

  DocxLaid _noteOf(int index) => _notes.putIfAbsent(
    index,
    () => measurer.stack(file.footnotes[index], _width(_sheet.section)),
  );

  /// The room the notes of [laid] need that are not on the page yet.
  double _noteRoom(DocxLaid laid) {
    var room = 0.0;
    var none = _sheet.notes.isEmpty;
    for (final index in laid.paragraphs.expand((part) => part.notes)) {
      if (!_sheet.notes.contains(index)) {
        room += _noteOf(index).height + (none ? docxNoteLineRoom : 0);
        none = false;
      }
    }
    // Notes longer than a page cannot all be kept.
    return math.min(room, (_sheet.bottom - _sheet.top) / 2);
  }

  DocxPages finish() {
    final pages = <DocxPage>[];
    final total = DocxMeasurer(file, number: '', total: _sheets.length);
    for (final sheet in _sheets) {
      pages.add(_draw(sheet, total));
    }
    return DocxPages(
      pages: pages,
      headings: _headings,
      background: file.background,
      starts: _starts,
      titles: _titles,
    );
  }

  DocxPage _draw(_Sheet sheet, DocxMeasurer measurer) {
    final section = sheet.section;
    final margins = section.margins;
    final textBottom = math.max(sheet.bottom, sheet.y + sheet.notesHeight);
    final size = Size(section.size.width, textBottom + sheet.footerHeight);
    final page = DocxCanvas(
      size,
      Rect.fromLTRB(
        margins.left,
        margins.top,
        size.width - margins.right,
        size.height - margins.bottom,
      ),
      (bookmark) => _bookmarks[bookmark],
    );
    final width = _width(section);
    measurer.number = sheet.number;
    measurer
        .stack(section.headers[sheet.header] ?? const [], width)
        .draw(page, Offset(margins.left, section.headerDistance));
    for (final (:laid, :at) in sheet.placed) {
      laid.draw(page, at);
    }
    if (sheet.notes.isNotEmpty) {
      var y = textBottom - sheet.notesHeight;
      DocxNoteLine().draw(page, Offset(margins.left, y + docxNoteLineRoom / 2));
      y += docxNoteLineRoom;
      for (final index in sheet.notes) {
        final note = _notes[index]!..draw(page, Offset(margins.left, y));
        y += note.height;
      }
    }
    final footer = measurer.stack(
      section.footers[sheet.header] ?? const [],
      width,
    );
    footer.draw(
      page,
      Offset(
        margins.left,
        size.height - section.footerDistance - footer.height,
      ),
    );
    return DocxPage(
      size: size,
      shapes: page.shapes,
      text: page.text,
      number: sheet.number,
    );
  }
}
