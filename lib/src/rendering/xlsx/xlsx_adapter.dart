import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Tooltip;

import '../../models/document_exception.dart';
import '../../models/document_format.dart';
import '../../models/document_info.dart';
import '../../models/document_outline.dart';
import '../../models/document_page_size.dart';
import '../../models/document_text.dart';
import '../background_parse.dart';
import '../cancellation.dart';
import '../office/office_raster.dart';
import '../office/office_view.dart';
import '../pptx/pptx_model.dart';
import '../pptx/pptx_shape_view.dart';
import '../renderer_adapter.dart';
import '../source_loader.dart';
import 'xlsx_cell_box.dart';
import 'xlsx_layout.dart';
import 'xlsx_paint.dart';
import 'xlsx_reference.dart';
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

/// The height of the sheet's name above its cells, which a file without
/// sheet names leaves out.
double _titleOf(XlsxLayout layout) => layout.sheet.name.isEmpty ? 0 : 36;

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
  }) async =>
      XlsxOpenedDocument(await parseInBackground(document, XlsxWorkbook.parse));
}

/// Renders XLS workbooks, the format of Excel 97-2003, like XLSX workbooks.
class XlsRendererAdapter implements RendererAdapter {
  /// Creates the adapter.
  const XlsRendererAdapter();

  @override
  DocumentFormat get format => DocumentFormat.xls;

  @override
  DocumentCapabilities get capabilities => xlsxCapabilities;

  @override
  Future<OpenedDocument> open(
    LoadedDocument document, {
    String? password,
  }) async => XlsxOpenedDocument(
    await parseInBackground(document, XlsxWorkbook.parseXls),
    format: DocumentFormat.xls,
  );
}

/// An open workbook.
class XlsxOpenedDocument implements OpenedDocument {
  /// Creates an open workbook, one page per sheet, or split into pages of
  /// [pageSize] when that is set.
  XlsxOpenedDocument(
    XlsxWorkbook source, {
    DocumentPageSize? pageSize,
    DocumentFormat format = DocumentFormat.xlsx,
  }) : this._(
         source,
         pageSize,
         format,
         pageSize == null ? source : _paperPages(source, pageSize),
       );

  XlsxOpenedDocument._(
    this.source,
    this.pageSize,
    DocumentFormat format,
    this.workbook,
  ) : _layouts = List<XlsxLayout?>.filled(workbook.sheets.length, null),
      info = DocumentInfo(
        format: format,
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
    return _thumbnail(
      layoutOf(pageIndex),
      fitInside(_thumbnailSize, maxWidth, maxHeight),
      cancellation,
    );
  }

  /// Draws the top-left part of a sheet, as it looks in the viewer.
  Future<Uint8List> _thumbnail(
    XlsxLayout layout,
    Size fitted,
    CancellationToken? cancellation,
  ) async {
    final sheet = layout.sheet;
    final scale = fitted.width / _thumbnailSize.width;
    final area = Offset.zero & _thumbnailSize;
    final shapes = <(PptxShape, Rect)>[];
    for (var i = 0; i < sheet.objects.length; i++) {
      final object = sheet.objects[i];
      final rect = layout
          .objectRect(object)
          .translate(0, _titleOf(layout))
          .scaled(scale);
      if (rect.overlaps(area.scaled(scale))) {
        shapes.addAll([
          for (final shape in sheet.shapes[i])
            (shape, _within(shape, object, rect)),
        ]);
      }
    }
    final images = await decodePptxPictures(
      [for (final (shape, _) in shapes) shape],
      (shape) => shapes.firstWhere((item) => item.$1 == shape).$2.size,
      fitted,
      () => cancellation?.throwIfCancelled(),
    );
    try {
      return await rasterize(fitted.width, fitted.height, (canvas, size) {
        canvas.drawRect(
          ui.Offset.zero & size,
          ui.Paint()..color = const ui.Color(0xFFFFFFFF),
        );
        paintOfficeText(
          canvas,
          sheet.name,
          ui.Rect.fromLTWH(8, 8, _thumbnailSize.width, 24).scaled(scale),
          fontSize: 16 * scale,
          bold: true,
        );
        _paintCells(canvas, layout, area, scale);
        for (var i = 0; i < shapes.length; i++) {
          final (shape, rect) = shapes[i];
          paintPptxObject(
            canvas,
            shape,
            rect,
            images[i],
            scale * xlsxObjectScale,
          );
        }
      });
    } finally {
      for (final image in images) {
        image?.dispose();
      }
    }
  }

