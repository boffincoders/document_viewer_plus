import 'dart:math' as math;

import 'package:flutter/painting.dart';

import '../pptx/pptx_model.dart';
import 'docx_laid.dart';
import 'docx_lines.dart';
import 'docx_model.dart';

/// The length of the line above notes, and the room for it.
const double _noteLine = 192;

/// The height the line above notes takes with the space around it.
const double docxNoteLineRoom = 10;

/// The most that repeated rows may take of a page.
const double _mostHeader = 0.5;

/// The difference between widths that is not worth a change.
const double _cornerSlack = 0.01;

/// Measures the blocks of a document.
final class DocxMeasurer implements DocxScope {
  /// Creates a measurer for [file]. [number] is written where the page number goes and
  /// [total] where the number of pages goes.
  DocxMeasurer(this.file, {required this.number, required this.total});

  /// The document.
  final DocxFile file;

  @override
  String number;

  @override
  final int total;

  @override
  bool usesTotal = false;

  @override
  double tallest = double.infinity;

  @override
  double get defaultTab => file.defaultTab;

  @override
  DocxLaidStack stack(List<DocxBlock> blocks, double width) {
    final found = <(double, DocxLaid)>[];
    DocxBlock? before;
    for (var i = 0; i < blocks.length; i++) {
      final block = blocks[i];
      // A cell ends with a paragraph, empty when a table comes before it.
      if (i > 0 &&
          i == blocks.length - 1 &&
          before is DocxTable &&
          block is DocxParagraph &&
          block.inlines.isEmpty) {
        break;
      }
      final gap = docxGap(before, block);
      found.add((
        gap,
        this.block(
          block,
          width,
          before: before,
          after: blocks.elementAtOrNull(i + 1),
        ),
      ));
      before = block;
    }
    return DocxLaidStack(
      found,
      below: before is DocxParagraph ? before.format.after : 0,
    );
  }

  /// Measures [block] in [width]. [before] and [after] are its neighbors,
  /// which share their lines with it when they look alike.
  DocxLaid block(
    DocxBlock block,
    double width, {
    DocxBlock? before,
    DocxBlock? after,
  }) => switch (block) {
    DocxParagraph() => DocxLaidParagraph(
      this,
      block,
      [
        for (final inline in block.inlines)
          if (inline is! DocxPageBreak) inline,
      ],
      width,
      above: _joined(before, block) ? docxGap(before, block) : null,
      joinsBelow: _joined(block, after),
    ),
    DocxTable() => table(block, width),
  };

  static bool _joined(DocxBlock? above, DocxBlock? below) =>
      above is DocxParagraph &&
      below is DocxParagraph &&
      !above.format.box.isEmpty &&
      above.format.box.matches(below.format.box) &&
      above.format.left == below.format.left &&
      above.format.right == below.format.right;

  /// Measures [table] where there is room for [width]. Columns are at least
  /// as wide as [least] says, at the cost of the wider ones.
  DocxLaidTable table(
    DocxTable table,
    double width, {
    List<double> least = const [],
  }) {
    var columns = table.columns;
    final sum = columns.fold(0.0, (total, column) => total + column);
    final room = math.max(1.0, width);
    if (columns.any((column) => column <= 0)) {
      // Columns that state no width share what is left.
      final open = columns.where((column) => column <= 0).length;
      final spare = math.max(room - sum, room / (columns.length + 1) * open);
      columns = [
        for (final column in columns) column <= 0 ? spare / open : column,
      ];
    }
    final total = columns.fold(0.0, (total, column) => total + column);
    final wanted = table.share == null
        ? math.min(total, math.max(room - table.indent * 2, room))
        : room * table.share!;
    if (total > 0 && (wanted - total).abs() > _cornerSlack) {
      columns = [for (final column in columns) column * wanted / total];
    }
    columns = _widened(columns, least, room);
    final edges = <double>[0];
    for (final column in columns) {
      edges.add(edges.last + column);
    }
    final rows = [
      for (final row in table.rows)
        DocxLaidRow(row, [
          for (final cell in row.cells) _cell(cell, row, edges),
        ], least: row.height),
    ];
    final spare = width - edges.last;
    return DocxLaidTable(
      edges,
      rows,
      left: switch (table.align) {
        TextAlign.center => spare / 2,
        TextAlign.right => spare,
        _ => table.indent,
      },
    );
  }

