import 'dart:convert';
import 'dart:typed_data';

import '../../models/document_exception.dart';
import '../office/compound_file.dart';
import 'xls_drawing.dart';
import 'xls_records.dart';
import 'xlsx_formula.dart';
import 'xlsx_model.dart';

/// Reads an Excel 97-2003 workbook into the parts an XLSX package of the same
/// workbook holds, by name. The XLSX reader then does the rest, so both
/// formats look the same.
///
/// Text, numbers, saved formula results, styles, sizes, merged cells, frozen
/// panes, links, notes and pictures are read. Charts, shapes, conditional
/// formats and macros are left out.
Map<String, Uint8List> xlsParts(Uint8List bytes) {
  final file = CompoundFile(bytes);
  final stream = file.stream(_workbookStream);
  if (stream == null) {
    if (file.hasStream(_oldStream)) {
      throw _tooOld;
    }
    throw _invalid;
  }
  try {
    return _XlsReader(xlsRecords(stream)).read();
  } on RangeError {
    throw _invalid;
  }
}

/// The stream of Excel 97-2003, and of the versions before it.
const String _workbookStream = 'Workbook';
const String _oldStream = 'Book';

const DocumentException _invalid = DocumentException(
  DocumentErrorCode.invalidFile,
  'The file is not a valid Excel workbook or is damaged.',
);

const DocumentException _tooOld = DocumentException(
  DocumentErrorCode.unsupportedFormat,
  'Workbooks of Excel 95 and older are not supported.',
);

const DocumentException _locked = DocumentException(
  DocumentErrorCode.passwordRequired,
  'The Excel workbook is password protected.',
);

/// Record numbers.
const int _array = 0x221;
const int _blank = 0x201;
const int _bof = 0x809;
const int _boolError = 0x205;
const int _boundSheet = 0x85;
const int _columnInfo = 0x7D;
const int _date1904 = 0x22;
const int _defaultColumnWidth = 0x55;
const int _defaultRowHeight = 0x225;
const int _drawing = 0xEC;
const int _drawingGroup = 0xEB;
const int _eof = 0x0A;
const int _filePass = 0x2F;
const int _font = 0x31;
const int _format = 0x41E;
const int _formula = 0x06;
const int _hyperlink = 0x1B8;
const int _label = 0x204;
const int _labelShared = 0xFD;
const int _merged = 0xE5;
const int _multipleBlank = 0xBE;
const int _multipleRk = 0xBD;
const int _note = 0x1C;
const int _number = 0x203;
const int _object = 0x5D;
const int _palette = 0x92;
const int _pane = 0x41;
const int _richLabel = 0xD6;
const int _rk = 0x27E;
const int _row = 0x208;
const int _sharedFormula = 0x4BC;
const int _sharedText = 0xFC;
const int _standardWidth = 0x99;
const int _string = 0x207;
const int _table = 0x236;
const int _textObject = 0x1B6;
const int _window = 0x23E;
const int _cellFormat = 0xE0;

/// The version number of Excel 97 and later.
const int _version97 = 0x0600;

/// Twentieths of a point in a point.
const double _twips = 20;

/// Column widths are in 1/256 of a character.
const double _widthUnits = 256;

/// One cell: its type in an XLSX file, its value and its format.
typedef _Cell = ({String? type, String value, int format});

final class _Sheet {
  _Sheet(this.name, this.offset, this.state);

  final String name;
  final int offset;

  /// 0 when the sheet is shown.
  final int state;

  final Map<int, Map<int, _Cell>> rows = {};
  final Map<int, ({double? height, bool hidden})> sizes = {};
  final StringBuffer columns = StringBuffer();
  final List<double?> columnWidths = [];
  final StringBuffer merges = StringBuffer();
  final StringBuffer links = StringBuffer();
  final List<String> targets = [];
  final StringBuffer notes = StringBuffer();
  final BytesBuilder drawing = BytesBuilder(copy: false);
  double? baseWidth;
  double? defaultWidth;
  double? defaultHeight;
  bool gridlines = true;
  bool frozen = false;
  (int, int)? pane;
}