  void _paintCells(
    ui.Canvas canvas,
    XlsxLayout layout,
    Rect area,
    double scale,
  ) {
    final rows = layout.sheet.rows;
    for (var row = 0; row < rows.length; row++) {
      if (layout.rowTop(row) + _titleOf(layout) > area.bottom) {
        break;
      }
      final cells = rows[row];
      final columns = layout.sheet.gridlines
          ? layout.columnCount
          : cells.length;
      for (var column = 0; column < columns; column++) {
        if (layout.columnLeft(column) > area.right) {
          break;
        }
        final merge = layout.mergeAt(row, column);
        final owner = layout.ownerOf(row, column);
        if ((merge != null && (merge.top != row || merge.left != column)) ||
            (merge == null && owner >= 0 && owner != column)) {
          continue;
        }
        final cell = column < cells.length ? cells[column] : XlsxCell.empty;
        final rect = layout
            .rectOf(row, column)
            .translate(0, _titleOf(layout))
            .scaled(scale);
        if (rect.isEmpty) {
          continue;
        }
        xlsxPaintCell(
          canvas,
          rect,
          cell,
          zoom: scale,
          borders: layout.bordersOf(row, column),
          gridlines: layout.sheet.gridlines,
        );
        final text = _shownText(layout, cell, rect.width / scale);
        if (text.isEmpty) {
          continue;
        }
        final style = cell.style;
        final angle = xlsxTextAngle(style);
        final stacked = xlsxIsStacked(style);
        final painter = TextPainter(
          text: TextSpan(
            text: stacked ? text.split('').join('\n') : text,
            style: xlsxCellTextStyle(cell, scale),
          ),
          textDirection: TextDirection.ltr,
          textAlign: _alignOf(cell),
          maxLines: style.wrap || stacked ? null : 1,
        );
        final inner = _textPadding(cell, scale).deflateRect(rect);
        if (angle == 0) {
          painter.layout(
            minWidth: math.max(0, inner.width),
            maxWidth: math.max(0, inner.width),
          );
        } else {
          painter.layout();
        }
        // Text as wide as the cell aligns itself; turned text is placed.
        final box = xlsxTurnedSize(painter.size, angle);
        final center = Alignment(
          _horizontalOf(cell),
          _verticalOf(cell),
        ).inscribe(box, inner).center;
        canvas
          ..save()
          ..clipRect(rect)
          ..translate(center.dx, center.dy)
          ..rotate(angle);
        painter.paint(canvas, -painter.size.center(Offset.zero));
        canvas.restore();
        painter.dispose();
      }
    }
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
      : XlsxOpenedDocument(source, pageSize: pageSize, format: info.format);

  @override
  Future<List<DocumentOutlineEntry>> loadOutline() async {
    if (source.sheets.length < 2) {
      return const [];
    }
    // Each sheet's first page: its pages are named "Name (1/4)".
    final pages = workbook.sheets;
    final entries = <DocumentOutlineEntry>[];
    var page = 0;
    for (final sheet in source.sheets) {
      entries.add(DocumentOutlineEntry(title: sheet.name, pageIndex: page));
      final total = RegExp(r' \(1/(\d+)\)$')
          .firstMatch(pages[page].name)
          ?.group(1);
      page += pages[page].name == sheet.name ? 1 : int.parse(total ?? '1');
    }
    return entries;
  }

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
XlsxWorkbook _paperPages(XlsxWorkbook workbook, DocumentPageSize paper) {
  final layouts = <XlsxSheet, XlsxLayout>{};
  XlsxLayout layoutOf(XlsxSheet sheet) =>
      layouts.putIfAbsent(sheet, () => XlsxLayout(sheet));
  return xlsxPages(
    workbook,
    (sheet) => xlsxPaperBreaks(
      layoutOf(sheet),
      paper.width - 2 * _paperMargin,
      paper.height - 2 * _paperMargin - _titleOf(layoutOf(sheet)),
    ),
    place: (sheet, object, area) {
      final layout = layoutOf(sheet);
      final page = Rect.fromLTRB(
        layout.columnLeft(math.min(area.left, layout.columnCount)),
        layout.rowTop(area.top),
        layout.columnLeft(math.min(area.right + 1, layout.columnCount)),
        layout.rowTop(area.bottom + 1),
      );
      final rect = layout.objectRect(object);
      return rect.overlaps(page) ? rect.shift(-page.topLeft) : null;
    },
  );
}

/// The part of a sheet a thumbnail shows, at 100% zoom.
const Size _thumbnailSize = Size(960, 540);

extension on Rect {
  Rect scaled(double scale) => topLeft * scale & size * scale;
}

/// The bounds of [shape], part of [object], whose own bounds are [rect].
Rect _within(PptxShape shape, XlsxObject object, Rect rect) {
  final x = object.size.width == 0 ? 1.0 : rect.width / object.size.width;
  final y = object.size.height == 0 ? 1.0 : rect.height / object.size.height;
  return Rect.fromLTWH(
    rect.left + shape.rect.left * x,
    rect.top + shape.rect.top * y,
    shape.rect.width * x,
    shape.rect.height * y,
  );
}

TextAlign _alignOf(XlsxCell cell) =>
    cell.style.align ?? (cell.numeric ? TextAlign.right : TextAlign.left);

double _horizontalOf(XlsxCell cell) => switch (_alignOf(cell)) {
  TextAlign.center => 0,
  TextAlign.right => 1,
  _ => -1,
};

double _verticalOf(XlsxCell cell) => switch (cell.style.verticalAlign) {
  XlsxVerticalAlign.top => -1,
  XlsxVerticalAlign.center => 0,
  XlsxVerticalAlign.bottom => 1,
};

EdgeInsets _textPadding(XlsxCell cell, double zoom) {
  final icon = cell.extras.icon == null ? 0 : xlsxIconSize + xlsxIconGap;
  final indent = cell.style.indent * xlsxIndent;
  final right = _alignOf(cell) == TextAlign.right;
  return EdgeInsets.fromLTRB(
    (xlsxCellPaddingX + icon + (right ? 0 : indent)) * zoom,
    xlsxCellPaddingY * zoom,
    (xlsxCellPaddingX + (right ? indent : 0)) * zoom,
    xlsxCellPaddingY * zoom,
  );
}

/// The text of [cell] in a box [width] wide at 100% zoom: Excel shows `#`
/// for a number that does not fit.
String _shownText(XlsxLayout layout, XlsxCell cell, double width) {
  final room = width - xlsxTextInset(cell);
  return cell.numeric &&
          !cell.style.wrap &&
          cell.style.rotation == 0 &&
          layout.textWidth(cell) > room
      ? _tooNarrow * math.max(1, room ~/ layout.textWidth(_hashCell))
      : cell.text;
}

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
          math.max(view.height, (_titleOf(layout) + layout.height) * zoom + 16),
        );
      },
      pageBuilder: (context, details) => _SheetPage(
        layout: layoutOf(details.index),
        details: details,
        // Pages that follow each other in one list scroll as a whole.
        frozen: binding.scrollDirection == Axis.horizontal,
      ),
    );
  }
}

