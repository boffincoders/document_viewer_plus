import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import '../../models/document_exception.dart';
import '../../widgets/document_links.dart';
import '../drawing/chart_data.dart';
import '../drawing/drawing_color.dart';
import '../office/office_format.dart';
import '../ooxml/xml_events.dart';
import '../ooxml/xml_tree.dart';
import '../ooxml/zip_package.dart';
import '../pptx/pptx_deck.dart';
import '../pptx/pptx_style.dart';
import 'xlsx_conditional.dart';
import 'xlsx_model.dart';
import 'xlsx_number_format.dart';
import 'xlsx_reference.dart';
import 'xlsx_styles.dart';

export 'xlsx_model.dart';

/// The most rows kept from one worksheet.
const int xlsxMaxRows = 10000;

/// The most columns kept from one worksheet.
const int xlsxMaxColumns = 256;

/// The most cells kept from one workbook.
const int xlsxMaxCells = 200000;

/// The width of a digit in Excel's default font (Calibri 11), in pixels:
/// the unit of column widths in the file.
const double _digitWidth = 7;

/// Column widths in the file include this much padding, in 1/256 of a
/// character, rounded as Excel does.
const double _widthPadding = 128 / 7;
const double _widthUnits = 256;

/// The base column width Excel's default width of 64 pixels comes from.
const double _defaultBaseWidth = 8;

/// Pixels in a point at 96 dots per inch.
const double _pixelsPerPoint = 4 / 3;

/// How far past the last used column or row a merge may widen the sheet.
/// Merges across whole rows or columns stop at the used cells instead.
const int _mergeReach = 40;

/// The most cells a chart or sparkline reads from one reference.
const int _maxSeries = 4096;

/// The most significant digits shown for a number, as in Excel.
const int xlsxSignificantDigits = 15;

/// Where a sheet's pages start: the first column of each band of
/// columns and the first row of each band of rows, both starting at 0.
typedef XlsxPageBreaks = ({List<int> columns, List<int> rows});

/// [workbook] split into pages at the [breaks] each sheet gives.
///
/// A sheet's pages run down, then across, as Excel prints them. A sheet
/// that needs more than one page is named "Name (2/4)". Column widths, row
/// heights and merges go with their cells. [place] gives the bounds of an
/// object on a page that shows the cells of an area, or null when it is not
/// on that page.
XlsxWorkbook xlsxPages(
  XlsxWorkbook workbook,
  XlsxPageBreaks Function(XlsxSheet sheet) breaks, {
  Rect? Function(XlsxSheet sheet, XlsxObject object, XlsxRange area)? place,
}) {
  final all = [for (final sheet in workbook.sheets) breaks(sheet)];
  // Links between sheets go to the first page of their sheet.
  final firstPages = <int>[];
  var count = 0;
  for (final (:columns, :rows) in all) {
    firstPages.add(count);
    count += math.max(1, columns.length) * math.max(1, rows.length);
  }
  final pages = <XlsxSheet>[];
  for (var s = 0; s < workbook.sheets.length; s++) {
    final sheet = workbook.sheets[s];
    final (:columns, :rows) = all[s];
    final width = sheet.columnCount;
    final across = math.max(1, columns.length);
    final down = math.max(1, rows.length);
    final total = down * across;
    for (var x = 0; x < across; x++) {
      final left = columns.isEmpty ? 0 : columns[x];
      final right = x + 1 < columns.length ? columns[x + 1] : width;
      for (var y = 0; y < down; y++) {
        final first = rows.isEmpty ? 0 : math.min(rows[y], sheet.rows.length);
        final last = y + 1 < rows.length
            ? math.min(rows[y + 1], sheet.rows.length)
            : sheet.rows.length;
        final area = (
          top: first,
          left: left,
          bottom: last - 1,
          right: right - 1,
        );
        pages.add(
          _compose(
            total == 1
                ? sheet.name
                : '${sheet.name} (${x * down + y + 1}/$total)',
            [
              for (final row in sheet.rows.sublist(first, last))
                row.length <= left
                    ? const <XlsxCell>[]
                    : [
                        for (final cell in row.sublist(
                          left,
                          math.min(row.length, right),
                        ))
                          cell.movedTo(
                            0,
                            sheetLink: cell.sheetLink == null
                                ? null
                                : firstPages[cell.sheetLink!],
                          ),
                      ],
            ],
            columnWidths: [
              for (var c = left; c < right; c++) sheet.columnWidth(c),
            ],
            rowHeights: [for (var r = first; r < last; r++) sheet.rowHeight(r)],
            defaultColumnWidth: sheet.defaultColumnWidth,
            defaultRowHeight: sheet.defaultRowHeight,
            merges: [
              for (final merge in sheet.merges)
                if (merge.top < last &&
                    merge.bottom >= first &&
                    merge.left < right &&
                    merge.right >= left)
                  (
                    top: math.max(merge.top, first) - first,
                    left: math.max(merge.left, left) - left,
                    bottom: math.min(merge.bottom, last - 1) - first,
                    right: math.min(merge.right, right - 1) - left,
                  ),
            ],
            objects: [
              for (final object in sheet.objects)
                if (place?.call(sheet, object, area) case final Rect rect)
                  object.placed(rect),
            ],
            gridlines: sheet.gridlines,
            leastColumns: math.max(1, right - left),
          ),
        );
      }
    }
  }
  return XlsxWorkbook(pages);
}

