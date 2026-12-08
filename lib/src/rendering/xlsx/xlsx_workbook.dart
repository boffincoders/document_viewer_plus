import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import '../../models/document_exception.dart';
import '../../widgets/document_links.dart';
import '../office/office_format.dart';
import '../ooxml/xml_events.dart';
import '../ooxml/zip_package.dart';
import 'xlsx_number_format.dart';

/// The most rows kept from one worksheet.
const int xlsxMaxRows = 10000;

/// The most columns kept from one worksheet.
const int xlsxMaxColumns = 256;

/// The most cells kept from one workbook.
const int xlsxMaxCells = 200000;

/// Excel's default column width, in pixels at 100% (8.43 characters of the
/// default font).
const double xlsxDefaultColumnWidth = 64;

/// Excel's default row height, in points.
const double xlsxDefaultRowHeight = 15;

/// The width of a digit in Excel's default font (Calibri 11), in pixels:
/// the unit of column widths in the file.
const double _digitWidth = 7;

/// Column widths in the file include this much padding, in 1/256 of a
/// character, rounded as Excel does.
const double _widthPadding = 128 / 7;
const double _widthUnits = 256;

/// The base column width Excel's default width of 64 pixels comes from.
const double _defaultBaseWidth = 8;

/// A cell's vertical alignment.
enum XlsxVerticalAlign {
  /// At the top of the cell.
  top,

  /// In the middle of the cell.
  center,

  /// At the bottom of the cell, Excel's default.
  bottom,
}

/// The most significant digits shown for a number, as in Excel.
const int xlsxSignificantDigits = 15;

/// How a cell is drawn: its font and fill from the workbook's cell styles.
class XlsxCellStyle {
  /// Creates a style.
  ///
  /// ```dart
  /// const heading = XlsxCellStyle(bold: true, fill: Color(0xFFDDEBF7));
  /// ```
  const XlsxCellStyle({
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.color,
    this.fill,
    this.align,
    this.wrap = false,
    this.verticalAlign = XlsxVerticalAlign.bottom,
  });

  /// Whether the text is bold.
  final bool bold;

  /// Whether the text is italic.
  final bool italic;

  /// Whether the text is underlined.
  final bool underline;

  /// The text color, or null for the viewer's default.
  final Color? color;

  /// A solid background, or null for none.
  final Color? fill;

  /// The horizontal alignment the cell sets, or null for none, which the
  /// viewer draws on the left.
  final TextAlign? align;

  /// Whether long text wraps onto more lines instead of running into the
  /// next cells.
  final bool wrap;

  /// Where the text sits between the top and bottom of the cell.
  final XlsxVerticalAlign verticalAlign;

  /// A cell with no formatting.
  static const XlsxCellStyle plain = XlsxCellStyle();
}

/// A cell in a worksheet.
class XlsxCell {
  /// Creates a cell whose text occupies [start, end) in the sheet text.
  const XlsxCell({
    required this.text,
    required this.start,
    required this.end,
    this.link,
    this.style = XlsxCellStyle.plain,
    this.numeric = false,
  });

  /// The displayed value. Formulas use the cached result stored in the file.
  final String text;

  /// The start of [text] in [XlsxSheet.text].
  final int start;

  /// The end of [text] in [XlsxSheet.text], exclusive.
  final int end;

  /// An external link, when the cell has one that can be opened.
  final Uri? link;

  /// The cell's font and fill.
  final XlsxCellStyle style;

  /// Whether the cell holds a number, date or time. Numbers never run into
  /// the next cells, as in Excel.
  final bool numeric;

  /// An empty cell.
  static const XlsxCell empty = XlsxCell(text: '', start: 0, end: 0);
}

/// Where a sheet's pages start: the first column of each band of
/// columns and the first row of each band of rows, both starting at 0.
typedef XlsxPageBreaks = ({List<int> columns, List<int> rows});

