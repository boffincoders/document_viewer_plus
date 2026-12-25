import 'dart:math' as math;

import 'package:flutter/painting.dart';

import '../pptx/pptx_model.dart';
import '../pptx/pptx_text.dart';
import 'docx_laid.dart';
import 'docx_model.dart';

/// The line height text is drawn with, as a multiple of the font size.
const double _drawnSpacing = 1.2;

/// Indents smaller than this are left out.
const double _smallestIndent = 0.5;

/// Room for rounding, so that measured text never wraps when it is drawn.
const double _slack = 0.01;

/// The height of the empty room a tab takes, as a share of the font size. It
/// must not make the line higher.
const double _tabHeight = 0.7;

/// The least number of lines kept together at the end or start of a page.
const int _widowLines = 2;

/// The width of the line under text that a tab or an indent makes longer.
const double _ruleWidth = 1;

/// The height of a line of common fonts, as a multiple of the font size.
const Map<String, double> _fontSpacing = {
  'Aptos': 1.28,
  'Arial': 1.15,
  'Calibri': 1.22,
  'Calibri Light': 1.22,
  'Cambria': 1.17,
  'Courier New': 1.13,
  'Garamond': 1.12,
  'Georgia': 1.14,
  'Segoe UI': 1.33,
  'Tahoma': 1.21,
  'Times New Roman': 1.15,
  'Verdana': 1.22,
};

const PptxInsets _noInsets = PptxInsets(0, 0, 0, 0);

/// Where something [size] long goes on a page that is [page] long, with the
/// margins [before] and [after]. [own] is where its paragraph starts, and
/// [room] the room the paragraph has.
double docxPlaced(
  DocxPlace place,
  double size, {
  required double page,
  required double before,
  required double after,
  required double own,
  double room = 0,
}) {
  final (start, extent) = switch (place.origin) {
    DocxOrigin.page => (0.0, page),
    DocxOrigin.margin => (before, page - before - after),
    DocxOrigin.paragraph => (own, room),
  };
  final align = place.align;
  return align == null
      ? start + place.offset
      : start + (extent - size) * (align + 1) / 2;
}

/// The width of [paragraph] on one line.
double docxNaturalWidth(DocxParagraph paragraph) => _naturalWidth([
  for (final inline in paragraph.inlines)
    if (inline is DocxText) _Piece(inline.run),
]);

/// How far down the line with the character at [offset] is in [paragraph],
/// drawn [width] wide.
double docxCaretTop(PptxParagraph paragraph, double width, int offset) {
  final painter = pptxPainter(paragraph, 1, width, minWidth: width);
  final top = painter
      .getOffsetForCaret(TextPosition(offset: offset), Rect.zero)
      .dy;
  painter.dispose();
  return top;
}

double _naturalWidth(List<_Piece> pieces) {
  if (pieces.isEmpty) {
    return 0;
  }
  final painter = pptxPainter(
    PptxParagraph(runs: [for (final piece in pieces) piece.run], start: -1),
    1,
    double.infinity,
  );
  final width = painter.width;
  painter.dispose();
  return width;
}

/// A part of a paragraph as it is measured: text, or room for a tab, an
/// indent or a drawing.
final class _Piece {
  const _Piece(this.run, {this.tab, this.art, this.note});

  final PptxRun run;

  /// The tab this is.
  final DocxTab? tab;

  /// The drawing this keeps room for.
  final _Art? art;

  /// The note this refers to.
  final int? note;

  /// How many characters the text engine counts.
  int get length => run.box == null ? run.text.length : 1;

  _Piece sized(double width, {bool leader = false}) => _Piece(
    run.withText(run.text, box: Size(width, run.box!.height)),
    tab: leader ? _LeaderTab(run) : tab,
    note: note,
  );

  _Piece part(int from, int to) =>
      _Piece(run.withText(run.text.substring(from, to)), note: note);
}

/// A tab that a dotted line leads to.
class _LeaderTab extends DocxTab {
  const _LeaderTab(super.run);
}