/// A sheet of [grid], with cell offsets into its own text, followed by the
/// text of its [objects].
XlsxSheet _compose(
  String name,
  List<List<XlsxCell>> grid, {
  required List<double> columnWidths,
  required List<double?> rowHeights,
  required double defaultColumnWidth,
  required double defaultRowHeight,
  List<XlsxRange> merges = const [],
  List<XlsxObject> objects = const [],
  bool gridlines = true,
  int leastColumns = 1,
  int leastRows = 0,
  int frozenRows = 0,
  int frozenColumns = 0,
}) {
  final buffer = StringBuffer();
  final rows = <List<XlsxCell>>[];
  for (final row in grid) {
    final cells = <XlsxCell>[];
    for (var column = 0; column < row.length; column++) {
      cells.add(row[column].movedTo(buffer.length));
      buffer.write(row[column].text);
      if (column + 1 < row.length) {
        buffer.write('\t');
      }
    }
    buffer.writeln();
    rows.add(cells);
  }
  while (rows.length < leastRows) {
    rows.add(const []);
  }
  final shapes = [for (final object in objects) object.build(buffer)];
  return XlsxSheet(
    name: name,
    rows: rows,
    text: buffer.toString(),
    columnWidths: columnWidths,
    rowHeights: rowHeights,
    defaultColumnWidth: defaultColumnWidth,
    defaultRowHeight: defaultRowHeight,
    merges: merges,
    objects: objects,
    shapes: shapes,
    leastColumns: leastColumns,
    gridlines: gridlines,
    frozenRows: frozenRows,
    frozenColumns: frozenColumns,
  );
}

/// A workbook parsed from an XLSX package.
class XlsxWorkbook {
  /// Creates a workbook.
  const XlsxWorkbook(this.sheets);

  /// The sheets, in workbook order. Hidden sheets are left out.
  final List<XlsxSheet> sheets;

  /// Parses [bytes].
  ///
  /// Numbers, dates, times, currencies and percentages are shown with the
  /// cell's number format, as Excel shows them with an English (United
  /// States) locale. Calculated formulas show the cached value from the
  /// file; they are not calculated again.
  static XlsxWorkbook parse(Uint8List bytes) {
    requireOfficeZip(bytes, 'Excel workbook');
    final listing = listZip(bytes);
    if (listing == null ||
        !listing.names.any((name) => _same(name, 'xl/workbook.xml'))) {
      throw _invalid;
    }
    if (listing.tooLarge) {
      throw _tooLarge;
    }
    return _WorkbookReader(readZipParts(bytes, 'Excel workbook')).read();
  }
}

/// A cell as the file states it.
final class _RawCell {
  const _RawCell(this.text, this.style, this.value, {this.linkTarget});

  /// The text shown.
  final String text;

  /// The index of the cell format.
  final int style;

  /// A number, text, true or false, or null for an empty cell.
  final Object? value;

  /// The address a HYPERLINK formula opens.
  final String? linkTarget;

  static const _RawCell empty = _RawCell('', 0, null);
}

/// A worksheet with its cells read but not yet styled, so that charts and
/// conditional formats can refer to any sheet.
final class _RawSheet {
  _RawSheet(this.name, this.part, this.root, this.targets);

  final String name;
  final String part;

  /// Everything in the part but its cells.
  final XmlNode root;

  /// The relationship targets of the part.
  final Map<String, String> targets;

  final List<List<_RawCell>> grid = [];
  final List<double> columnWidths = [];
  final List<double?> rowHeights = [];
  double defaultColumnWidth = xlsxDefaultColumnWidth;
  double defaultRowHeight = xlsxDefaultRowHeight;

  int get columnCount =>
      grid.fold(0, (widest, row) => math.max(widest, row.length));

  _RawCell at(int row, int column) =>
      row >= 0 && column >= 0 && row < grid.length && column < grid[row].length
      ? grid[row][column]
      : _RawCell.empty;

  double columnWidth(int column) =>
      column < columnWidths.length ? columnWidths[column] : defaultColumnWidth;

  /// The height of [row] in pixels.
  double rowPixels(int row) =>
      ((row < rowHeights.length ? rowHeights[row] : null) ?? defaultRowHeight) *
      _pixelsPerPoint;
}

final class _WorkbookReader {
  _WorkbookReader(this.parts);