/// [workbook] split into pages at the [breaks] each sheet gives.
///
/// A sheet's pages run down, then across, as Excel prints them. A sheet
/// that needs more than one page is named "Name (2/4)". Column widths and
/// row heights go with their cells.
XlsxWorkbook xlsxPages(
  XlsxWorkbook workbook,
  XlsxPageBreaks Function(XlsxSheet sheet) breaks,
) {
  final pages = <XlsxSheet>[];
  for (final sheet in workbook.sheets) {
    final (:columns, :rows) = breaks(sheet);
    final width = sheet.columnCount;
    final across = columns.isEmpty ? 1 : columns.length;
    final down = rows.isEmpty ? 1 : rows.length;
    final total = down * across;
    for (var x = 0; x < across; x++) {
      final left = columns.isEmpty ? 0 : columns[x];
      final right = x + 1 < columns.length ? columns[x + 1] : width;
      for (var y = 0; y < down; y++) {
        final first = rows.isEmpty ? 0 : math.min(rows[y], sheet.rows.length);
        final last = y + 1 < rows.length
            ? math.min(rows[y + 1], sheet.rows.length)
            : sheet.rows.length;
        final grid = [
          for (final row in sheet.rows.sublist(first, last))
            row.length <= left
                ? const <XlsxCell>[]
                : row.sublist(left, math.min(row.length, right)),
        ];
        final name = total == 1
            ? sheet.name
            : '${sheet.name} (${x * down + y + 1}/$total)';
        pages.add(
          _reoffset(
            name,
            grid,
            columnWidths: [
              for (var c = left; c < right; c++) sheet.columnWidth(c),
            ],
            rowHeights: [for (var r = first; r < last; r++) sheet.rowHeight(r)],
            defaultColumnWidth: sheet.defaultColumnWidth,
            defaultRowHeight: sheet.defaultRowHeight,
          ),
        );
      }
    }
  }
  return XlsxWorkbook(pages);
}

/// A sheet of [grid], with cell offsets into its own text.
XlsxSheet _reoffset(
  String name,
  List<List<XlsxCell>> grid, {
  required List<double> columnWidths,
  required List<double?> rowHeights,
  required double defaultColumnWidth,
  required double defaultRowHeight,
}) {
  final buffer = StringBuffer();
  final rows = <List<XlsxCell>>[];
  for (final row in grid) {
    final cells = <XlsxCell>[];
    for (var column = 0; column < row.length; column++) {
      final cell = row[column];
      final start = buffer.length;
      buffer.write(cell.text);
      cells.add(
        XlsxCell(
          text: cell.text,
          start: start,
          end: buffer.length,
          link: cell.link,
          style: cell.style,
          numeric: cell.numeric,
        ),
      );
      if (column + 1 < row.length) {
        buffer.write('\t');
      }
    }
    buffer.writeln();
    rows.add(cells);
  }
  return XlsxSheet(
    name: name,
    rows: rows,
    text: buffer.toString(),
    columnWidths: columnWidths,
    rowHeights: rowHeights,
    defaultColumnWidth: defaultColumnWidth,
    defaultRowHeight: defaultRowHeight,
  );
}

/// One worksheet, which the viewer treats as a page.
class XlsxSheet {
  /// Creates a sheet.
  const XlsxSheet({
    required this.name,
    required this.rows,
    required this.text,
    this.columnWidths = const [],
    this.rowHeights = const [],
    this.defaultColumnWidth = xlsxDefaultColumnWidth,
    this.defaultRowHeight = xlsxDefaultRowHeight,
  });

  /// The sheet name.
  final String name;

  /// The used rows. Each row is dense from column A.
  final List<List<XlsxCell>> rows;

  /// The sheet text, one line per row and a tab between cells.
  final String text;

  /// The widths the file sets for the first columns, in pixels at 100%;
  /// 0 for a hidden column. Later columns use [defaultColumnWidth].
  final List<double> columnWidths;

  /// The heights the file sets for the rows, in points; 0 for a hidden row
  /// and null where the file sets none.
  final List<double?> rowHeights;

  /// The width of columns the file does not size, in pixels at 100%.
  final double defaultColumnWidth;

  /// The height of rows the file does not size, in points.
  final double defaultRowHeight;

  /// The number of columns: the widest row, and at least one.
  int get columnCount =>
      rows.fold<int>(1, (widest, row) => math.max(widest, row.length));

  /// The width of [column], in pixels at 100%.
  ///
  /// ```dart
  /// sheet.columnWidth(0); // 64 unless the file sizes column A
  /// ```
  double columnWidth(int column) =>
      column < columnWidths.length ? columnWidths[column] : defaultColumnWidth;

  /// The height the file sets for [row] in points, or null for none.
  double? rowHeight(int row) =>
      row < rowHeights.length ? rowHeights[row] : null;
}