/// A drawing with its text measured.
final class _Art {
  _Art(this.drawing, this.scale, DocxScope scope)
    : texts = [
        for (final shape in drawing.shapes)
          shape.blocks.isEmpty
              ? null
              : scope.stack(shape.blocks, math.max(1, _inner(shape).width)),
      ];

  final DocxDrawing drawing;
  final double scale;
  final List<DocxLaid?> texts;

  Size get size => drawing.size * scale;

  /// The room for text in [shape], before it is turned.
  static Size _inner(DocxShape shape) {
    final size = shape.shape.rect.size;
    final insets = shape.insets;
    final box = Size(
      size.width - insets.left - insets.right,
      size.height - insets.top - insets.bottom,
    );
    return shape.quarterTurns.isOdd ? box.flipped : box;
  }

  void draw(DocxCanvas page, Offset at) {
    final base = drawing.text.isEmpty ? 0 : page.write(drawing.text);
    for (var i = 0; i < drawing.shapes.length; i++) {
      final part = drawing.shapes[i];
      final own = part.shape.rect;
      final rect = at + own.topLeft * scale & own.size * scale;
      page.add(part.shape.placed(rect, characters: base));
      final text = texts[i];
      if (text == null) {
        continue;
      }
      final insets = part.insets;
      final inner = _inner(part);
      final center = Offset(
        rect.center.dx + (insets.left - insets.right) / 2,
        rect.center.dy + (insets.top - insets.bottom) / 2,
      );
      final spare = inner.height - text.height;
      page.turned(
        center,
        part.shape.rotation + part.quarterTurns * math.pi / 2,
        () => text.draw(
          page,
          center -
              Offset(inner.width / 2, inner.height / 2) +
              Offset(0, spare * (part.verticalAlign + 1) / 2),
        ),
      );
    }
  }
}

/// Lines of a paragraph that start at the same place.
final class _Chunk {
  const _Chunk({
    required this.pieces,
    required this.start,
    required this.width,
    required this.lines,
    required this.boxes,
    required this.baseline,
    required this.endsLine,
    this.filler,
  });

  final List<_Piece> pieces;

  /// How far the lines start from the side the text is read from.
  final double start;
  final double width;

  /// The heights of the lines.
  final List<double> lines;

  /// Where each piece with a box is, in order.
  final List<Rect> boxes;

  /// The place of the first baseline.
  final double baseline;

  /// Whether a line break ended the chunk.
  final bool endsLine;

  /// The room that makes the last line count as full, so that it is
  /// justified like the others.
  final PptxRun? filler;

  double get height => lines.fold(0, (total, line) => total + line);

  String get text => pieces.map((piece) => piece.run.text).join();
}