  final Map<String, Uint8List> parts;
  final List<_RawSheet> sheets = [];
  late final XmlNode? workbook = parseXmlTree(_text(parts, 'xl/workbook.xml'));
  late final Map<String, String> rels = relationshipTargets(
    _text(parts, 'xl/_rels/workbook.xml.rels'),
  );
  late final List<String> shared = _sharedStrings(
    _text(parts, 'xl/sharedStrings.xml'),
  );
  late final Map<String, Color> palette = themeColors(
    parseXmlTree(
      _text(parts, _related(rels, 'theme') ?? 'xl/theme/theme1.xml'),
    ),
  );
  late final XlsxStyles styles = XlsxStyles.read(
    parseXmlTree(_text(parts, _related(rels, 'styles') ?? 'xl/styles.xml')),
    palette,
  );

  /// Whether the workbook counts dates from 1904 instead of 1900.
  late final bool date1904 = _on(workbook?.child('workbookPr')?['date1904']);

  XlsxWorkbook read() {
    final nodes = workbook?.child('sheets')?.all('sheet').toList() ?? const [];
    final visible = [
      for (final node in nodes)
        if (!(node['state'] ?? '').toLowerCase().contains('hidden')) node,
    ];
    var cells = 0;
    for (final node in visible.isEmpty ? nodes : visible) {
      final target = rels[node['id']];
      if (target == null || target.contains('://')) {
        continue;
      }
      final part = resolveZipTarget('xl/workbook.xml', target);
      final xml = _text(parts, part);
      if (xml == null) {
        continue;
      }
      final events = parseXml(xml);
      final name = node['name'];
      final sheet = _RawSheet(
        name == null || name.isEmpty ? 'Sheet ${sheets.length + 1}' : name,
        part,
        xmlTree(events, skip: const {'sheetData'}) ?? XmlNode('worksheet'),
        relationshipTargets(_text(parts, _relsPart(part))),
      );
      _readSizes(sheet);
      _readCells(sheet, events);
      cells += sheet.grid.fold<int>(0, (sum, row) => sum + row.length);
      if (cells > xlsxMaxCells) {
        throw const DocumentException(
          DocumentErrorCode.tooLarge,
          'The workbook has too many cells.',
        );
      }
      sheets.add(sheet);
    }
    if (sheets.isEmpty) {
      throw _invalid;
    }
    return XlsxWorkbook([for (final sheet in sheets) _finish(sheet)]);
  }

  void _readSizes(_RawSheet sheet) {
    final format = sheet.root.child('sheetFormatPr');
    final width = double.tryParse(format?['defaultColWidth'] ?? '');
    final base = double.tryParse(format?['baseColWidth'] ?? '');
    if (width != null && width > 0) {
      sheet.defaultColumnWidth = _columnPixels(width);
    } else if (base != null && base > 0) {
      sheet.defaultColumnWidth =
          xlsxDefaultColumnWidth * base / _defaultBaseWidth;
    }
    final height = double.tryParse(format?['defaultRowHeight'] ?? '');
    if (height != null && height > 0) {
      sheet.defaultRowHeight = height;
    }
    final widths = sheet.columnWidths;
    for (final node
        in sheet.root.child('cols')?.all('col') ?? const <XmlNode>[]) {
      final min = int.tryParse(node['min'] ?? '');
      final max = int.tryParse(node['max'] ?? '');
      if (min == null || max == null || min < 1 || max < min) {
        continue;
      }
      final stated = double.tryParse(node['width'] ?? '');
      final last = math.min(max, xlsxMaxColumns);
      while (widths.length < last) {
        widths.add(sheet.defaultColumnWidth);
      }
      for (var c = min - 1; c < last; c++) {
        widths[c] = _on(node['hidden'])
            ? 0
            : stated == null
            ? sheet.defaultColumnWidth
            : _columnPixels(stated);
      }
    }
  }