/// A workbook parsed from an XLSX package.
class XlsxWorkbook {
  /// Creates a workbook.
  const XlsxWorkbook(this.sheets);

  /// The sheets, in workbook order.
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
    final parts = readZipParts(bytes, 'Excel workbook');
    final workbook = _text(parts, 'xl/workbook.xml');
    final rels = relationshipTargets(
      _text(parts, 'xl/_rels/workbook.xml.rels'),
    );
    final shared = _sharedStrings(_text(parts, 'xl/sharedStrings.xml'));
    final stylesXml = _text(parts, _related(rels, 'styles') ?? 'xl/styles.xml');
    final numberFormats = _numberFormats(stylesXml);
    final date1904 = _date1904(workbook);
    final styles = _cellStyles(
      stylesXml,
      _themeColors(
        _text(parts, _related(rels, 'theme') ?? 'xl/theme/theme1.xml'),
      ),
    );
    final sheets = <XlsxSheet>[];
    var cells = 0;
    for (final event in parseXml(workbook ?? '')) {
      if (event is! XmlStart || event.name != 'sheet') {
        continue;
      }
      final target = rels[event.attributes['id']];
      if (target == null || target.contains('://')) {
        continue;
      }
      final part = resolveZipTarget('xl/workbook.xml', target);
      final xml = _text(parts, part);
      if (xml == null) {
        continue;
      }
      final sheetRels = relationshipTargets(_text(parts, _relsPart(part)));
      final links = _links(xml, sheetRels, part);
      final name = event.attributes['name'];
      final sheet = _sheet(
        name == null || name.isEmpty ? 'Sheet ${sheets.length + 1}' : name,
        xml,
        shared,
        links,
        styles,
        (value, styleIndex) => _formatted(
          value,
          styleIndex >= 0 && styleIndex < numberFormats.length
              ? numberFormats[styleIndex]
              : null,
          date1904,
        ),
      );
      cells += sheet.rows.fold<int>(0, (sum, row) => sum + row.length);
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
    return XlsxWorkbook(sheets);
  }
}