/// A measured paragraph, or the part of one that is on a page.
final class DocxLaidParagraph extends DocxLaid {
  /// Measures the [inlines] of [paragraph] in [width].
  ///
  /// [continued] is true when the paragraph started on the page before.
  /// [above] is the space to a paragraph above with the same lines around
  /// it, and [joinsBelow] whether there is one below.
  factory DocxLaidParagraph(
    DocxScope scope,
    DocxParagraph paragraph,
    List<DocxInline> inlines,
    double width, {
    bool continued = false,
    double? above,
    bool joinsBelow = false,
  }) {
    final format = paragraph.format;
    final room = math.max(1.0, width - format.left - format.right);
    final pieces = <_Piece>[];
    final floats = <_Art>[];
    for (final inline in inlines) {
      switch (inline) {
        case DocxText(:final run):
          pieces.add(_Piece(run));
        case DocxTab(:final run):
          pieces.add(
            _Piece(
              run.withText('\t', box: Size(0, run.fontSize * _tabHeight)),
              tab: inline,
            ),
          );
        case DocxPageNumber(:final run, :final total):
          if (total) {
            scope.usesTotal = true;
          }
          pieces.add(
            _Piece(run.withText(total ? '${scope.total}' : scope.number)),
          );
        case DocxNoteMark(:final run, :final index):
          pieces.add(_Piece(run, note: index));
        case DocxDrawing(:final size, :final run, :final float):
          if (float != null) {
            floats.add(_Art(inline, 1, scope));
            break;
          }
          final scale = [
            1.0,
            room / size.width,
            scope.tallest / size.height,
          ].reduce(math.min);
          final art = _Art(inline, scale, scope);
          pieces.add(_Piece(run.withText('', box: art.size), art: art));
        case DocxPageBreak():
          break;
      }
    }
    final lines = _Lines(scope, paragraph, pieces);
    var first = continued ? 0.0 : format.firstLine;
    _Label? label;
    final own = continued ? null : paragraph.label;
    if (own != null) {
      final inline =
          format.align == TextAlign.center ||
          format.align ==
              (format.rightToLeft ? TextAlign.left : TextAlign.right);
      if (inline) {
        pieces.insert(0, _Piece(own.run.withText('${own.run.text} ')));
      } else {
        label = lines.label(own);
        first = label.textStart - format.left;
      }
    }
    final top = floats
        .where(_takesRoom)
        .fold(
          0.0,
          (most, art) =>
              math.max(most, art.size.height + art.drawing.float!.gap),
        );
    return DocxLaidParagraph._(
      paragraph,
      width,
      lines,
      lines.chunks(first, room),
      floats: floats,
      label: label,
      floatRoom: top,
      continued: continued,
      above: above,
      joinsBelow: joinsBelow,
    );
  }

  DocxLaidParagraph._(
    this.paragraph,
    this._width,
    this._lines,
    this._chunks, {
    required this.continued,
    required this._above,
    required this._joinsBelow,
    this._floats = const [],
    this._label,
    this._floatRoom = 0,
  });

  /// The paragraph this is, or is part of.
  final DocxParagraph paragraph;

  /// Whether the paragraph started on the page before.
  final bool continued;

  final double _width;
  final _Lines _lines;
  final List<_Chunk> _chunks;
  final List<_Art> _floats;
  final _Label? _label;

  /// The height of the drawings that stand above the text.
  final double _floatRoom;

  final double? _above;
  final bool _joinsBelow;

  static bool _takesRoom(_Art art) {
    final float = art.drawing.float!;
    return float.clears && float.y.origin == DocxOrigin.paragraph;
  }

  /// The drawings with a fixed place on the page that text keeps clear of.
  Iterable<DocxDrawing> get blocking => _floats
      .map((art) => art.drawing)
      .where(
        (drawing) =>
            drawing.float!.clears &&
            drawing.float!.y.origin != DocxOrigin.paragraph,
      );

  /// The notes that are referred to here.
  Iterable<int> get notes => _chunks
      .expand((chunk) => chunk.pieces)
      .map((piece) => piece.note)
      .nonNulls;

  static double _edge(({PptxLine line, double space})? border) =>
      border == null ? 0 : border.space + border.line.width;

  late final double _top = _above == null
      ? _edge(paragraph.format.box.borders[1])
      : 0;
  late final double _bottom = _joinsBelow
      ? 0
      : _edge(paragraph.format.box.borders[3]);

  @override
  late final double height =
      _floatRoom +
      _top +
      _bottom +
      _chunks.fold(0, (total, chunk) => total + chunk.height);

  /// The height of the lines that stay together at the start.
  double get leastHeight =>
      _floatRoom +
      _top +
      _chunks
          .expand((chunk) => chunk.lines)
          .take(paragraph.format.widowControl ? _widowLines : 1)
          .fold(0, (total, line) => total + line);

  @override
  Iterable<DocxLaidParagraph> get paragraphs => [this];