  void _readCells(_RawSheet sheet, List<XmlEvent> events) {
    final grid = sheet.grid;
    var rowIndex = -1;
    var column = 0;
    String? ref;
    String? type;
    var styleIndex = 0;
    String? reading;
    var inInline = false;
    final value = StringBuffer();
    final formula = StringBuffer();

    void commit() {
      final position = ref == null ? null : xlsxCellRef(ref!);
      final row = position?.row ?? math.max(0, rowIndex);
      final col = position?.column ?? column;
      if (col >= xlsxMaxColumns) {
        throw const DocumentException(
          DocumentErrorCode.tooLarge,
          'The worksheet has too many columns.',
        );
      }
      if (row >= xlsxMaxRows) {
        throw const DocumentException(
          DocumentErrorCode.tooLarge,
          'The worksheet has too many rows.',
        );
      }
      while (grid.length <= row) {
        grid.add([]);
      }
      final cells = grid[row];
      while (cells.length <= col) {
        cells.add(_RawCell.empty);
      }
      cells[col] = _raw(type, value.toString(), styleIndex, formula.toString());
      column = col + 1;
      ref = null;
      type = null;
    }

    for (final event in events) {
      switch (event) {
        case XmlStart(:final name, :final attributes, :final closed):
          switch (name) {
            case 'row':
              final stated = int.tryParse(attributes['r'] ?? '');
              rowIndex = stated == null || stated < 1
                  ? rowIndex + 1
                  : stated - 1;
              column = 0;
              final height = double.tryParse(attributes['ht'] ?? '');
              final hidden = _on(attributes['hidden']);
              if ((hidden || height != null) && rowIndex < xlsxMaxRows) {
                while (sheet.rowHeights.length <= rowIndex) {
                  sheet.rowHeights.add(null);
                }
                sheet.rowHeights[rowIndex] = hidden ? 0 : height;
              }
            case 'c':
              ref = attributes['r'];
              type = attributes['t'];
              styleIndex = int.tryParse(attributes['s'] ?? '') ?? 0;
              value.clear();
              formula.clear();
              if (closed) {
                commit();
              }
            case 'v' || 'f' when !closed:
              reading = name;
            case 'is':
              inInline = !closed;
            case 't' when inInline && !closed:
              reading = name;
          }
        case XmlEnd(:final name):
          if (name == 'c') {
            commit();
            inInline = false;
          } else if (name == 'is') {
            inInline = false;
          }
          if (name == reading) {
            reading = null;
          }
        case XmlText(:final text):
          if (reading == 'f') {
            formula.write(text);
          } else if (reading != null) {
            value.write(text);
          }
      }
    }
  }

  _RawCell _raw(String? type, String raw, int style, String formula) {
    final link = formula.isEmpty
        ? null
        : _hyperlink.firstMatch(formula)?.group(1);
    if ((type == null || type == 'n') && raw.isNotEmpty) {
      return _RawCell(
        _formatted(raw, styles.format(style), date1904),
        style,
        double.tryParse(raw) ?? raw,
        linkTarget: link,
      );
    }
    final text = _cellValue(type, raw, shared);
    return _RawCell(
      text,
      style,
      type == 'b'
          ? raw == '1'
          : text.isEmpty
          ? null
          : text,
      linkTarget: link,
    );
  }

  /// Reads a cell of [from], or of the sheet called [name].
  Object? _valueAt(_RawSheet from, String? name, int row, int column) =>
      _sheetNamed(from, name)?.at(row, column).value;

  _RawSheet? _sheetNamed(_RawSheet from, String? name) => name == null
      ? from
      : sheets.where((sheet) => _same(sheet.name, name)).firstOrNull;

  /// The cells of [reference], such as `Data!$B$2:$B$9`.
  List<ChartCell> _series(_RawSheet from, String reference) {
    final found = xlsxReference(reference);
    final sheet = found == null ? null : _sheetNamed(from, found.sheet);
    if (found == null || sheet == null) {
      return const [];
    }
    final range = found.range;
    final bottom = math.min(
      range.bottom,
      math.max(range.top, sheet.grid.length),
    );
    final right = math.min(
      range.right,
      math.max(range.left, sheet.columnCount),
    );
    final cells = <ChartCell>[];
    for (var r = range.top; r <= bottom; r++) {
      for (var c = range.left; c <= right && cells.length < _maxSeries; c++) {
        final cell = sheet.at(r, c);
        final value = cell.value;
        cells.add((text: cell.text, value: value is double ? value : null));
      }
    }
    return cells;
  }

  XlsxSheet _finish(_RawSheet sheet) {
    final grid = sheet.grid;
    final usedColumns = sheet.columnCount;
    final objects = _objects(sheet);
    final merges = <XlsxRange>[];
    for (final node
        in sheet.root.child('mergeCells')?.all('mergeCell') ??
            const <XmlNode>[]) {
      final range = xlsxRange(node['ref'] ?? '');
      if (range == null ||
          range.top >= math.min(grid.length + _mergeReach, xlsxMaxRows) ||
          range.left >= math.min(usedColumns + _mergeReach, xlsxMaxColumns)) {
        continue;
      }
      int end(int stated, int start, int used, int most) =>
          stated < math.min(used + _mergeReach, most)
          ? stated
          : math.max(start, used - 1);
      merges.add((
        top: range.top,
        left: range.left,
        bottom: end(range.bottom, range.top, grid.length, xlsxMaxRows),
        right: end(range.right, range.left, usedColumns, xlsxMaxColumns),
      ));
    }
    var leastRows = grid.length;
    var leastColumns = math.max(1, usedColumns);
    for (final merge in merges) {
      leastRows = math.max(leastRows, merge.bottom + 1);
      leastColumns = math.max(leastColumns, merge.right + 1);
    }
    for (final object in objects) {
      leastRows = math.max(leastRows, object.to.row + 1);
      leastColumns = math.max(leastColumns, object.to.column + 1);
    }
    final view = sheet.root.at(['sheetViews', 'sheetView']);
    final pane = view?.child('pane');
    final frozen = (pane?['state'] ?? '').startsWith('frozen');
    int split(String name) =>
        frozen ? (double.tryParse(pane?[name] ?? '') ?? 0).round() : 0;
    return _compose(
      sheet.name,
      _cells(sheet, merges, usedColumns),
      columnWidths: sheet.columnWidths,
      rowHeights: sheet.rowHeights.length > leastRows
          ? sheet.rowHeights.sublist(0, leastRows)
          : sheet.rowHeights,
      defaultColumnWidth: sheet.defaultColumnWidth,
      defaultRowHeight: sheet.defaultRowHeight,
      merges: merges,
      objects: objects,
      gridlines: !_isOff(view?['showGridLines']),
      leastColumns: math.min(leastColumns, xlsxMaxColumns),
      leastRows: math.min(leastRows, xlsxMaxRows),
      frozenRows: split('ySplit').clamp(0, leastRows),
      frozenColumns: split('xSplit').clamp(0, leastColumns),
    );
  }

