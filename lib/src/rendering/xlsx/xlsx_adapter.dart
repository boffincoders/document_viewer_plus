import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../../models/document_exception.dart';
import '../../models/document_format.dart';
import '../../models/document_info.dart';
import '../../models/document_outline.dart';
import '../../models/document_page_size.dart';
import '../../models/document_text.dart';
import '../../platform/platform.dart';
import '../cancellation.dart';
import '../office/office_raster.dart';
import '../office/office_view.dart';
import '../renderer_adapter.dart';
import '../source_loader.dart';
import 'xlsx_layout.dart';
import 'xlsx_workbook.dart';

/// Excel capabilities: one page per sheet, zoom, thumbnails and text.
const DocumentCapabilities xlsxCapabilities = DocumentCapabilities(
  pagination: true,
  zoom: true,
  thumbnails: true,
  anyPageThumbnail: true,
  text: true,
  scrollDirection: Axis.horizontal,
  pageSize: true,
);

const double _titleHeight = 36;

/// The character Excel repeats in a cell too narrow for its number.
const String _tooNarrow = '#';

/// The blank border around the cells of a paper page, in points.
const double _paperMargin = 24;

/// Renders XLSX workbooks. Each sheet is a page. Formulas show the cached
/// value stored in the file.
class XlsxRendererAdapter implements RendererAdapter {
  /// Creates the adapter.
  const XlsxRendererAdapter();

  @override
  DocumentFormat get format => DocumentFormat.xlsx;

  @override
  DocumentCapabilities get capabilities => xlsxCapabilities;

  @override
  Future<OpenedDocument> open(
    LoadedDocument document, {
    String? password,
  }) async {
    final bytes = await _bytes(document);
    return XlsxOpenedDocument(XlsxWorkbook.parse(bytes));
  }
}

/// An open workbook.
class XlsxOpenedDocument implements OpenedDocument {
  /// Creates an open workbook, one page per sheet, or split into pages of
  /// [pageSize] when that is set.
  XlsxOpenedDocument(XlsxWorkbook source, {DocumentPageSize? pageSize})
    : this._(
        source,
        pageSize,
        pageSize == null ? source : _paperPages(source, pageSize),
      );

  XlsxOpenedDocument._(this.source, this.pageSize, this.workbook)
    : _layouts = List<XlsxLayout?>.filled(workbook.sheets.length, null),
      info = DocumentInfo(
        format: DocumentFormat.xlsx,
        pageCount: workbook.sheets.length,
        capabilities: xlsxCapabilities,
      );

  /// The parsed workbook, one sheet per sheet in the file.
  final XlsxWorkbook source;

  /// The paper size of the pages, or null for one page per sheet.
  final DocumentPageSize? pageSize;

  /// The pages: [source], or its sheets split to fit [pageSize].
  final XlsxWorkbook workbook;

  @override
  final DocumentInfo info;

  final List<XlsxLayout?> _layouts;

  /// The layout of page [index], made when first needed.
  XlsxLayout layoutOf(int index) =>
      _layouts[index] ??= XlsxLayout(workbook.sheets[index]);

  @override
  Future<Uint8List> renderThumbnail({
    required int pageIndex,
    required int maxWidth,
    required int maxHeight,
    CancellationToken? cancellation,
  }) {
    cancellation?.throwIfCancelled();
    _checkPage(pageIndex);
    final sheet = workbook.sheets[pageIndex];
    final fitted = fitInside(const Size(960, 540), maxWidth, maxHeight);
    return rasterize(fitted.width, fitted.height, (canvas, size) {
      canvas.drawRect(
        ui.Offset.zero & size,
        ui.Paint()..color = const ui.Color(0xFFFFFFFF),
      );
      paintOfficeText(
        canvas,
        sheet.name,
        ui.Rect.fromLTWH(8, 6, size.width - 16, 22),
        fontSize: 14,
        bold: true,
      );
      const columns = 6;
      const rows = 12;
      final cellWidth = (size.width - 16) / columns;
      final cellHeight = (size.height - 36) / rows;
      for (var row = 0; row < rows; row++) {
        for (var column = 0; column < columns; column++) {
          final rect = ui.Rect.fromLTWH(
            8 + column * cellWidth,
            32 + row * cellHeight,
            cellWidth - 2,
            cellHeight - 2,
          );
          final cell =
              row < sheet.rows.length && column < sheet.rows[row].length
              ? sheet.rows[row][column]
              : XlsxCell.empty;
          final style = cell.style;
          canvas.drawRect(
            rect,
            ui.Paint()..color = style.fill ?? const ui.Color(0xFFF4F4F4),
          );
          paintOfficeText(
            canvas,
            cell.text,
            rect.deflate(3),
            fontSize: 10,
            color: xlsxCellTextStyle(cell, 1).color!,
            bold: style.bold,
            italic: style.italic,
            textAlign: style.align ?? ui.TextAlign.left,
          );
        }
      }
    });
  }

