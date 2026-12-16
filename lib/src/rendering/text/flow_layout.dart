import 'dart:math' as math;
import 'dart:ui';

import '../pptx/pptx_model.dart';
import '../pptx/pptx_paint.dart';
import '../pptx/pptx_text.dart';
import 'flow_document.dart';

const Color _codeFill = Color(0xFFF3F4F6);
const Color _lineColor = Color(0xFFD0D7DE);
const Color _headerFill = Color(0xFFF3F4F6);
const double _quoteBar = 4;
const PptxInsets _codeInsets = PptxInsets(12, 10, 12, 10);
const PptxInsets _cellInsets = PptxInsets(10, 6, 10, 6);
const PptxInsets _noInsets = PptxInsets(0, 0, 0, 0);
const double _narrowestColumn = 56;

/// Lays out a page of text; it measures text, so only the viewer uses it.
extension FlowPageLayout on FlowPage {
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