  List<List<XlsxCell>> _cells(
    _RawSheet sheet,
    List<XlsxRange> merges,
    int usedColumns,
  ) {
    final conditional = XlsxConditionalFormats(
      sheet.root,
      styles,
      (name, row, column) => _valueAt(sheet, name, row, column),
      rowCount: sheet.grid.length,
      columnCount: usedColumns,
    );
    final tables = _tables(sheet);
    final links = _links(sheet);
    final notes = _notes(sheet);
    final sparklines = _sparklines(sheet);
    final rows = <List<XlsxCell>>[];
    for (var r = 0; r < sheet.grid.length; r++) {
      rows.add([
        for (var c = 0; c < sheet.grid[r].length; c++)
          _cell(
            sheet.grid[r][c],
            conditional.at(r, c),
            [
              for (final table in tables)
                if (r >= table.range.top &&
                    r <= table.range.bottom &&
                    c >= table.range.left &&
                    c <= table.range.right)
                  table,
            ].firstOrNull?.style(r),
            links[(r, c)] ?? _linkTo(sheet, sheet.grid[r][c].linkTarget),
            note: notes[(r, c)],
            sparkline: sparklines[(r, c)],
          ),
      ]);
    }
    // Small charts and notes may sit in cells the file does not list.
    for (final at in {...sparklines.keys, ...notes.keys}) {
      final (row, column) = at;
      if (row >= xlsxMaxRows || column >= xlsxMaxColumns) {
        continue;
      }
      while (rows.length <= row) {
        rows.add([]);
      }
      if (rows[row].length > column) {
        continue;
      }
      while (rows[row].length < column) {
        rows[row].add(XlsxCell.empty);
      }
      rows[row].add(
        XlsxCell(
          text: '',
          start: 0,
          end: 0,
          extras: XlsxExtras(sparkline: sparklines[at], note: notes[at]),
        ),
      );
    }
    for (final merge in merges) {
      _joinMerge(rows, merge);
    }
    return rows;
  }

  XlsxCell _cell(
    _RawCell raw,
    XlsxConditional? conditional,
    XlsxCellStyle? table,
    ({Uri? uri, int? sheet})? link, {
    String? note,
    XlsxSparkline? sparkline,
  }) {
    var style = styles.style(raw.style);
    if (table != null) {
      // A table's look sits under whatever the cell sets itself.
      style = table
          .over(style)
          .over(
            styles.defaultFont.contains(raw.style) && table.color != null
                ? XlsxCellStyle(color: table.color)
                : XlsxCellStyle.plain,
          );
    }
    final value = raw.value;
    final colored = value is double
        ? xlsxFormatColor(value, styles.format(raw.style) ?? '')
        : null;
    if (colored != null) {
      style = style.over(XlsxCellStyle(color: Color(colored)));
    }
    if (conditional != null) {
      style = style.over(conditional.style);
    }
    var extras = conditional?.extras ?? XlsxExtras.none;
    if (note != null || sparkline != null) {
      extras = extras.copyWith(note: note, sparkline: sparkline);
    }
    return XlsxCell(
      text: extras.hideText ? '' : raw.text,
      start: 0,
      end: 0,
      link: link?.uri,
      sheetLink: link?.sheet,
      style: style,
      numeric: value is double,
      extras: extras,
    );
  }

  /// Gives every cell of [merge] the look of its first cell, with the lines
  /// along the edges that the cells there set.
  void _joinMerge(List<List<XlsxCell>> rows, XlsxRange merge) {
    XlsxCell? at(int row, int column) =>
        row < rows.length && column < rows[row].length
        ? rows[row][column]
        : null;
    final first = at(merge.top, merge.left);
    if (first == null) {
      return;
    }
    final joined = first.style.over(
      XlsxCellStyle(
        borders: XlsxBorders(
          right: at(merge.top, merge.right)?.style.borders.right,
          bottom: at(merge.bottom, merge.left)?.style.borders.bottom,
        ),
      ),
    );
    for (var r = merge.top; r <= merge.bottom && r < rows.length; r++) {
      for (var c = merge.left; c <= merge.right && c < rows[r].length; c++) {
        final own = r == merge.top && c == merge.left;
        rows[r][c] = XlsxCell(
          text: own ? first.text : '',
          start: 0,
          end: 0,
          link: own ? first.link : null,
          sheetLink: own ? first.sheetLink : null,
          style: joined,
          numeric: own && first.numeric,
          extras: own ? first.extras : XlsxExtras.none,
        );
      }
    }
  }