  @override
  Future<List<String>> extractText({CancellationToken? cancellation}) async {
    cancellation?.throwIfCancelled();
    return [for (final sheet in workbook.sheets) sheet.text];
  }

  @override
  Future<List<DocumentSearchMatch>> search(
    String query, {
    bool caseSensitive = false,
    int? maxMatches,
    CancellationToken? cancellation,
  }) async => findMatches(
    await extractText(cancellation: cancellation),
    query,
    caseSensitive: caseSensitive,
    maxMatches: maxMatches,
  );

  @override
  OpenedDocument withPageSize(DocumentPageSize? pageSize) =>
      pageSize == this.pageSize
      ? this
      : XlsxOpenedDocument(source, pageSize: pageSize);

  @override
  Future<List<DocumentOutlineEntry>> loadOutline() async => const [];

  @override
  Widget buildViewer(ViewerBinding binding) => _XlsxView(
    workbook: workbook,
    layoutOf: layoutOf,
    paper: pageSize,
    binding: binding,
  );

  @override
  Future<void> dispose() async {}

  void _checkPage(int pageIndex) {
    final count = workbook.sheets.length;
    if (pageIndex < 0 || pageIndex >= count) {
      throw DocumentException(
        DocumentErrorCode.pageOutOfRange,
        'Page index $pageIndex is outside 0..${count - 1}.',
      );
    }
  }
}

/// [workbook] split into pages that fit [paper] inside its margins.
XlsxWorkbook _paperPages(XlsxWorkbook workbook, DocumentPageSize paper) =>
    xlsxPages(
      workbook,
      (sheet) => xlsxPaperBreaks(
        XlsxLayout(sheet),
        paper.width - 2 * _paperMargin,
        paper.height - 2 * _paperMargin - _titleHeight,
      ),
    );

class _XlsxView extends StatelessWidget {
  const _XlsxView({
    required this.workbook,
    required this.layoutOf,
    required this.paper,
    required this.binding,
  });

  final XlsxWorkbook workbook;
  final XlsxLayout Function(int index) layoutOf;
  final DocumentPageSize? paper;
  final ViewerBinding binding;

  @override
  Widget build(BuildContext context) {
    final paper = this.paper;
    if (paper != null) {
      return OfficePageView(
        binding: binding,
        pageCount: workbook.sheets.length,
        pageSize: (index, zoom, view) => officePaperSize(paper, view, zoom),
        pageBuilder: (context, details) => officePaperPage(
          paper,
          Padding(
            padding: const EdgeInsets.all(_paperMargin),
            child: _SheetPage(
              layout: layoutOf(details.index),
              details: details.atZoom(1),
            ),
          ),
        ),
      );
    }
    return OfficePageView(
      binding: binding,
      pageCount: workbook.sheets.length,
      pageSize: (index, zoom, view) {
        final layout = layoutOf(index);
        return Size(
          math.max(view.width, layout.width * zoom + 16),
          math.max(view.height, (_titleHeight + layout.height) * zoom + 16),
        );
      },
      pageBuilder: (context, details) =>
          _SheetPage(layout: layoutOf(details.index), details: details),
    );
  }
}

/// Rows and columns built beyond the visible edge, so a short scroll does
/// not show blank cells before the next frame.
const int _rowBuffer = 8;
const int _columnBuffer = 2;

/// One sheet. Only the cells near the visible part of the page are built,
/// so a large sheet costs no more per frame than a small one.
class _SheetPage extends StatefulWidget {
  const _SheetPage({required this.layout, required this.details});