  @override
  (DocxLaid, DocxLaid)? split(double room) {
    final all = [for (final chunk in _chunks) ...chunk.lines];
    var left = room - _floatRoom - _top + _slack;
    var fit = 0;
    while (fit < all.length && all[fit] <= left) {
      left -= all[fit++];
    }
    fit = math.min(fit, all.length - 1);
    if (paragraph.format.widowControl) {
      if (all.length - fit < _widowLines) {
        fit = all.length - _widowLines;
      }
      if (fit < _widowLines && !continued) {
        return null;
      }
    }
    if (fit < 1) {
      return null;
    }
    final above = <_Chunk>[];
    final below = <_Chunk>[];
    for (final chunk in _chunks) {
      if (fit >= chunk.lines.length) {
        above.add(chunk);
        fit -= chunk.lines.length;
      } else if (fit <= 0) {
        below.add(chunk);
      } else {
        final parts = _lines.cut(chunk, fit);
        if (parts == null) {
          return null;
        }
        above.add(parts.$1);
        below.add(parts.$2);
        fit = 0;
      }
    }
    return (
      DocxLaidParagraph._(
        paragraph,
        _width,
        _lines,
        above,
        floats: _floats,
        label: _label,
        floatRoom: _floatRoom,
        continued: continued,
        above: _above,
        joinsBelow: true,
      ),
      DocxLaidParagraph._(
        paragraph,
        _width,
        _lines,
        below,
        continued: true,
        above: 0,
        joinsBelow: _joinsBelow,
      ),
    );
  }

  @override
  void draw(DocxCanvas page, Offset at) {
    page.mark(paragraph.bookmarks, at.dy);
    for (final art in _floats) {
      _drawFloat(page, art, at);
    }
    var y = at.dy + _floatRoom;
    _drawBox(page, at.dx, y, at.dy + height);
    y += _top;
    if (_label case final _Label label) {
      final start = _side(label.start, label.width);
      page.add(
        PptxShape(
          rect: Rect.fromLTWH(
            at.dx + start,
            y + _chunks.first.baseline - label.baseline,
            label.width,
            label.height,
          ),
          text: '',
          start: 0,
          end: 0,
          body: PptxText(
            paragraphs: [
              _lines.paragraph([label.run], -1, TextAlign.left),
            ],
            insets: _noInsets,
          ),
        ),
      );
    }
    for (final chunk in _chunks) {
      _drawChunk(
        page,
        chunk,
        Offset(at.dx + _side(chunk.start, chunk.width), y),
      );
      y += chunk.height;
    }
  }

  /// The distance from the left for something [width] wide that starts
  /// [start] from the side the text is read from.
  double _side(double start, double width) =>
      paragraph.format.rightToLeft ? _width - start - width : start;

  void _drawChunk(DocxCanvas page, _Chunk chunk, Offset at) {
    final text = chunk.text;
    // Spaces that fill a line of their own still count as text: the text
    // must not depend on where lines end.
    if (text.trim().isNotEmpty || (text.isNotEmpty && _chunks.length > 1)) {
      final start = page.write(text);
      // A line break or nothing separates the lines of one paragraph.
      page.gap = identical(chunk, _chunks.last) || chunk.endsLine ? '\n' : '';
      page.add(
        PptxShape(
          rect: at & Size(chunk.width, chunk.height),
          text: text,
          start: start,
          end: start + text.length,
          body: PptxText(
            paragraphs: [
              _lines.paragraph([
                for (final piece in chunk.pieces)
                  if (piece.run.slideLink case final int bookmark)
                    piece.run.toPage(page.pageOf(bookmark))
                  else
                    piece.run,
                ?chunk.filler,
              ], start),
            ],
            insets: _noInsets,
          ),
        ),
      );
    }
    var index = 0;
    for (final piece in chunk.pieces) {
      if (piece.run.box == null) {
        continue;
      }
      final rect = chunk.boxes.elementAtOrNull(index++)?.shift(at);
      if (rect == null) {
        continue;
      }
      piece.art?.draw(page, rect.topLeft);
      if (piece.tab is _LeaderTab || piece.run.underline) {
        page.add(
          PptxShape(
            rect: Rect.fromLTWH(rect.left, rect.bottom, rect.width, 0),
            text: '',
            start: 0,
            end: 0,
            geometry: 'line',
            line: PptxLine(
              color: piece.run.color,
              width: _ruleWidth,
              dashes: piece.run.underline ? const [] : const [1, 3],
            ),
          ),
        );
      }
    }
    page.gap = '\n';
  }