  Map<(int, int), ({Uri? uri, int? sheet})> _links(_RawSheet sheet) {
    final links = <(int, int), ({Uri? uri, int? sheet})>{};
    for (final node
        in sheet.root.child('hyperlinks')?.all('hyperlink') ??
            const <XmlNode>[]) {
      final range = xlsxRange(node['ref'] ?? '');
      final target = sheet.targets[node['id']];
      final location = node['location'];
      final link = target != null
          ? _external(sheet, target)
          : location == null
          ? null
          : _linkTo(sheet, '#$location');
      if (range != null && link != null) {
        links[(range.top, range.left)] = link;
      }
    }
    return links;
  }

  ({Uri? uri, int? sheet})? _external(_RawSheet sheet, String target) {
    final uri = Uri.tryParse(
      target.contains('://') || target.startsWith('mailto:')
          ? target
          : resolveZipTarget(sheet.part, target),
    );
    return uri != null && isOpenableLink(uri) ? (uri: uri, sheet: null) : null;
  }

  /// The link of a HYPERLINK formula: an address, or a place in the workbook
  /// that starts with `#`.
  ({Uri? uri, int? sheet})? _linkTo(_RawSheet sheet, String? target) {
    if (target == null) {
      return null;
    }
    if (!target.startsWith('#')) {
      return _external(sheet, target);
    }
    final found = xlsxReference(target.substring(1));
    final to = found?.sheet == null ? null : _sheetNamed(sheet, found!.sheet);
    return to == null ? null : (uri: null, sheet: sheets.indexOf(to));
  }

  Map<(int, int), String> _notes(_RawSheet sheet) {
    final part = sheet.targets.values
        .where((target) => target.toLowerCase().contains('comments'))
        .where((target) => !target.toLowerCase().contains('threaded'))
        .firstOrNull;
    final root = part == null
        ? null
        : parseXmlTree(_text(parts, resolveZipTarget(sheet.part, part)));
    final notes = <(int, int), String>{};
    for (final node
        in root?.child('commentList')?.all('comment') ?? const <XmlNode>[]) {
      final cell = xlsxCellRef(node['ref'] ?? '');
      final text = node.descendants('t').map((t) => t.text).join().trim();
      if (cell != null && text.isNotEmpty) {
        notes[(cell.row, cell.column)] = text;
      }
    }
    return notes;
  }

  Map<(int, int), XlsxSparkline> _sparklines(_RawSheet sheet) {
    final found = <(int, int), XlsxSparkline>{};
    for (final group in sheet.root.descendants('sparklineGroup')) {
      final color =
          styles.color(group.child('colorSeries')) ?? chartAccent(palette, 0);
      final negative = styles.color(group.child('colorNegative'));
      for (final node
          in group.child('sparklines')?.all('sparkline') ?? const <XmlNode>[]) {
        final cell = xlsxCellRef(node.child('sqref')?.text ?? '');
        final values = _series(sheet, node.child('f')?.text ?? '');
        if (cell == null || values.isEmpty) {
          continue;
        }
        found[(cell.row, cell.column)] = XlsxSparkline(
          kind: switch (group['type']) {
            'column' => XlsxSparklineKind.column,
            'stacked' => XlsxSparklineKind.winLoss,
            _ => XlsxSparklineKind.line,
          },
          values: [for (final value in values) value.value],
          color: color,
          negativeColor: _on(group['negative']) ? negative ?? color : color,
          markers: _on(group['markers']),
        );
      }
    }
    return found;
  }

  List<_Table> _tables(_RawSheet sheet) => [
    for (final node
        in sheet.root.child('tableParts')?.all('tablePart') ??
            const <XmlNode>[])
      if (sheet.targets[node['id']] case final String target)
        ?_Table.read(
          parseXmlTree(_text(parts, resolveZipTarget(sheet.part, target))),
          palette,
        ),
  ];

  late final Map<_RawSheet, OfficeDrawingReader> _drawings = Map.identity();