  final XlsxLayout layout;
  final OfficePageDetails details;

  XlsxSheet get sheet => layout.sheet;

  @override
  State<_SheetPage> createState() => _SheetPageState();
}

class _SheetPageState extends State<_SheetPage> {
  final List<ScrollPosition> _positions = [];
  Rect? _visible;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _detach();
    for (final axis in Axis.values) {
      final position = Scrollable.maybeOf(context, axis: axis)?.position;
      if (position != null) {
        position.addListener(_measure);
        _positions.add(position);
      }
    }
    _measureAfterLayout();
  }

  @override
  void didUpdateWidget(_SheetPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.details.zoom != widget.details.zoom ||
        oldWidget.layout != widget.layout) {
      _measureAfterLayout();
    }
  }

  @override
  void dispose() {
    _detach();
    super.dispose();
  }

  void _detach() {
    for (final position in _positions) {
      position.removeListener(_measure);
    }
    _positions.clear();
  }

  void _measureAfterLayout() {
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
  }

  /// Finds the part of this page that the enclosing scroll views show.
  void _measure() {
    if (!mounted) {
      return;
    }
    final page = context.findRenderObject();
    if (page is! RenderBox || !page.hasSize || !page.attached) {
      return;
    }
    var visible = Offset.zero & page.size;
    for (final axis in Axis.values) {
      final scrollable = Scrollable.maybeOf(context, axis: axis);
      final viewport = scrollable?.context.findRenderObject();
      if (viewport is! RenderBox || !viewport.hasSize) {
        continue;
      }
      final topLeft = page.globalToLocal(viewport.localToGlobal(Offset.zero));
      visible = visible.intersect(topLeft & viewport.size);
    }
    if (visible != _visible) {
      final before = _range(_visible);
      _visible = visible;
      if (_range(visible) != before) {
        setState(() {});
      }
    }
  }

  /// The first and last rows and columns to build for [visible].
  (int, int, int, int) _range(Rect? visible) {
    final zoom = widget.details.zoom;
    final layout = widget.layout;
    // Before the first layout, assume the page starts at the screen's
    // top-left corner.
    final screen = MediaQuery.maybeSizeOf(context);
    final view = visible ?? (screen == null ? null : Offset.zero & screen);
    if (view == null || widget.sheet.rows.isEmpty) {
      return (0, widget.sheet.rows.length - 1, 0, layout.columnCount - 1);
    }
    final top = view.top / zoom - _titleHeight;
    final bottom = view.bottom / zoom - _titleHeight;
    final firstRow = math.max(0, layout.rowAt(top) - _rowBuffer);
    final lastRow = math.min(
      widget.sheet.rows.length - 1,
      layout.rowAt(bottom) + _rowBuffer,
    );
    final firstColumn = math.max(
      0,
      layout.columnAt(view.left / zoom) - _columnBuffer,
    );
    final lastColumn = math.min(
      layout.columnCount - 1,
      layout.columnAt(view.right / zoom) + _columnBuffer,
    );
    return (firstRow, lastRow, firstColumn, lastColumn);
  }

  @override
  Widget build(BuildContext context) {
    final details = widget.details;
    final zoom = details.zoom;
    final rows = widget.sheet.rows;
    final (firstRow, lastRow, firstColumn, lastColumn) = _range(_visible);
    final current = _currentCell();
    final children = <Widget>[
      Positioned(
        left: 0,
        top: 0,
        right: 0,
        height: _titleHeight * zoom,
        child: Padding(
          padding: EdgeInsets.all(8 * zoom),
          child: Text(
            widget.sheet.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 16 * zoom, fontWeight: FontWeight.w700),
          ),
        ),
      ),
    ];
    var builtCurrent = false;
    final layout = widget.layout;
    for (var row = firstRow; row <= lastRow; row++) {
      if (layout.rowHeight(row) <= 0) {
        continue;
      }
      final cells = rows[row];
      final built = <int>{};
      for (var column = firstColumn; column <= lastColumn; column++) {
        final owner = layout.ownerOf(row, column);
        if (owner < 0) {
          // Empty cells past the row's last value have no gridlines. Other
          // empty cells each get their own box, with their fill.
          if (column >= cells.length) {
            continue;
          }
        } else if (!built.add(owner)) {
          // A cell whose text runs over its neighbours is built once.
          continue;
        }
        final cell = owner < 0 ? column : owner;
        final isCurrent = current?.$1 == row && current?.$2 == cell;
        builtCurrent = builtCurrent || isCurrent;
        children.add(_cell(row, cell, current: isCurrent));
      }
    }
    // The current match always has a widget, so the viewer can scroll to it.
    if (current != null && !builtCurrent) {
      children.add(_cell(current.$1, current.$2, current: true));
    }
    return ColoredBox(
      color: const Color(0xFFFFFFFF),
      child: Stack(children: children),
    );
  }

  /// The row and column holding the current search match, if on this page.
  (int, int)? _currentCell() {
    final details = widget.details;
    final index = details.currentMatch;
    if (index == null || index < 0 || index >= details.matches.length) {
      return null;
    }
    final match = details.matches[index];
    if (match.pageIndex != details.index) {
      return null;
    }
    final rows = widget.sheet.rows;
    for (var row = 0; row < rows.length; row++) {
      final cells = rows[row];
      if (cells.isEmpty || cells.last.end < match.start) {
        continue;
      }
      for (var column = 0; column < cells.length; column++) {
        final cell = cells[column];
        if (match.start < cell.end && match.end > cell.start) {
          return (row, column);
        }
      }
    }
    return null;
  }

  Widget _cell(int row, int column, {required bool current}) {
    final details = widget.details;
    final zoom = details.zoom;
    final layout = widget.layout;
    final cell = widget.sheet.rows[row][column];
    final (start, end) = layout.spanOf(row, column);
    final width = layout.columnLeft(end) - layout.columnLeft(start);
    if (width <= 0) {
      return const SizedBox.shrink();
    }
    final style = cell.style;
    final hit =
        !current &&
        officeHit(details.matches, details.index, cell.start, cell.end);
    final textStyle = xlsxCellTextStyle(cell, zoom);
    final room = width - 2 * xlsxCellPaddingX;
    final text = cell.numeric && !style.wrap && layout.textWidth(cell) > room
        ? _tooNarrow * math.max(1, room ~/ layout.textWidth(_hashCell))
        : cell.text;
    final align =
        style.align ?? (cell.numeric ? TextAlign.right : TextAlign.left);
    final box = Container(
      key: current
          ? details.currentKey
          : hit
          ? const ValueKey('office-hit')
          : null,
      alignment: Alignment(
        switch (align) {
          TextAlign.center => 0,
          TextAlign.right => 1,
          _ => -1,
        },
        switch (style.verticalAlign) {
          XlsxVerticalAlign.top => -1,
          XlsxVerticalAlign.center => 0,
          XlsxVerticalAlign.bottom => 1,
        },
      ),
      padding: EdgeInsets.symmetric(
        horizontal: xlsxCellPaddingX * zoom,
        vertical: xlsxCellPaddingY * zoom,
      ),
      clipBehavior: Clip.hardEdge,
      decoration: BoxDecoration(
        color: current
            ? details.activeHighlightColor
            : hit
            ? details.highlightColor
            : style.fill,
        border: Border.all(color: const Color(0xFFE0E0E0)),
      ),
      child: Text(
        text,
        maxLines: style.wrap ? null : 1,
        softWrap: style.wrap,
        overflow: TextOverflow.clip,
        textAlign: align,
        textScaler: TextScaler.noScaling,
        style: textStyle,
      ),
    );
    final link = cell.link;
    final open = details.onLinkTap;
    return Positioned(
      left: layout.columnLeft(start) * zoom,
      top: (_titleHeight + layout.rowTop(row)) * zoom,
      width: width * zoom,
      height: layout.rowHeight(row) * zoom,
      child: link == null || open == null
          ? box
          : GestureDetector(onTap: () => open(link), child: box),
    );
  }
}

/// A cell holding one [_tooNarrow], to measure it.
const XlsxCell _hashCell = XlsxCell(
  text: _tooNarrow,
  start: 0,
  end: 1,
  numeric: true,
);

Future<Uint8List> _bytes(LoadedDocument document) => switch (document) {
  LoadedBytes(:final bytes) => Future.value(bytes),
  LoadedFile(:final path) => readFileBytes(path),
};