final class _XlsReader {
  _XlsReader(this.records);

  final List<XlsRecord> records;
  final List<_Sheet> sheets = [];
  final StringBuffer strings = StringBuffer();
  final StringBuffer fonts = StringBuffer();
  final StringBuffer formats = StringBuffer();
  final StringBuffer fills = StringBuffer();
  final StringBuffer borders = StringBuffer();
  final StringBuffer cellFormats = StringBuffer();
  final StringBuffer colors = StringBuffer();
  final BytesBuilder pictures = BytesBuilder(copy: false);
  int _formatCount = 0;
  bool _from1904 = false;

  Map<String, Uint8List> read() {
    if (records.isEmpty || records.first.type != _bof) {
      throw _invalid;
    }
    if (records.first.cursor.u16() != _version97) {
      throw _tooOld;
    }
    _readWorkbook();
    final starts = {
      for (var i = 0; i < records.length; i++) records[i].offset: i,
    };
    final parts = <String, Uint8List>{};
    void write(String name, String xml) => parts[name] = utf8.encode(xml);

    final images = xlsPictures(pictures.takeBytes());
    for (final image in images.values) {
      parts['xl/media/${image.name}'] = image.bytes;
    }
    final list = StringBuffer();
    final relations = StringBuffer();
    for (var i = 0; i < sheets.length; i++) {
      final sheet = sheets[i];
      final start = starts[sheet.offset];
      if (start == null) {
        throw _invalid;
      }
      _readSheet(sheet, start);
      list.write(
        '<sheet name="${_escape(sheet.name)}" r:id="s$i"'
        '${sheet.state == 0 ? '' : ' state="hidden"'}/>',
      );
      relations.write(_relation('s$i', 'worksheets/sheet$i.xml'));
      _writeSheet(sheet, i, images, write);
    }
    write(
      'xl/workbook.xml',
      '<workbook><workbookPr date1904="${_from1904 ? 1 : 0}"/>'
          '<sheets>$list</sheets></workbook>',
    );
    write('xl/_rels/workbook.xml.rels', _relations(relations));
    write('xl/sharedStrings.xml', '<sst>$strings</sst>');
    write(
      'xl/styles.xml',
      '<styleSheet><numFmts>$formats</numFmts><fonts>$fonts</fonts>'
          '<fills>$fills</fills><borders>$borders</borders>'
          '<cellXfs>$cellFormats</cellXfs>'
          '${colors.isEmpty ? '' : '<colors><indexedColors>$colors'
                    '</indexedColors></colors>'}</styleSheet>',
    );
    return parts;
  }

  void _readWorkbook() {
    for (final record in records.skip(1)) {
      final read = record.cursor;
      switch (record.type) {
        case _eof:
          return;
        case _filePass:
          throw _locked;
        case _date1904:
          _from1904 = read.u16() == 1;
        case _boundSheet:
          final offset = read.u32();
          final state = read.u8();
          // Charts on a sheet of their own, and macros, are no worksheets.
          if (read.u8() == 0) {
            sheets.add(_Sheet(read.text(short: true), offset, state));
          }
        case _sharedText:
          read.skip(4);
          final count = read.u32();
          for (var i = 0; i < count && !read.atEnd; i++) {
            strings.write('<si><t>${_escape(read.text())}</t></si>');
          }
        case _font:
          _readFont(read);
        case _format:
          final id = read.u16();
          formats.write(
            '<numFmt numFmtId="$id" formatCode="${_escape(read.text())}"/>',
          );
        case _cellFormat:
          _readCellFormat(read);
        case _palette:
          _readPalette(read);
        case _drawingGroup:
          record.chunks.forEach(pictures.add);
      }
    }
  }

  void _readFont(XlsCursor read) {
    final size = read.u16() / _twips;
    final flags = read.u16();
    final color = read.u16();
    final weight = read.u16();
    read.skip(2);
    final underline = read.u8();
    fonts.write(
      '<font><sz val="$size"/>${_color('color', color)}'
      '${weight >= _boldWeight ? '<b/>' : ''}'
      '${flags & 0x02 != 0 ? '<i/>' : ''}'
      '${flags & 0x08 != 0 ? '<strike/>' : ''}'
      '${underline != 0 ? '<u/>' : ''}</font>',
    );
  }

  void _readCellFormat(XlsCursor read) {
    final font = read.u16();
    final format = read.u16();
    read.skip(2);
    final align = read.u8();
    final rotation = read.u8();
    final indent = read.u8() & 0x0F;
    read.skip(1);
    final sides = read.u32();
    final more = read.u32();
    final fill = read.u16();
    final id = _formatCount++;
    String side(String name, int style, int color) =>
        '<$name style="${_lineStyles.elementAtOrNull(style) ?? 'none'}">'
        '${_color('color', color)}</$name>';
    final diagonal = sides >> 30 & 0x03;
    borders.write(
      '<border diagonalDown="${diagonal & 1}" diagonalUp="${diagonal >> 1}">'
      '${side('left', sides & 0x0F, sides >> 16 & 0x7F)}'
      '${side('right', sides >> 4 & 0x0F, sides >> 23 & 0x7F)}'
      '${side('top', sides >> 8 & 0x0F, more & 0x7F)}'
      '${side('bottom', sides >> 12 & 0x0F, more >> 7 & 0x7F)}'
      '${side('diagonal', more >> 21 & 0x0F, more >> 14 & 0x7F)}</border>',
    );
    final pattern = more >> 26 & 0x3F;
    fills.write(
      '<fill><patternFill patternType="'
      '${_patterns[pattern] ?? 'pattern$pattern'}">'
      '${_color('fgColor', fill & 0x7F)}${_color('bgColor', fill >> 7 & 0x7F)}'
      '</patternFill></fill>',
    );
    // Font 4 does not exist: the numbers after it are one too high.
    cellFormats.write(
      '<xf fontId="${font > _missingFont ? font - 1 : font}" fillId="$id" '
      'borderId="$id" numFmtId="$format"><alignment '
      'horizontal="${_horizontal.elementAtOrNull(align & 0x07)}" '
      'vertical="${_vertical.elementAtOrNull(align >> 4 & 0x07)}" '
      'wrapText="${align >> 3 & 1}" textRotation="$rotation" '
      'indent="$indent"/></xf>',
    );
  }

  void _readPalette(XlsCursor read) {
    for (final color in _systemColors) {
      colors.write('<rgbColor rgb="$color"/>');
    }
    final count = read.u16();
    for (var i = 0; i < count; i++) {
      final rgb = [read.u8(), read.u8(), read.u8()];
      read.skip(1);
      colors.write(
        '<rgbColor rgb="FF'
        '${rgb.map((part) => part.toRadixString(16).padLeft(2, '0')).join()}'
        '"/>',
      );
    }
  }

  void _readSheet(_Sheet sheet, int start) {
    final notes = <int, (int, int)>{};
    final noteTexts = <int, String>{};
    int? object;
    (int, int)? waiting;
    int waitingFormat = 0;
    // Charts in the sheet are streams of their own inside it.
    var depth = 0;
    void put(int row, int column, int format, String? type, String value) {
      (sheet.rows[row] ??= {})[column] = (
        type: type,
        value: value,
        format: format,
      );
    }

    for (var i = start; i < records.length; i++) {
      final record = records[i];
      if (record.type == _bof) {
        depth++;
        continue;
      }
      if (record.type == _eof) {
        if (--depth <= 0) {
          break;
        }
        continue;
      }
      if (depth != 1) {
        continue;
      }
      final read = record.cursor;
      switch (record.type) {
        case _blank:
          put(read.u16(), read.u16(), read.u16(), null, '');
        case _multipleBlank:
          final row = read.u16();
          final first = read.u16();
          final count = (record.data.length - 6) ~/ 2;
          for (var c = 0; c < count; c++) {
            put(row, first + c, read.u16(), null, '');
          }
        case _number:
          final (row, column, format) = (read.u16(), read.u16(), read.u16());
          put(row, column, format, null, _shown(_double(record.data, 6)));
        case _rk:
          final (row, column, format) = (read.u16(), read.u16(), read.u16());
          put(row, column, format, null, _shown(xlsCompactNumber(read.u32())));
        case _multipleRk:
          final row = read.u16();
          final first = read.u16();
          final count = (record.data.length - 6) ~/ 6;
          for (var c = 0; c < count; c++) {
            put(
              row,
              first + c,
              read.u16(),
              null,
              _shown(xlsCompactNumber(read.u32())),
            );
          }
        case _labelShared:
          put(read.u16(), read.u16(), read.u16(), 's', '${read.u32()}');
        case _label || _richLabel:
          put(read.u16(), read.u16(), read.u16(), 'str', read.text());
        case _boolError:
          final (row, column, format) = (read.u16(), read.u16(), read.u16());
          final value = read.u8();
          final error = read.u8() != 0;
          put(
            row,
            column,
            format,
            error ? 'e' : 'b',
            error ? _errors[value] ?? '' : '$value',
          );
        case _formula:
          final (row, column, format) = (read.u16(), read.u16(), read.u16());
          final result = record.data;
          if (result[12] != 0xFF || result[13] != 0xFF) {
            put(row, column, format, null, _shown(_double(result, 6)));
            break;
          }
          final value = result[8];
          switch (result[6]) {
            case 0:
              waiting = (row, column);
              waitingFormat = format;
            case 1:
              put(row, column, format, 'b', '$value');
            case 2:
              put(row, column, format, 'e', _errors[value] ?? '');
            default:
              put(row, column, format, 'str', '');
          }
        case _string:
          if (waiting case (final int row, final int column)) {
            put(row, column, waitingFormat, 'str', read.text());
            waiting = null;
          }
        case _sharedFormula || _array || _table:
          // Stand between a formula and its text.
          break;
        case _row:
          final row = read.u16();
          read.skip(4);
          final height = read.u16();
          read.skip(4);
          sheet.sizes[row] = (
            height: height & _automatic != 0 ? null : height / _twips,
            hidden: read.u16() & 0x20 != 0,
          );
        case _columnInfo:
          _readColumns(sheet, read);
        case _defaultColumnWidth:
          sheet.baseWidth = read.u16().toDouble();
        case _standardWidth:
          sheet.defaultWidth = read.u16() / _widthUnits;
        case _defaultRowHeight:
          read.skip(2);
          sheet.defaultHeight = read.u16() / _twips;
        case _merged:
          final count = read.u16();
          for (var m = 0; m < count; m++) {
            final (top, bottom) = (read.u16(), read.u16());
            final (left, right) = (read.u16(), read.u16());
            sheet.merges.write(
              '<mergeCell ref="${_name(top, left)}:${_name(bottom, right)}"/>',
            );
          }
        case _window:
          final flags = read.u16();
          sheet
            ..gridlines = flags & 0x02 != 0
            ..frozen = flags & 0x08 != 0;
        case _pane:
          sheet.pane = (read.u16(), read.u16());
        case _hyperlink:
          _readLink(sheet, record.joined);
        case _drawing:
          record.chunks.forEach(sheet.drawing.add);
        case _object:
          read.skip(6);
          object = read.u16();
        case _textObject:
          read.skip(10);
          final length = read.u16();
          if (object != null && length > 0 && record.chunks.length > 1) {
            noteTexts[object] = XlsCursor(record.chunks.sublist(1))
                .characters(length);
          }
        case _note:
          final (row, column) = (read.u16(), read.u16());
          read.skip(2);
          notes[read.u16()] = (row, column);
      }
    }
    for (final MapEntry(:key, value: (row, column)) in notes.entries) {
      if (noteTexts[key] case final String text) {
        sheet.notes.write(
          '<comment ref="${_name(row, column)}"><text><t>${_escape(text)}</t>'
          '</text></comment>',
        );
      }
    }
  }

  void _readColumns(_Sheet sheet, XlsCursor read) {
    final (first, last) = (read.u16(), read.u16());
    final width = read.u16() / _widthUnits;
    read.skip(2);
    final hidden = read.u16() & 1 != 0;
    if (last < first || first >= _columnLimit) {
      return;
    }
    sheet.columns.write(
      '<col min="${first + 1}" max="${last + 1}" width="$width"'
      '${hidden ? ' hidden="1"' : ''}/>',
    );
    final end = last < _columnLimit ? last : _columnLimit - 1;
    while (sheet.columnWidths.length <= end) {
      sheet.columnWidths.add(null);
    }
    for (var c = first; c <= end; c++) {
      sheet.columnWidths[c] = hidden ? 0 : xlsxColumnPixels(width);
    }
  }

  void _readLink(_Sheet sheet, Uint8List data) {
    final link = xlsLink(data);
    if (link == null) {
      return;
    }
    final (:row, :column, :address, :place) = link;
    final ref = _name(row, column);
    if (address != null) {
      sheet.links.write(
        '<hyperlink ref="$ref" r:id="l${sheet.targets.length}"/>',
      );
      sheet.targets.add(address);
    } else if (place != null) {
      sheet.links.write('<hyperlink ref="$ref" location="${_escape(place)}"/>');
    }
  }

  void _writeSheet(
    _Sheet sheet,
    int index,
    Map<int, XlsPicture> images,
    void Function(String name, String xml) write,
  ) {
    final relations = StringBuffer();
    for (var i = 0; i < sheet.targets.length; i++) {
      relations.write(_relation('l$i', sheet.targets[i]));
    }
    if (sheet.notes.isNotEmpty) {
      relations.write(_relation('notes', '../comments$index.xml'));
      write(
        'xl/comments$index.xml',
        '<comments><commentList>${sheet.notes}</commentList></comments>',
      );
    }
    final drawing = xlsDrawing(
      sheet.drawing.takeBytes(),
      images,
      columnWidth: (column) =>
          sheet.columnWidths.elementAtOrNull(column) ?? _usualWidth(sheet),
      rowHeight: (row) {
        final size = sheet.sizes[row];
        return size != null && size.hidden
            ? 0
            : size?.height ?? sheet.defaultHeight ?? xlsxDefaultRowHeight;
      },
    );
    if (drawing != null) {
      relations.write(_relation('drawing', '../drawings/drawing$index.xml'));
      write('xl/drawings/drawing$index.xml', drawing);
      write(
        'xl/drawings/_rels/drawing$index.xml.rels',
        _relations(
          [
            for (final MapEntry(:key, :value) in images.entries)
              _relation('p$key', '../media/${value.name}'),
          ].join(),
        ),
      );
    }
    write('xl/worksheets/_rels/sheet$index.xml.rels', _relations(relations));

    final pane = sheet.pane;
    final format = [
      if (sheet.defaultWidth case final double width)
        'defaultColWidth="$width"'
      else if (sheet.baseWidth case final double width)
        'baseColWidth="$width"',
      if (sheet.defaultHeight case final double height)
        'defaultRowHeight="$height"',
    ].join(' ');
    write(
      'xl/worksheets/sheet$index.xml',
      '<worksheet><sheetViews><sheetView '
          'showGridLines="${sheet.gridlines ? 1 : 0}">'
          '${pane != null && sheet.frozen ? '<pane xSplit="${pane.$1}" ySplit="${pane.$2}" '
                    'state="frozen"/>' : ''}</sheetView></sheetViews>'
          '<sheetFormatPr $format/><cols>${sheet.columns}</cols>'
          '<sheetData>${_rows(sheet)}</sheetData>'
          '<mergeCells>${sheet.merges}</mergeCells>'
          '<hyperlinks>${sheet.links}</hyperlinks>'
          '${drawing == null ? '' : '<drawing r:id="drawing"/>'}</worksheet>',
    );
  }

  double _usualWidth(_Sheet sheet) => switch (sheet) {
    _Sheet(defaultWidth: final double width) => xlsxColumnPixels(width),
    _Sheet(baseWidth: final double width) =>
      xlsxDefaultColumnWidth * width / xlsxDefaultBaseWidth,
    _ => xlsxDefaultColumnWidth,
  };

  String _rows(_Sheet sheet) {
    final xml = StringBuffer();
    for (final row in {
      ...sheet.rows.keys,
      ...sheet.sizes.keys,
    }.toList()..sort()) {
      final size = sheet.sizes[row];
      xml.write(
        '<row r="${row + 1}"'
        '${size?.height == null ? '' : ' ht="${size!.height}"'}'
        '${size != null && size.hidden ? ' hidden="1"' : ''}>',
      );
      final cells = sheet.rows[row] ?? const <int, _Cell>{};
      for (final column in cells.keys.toList()..sort()) {
        final (:type, :value, :format) = cells[column]!;
        xml.write(
          '<c r="${_name(row, column)}" s="$format"'
          '${type == null ? '' : ' t="$type"'}>'
          '${value.isEmpty ? '' : '<v>${_escape(value)}</v>'}</c>',
        );
      }
      xml.write('</row>');
    }
    return xml.toString();
  }
}