  List<XlsxObject> _objects(_RawSheet sheet) {
    final target = sheet.targets[sheet.root.child('drawing')?['id']];
    if (target == null) {
      return const [];
    }
    final part = resolveZipTarget(sheet.part, target);
    final reader = _drawings[sheet] = OfficeDrawingReader(
      parts,
      palette,
      resolve: (reference) => _series(sheet, reference),
    );
    final objects = <XlsxObject>[];
    for (final node in reader.root(part)?.children ?? const <XmlNode>[]) {
      final from = _anchor(node.child('from'));
      if (from == null ||
          from.row >= xlsxMaxRows ||
          from.column >= xlsxMaxColumns) {
        continue;
      }
      final holder = node.child('AlternateContent');
      final content = [
        ...node.children,
        ...?holder?.child('Choice')?.children,
        ...?holder?.child('Fallback')?.children,
      ].where((child) => _drawn.contains(child.name)).firstOrNull;
      if (content == null) {
        continue;
      }
      final stated = node.child('ext');
      final to =
          _anchor(node.child('to')) ??
          _reach(
            sheet,
            from,
            Size(pptxPixels(stated?['cx']), pptxPixels(stated?['cy'])),
          );
      final size = stated != null
          ? Size(pptxPixels(stated['cx']), pptxPixels(stated['cy']))
          : _between(sheet, from, to);
      if (size.isEmpty && content.name != 'cxnSp') {
        continue;
      }
      objects.add(
        XlsxObject(
          from: from,
          to: to,
          size: size,
          keepsSize: stated != null,
          build: (text) => reader.read(part, content, size, text),
        ),
      );
    }
    return objects;
  }

  XlsxAnchor? _anchor(XmlNode? node) {
    final row = int.tryParse(node?.child('row')?.text.trim() ?? '');
    final column = int.tryParse(node?.child('col')?.text.trim() ?? '');
    return row == null || column == null || row < 0 || column < 0
        ? null
        : (
            row: math.min(row, xlsxMaxRows - 1),
            column: math.min(column, xlsxMaxColumns - 1),
            dx: pptxPixels(node?.child('colOff')?.text.trim()),
            dy: pptxPixels(node?.child('rowOff')?.text.trim()),
          );
  }

  /// The cell that the bottom-right corner of [size] reaches from [from].
  XlsxAnchor _reach(_RawSheet sheet, XlsxAnchor from, Size size) {
    var (row, column) = (from.row, from.column);
    var (dx, dy) = (from.dx + size.width, from.dy + size.height);
    while (dx > sheet.columnWidth(column) && column + 1 < xlsxMaxColumns) {
      dx -= sheet.columnWidth(column);
      column++;
    }
    while (dy > sheet.rowPixels(row) && row + 1 < xlsxMaxRows) {
      dy -= sheet.rowPixels(row);
      row++;
    }
    return (row: row, column: column, dx: dx, dy: dy);
  }

  Size _between(_RawSheet sheet, XlsxAnchor from, XlsxAnchor to) {
    var width = to.dx - from.dx;
    for (var c = from.column; c < to.column; c++) {
      width += sheet.columnWidth(c);
    }
    var height = to.dy - from.dy;
    for (var r = from.row; r < to.row; r++) {
      height += sheet.rowPixels(r);
    }
    return Size(math.max(0, width), math.max(0, height));
  }
}

/// The elements of a worksheet's drawing that are drawn.
const Set<String> _drawn = {'sp', 'pic', 'graphicFrame', 'grpSp', 'cxnSp'};

/// The address in a HYPERLINK formula that starts with one.
final RegExp _hyperlink = RegExp(
  r'^\s*(?:_xlfn\.)?HYPERLINK\(\s*"([^"]+)"',
  caseSensitive: false,
);

/// A table with one of Excel's built-in styles. The file names the style but
/// does not describe it.
final class _Table {
  const _Table(
    this.range, {
    required this.accent,
    required this.light,
    required this.headerRows,
    required this.totalRows,
    required this.stripes,
  });

  static _Table? read(XmlNode? root, Map<String, Color> palette) {
    final range = xlsxRange(root?['ref'] ?? '');
    final info = root?.child('tableStyleInfo');
    final style = RegExp(r'^TableStyle(Light|Medium|Dark)(\d+)$')
        .firstMatch(info?['name'] ?? '');
    if (root == null || range == null || style == null) {
      return null;
    }
    // Styles come in groups of seven: black, then each accent color.
    final number = (int.parse(style.group(2)!) - 1) % 7;
    return _Table(
      range,
      accent: number == 0
          ? palette['dk1'] ?? const Color(0xFF000000)
          : chartAccent(palette, number - 1),
      light: style.group(1) == 'Light',
      headerRows: int.tryParse(root['headerRowCount'] ?? '') ?? 1,
      totalRows: int.tryParse(root['totalsRowCount'] ?? '') ?? 0,
      stripes: _on(info?['showRowStripes']),
    );
  }

  final XlsxRange range;
  final Color accent;
  final bool light;
  final int headerRows;
  final int totalRows;
  final bool stripes;