  /// [columns] with none narrower than [least], in [room] if possible.
  static List<double> _widened(
    List<double> columns,
    List<double> least,
    double room,
  ) {
    if (least.length != columns.length) {
      return columns;
    }
    final found = [...columns];
    final fixed = <int>{};
    var total = columns.fold(0.0, (sum, column) => sum + column);
    total = math.max(
      total,
      math.min(room, least.fold(0.0, (sum, column) => sum + column)),
    );
    while (true) {
      final open = [
        for (var i = 0; i < found.length; i++)
          if (!fixed.contains(i)) i,
      ];
      final spare =
          total - fixed.fold(0.0, (sum, column) => sum + found[column]);
      final share = open.fold(0.0, (sum, column) => sum + columns[column]);
      final narrow = open.where(
        (i) => share <= 0 || columns[i] * spare / share < least[i],
      );
      if (narrow.isEmpty) {
        for (final i in open) {
          found[i] = columns[i] * spare / share;
        }
        return found;
      }
      for (final i in narrow.toList()) {
        found[i] = least[i];
        fixed.add(i);
      }
    }
  }

  DocxLaidCell _cell(DocxCell cell, DocxRow row, List<double> edges) {
    final last = math.min(cell.column + cell.span, edges.length - 1);
    final first = math.min(cell.column, last);
    final width = edges[last] - edges[first];
    final inner = math.max(1.0, width - cell.margins.left - cell.margins.right);
    if (cell.quarterTurns.isOdd) {
      final length = row.height > 0
          ? row.height - cell.margins.top - cell.margins.bottom
          : _longestWord(cell.blocks);
      final content = stack(cell.blocks, math.max(1, length));
      return DocxLaidCell(
        cell,
        DocxLaidTurn(
          content,
          Size(inner, math.max(1, length)),
          cell.quarterTurns,
        ),
      );
    }
    return DocxLaidCell(cell, stack(cell.blocks, inner));
  }

  /// The width turned text takes in a row that states no height.
  double _longestWord(List<DocxBlock> blocks) {
    var longest = 1.0;
    for (final block in blocks.whereType<DocxParagraph>()) {
      longest = math.max(longest, docxNaturalWidth(block));
    }
    return longest;
  }
}

/// The space between [before] and [block].
double docxGap(DocxBlock? before, DocxBlock block) {
  final above = before is DocxParagraph ? before.format : null;
  final below = block is DocxParagraph ? block.format : null;
  final same = above != null && below != null && above.style == below.style;
  return (above == null || (same && above.contextual) ? 0 : above.after) +
      (below == null || (same && below.contextual) ? 0 : below.before);
}

/// The line above notes.
final class DocxNoteLine extends DocxLaid {
  @override
  double get height => 1;

  @override
  Iterable<DocxLaidParagraph> get paragraphs => const [];

  @override
  void draw(DocxCanvas page, Offset at) => page.add(
    PptxShape(
      rect: at & const Size(_noteLine, 1),
      text: '',
      start: 0,
      end: 0,
      fillStyle: const PptxFill([Color(0xFF808080)]),
    ),
  );

  @override
  (DocxLaid, DocxLaid)? split(double room) => null;
}

/// Blocks one below the other.
final class DocxLaidStack extends DocxLaid {
  /// Creates a stack of blocks, each with the space above it. [below] is the
  /// space under the last one.
  DocxLaidStack(this._children, {this.below = 0});

  final List<(double, DocxLaid)> _children;

  /// The space under the last block, which counts in a table cell.
  final double below;