XlsxSheet _sheet(
  String name,
  String xml,
  List<String> shared,
  Map<String, Uri> links,
  List<XlsxCellStyle> styles,
  String Function(String value, int styleIndex) number,
) {
  // Each cell is its text, its index into [styles] and whether it holds a
  // number.
  final grid = <List<(String, int, bool)>>[];
  final columnWidths = <double>[];
  final rowHeights = <double?>[];
  var defaultColumnWidth = xlsxDefaultColumnWidth;
  var defaultRowHeight = xlsxDefaultRowHeight;
  var rowIndex = -1;
  var column = 0;
  String? ref;
  String? type;
  var styleIndex = 0;
  var inValue = false;
  var inInline = false;
  var inText = false;
  final value = StringBuffer();

  void ensureRow(int index) {
    if (index >= xlsxMaxRows) {
      throw const DocumentException(
        DocumentErrorCode.tooLarge,
        'The worksheet has too many rows.',
      );
    }
    while (grid.length <= index) {
      grid.add([]);
    }
  }

  void commit() {
    if (ref == null && rowIndex < 0) {
      value.clear();
      return;
    }
    final position = ref == null ? null : _cellRef(ref!);
    final row = position?.$2 ?? (rowIndex < 0 ? 0 : rowIndex);
    final col = position?.$1 ?? column;
    if (col >= xlsxMaxColumns) {
      throw const DocumentException(
        DocumentErrorCode.tooLarge,
        'The worksheet has too many columns.',
      );
    }
    ensureRow(row);
    final rowCells = grid[row];
    while (rowCells.length <= col) {
      rowCells.add(('', 0, false));
    }
    final raw = value.toString();
    final isNumber = (type == null || type == 'n') && raw.isNotEmpty;
    rowCells[col] = (
      isNumber ? number(raw, styleIndex) : _cellValue(type, raw, shared),
      styleIndex,
      isNumber,
    );
    column = col + 1;
    value.clear();
    ref = null;
    type = null;
  }

  for (final event in parseXml(xml)) {
    switch (event) {
      case XmlStart(:final name, :final attributes, :final closed):
        switch (name) {
          case 'sheetFormatPr':
            final width = double.tryParse(attributes['defaultColWidth'] ?? '');
            final base = double.tryParse(attributes['baseColWidth'] ?? '');
            if (width != null && width > 0) {
              defaultColumnWidth = _columnPixels(width);
            } else if (base != null && base > 0) {
              defaultColumnWidth =
                  xlsxDefaultColumnWidth * base / _defaultBaseWidth;
            }
            final height = double.tryParse(
              attributes['defaultRowHeight'] ?? '',
            );
            if (height != null && height > 0) {
              defaultRowHeight = height;
            }
          case 'col':
            final min = int.tryParse(attributes['min'] ?? '');
            final max = int.tryParse(attributes['max'] ?? '');
            if (min == null || max == null || min < 1 || max < min) {
              break;
            }
            final width = double.tryParse(attributes['width'] ?? '');
            final hidden = _on(attributes['hidden']);
            final last = math.min(max, xlsxMaxColumns);
            while (columnWidths.length < last) {
              columnWidths.add(defaultColumnWidth);
            }
            for (var c = min - 1; c < last; c++) {
              columnWidths[c] = hidden
                  ? 0
                  : width == null
                  ? defaultColumnWidth
                  : _columnPixels(width);
            }
          case 'row':
            final stated = int.tryParse(attributes['r'] ?? '');
            rowIndex = stated == null || stated < 1 ? rowIndex + 1 : stated - 1;
            column = 0;
            final height = double.tryParse(attributes['ht'] ?? '');
            final hidden = _on(attributes['hidden']);
            if ((hidden || height != null) && rowIndex < xlsxMaxRows) {
              while (rowHeights.length <= rowIndex) {
                rowHeights.add(null);
              }
              rowHeights[rowIndex] = hidden ? 0 : height;
            }
          case 'c':
            ref = attributes['r'];
            type = attributes['t'];
            styleIndex = int.tryParse(attributes['s'] ?? '') ?? 0;
            value.clear();
            if (closed) {
              commit();
            }
          case 'v':
            inValue = true;
          case 'is':
            inInline = true;
          case 't' when inInline:
            inText = true;
          case 'f':
            inValue = false;
        }
      case XmlEnd(:final name):
        switch (name) {
          case 'c':
            commit();
            inInline = false;
          case 'v':
            inValue = false;
          case 'is':
            inInline = false;
          case 't':
            inText = false;
        }
      case XmlText(:final text):
        if (inValue || inText) {
          value.write(text);
        }
    }
  }
  return _withOffsets(
    name,
    grid,
    links,
    styles,
    columnWidths: columnWidths,
    rowHeights: rowHeights.length > grid.length
        ? rowHeights.sublist(0, grid.length)
        : rowHeights,
    defaultColumnWidth: defaultColumnWidth,
    defaultRowHeight: defaultRowHeight,
  );
}

/// A column width in characters, as the file stores it, in pixels.
double _columnPixels(double characters) =>
    (((_widthUnits * characters + _widthPadding.truncate()) / _widthUnits) *
            _digitWidth)
        .truncateToDouble();

bool _on(String? value) => value == '1' || value == 'true';

XlsxSheet _withOffsets(
  String name,
  List<List<(String, int, bool)>> grid,
  Map<String, Uri> links,
  List<XlsxCellStyle> styles, {
  required List<double> columnWidths,
  required List<double?> rowHeights,
  required double defaultColumnWidth,
  required double defaultRowHeight,
}) {
  final rows = <List<XlsxCell>>[];
  final buffer = StringBuffer();
  for (var row = 0; row < grid.length; row++) {
    final cells = <XlsxCell>[];
    for (var column = 0; column < grid[row].length; column++) {
      final (text, styleIndex, numeric) = grid[row][column];
      final start = buffer.length;
      buffer.write(text);
      cells.add(
        XlsxCell(
          text: text,
          start: start,
          end: buffer.length,
          link: links['${_columnName(column)}${row + 1}'],
          style: styleIndex >= 0 && styleIndex < styles.length
              ? styles[styleIndex]
              : XlsxCellStyle.plain,
          numeric: numeric,
        ),
      );
      if (column + 1 < grid[row].length) {
        buffer.write('\t');
      }
    }
    buffer.writeln();
    rows.add(cells);
  }
  return XlsxSheet(
    name: name,
    rows: rows,
    text: buffer.toString(),
    columnWidths: columnWidths,
    rowHeights: rowHeights,
    defaultColumnWidth: defaultColumnWidth,
    defaultRowHeight: defaultRowHeight,
  );
}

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