  /// The look of a cell in [row], below what the cell sets itself.
  XlsxCellStyle style(int row) {
    final line = XlsxEdge(color: accent);
    final at = row - range.top;
    if (at < headerRows) {
      return light
          ? XlsxCellStyle(
              bold: true,
              borders: XlsxBorders(top: line, bottom: line),
            )
          : XlsxCellStyle(
              bold: true,
              fill: accent,
              color: const Color(0xFFFFFFFF),
            );
    }
    if (row > range.bottom - totalRows) {
      return XlsxCellStyle(bold: true, borders: XlsxBorders(top: line));
    }
    return XlsxCellStyle(
      fill: stripes && (at - headerRows).isEven ? softColor(accent, 0.2) : null,
      borders: XlsxBorders(bottom: row == range.bottom ? line : null),
    );
  }
}

bool _on(String? value) => value == '1' || value == 'true';

bool _isOff(String? value) => value == '0' || value == 'false';

/// A column width in characters, as the file stores it, in pixels.
double _columnPixels(double characters) =>
    (((_widthUnits * characters + _widthPadding.truncate()) / _widthUnits) *
            _digitWidth)
        .truncateToDouble();

String _cellValue(String? type, String raw, List<String> shared) {
  switch (type) {
    case 's':
      final index = int.tryParse(raw);
      if (index == null || index < 0 || index >= shared.length) {
        return '';
      }
      return shared[index];
    case 'inlineStr' || 'str':
      return raw;
    case 'b':
      return raw == '1' ? 'TRUE' : 'FALSE';
    case 'e':
      // The stored error text, such as #DIV/0!.
      return raw;
    default:
      return _number(raw);
  }
}

/// [raw] shown with the number format [code], or as a plain number when
/// the cell has no format or one [xlsxFormatNumber] does not handle.
String _formatted(String raw, String? code, bool date1904) {
  final value = num.tryParse(raw);
  if (value == null || code == null) {
    return _number(raw);
  }
  return xlsxFormatNumber(value, code, date1904: date1904) ?? _number(raw);
}

String _number(String raw) {
  final value = num.tryParse(raw);
  if (value == null) {
    return raw;
  }
  if (value is int) {
    return value.toString();
  }
  if (!value.isFinite) {
    return raw;
  }
  // Excel shows at most 15 significant digits, so binary noise such as
  // 0.30000000000000004 reads as 0.3.
  final precise = value.toStringAsPrecision(xlsxSignificantDigits);
  final exponent = precise.indexOf('e');
  if (exponent < 0) {
    return _trimZeros(precise);
  }
  return '${_trimZeros(precise.substring(0, exponent))}'
      '${precise.substring(exponent)}';
}

String _trimZeros(String number) {
  if (!number.contains('.')) {
    return number;
  }
  var end = number.length;
  while (number.codeUnitAt(end - 1) == 0x30) {
    end--;
  }
  if (number.codeUnitAt(end - 1) == 0x2E) {
    end--;
  }
  return number.substring(0, end);
}

List<String> _sharedStrings(String? xml) {
  if (xml == null) {
    return const [];
  }
  final strings = <String>[];
  final buffer = StringBuffer();
  var inItem = false;
  var inPhonetic = false;
  var inText = false;
  for (final event in parseXml(xml)) {
    switch (event) {
      case XmlStart(:final name):
        switch (name) {
          case 'si':
            inItem = true;
            buffer.clear();
          case 'rPh' || 'phoneticPr':
            inPhonetic = true;
          case 't' when inItem && !inPhonetic:
            inText = true;
        }
      case XmlEnd(:final name):
        switch (name) {
          case 'si':
            strings.add(buffer.toString());
            inItem = false;
          case 'rPh' || 'phoneticPr':
            inPhonetic = false;
          case 't':
            inText = false;
        }
      case XmlText(:final text):
        if (inText) {
          buffer.write(text);
        }
    }
  }
  return strings;
}

String? _text(Map<String, Uint8List> parts, String name) {
  final bytes = zipPart(parts, name);
  if (bytes == null) {
    return null;
  }
  return utf8.decode(bytes, allowMalformed: true);
}

String _relsPart(String part) {
  final slash = part.lastIndexOf('/');
  final directory = slash < 0 ? '' : part.substring(0, slash + 1);
  final file = slash < 0 ? part : part.substring(slash + 1);
  return '${directory}_rels/$file.rels';
}

bool _same(String left, String right) =>
    left.toLowerCase() == right.toLowerCase();

const DocumentException _invalid = DocumentException(
  DocumentErrorCode.invalidFile,
  'The file is not a valid Excel workbook or is damaged.',
);

const DocumentException _tooLarge = DocumentException(
  DocumentErrorCode.tooLarge,
  'The workbook expands beyond the size limit.',
);

/// The target, from the workbook, of the first relationship mentioning
/// [kind].
String? _related(Map<String, String> rels, String kind) {
  for (final target in rels.values) {
    if (!target.contains('://') && target.contains(kind)) {
      return resolveZipTarget('xl/workbook.xml', target);
    }
  }
  return null;
}