  @override
  late final double height = _children.fold(
    _children.isEmpty ? 0 : below,
    (total, child) => total + child.$1 + child.$2.height,
  );

  @override
  Iterable<DocxLaidParagraph> get paragraphs =>
      _children.expand((child) => child.$2.paragraphs);

  @override
  void draw(DocxCanvas page, Offset at) {
    var y = at.dy;
    for (final (gap, child) in _children) {
      y += gap;
      child.draw(page, Offset(at.dx, y));
      y += child.height;
    }
  }

  @override
  (DocxLaid, DocxLaid)? split(double room) {
    var y = 0.0;
    for (var i = 0; i < _children.length; i++) {
      final (gap, child) = _children[i];
      if (y + gap + child.height <= room) {
        y += gap + child.height;
        continue;
      }
      final parts = child.split(room - y - gap);
      if (parts == null && i == 0) {
        return null;
      }
      return (
        DocxLaidStack([
          ..._children.take(i),
          if (parts != null) (gap, parts.$1),
        ]),
        DocxLaidStack([
          (0, parts?.$2 ?? child),
          ..._children.skip(i + 1),
        ], below: below),
      );
    }
    return (this, DocxLaidStack(const []));
  }
}

/// Contents turned by a quarter, as in narrow table headings.
final class DocxLaidTurn extends DocxLaid {
  /// Turns [child] clockwise by [quarterTurns] to fill [size].
  DocxLaidTurn(this.child, this.size, this.quarterTurns);

  /// The contents before they are turned.
  final DocxLaid child;

  /// The size once turned.
  final Size size;

  /// The number of quarter turns, clockwise.
  final int quarterTurns;

  @override
  double get height => size.height;

  @override
  Iterable<DocxLaidParagraph> get paragraphs => child.paragraphs;

  @override
  void draw(DocxCanvas page, Offset at) {
    final center = (at & size).center;
    page.turned(center, quarterTurns * math.pi / 2, () {
      child.draw(page, center - Offset(size.height / 2, child.height / 2));
    });
  }

  @override
  (DocxLaid, DocxLaid)? split(double room) => null;
}

/// A measured cell.
final class DocxLaidCell {
  /// Creates a cell with its measured [content].
  const DocxLaidCell(this.cell, this.content);

  /// The cell.
  final DocxCell cell;

  /// What is in it.
  final DocxLaid content;

  /// The height of the contents and the space around them.
  double get height => content.height + cell.margins.top + cell.margins.bottom;
}

/// A measured row.
final class DocxLaidRow {
  /// Creates a row at least [least] high.
  DocxLaidRow(this.row, this.cells, {required this.least});

  /// The row.
  final DocxRow row;

  /// The cells.
  final List<DocxLaidCell> cells;

  /// The least height.
  final double least;

  /// The height, before cells that reach over several rows make it larger.
  late final double height = row.exact
      ? least
      : cells
            .where((cell) => cell.cell.merge == DocxMerge.none)
            .fold(least, (most, cell) => math.max(most, cell.height));

  bool get _merged => cells.any((cell) => cell.cell.merge != DocxMerge.none);
}

/// A measured table.
final class DocxLaidTable extends DocxLaid {
  /// Creates a table with column [edges] and its left side at [left].
  DocxLaidTable(this.edges, this.rows, {required this.left}) {
    for (final row in rows) {
      _heights.add(row.height);
    }
    // A cell over several rows makes the last of them higher if it must.
    for (var r = 0; r < rows.length; r++) {
      for (final cell in rows[r].cells) {
        if (cell.cell.merge != DocxMerge.start) {
          continue;
        }
        final last = _lastRow(r, cell.cell.column);
        var room = 0.0;
        for (var i = r; i <= last; i++) {
          room += _heights[i];
        }
        if (cell.height > room && !rows[last].row.exact) {
          _heights[last] += cell.height - room;
        }
      }
    }
  }

  /// The left edges of the columns, and the right edge of the last.
  final List<double> edges;

  /// The rows.
  final List<DocxLaidRow> rows;