  void _drawFloat(DocxCanvas page, _Art art, Offset at) {
    final float = art.drawing.float!;
    final size = art.size;
    final x = docxPlaced(
      float.x,
      size.width,
      page: page.size.width,
      before: page.margins.left,
      after: page.size.width - page.margins.right,
      own: at.dx,
      room: _width,
    );
    final y = _takesRoom(art)
        ? at.dy
        : docxPlaced(
            float.y,
            size.height,
            page: page.size.height,
            before: page.margins.top,
            after: page.size.height - page.margins.bottom,
            own: at.dy,
          );
    page.layered(
      behind: float.behind,
      front: !float.behind && !float.clears,
      draw: () => art.draw(page, Offset(x, y)),
    );
  }

  /// Draws the color behind the paragraph and the lines around it.
  void _drawBox(DocxCanvas page, double x, double top, double bottom) {
    final format = paragraph.format;
    final box = format.box;
    if (box.isEmpty) {
      return;
    }
    final [left, above, right, below] = box.borders;
    final side = _side(format.left, _width - format.left - format.right);
    final rect = Rect.fromLTRB(
      x + side - (left?.space ?? 0),
      top - (_above ?? 0),
      x + side + _width - format.left - format.right + (right?.space ?? 0),
      bottom,
    );
    if (box.fill case final Color color) {
      page.add(
        PptxShape(
          rect: rect,
          text: '',
          start: 0,
          end: 0,
          fillStyle: PptxFill([color]),
        ),
      );
    }
    void line(({PptxLine line, double space})? border, Offset from, Offset to) {
      if (border != null) {
        page.add(
          PptxShape(
            rect: Rect.fromPoints(from, to),
            text: '',
            start: 0,
            end: 0,
            outline: (size) => Path()..lineTo(size.width, size.height),
            line: border.line,
          ),
        );
      }
    }

    line(left, rect.topLeft, rect.bottomLeft);
    line(right, rect.topRight, rect.bottomRight);
    if (_above == null) {
      line(above, rect.topLeft, rect.topRight);
    }
    if (!_joinsBelow) {
      line(below, rect.bottomLeft, rect.bottomRight);
    }
  }
}

/// The number or bullet of a list item, measured.
final class _Label {
  const _Label({
    required this.run,
    required this.start,
    required this.width,
    required this.height,
    required this.baseline,
    required this.textStart,
  });

  final PptxRun run;
  final double start;
  final double width;
  final double height;
  final double baseline;

  /// Where the text after it starts.
  final double textStart;
}

/// Breaks the text of a paragraph into lines.
final class _Lines {
  _Lines(this.scope, this.source, this.pieces) {
    var largest = source.mark;
    for (final piece in pieces) {
      if (piece.run.box == null &&
          (identical(largest, source.mark) ||
              piece.run.fontSize > largest.fontSize)) {
        largest = piece.run;
      }
    }
    final spacing = _fontSpacing[largest.font] ?? _drawnSpacing;
    final format = source.format;
    final least = format.leastLine == null
        ? 0.0
        : format.leastLine! / (largest.fontSize * _drawnSpacing);
    _lineHeight = math.max(format.lineHeight * spacing / _drawnSpacing, least);
  }

  final DocxScope scope;
  final DocxParagraph source;
  final List<_Piece> pieces;
  late final double _lineHeight;

  /// The paragraph [runs] make, with its first character at [start] in the
  /// text of the page.
  PptxParagraph paragraph(List<PptxRun> runs, int start, [TextAlign? align]) =>
      PptxParagraph(
        runs: runs.isEmpty ? [source.mark] : runs,
        start: start,
        align: align ?? source.format.align,
        lineHeight: _lineHeight,
        exactLineHeight: source.format.exactLine,
        rightToLeft: source.format.rightToLeft,
      );