/// Whether [workbook] counts dates from 1904 instead of 1900.
bool _date1904(String? workbook) {
  for (final event in parseXml(workbook ?? '')) {
    if (event is XmlStart && event.name == 'workbookPr') {
      final value = event.attributes['date1904'];
      return value == '1' || value == 'true';
    }
  }
  return false;
}

/// The number format code of each cell style (`cellXfs`), by index: a
/// custom format from `numFmts` or one of Excel's built-in formats.
List<String?> _numberFormats(String? xml) {
  if (xml == null) {
    return const [];
  }
  final custom = <int, String>{};
  final codes = <String?>[];
  String? section;
  for (final event in parseXml(xml)) {
    switch (event) {
      case XmlStart(:final name, :final attributes, :final closed):
        switch (name) {
          case 'numFmts' || 'cellXfs' || 'cellStyleXfs' || 'dxfs':
            section = closed ? null : name;
          case 'numFmt' when section == 'numFmts':
            final id = int.tryParse(attributes['numFmtId'] ?? '');
            final code = attributes['formatCode'];
            if (id != null && code != null) {
              custom[id] = code;
            }
          case 'xf' when section == 'cellXfs':
            final id = int.tryParse(attributes['numFmtId'] ?? '') ?? 0;
            codes.add(custom[id] ?? xlsxBuiltInFormat(id));
        }
      case XmlEnd(:final name):
        if (name == section) {
          section = null;
        }
      case XmlText():
        break;
    }
  }
  return codes;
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

Map<String, Uri> _links(
  String xml,
  Map<String, String> rels,
  String sheetPart,
) {
  final links = <String, Uri>{};
  for (final event in parseXml(xml)) {
    if (event is! XmlStart || event.name != 'hyperlink') {
      continue;
    }
    final ref = event.attributes['ref'];
    final id = event.attributes['id'];
    if (ref == null || id == null) {
      continue;
    }
    final target = rels[id];
    if (target == null) {
      continue;
    }
    final resolved = target.contains('://')
        ? target
        : resolveZipTarget(sheetPart, target);
    final uri = Uri.tryParse(resolved);
    if (uri != null && isOpenableLink(uri)) {
      links[ref.split(':').first.toUpperCase()] = uri;
    }
  }
  return links;
}

(int, int)? _cellRef(String ref) {
  final match = RegExp(r'^([A-Za-z]+)(\d+)$').firstMatch(ref);
  if (match == null) {
    return null;
  }
  var column = 0;
  for (final code in match.group(1)!.toUpperCase().codeUnits) {
    column = column * 26 + code - 64;
  }
  final row = int.tryParse(match.group(2)!);
  if (row == null || row < 1 || column < 1) {
    return null;
  }
  return (column - 1, row - 1);
}

String _columnName(int index) {
  var number = index + 1;
  final codes = <int>[];
  while (number > 0) {
    number--;
    codes.add(65 + number % 26);
    number ~/= 26;
  }
  return String.fromCharCodes(codes.reversed);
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

/// The cell styles (`cellXfs`) of a styles part, by index.
List<XlsxCellStyle> _cellStyles(String? xml, Map<int, Color> theme) {
  if (xml == null) {
    return const [];
  }
  final fonts = <_Font>[];
  final fills = <Color?>[];
  final formats = <_Format>[];
  String? section;
  var inPattern = false;
  var solid = false;
  for (final event in parseXml(xml)) {
    switch (event) {
      case XmlStart(:final name, :final attributes, :final closed):
        switch (name) {
          case 'fonts' || 'fills' || 'cellXfs' || 'cellStyleXfs' || 'dxfs':
            section = closed ? null : name;
          case 'font' when section == 'fonts':
            fonts.add(_Font());
          case 'b' || 'i' when section == 'fonts' && fonts.isNotEmpty:
            final on = !_off(attributes['val']);
            if (name == 'b') {
              fonts.last.bold = on;
            } else {
              fonts.last.italic = on;
            }
          case 'u' when section == 'fonts' && fonts.isNotEmpty:
            fonts.last.underline = attributes['val'] != 'none';
          case 'color' when section == 'fonts' && fonts.isNotEmpty:
            fonts.last.color = _cellColor(attributes, theme);
          case 'fill' when section == 'fills':
            fills.add(null);
          case 'patternFill' when section == 'fills':
            solid = attributes['patternType'] == 'solid';
            inPattern = !closed;
          case 'fgColor' when inPattern && solid && fills.isNotEmpty:
            fills.last = _cellColor(attributes, theme);
          case 'xf' when section == 'cellXfs':
            formats.add(
              _Format(
                int.tryParse(attributes['fontId'] ?? '') ?? 0,
                int.tryParse(attributes['fillId'] ?? '') ?? 0,
              ),
            );
          case 'alignment' when section == 'cellXfs' && formats.isNotEmpty:
            formats.last
              ..align = _horizontal(attributes['horizontal'])
              ..wrap = _on(attributes['wrapText'])
              ..vertical = _vertical(attributes['vertical']);
        }
      case XmlEnd(:final name):
        if (name == section) {
          section = null;
        } else if (name == 'patternFill') {
          inPattern = false;
        }
      case XmlText():
        break;
    }
  }
  return [
    for (final _Format(:font, :fill, :align, :wrap, :vertical) in formats)
      XlsxCellStyle(
        bold: font < fonts.length && fonts[font].bold,
        italic: font < fonts.length && fonts[font].italic,
        underline: font < fonts.length && fonts[font].underline,
        color: font < fonts.length ? fonts[font].color : null,
        fill: fill < fills.length ? fills[fill] : null,
        align: align,
        wrap: wrap,
        verticalAlign: vertical,
      ),
  ];
}

/// A cell style (`xf`) as read: indexes into the fonts and fills, and the
/// alignment.
final class _Format {
  _Format(this.font, this.fill);

  final int font;
  final int fill;
  TextAlign? align;
  bool wrap = false;
  XlsxVerticalAlign vertical = XlsxVerticalAlign.bottom;
}

XlsxVerticalAlign _vertical(String? value) => switch (value) {
  'top' => XlsxVerticalAlign.top,
  'center' || 'justify' || 'distributed' => XlsxVerticalAlign.center,
  _ => XlsxVerticalAlign.bottom,
};

final class _Font {
  bool bold = false;
  bool italic = false;
  bool underline = false;
  Color? color;
}

bool _off(String? value) => value == '0' || value == 'false';

TextAlign? _horizontal(String? value) => switch (value) {
  'left' => TextAlign.left,
  'center' || 'centerContinuous' => TextAlign.center,
  'right' => TextAlign.right,
  'justify' || 'distributed' => TextAlign.justify,
  _ => null,
};

/// A color given as `rgb` (ARGB hex) or a `theme` index. Tints and the
/// legacy `indexed` palette are not applied.
Color? _cellColor(Map<String, String> attributes, Map<int, Color> theme) {
  final rgb = attributes['rgb'];
  if (rgb != null) {
    final value = int.tryParse(rgb, radix: 16);
    return value == null || (rgb.length != 6 && rgb.length != 8)
        ? null
        : Color(_opaque | value);
  }
  final index = int.tryParse(attributes['theme'] ?? '');
  return index == null ? null : theme[index];
}

const int _opaque = 0xFF000000;

/// Excel numbers theme colors light first: `lt1`, `dk1`, `lt2`, `dk2`,
/// then the accents and links.
const List<String> _themeOrder = [
  'lt1',
  'dk1',
  'lt2',
  'dk2',
  'accent1',
  'accent2',
  'accent3',
  'accent4',
  'accent5',
  'accent6',
  'hlink',
  'folHlink',
];

/// The theme colors of a theme part, by the index cell styles use.
Map<int, Color> _themeColors(String? xml) {
  final colors = <int, Color>{};
  if (xml == null) {
    return colors;
  }
  String? slot;
  for (final event in parseXml(xml)) {
    switch (event) {
      case XmlStart(:final name, :final attributes):
        final index = _themeOrder.indexOf(name);
        if (index >= 0) {
          slot = name;
        } else if (slot != null && (name == 'srgbClr' || name == 'sysClr')) {
          final hex = attributes[name == 'sysClr' ? 'lastClr' : 'val'];
          final value = int.tryParse(hex ?? '', radix: 16);
          if (value != null && hex!.length == 6) {
            colors.putIfAbsent(
              _themeOrder.indexOf(slot),
              () => Color(_opaque | value),
            );
          }
          slot = null;
        }
      case XmlEnd(:final name):
        if (name == slot) {
          slot = null;
        }
      case XmlText():
        break;
    }
  }
  return colors;
}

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