  /// The left side of the table.
  final double left;

  final List<double> _heights = [];

  int _lastRow(int row, int column) {
    var last = row;
    while (last + 1 < rows.length &&
        rows[last + 1].cells.any(
          (cell) =>
              cell.cell.column == column &&
              cell.cell.merge == DocxMerge.covered,
        )) {
      last++;
    }
    return last;
  }

  @override
  late final double height = _heights.fold(0, (total, row) => total + row);

  @override
  Iterable<DocxLaidParagraph> get paragraphs =>
      rows.expand((row) => row.cells).expand((cell) => cell.content.paragraphs);

  int get _headers => rows.takeWhile((row) => row.row.header).length;

  @override
  void draw(DocxCanvas page, Offset at) {
    final origin = at + Offset(left, 0);
    final tops = <double>[0];
    for (final row in _heights) {
      tops.add(tops.last + row);
    }
    final fills = <Color, List<Rect>>{};
    final lines = <_LineLook, Set<(Offset, Offset)>>{};
    final contents = <(DocxLaidCell, Rect, int)>[];
    for (var r = 0; r < rows.length; r++) {
      for (final cell in rows[r].cells) {
        final column = cell.cell.column;
        final end = math.min(column + cell.cell.span, edges.length - 1);
        final covered = cell.cell.merge == DocxMerge.covered && r > 0;
        final last = cell.cell.merge == DocxMerge.none
            ? r
            : _lastRow(r, column);
        final rect = Rect.fromLTRB(
          edges[math.min(column, end)],
          tops[r],
          edges[end],
          tops[last + 1],
        );
        // The sides of a merged cell are drawn by each of its rows.
        final own = Rect.fromLTRB(rect.left, rect.top, rect.right, tops[r + 1]);
        final [start, top, right, bottom] = cell.cell.borders;
        void line(PptxLine? look, Offset from, Offset to) {
          if (look != null) {
            lines
                .putIfAbsent((
                  look.color,
                  look.width,
                  look.dashes.firstOrNull ?? 0,
                ), () => {})
                .add((from, to));
          }
        }

        line(start, own.topLeft, own.bottomLeft);
        line(right, own.topRight, own.bottomRight);
        if (!covered) {
          line(top, own.topLeft, own.topRight);
        }
        if (last == r) {
          line(bottom, own.bottomLeft, own.bottomRight);
        }
        if (covered) {
          continue;
        }
        if (cell.cell.fill case final Color color) {
          fills.putIfAbsent(color, () => []).add(rect);
        }
        contents.add((cell, rect, r));
      }
    }
    final bounds = origin & Size(edges.last, height);
    for (final MapEntry(key: color, value: rects) in fills.entries) {
      page.add(
        _drawn(
          bounds,
          fill: PptxFill([color]),
          outline: (size) =>
              rects.fold(Path(), (path, rect) => path..addRect(rect)),
        ),
      );
    }
    for (final MapEntry(key: (color, width, dash), value: parts)
        in lines.entries) {
      page.add(
        _drawn(
          bounds,
          line: PptxLine(
            color: color,
            width: width,
            dashes: dash == 0 ? const [] : [dash, dash * 2],
          ),
          outline: (size) => parts.fold(
            Path(),
            (path, part) => path
              ..moveTo(part.$1.dx, part.$1.dy)
              ..lineTo(part.$2.dx, part.$2.dy),
          ),
        ),
      );
    }
    var row = 0;
    for (final (cell, rect, r) in contents) {
      if (r != row) {
        row = r;
        page.gap = '\n';
      }
      final margins = cell.cell.margins;
      final spare =
          rect.height - margins.top - margins.bottom - cell.content.height;
      cell.content.draw(
        page,
        origin +
            rect.topLeft +
            Offset(
              margins.left,
              margins.top +
                  math.max(0, spare) * (cell.cell.verticalAlign + 1) / 2,
            ),
      );
      page.gap = '\t';
    }
    page.gap = '\n';
  }