/// The font number that the file skips.
const int _missingFont = 4;

/// The weight from which a font is bold.
const int _boldWeight = 600;

/// Marks a row whose height was not set.
const int _automatic = 0x8000;

/// Excel 97-2003 has this many columns.
const int _columnLimit = 256;

/// Colors from here on mean the system's text and background colors.
const int _firstSystemColor = 64;

/// The colors before the ones a workbook can change.
const List<String> _systemColors = [
  'FF000000', 'FFFFFFFF', 'FFFF0000', 'FF00FF00', //
  'FF0000FF', 'FFFFFF00', 'FFFF00FF', 'FF00FFFF', //
];

const List<String> _lineStyles = [
  'none',
  'thin',
  'medium',
  'dashed',
  'dotted',
  'thick',
  'double',
  'hair',
  'mediumDashed',
  'dashDot',
  'mediumDashDot',
  'dashDotDot',
  'mediumDashDotDot',
  'slantDashDot',
];

/// The fill patterns the XLSX styles know by name.
const Map<int, String> _patterns = {
  0: 'none',
  1: 'solid',
  2: 'mediumGray',
  3: 'darkGray',
  4: 'lightGray',
  17: 'gray125',
  18: 'gray0625',
};

const List<String> _horizontal = [
  'general',
  'left',
  'center',
  'right',
  'fill',
  'justify',
  'centerContinuous',
  'distributed',
];

const List<String> _vertical = [
  'top',
  'center',
  'bottom',
  'justify',
  'distributed',
];

const Map<int, String> _errors = {
  0x00: '#NULL!',
  0x07: '#DIV/0!',
  0x0F: '#VALUE!',
  0x17: '#REF!',
  0x1D: '#NAME?',
  0x24: '#NUM!',
  0x2A: '#N/A',
};

String _color(String name, int index) =>
    index >= _firstSystemColor ? '' : '<$name indexed="$index"/>';

double _double(Uint8List data, int at) =>
    ByteData.sublistView(data).getFloat64(at, Endian.little);

/// [value] as an XLSX file states it.
String _shown(double value) =>
    value == value.truncateToDouble() && value.abs() < 1e15
    ? value.toStringAsFixed(0)
    : '$value';

/// The name of a cell, such as `B3`.
String _name(int row, int column) => '${xlsxColumnName(column)}${row + 1}';

String _relation(String id, String target) =>
    '<Relationship Id="$id" Target="${_escape(target)}"/>';

String _relations(Object relations) =>
    '<Relationships>$relations</Relationships>';

const HtmlEscape _xml = HtmlEscape(HtmlEscapeMode.attribute);

String _escape(String text) => _xml.convert(text);