/// Rows and columns built beyond the visible edge, so a short scroll does
/// not show blank cells before the next frame.
const int _rowBuffer = 8;
const int _columnBuffer = 2;

/// One sheet. Only the cells near the visible part of the page are built,
/// so a large sheet costs no more per frame than a small one. Cells that stay
/// near it while the sheet scrolls are kept as they are.
class _SheetPage extends StatefulWidget {
  const _SheetPage({
    required this.layout,
    required this.details,
    this.frozen = false,
  });

  final XlsxLayout layout;
  final OfficePageDetails details;

  /// Whether the sheet's frozen rows and columns stay in view.
  final bool frozen;

  XlsxSheet get sheet => layout.sheet;

  @override
  State<_SheetPage> createState() => _SheetPageState();
}

class _SheetPageState extends State<_SheetPage> {
  final List<ScrollPosition> _positions = [];
  Rect? _visible;

  /// The cells of the last build, by row and column, and their copies in the
  /// frozen panes. Flutter skips a widget that it has seen before.
  Map<(int, int), Widget> _cells = {};
  Map<(int, int), Widget> _copies = {};

  /// The mouse cursor over a cell's text.
  MouseCursor _textCursor = MouseCursor.defer;

  double get _title => _titleOf(widget.layout);

  /// The top-left corner of the visible part, for the frozen panes.
  final ValueNotifier<Offset> _corner = ValueNotifier(Offset.zero);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _textCursor = SelectionContainer.maybeOf(context) == null
        ? MouseCursor.defer
        : DefaultSelectionStyle.of(context).mouseCursor ??
              SystemMouseCursors.text;
    _cells = {};
    _copies = {};
    _detach();
    for (final axis in Axis.values) {
      final position = Scrollable.maybeOf(context, axis: axis)?.position;
      if (position != null) {
        position.addListener(_onScroll);
        _positions.add(position);
      }
    }
    _measureAfterLayout();
  }

  @override
  void didUpdateWidget(_SheetPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_drawsAlike(oldWidget)) {
      _cells = {};
      _copies = {};
    }
    if (oldWidget.details.zoom != widget.details.zoom ||
        oldWidget.layout != widget.layout) {
      _measureAfterLayout();
    }
  }

  /// Whether the cells look the same as with [other]. Their taps always use
  /// the newest details.
  bool _drawsAlike(_SheetPage other) {
    final now = widget.details;
    final before = other.details;
    return identical(widget.layout, other.layout) &&
        now.zoom == before.zoom &&
        now.index == before.index &&
        identical(now.matches, before.matches) &&
        now.currentMatch == before.currentMatch &&
        now.currentKey == before.currentKey &&
        now.highlightColor == before.highlightColor &&
        now.activeHighlightColor == before.activeHighlightColor &&
        (now.onLinkTap == null) == (before.onLinkTap == null);
  }

  @override
  void dispose() {
    _detach();
    _corner.dispose();
    super.dispose();
  }

  void _detach() {
    for (final position in _positions) {
      position.removeListener(_onScroll);
    }
    _positions.clear();
  }

  /// Whether [_measure] runs after this frame.
  bool _measuring = false;

  void _measureAfterLayout() {
    if (_measuring) {
      return;
    }
    _measuring = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measuring = false;
      _measure();
    });
  }

  void _onScroll() {
    _measure();
    // A list of pages only moves them when it is laid out.
    _measureAfterLayout();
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
      final resized = _visible?.size != visible.size;
      _visible = visible;
      _corner.value = visible.topLeft;
      if (resized || _range(visible) != before) {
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
    final top = view.top / zoom - _title;
    final bottom = view.bottom / zoom - _title;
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
        height: _title * zoom,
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
    final layout = widget.layout;
    final merges = <XlsxRange>{};
    final kept = <(int, int), Widget>{};
    Widget keep(int row, int column, {required bool current}) =>
        kept[(row, column)] =
            _cells[(row, column)] ?? _cell(row, column, current: current);
    var builtCurrent = false;
    for (var row = firstRow; row <= lastRow; row++) {
      if (layout.rowHeight(row) <= 0) {
        continue;
      }
      final cells = rows[row];
      final built = <int>{};
      for (var column = firstColumn; column <= lastColumn; column++) {
        final merge = layout.mergeAt(row, column);
        if (merge != null) {
          // Merged cells are drawn once, from their first cell.
          if (merges.add(merge)) {
            final isCurrent =
                current?.$1 == merge.top && current?.$2 == merge.left;
            builtCurrent = builtCurrent || isCurrent;
            children.add(keep(merge.top, merge.left, current: isCurrent));
          }
          continue;
        }
        final owner = layout.ownerOf(row, column);
        if (owner < 0) {
          // Empty cells each get their own box, with their fill. Past the
          // row's last value there is nothing to draw but gridlines.
          if (column >= cells.length && !widget.sheet.gridlines) {
            continue;
          }
        } else if (!built.add(owner)) {
          // A cell whose text runs over its neighbours is built once.
          continue;
        }
        final cell = owner < 0 ? column : owner;
        final isCurrent = current?.$1 == row && current?.$2 == cell;
        builtCurrent = builtCurrent || isCurrent;
        children.add(keep(row, cell, current: isCurrent));
      }
    }
    // The current match always has a widget, so the viewer can scroll to it.
    if (current != null && !builtCurrent) {
      children.add(keep(current.$1, current.$2, current: true));
    }
    _cells = kept;
    // Scrolling moves the picture of the sheet instead of drawing it again.
    return RepaintBoundary(
      child: ColoredBox(
        color: const Color(0xFFFFFFFF),
        child: Stack(
          children: [
            ...children,
            ..._objects(),
            if (widget.frozen)
              ..._frozenPanes(firstRow, lastRow, firstColumn, lastColumn),
          ],
        ),
      ),
    );
  }

  /// The pictures, charts and shapes near the visible part.
  List<Widget> _objects() {
    final sheet = widget.sheet;
    final details = widget.details;
    final zoom = details.zoom;
    var currentFound = false;
    final found = <Widget>[];
    for (var i = 0; i < sheet.objects.length; i++) {
      final object = sheet.objects[i];
      final rect = widget.layout
          .objectRect(object)
          .translate(0, _title)
          .scaled(zoom);
      for (final (part, shape) in sheet.shapes[i].indexed) {
        final current =
            !currentFound &&
            shape.end > shape.start &&
            officeCurrentHit(
              details.matches,
              details.currentMatch,
              details.index,
              shape.start,
              shape.end,
            );
        currentFound = currentFound || current;
        final visible = _visible;
        if (!current &&
            visible != null &&
            !rect.overlaps(visible.inflate(visible.height))) {
          continue;
        }
        found.add(
          PptxShapeView(
            key: ValueKey(('object', i, part)),
            shape: shape,
            rect: _within(shape, object, rect),
            details: details,
            scale: zoom * xlsxObjectScale,
            current: current,
          ),
        );
      }
    }
    return found;
  }

  /// The rows and columns that stay in view: copies of their cells that move
  /// with the scroll position, over the sheet.
  List<Widget> _frozenPanes(
    int firstRow,
    int lastRow,
    int firstColumn,
    int lastColumn,
  ) {
    final sheet = widget.sheet;
    final layout = widget.layout;
    final zoom = widget.details.zoom;
    final view = _visible;
    if (view == null) {
      return const [];
    }
    // Panes that would cover most of a small screen scroll like the rest.
    var rows = math.min(sheet.frozenRows, sheet.rows.length);
    if (layout.rowTop(rows) * zoom > view.height * _frozenShare) {
      rows = 0;
    }
    var columns = math.min(sheet.frozenColumns, layout.columnCount);
    if (layout.columnLeft(columns) * zoom > view.width * _frozenShare) {
      columns = 0;
    }
    final kept = <(int, int), Widget>{};
    Widget copy(int row, int column) => kept[(row, column)] ??=
        _copies[(row, column)] ?? _cell(row, column, copy: true);
    Widget pane(int top, int bottom, int left, int right, Axis? axis) {
      final merges = <XlsxRange>{};
      final cells = <Widget>[];
      for (var r = top; r <= bottom; r++) {
        if (layout.rowHeight(r) <= 0) {
          continue;
        }
        final built = <int>{};
        for (var c = left; c <= right; c++) {
          final merge = layout.mergeAt(r, c);
          final owner = layout.ownerOf(r, c);
          if (merge != null) {
            if (merges.add(merge)) {
              cells.add(copy(merge.top, merge.left));
            }
          } else if (owner >= 0
              ? built.add(owner)
              : sheet.gridlines || c < sheet.rows[r].length) {
            cells.add(copy(r, owner < 0 ? c : owner));
          }
        }
      }
      final area = Rect.fromLTRB(
        layout.columnLeft(left),
        layout.rowTop(top),
        layout.columnLeft(right + 1),
        layout.rowTop(bottom + 1),
      ).translate(0, _title).scaled(zoom);
      return Positioned.fill(
        key: ValueKey(('pane', axis)),
        child: ValueListenableBuilder<Offset>(
          valueListenable: _corner,
          builder: (context, corner, child) {
            final dx = axis == Axis.vertical ? 0.0 : math.max(0.0, corner.dx);
            final dy = axis == Axis.horizontal
                ? 0.0
                : math.max(0.0, corner.dy - _title * zoom);
            return dx == 0 && dy == 0
                ? const SizedBox.shrink()
                : Transform.translate(offset: Offset(dx, dy), child: child);
          },
          child: ClipRect(
            clipper: _AreaClipper(area),
            child: Stack(
              children: [
                Positioned.fromRect(
                  rect: area,
                  child: const DecoratedBox(
                    decoration: BoxDecoration(
                      color: Color(0xFFFFFFFF),
                      border: Border(
                        right: BorderSide(color: _frozenLine),
                        bottom: BorderSide(color: _frozenLine),
                      ),
                    ),
                  ),
                ),
                ...cells,
              ],
            ),
          ),
        ),
      );
    }

    final panes = [
      if (rows > 0) pane(0, rows - 1, firstColumn, lastColumn, Axis.vertical),
      if (columns > 0) pane(firstRow, lastRow, 0, columns - 1, Axis.horizontal),
      if (rows > 0 && columns > 0) pane(0, rows - 1, 0, columns - 1, null),
    ];
    _copies = kept;
    return panes;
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

  /// The cell at [row] and [column]. A [copy] is one in a frozen pane, which
  /// the viewer does not scroll to and screen readers skip.
  Widget _cell(int row, int column, {bool current = false, bool copy = false}) {
    final details = widget.details;
    final zoom = details.zoom;
    final layout = widget.layout;
    final cells = widget.sheet.rows[row];
    final cell = column < cells.length ? cells[column] : XlsxCell.empty;
    final rect = layout.rectOf(row, column);
    if (rect.isEmpty) {
      return const SizedBox.shrink();
    }
    final style = cell.style;
    final hit =
        !current &&
        officeHit(details.matches, details.index, cell.start, cell.end);
    final text = _shownText(layout, cell, rect.width);
    final align = _alignOf(cell);
    final angle = xlsxTextAngle(style);
    final stacked = xlsxIsStacked(style);
    Widget content = XlsxCellText(
      stacked ? text.split('').join('\n') : text,
      maxLines: style.wrap || stacked ? null : 1,
      softWrap: style.wrap && angle == 0,
      overflow: style.rotation == 0 ? TextOverflow.clip : TextOverflow.visible,
      textAlign: align,
      style: xlsxCellTextStyle(cell, zoom),
    );
    if (angle != 0) {
      // The turned text takes the room it covers, so it stays in its cell.
      final line = Size(layout.textWidth(cell), layout.lineHeight(cell));
      content = SizedBox.fromSize(
        size: xlsxTurnedSize(line, angle) * zoom,
        child: OverflowBox(
          minWidth: 0,
          minHeight: 0,
          maxWidth: double.infinity,
          maxHeight: double.infinity,
          child: Transform.rotate(angle: angle, child: content),
        ),
      );
    }
    Widget box = XlsxCellBox(
      key: copy
          ? null
          : current
          ? details.currentKey
          : hit
          ? const ValueKey('office-hit')
          : null,
      cell: cell,
      zoom: zoom,
      borders: layout.bordersOf(row, column),
      gridlines: widget.sheet.gridlines,
      highlight: current
          ? details.activeHighlightColor
          : hit
          ? details.highlightColor
          : null,
      padding: _textPadding(cell, zoom),
      alignment: Alignment(_horizontalOf(cell), _verticalOf(cell)),
      // Other text cuts itself off.
      clip: angle != 0,
      cursor: copy || text.isEmpty ? MouseCursor.defer : _textCursor,
      child: text.isEmpty ? null : content,
    );
    final note = cell.extras.note;
    if (note != null && !copy) {
      box = Tooltip(
        message: note,
        triggerMode: TooltipTriggerMode.tap,
        child: box,
      );
    }
    final link = cell.link;
    final sheet = cell.sheetLink;
    final onTap = sheet != null
        ? () => unawaited(widget.details.goToPage(sheet))
        : link == null || details.onLinkTap == null
        ? null
        : () => widget.details.onLinkTap?.call(link);
    if (onTap != null) {
      box = GestureDetector(onTap: onTap, child: box);
    }
    return Positioned.fromRect(
      key: ValueKey((row, column)),
      rect: rect.translate(0, _title).scaled(zoom),
      child: copy
          ? ExcludeSemantics(child: SelectionContainer.disabled(child: box))
          : box,
    );
  }
}

/// The largest share of the view frozen rows or columns may cover.
const double _frozenShare = 0.5;

const Color _frozenLine = Color(0xFF9E9E9E);

class _AreaClipper extends CustomClipper<Rect> {
  const _AreaClipper(this.area);

  final Rect area;

  @override
  Rect getClip(Size size) => area;

  @override
  bool shouldReclip(_AreaClipper oldClipper) => oldClipper.area != area;
}

/// A cell holding one [_tooNarrow], to measure it.
const XlsxCell _hashCell = XlsxCell(
  text: _tooNarrow,
  start: 0,
  end: 1,
  numeric: true,
);