  static PptxShape _drawn(
    Rect rect, {
    required Path Function(Size size) outline,
    PptxFill? fill,
    PptxLine? line,
  }) => PptxShape(
    rect: rect,
    text: '',
    start: 0,
    end: 0,
    fillStyle: fill,
    line: line,
    outline: outline,
  );

  DocxLaidTable _of(List<DocxLaidRow> rows) =>
      DocxLaidTable(edges, rows, left: left);

  /// Divides the table above row [at].
  (DocxLaidTable, DocxLaidTable) splitAbove(int at) {
    final above = rows.sublist(0, at);
    final below = rows.sublist(at);
    // A cell that reaches over the cut goes on with what did not fit.
    final first = below.first;
    final carried = <DocxLaidCell>[];
    for (final cell in first.cells) {
      if (cell.cell.merge != DocxMerge.covered) {
        carried.add(cell);
        continue;
      }
      DocxLaid rest = DocxLaidStack(const []);
      for (var r = at - 1; r >= 0; r--) {
        final cells = above[r].cells;
        final index = cells.indexWhere(
          (other) =>
              other.cell.column == cell.cell.column &&
              other.cell.merge == DocxMerge.start,
        );
        if (index < 0) {
          continue;
        }
        final owner = cells[index];
        var room = -owner.cell.margins.top - owner.cell.margins.bottom;
        for (var i = r; i < at; i++) {
          room += _heights[i];
        }
        if (owner.content.height > room) {
          final parts = owner.content.split(room);
          if (parts != null) {
            rest = parts.$2;
            above[r] = DocxLaidRow(above[r].row, [
              ...cells.take(index),
              DocxLaidCell(owner.cell, parts.$1),
              ...cells.skip(index + 1),
            ], least: above[r].least);
          }
        }
        break;
      }
      carried.add(DocxLaidCell(cell.cell.starting(), rest));
    }
    below[0] = DocxLaidRow(first.row, carried, least: first.least);
    return (_of(above), _of(below));
  }

  @override
  (DocxLaid, DocxLaid)? split(double room) {
    final headers = _headers;
    var y = 0.0;
    var at = 0;
    while (at < rows.length && y + _heights[at] <= room) {
      y += _heights[at++];
    }
    if (at == rows.length) {
      return null;
    }
    final repeated =
        headers > 0 &&
            headers < rows.length &&
            _heights.take(headers).fold(0.0, (a, b) => a + b) <
                room * _mostHeader
        ? rows.sublist(0, headers)
        : const <DocxLaidRow>[];
    final divided = _divide(rows[at], room - y);
    if (divided != null && at >= headers) {
      return (
        _of([...rows.take(at), divided.$1]),
        _of([...repeated, divided.$2, ...rows.skip(at + 1)]),
      );
    }
    if (at <= headers && headers < rows.length || at == 0) {
      return null;
    }
    final (above, below) = splitAbove(at);
    return (above, _of([...repeated, ...below.rows]));
  }

  /// Divides [row] when every cell can begin in [room].
  static (DocxLaidRow, DocxLaidRow)? _divide(DocxLaidRow row, double room) {
    if (row.row.whole || row.row.exact || row._merged) {
      return null;
    }
    final above = <DocxLaidCell>[];
    final below = <DocxLaidCell>[];
    for (final cell in row.cells) {
      if (cell.height <= room) {
        above.add(cell);
        below.add(DocxLaidCell(cell.cell, DocxLaidStack(const [])));
        continue;
      }
      final parts = cell.content.split(
        room - cell.cell.margins.top - cell.cell.margins.bottom,
      );
      if (parts == null) {
        return null;
      }
      above.add(DocxLaidCell(cell.cell, parts.$1));
      below.add(DocxLaidCell(cell.cell, parts.$2));
    }
    return (
      DocxLaidRow(row.row, above, least: 0),
      DocxLaidRow(row.row, below, least: 0),
    );
  }
}

/// The color, width and dash length of a line.
typedef _LineLook = (Color, double, double);