  TextPainter _painter(
    List<_Piece> pieces,
    double width, {
    TextAlign? align,
    PptxRun? filler,
  }) => pptxPainter(
    paragraph([for (final piece in pieces) piece.run, ?filler], -1, align),
    1,
    width,
    minWidth: width,
  );

  /// Measures the label of a list item.
  _Label label(DocxLabel label) {
    final format = source.format;
    final painter = pptxPainter(
      paragraph([label.run], -1, TextAlign.left),
      1,
      double.infinity,
    );
    final width = painter.width.ceilToDouble() + 1;
    final height = painter.height;
    final baseline = painter.computeDistanceToActualBaseline(
      TextBaseline.alphabetic,
    );
    painter.dispose();
    final at = format.left + format.firstLine;
    final start =
        at -
        switch (label.align) {
          TextAlign.right => width,
          TextAlign.center => width / 2,
          _ => 0,
        };
    final end = start + width;
    return _Label(
      run: label.run,
      start: start,
      width: width,
      height: height,
      baseline: baseline,
      textStart: switch (label.end) {
        DocxLabelEnd.nothing => end,
        DocxLabelEnd.space => end + label.run.fontSize / 4,
        DocxLabelEnd.tab => _stop(end - 1).at,
      },
    );
  }

  /// The tab stop after [at].
  DocxTabStop _stop(double at) {
    final format = source.format;
    final stops = [
      ...format.tabs,
      // A hanging indent is a stop as well.
      if (format.firstLine < 0 || source.label != null)
        (at: format.left, align: DocxTabAlign.left, leader: false),
    ]..sort((a, b) => a.at.compareTo(b.at));
    return stops.where((stop) => stop.at > at + _slack).firstOrNull ??
        (
          at:
              ((at + _slack) / scope.defaultTab).floor() * scope.defaultTab +
              scope.defaultTab,
          align: DocxTabAlign.left,
          leader: false,
        );
  }

  /// The lines, with the first one moved in by [first], which is negative
  /// for a hanging indent. The others are [width] wide.
  List<_Chunk> chunks(double first, double width) {
    final left = source.format.left;
    if (first > _smallestIndent) {
      final indent = _Piece(
        source.mark.withText(
          '',
          box: Size(math.min(first, width), source.mark.fontSize * _tabHeight),
        ),
      );
      return [
        _measure(_tabbed([indent, ...pieces], left, width), left, width),
      ];
    }
    if (first < -_smallestIndent) {
      final start = left + first;
      final wide = width - first;
      final all = _measure(_tabbed(pieces, start, wide), start, wide);
      final parts = all.lines.length < 2 ? null : cut(all, 1);
      if (parts == null) {
        return [all];
      }
      final rest = parts.$2.pieces;
      return [parts.$1, _measure(_tabbed(rest, left, width), left, width)];
    }
    return [_measure(_tabbed(pieces, left, width), left, width)];
  }

  /// [pieces] with every tab as wide as it takes to reach its stop, in lines
  /// that begin at [start].
  List<_Piece> _tabbed(List<_Piece> pieces, double start, double width) {
    if (!pieces.any((piece) => piece.tab != null)) {
      return pieces;
    }
    final found = <_Piece>[];
    for (var i = 0; i < pieces.length; i++) {
      final piece = pieces[i];
      final tab = piece.tab;
      if (tab == null) {
        found.add(piece);
        continue;
      }
      final at = _end(found, width);
      final stop = switch (tab.align) {
        null => _stop(start + at),
        DocxTabAlign.left => (
          at: start + at,
          align: DocxTabAlign.left,
          leader: false,
        ),
        DocxTabAlign.center => (
          at: start + width / 2,
          align: DocxTabAlign.center,
          leader: false,
        ),
        DocxTabAlign.right => (
          at: start + width,
          align: DocxTabAlign.right,
          leader: false,
        ),
      };
      final after = stop.align == DocxTabAlign.left
          ? 0.0
          : _naturalWidth(_untilTab(pieces, i + 1)) *
                (stop.align == DocxTabAlign.center ? 0.5 : 1);
      final end = math.min(stop.at - start, width - _slack * 2);
      found.add(
        piece.sized(math.max(0, end - at - after), leader: stop.leader),
      );
    }
    return found;
  }

  /// The pieces from [from] up to the next tab or line break.
  static List<_Piece> _untilTab(List<_Piece> pieces, int from) {
    final found = <_Piece>[];
    for (final piece in pieces.skip(from)) {
      final end = piece.run.text.indexOf('\n');
      if (piece.tab != null) {
        break;
      }
      if (end >= 0) {
        found.add(piece.part(0, end));
        break;
      }
      found.add(piece);
    }
    return found;
  }

  /// Where the text after [pieces] goes on, from the start of its line.
  double _end(List<_Piece> pieces, double width) {
    if (pieces.isEmpty) {
      return 0;
    }
    final rightToLeft = source.format.rightToLeft;
    final painter = _painter(
      pieces,
      width,
      align: rightToLeft ? TextAlign.right : TextAlign.left,
    );
    final length = pieces.fold(0, (total, piece) => total + piece.length);
    final caret = painter.getOffsetForCaret(
      TextPosition(offset: length),
      Rect.zero,
    );
    final painted = painter.width;
    painter.dispose();
    return math.max(0, rightToLeft ? painted - caret.dx : caret.dx);
  }

  _Chunk _measure(
    List<_Piece> pieces,
    double start,
    double width, {
    bool endsLine = false,
    bool fill = false,
  }) {
    final filler = fill && source.format.align == TextAlign.justify
        ? source.mark.withText('', box: Size(width, 0))
        : null;
    final painter = _painter(pieces, width, filler: filler);
    final lines = painter.computeLineMetrics();
    final boxes = [
      for (final box in painter.inlinePlaceholderBoxes ?? const <TextBox>[])
        box.toRect(),
    ];
    final heights = [for (final line in lines) line.height];
    if (filler != null && heights.length > 1) {
      heights.removeLast();
    }
    final chunk = _Chunk(
      pieces: pieces,
      start: start,
      width: width,
      lines: heights.isEmpty ? [painter.height] : heights,
      boxes: boxes,
      baseline: lines.firstOrNull?.baseline ?? painter.height,
      endsLine: endsLine,
      filler: filler,
    );
    painter.dispose();
    return chunk;
  }

  /// Divides [chunk] above its line [line], or returns null when it cannot
  /// be divided there.
  (_Chunk, _Chunk)? cut(_Chunk chunk, int line) {
    final painter = _painter(chunk.pieces, chunk.width, filler: chunk.filler);
    final metrics = painter.computeLineMetrics();
    var at = 0;
    if (line < metrics.length) {
      final found = metrics[line];
      final middle = found.baseline - found.ascent + found.height / 2;
      final position = painter.getPositionForOffset(
        Offset(source.format.rightToLeft ? painter.width : 0, middle),
      );
      at = painter.getLineBoundary(position).start;
    }
    painter.dispose();
    final above = <_Piece>[];
    final below = <_Piece>[];
    var from = 0;
    for (final piece in chunk.pieces) {
      final end = from + piece.length;
      if (end <= at) {
        above.add(piece);
      } else if (from >= at) {
        below.add(piece);
      } else {
        above.add(piece.part(0, at - from));
        below.add(piece.part(at - from, piece.length));
      }
      from = end;
    }
    if (above.isEmpty || below.isEmpty) {
      return null;
    }
    // A line break at the cut would leave an empty line.
    final last = above.last;
    final broken = last.run.box == null && last.run.text.endsWith('\n');
    if (broken) {
      above.last = last.part(0, last.length - 1);
    }
    return (
      _measure(
        above,
        chunk.start,
        chunk.width,
        endsLine: broken,
        fill: !broken,
      ),
      _measure(below, chunk.start, chunk.width, endsLine: chunk.endsLine),
    );
  }
}
