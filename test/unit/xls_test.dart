import 'dart:math';
import 'dart:typed_data';
import 'dart:ui';

import 'package:document_viewer_plus/document_viewer_plus.dart';
import 'package:document_viewer_plus/src/rendering/office/compound_file.dart';
import 'package:document_viewer_plus/src/rendering/office/office_format.dart';
import 'package:document_viewer_plus/src/rendering/source_loader.dart';
import 'package:document_viewer_plus/src/rendering/xlsx/xls_drawing.dart';
import 'package:document_viewer_plus/src/rendering/xlsx/xls_reader.dart';
import 'package:document_viewer_plus/src/rendering/xlsx/xls_records.dart';
import 'package:document_viewer_plus/src/rendering/xlsx/xlsx_adapter.dart';
import 'package:document_viewer_plus/src/rendering/xlsx/xlsx_workbook.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers.dart';

Matcher _fails(DocumentErrorCode code) => throwsA(
  isA<DocumentException>().having((error) => error.code, 'code', code),
);

/// Where the only stream of a generated workbook starts: after the header,
/// the sector table, the directory and the table of small streams.
const int _streamAt = 512 * 4;

/// Where the first stream's name stands in the directory.
const int _nameAt = 512 * 2 + 128;

/// A copy of sample.xls whose first record of [type] was changed.
Uint8List _changed(int type, void Function(ByteData data) change) {
  final bytes = Uint8List.fromList(fixtureBytes('sample.xls'));
  final stream = Uint8List.sublistView(bytes, _streamAt);
  final record = xlsRecords(stream).firstWhere((item) => item.type == type);
  change(ByteData.sublistView(record.data));
  return bytes;
}

List<String> _texts(XlsxSheet sheet, int row) => [
  for (final cell in sheet.rows[row]) cell.text,
];

void main() {
  final book = XlsxWorkbook.parseXls(fixtureBytes('sample.xls'));
  final [budget, notes] = book.sheets;

  test('hidden sheets and sheets that are a chart are left out', () {
    expect(budget.name, 'Budget');
    expect(notes.name, 'Notes');
    expect(notes.text, contains('Drinking water needs filtration.'));
  });

  test('cells show texts, numbers, dates and saved formula results', () {
    expect(_texts(budget, 0), ['Rainwater', 'Cost', 'Date']);
    expect(_texts(budget, 1), ['Tank', r'$120.00', '3/15/2023']);
    expect(_texts(budget, 2), ['Pump', r'$240.00', '12.5']);
    expect(_texts(budget, 3), ['Share', '25.60%', 'On time']);
    expect(_texts(budget, 4), ['-3', '7.25']);
    expect(_texts(budget, 5), ['TRUE', '#DIV/0!', 'FALSE']);
    expect(budget.rows[6][2].text, '#N/A');
    expect(budget.rows[1][1].numeric, isTrue);
    expect(budget.text, isNot(contains('999')), reason: 'the chart inside');
  });

  test('a text may go on in a second record with wider characters', () {
    expect(
      budget.rows[13].single.text,
      'Tanks are cleaned each year. 雨水は毎年です。',
    );
  });

  test('styles use the fonts and colors of the workbook', () {
    final heading = budget.rows[0][0].style;
    expect(heading.bold, isTrue);
    expect(heading.fontSize, 12);
    expect(heading.fill, const Color(0xFF1F5499));
    expect(heading.color, const Color(0xFFFFFFFF));
    expect(heading.align, TextAlign.center);
    expect(heading.verticalAlign, XlsxVerticalAlign.center);
    expect(heading.borders.bottom, isNotNull);
    expect(budget.rows[8][2].style.fill, const Color(0xFFFFE699));
    expect(budget.rows[6][0].style.wrap, isTrue);
    expect(budget.rows[1][0].style.fill, isNull);
  });

  test('sizes, merged cells, frozen panes and gridlines are kept', () {
    expect(budget.columnWidths, [
      xlsxColumnPixels(20),
      budget.defaultColumnWidth,
      budget.defaultColumnWidth,
      0,
    ]);
    expect(budget.rowHeights.first, 24);
    expect(budget.rowHeights[7], 0);
    expect(budget.merges, [(top: 6, left: 0, bottom: 6, right: 1)]);
    expect((budget.frozenRows, budget.frozenColumns), (1, 0));
    expect((budget.gridlines, notes.gridlines), (true, false));
  });

  test('links open web addresses and sheets, never scripts', () {
    expect(budget.rows[0][0].link, Uri.parse('https://example.com/water'));
    expect(budget.rows[0][1].link, isNull);
    expect(budget.rows[6][0].sheetLink, 1);
  });

  test('a note belongs to its cell', () {
    expect(budget.rows[1][1].extras.note, 'Price from the 2023 offer.');
    expect(budget.rows[1][0].extras.note, isNull);
  });

  test('a picture is placed over its cells, and a chart is not drawn', () {
    final object = budget.objects.single;
    expect((object.from.row, object.from.column), (9, 0));
    expect((object.to.row, object.to.column), (13, 1));
    expect(object.to.dx, budget.defaultColumnWidth / 2);
    final shapes = budget.shapes.expand((shapes) => shapes).toList();
    expect(shapes.single.imageBytes!.sublist(1, 4), 'PNG'.codeUnits);
  });

  test('the adapter searches and lists sheets', () async {
    const adapter = XlsRendererAdapter();
    final opened = await adapter.open(
      LoadedFile(
        path: fixturePath('sample.xls'),
        format: DocumentFormat.xls,
        cacheKey: 'x',
      ),
    );
    addTearDown(opened.dispose);
    expect(opened.info.format, DocumentFormat.xls);
    expect(opened.info.capabilities, adapter.capabilities);
    expect(opened.info.pageCount, 2);
    expect((await opened.search('filtration')).single.pageIndex, 1);
  });

  test('the 1904 calendar moves dates', () {
    final moved = XlsxWorkbook.parseXls(
      _changed(0x22, (data) => data.setUint16(0, 1, Endian.little)),
    );
    expect(moved.sheets.first.rows[1][2].text, '3/16/2027');
  });

  test('a workbook with a password says so', () {
    expect(identifyOffice(fixtureBytes('encrypted.xls')), DocumentFormat.xls);
    expect(
      () => XlsxWorkbook.parseXls(fixtureBytes('encrypted.xls')),
      _fails(DocumentErrorCode.passwordRequired),
    );
  });

  test('workbooks of Excel 95 and older are refused', () {
    expect(
      () => xlsParts(
        _changed(0x809, (data) => data.setUint16(0, 0x0500, Endian.little)),
      ),
      _fails(DocumentErrorCode.unsupportedFormat),
    );
    final older = Uint8List.fromList(fixtureBytes('sample.xls'));
    final name = ByteData.sublistView(older);
    for (var i = 0; i < 'Workbook'.length; i++) {
      name.setUint16(
        _nameAt + i * 2,
        i < 'Book'.length ? 'Book'.codeUnitAt(i) : 0,
        Endian.little,
      );
    }
    name.setUint16(_nameAt + 0x40, ('Book'.length + 1) * 2, Endian.little);
    expect(identifyOffice(older), DocumentFormat.xls);
    expect(() => xlsParts(older), _fails(DocumentErrorCode.unsupportedFormat));
  });

  test('other and damaged files are invalid', () {
    for (final bytes in [
      fixtureBytes('sample.doc'),
      fixtureBytes('sample.pdf'),
      // The first sheet starts where no record does.
      _changed(0x85, (data) => data.setUint32(0, 3, Endian.little)),
    ]) {
      expect(
        () => XlsxWorkbook.parseXls(bytes),
        _fails(DocumentErrorCode.invalidFile),
      );
    }
  });

  test('random damage never hangs and only fails with a DocumentException', () {
    final original = fixtureBytes('sample.xls');
    final random = Random(1);
    for (var round = 0; round < 1500; round++) {
      final bytes = Uint8List.fromList(original);
      for (var i = 0; i < 1 + round % 8; i++) {
        bytes[random.nextInt(bytes.length)] = random.nextInt(256);
      }
      try {
        XlsxWorkbook.parseXls(
          round.isEven
              ? bytes
              : bytes.sublist(0, 1 + random.nextInt(bytes.length)),
        );
      } on DocumentException {
        // Expected for most damage.
      }
    }
  });

  test('a workbook embedded in a document is not taken for it', () {
    final bytes = Uint8List.fromList(fixtureBytes('sample.xls'));
    // The root no longer names the stream, but an empty folder it names does.
    final directory = ByteData.sublistView(bytes, 512 * 2, 512 * 3);
    const folder = 128 * 2;
    const none = 0xFFFFFFFF;
    directory
      ..setUint16(folder, 'A'.codeUnitAt(0), Endian.little)
      ..setUint16(folder + 0x40, 4, Endian.little)
      ..setUint8(folder + 0x42, 1)
      ..setUint32(folder + 0x44, none, Endian.little)
      ..setUint32(folder + 0x48, 3, Endian.little)
      ..setUint32(folder + 0x4C, 1, Endian.little)
      ..setUint32(0x4C, 2, Endian.little);
    const other = 128 * 3;
    for (final (i, char) in 'Other'.codeUnits.indexed) {
      directory.setUint16(other + i * 2, char, Endian.little);
    }
    directory
      ..setUint16(other + 0x40, 12, Endian.little)
      ..setUint8(other + 0x42, 2)
      ..setUint32(other + 0x44, none, Endian.little)
      ..setUint32(other + 0x48, none, Endian.little)
      ..setUint32(other + 0x4C, none, Endian.little);
    expect(CompoundFile(bytes).names, ['Other']);
    expect(identifyOffice(bytes), isNull);
  });

  group('links', () {
    Uint8List link(int flags, List<int> rest) => Uint8List.fromList([
      ...[1, 0, 1, 0, 2, 0, 2, 0],
      ...List.filled(16, 0),
      ...[2, 0, 0, 0],
      ...[flags & 0xFF, flags >> 8, 0, 0],
      ...rest,
    ]);
    List<int> counted(String text) => [
      ...[text.length + 1, 0, 0, 0],
      for (final char in '$text\u0000'.codeUnits) ...[char, 0],
    ];

    test('skip the shown text and frame, and join address and place', () {
      final found = xlsLink(
        link(0x100 | 0x80 | 0x10 | 0x08 | 0x01, [
          ...counted('Shown'),
          ...counted('_blank'),
          ...counted('https://a.com/'),
          ...counted('top'),
        ]),
      )!;
      expect((found.row, found.column), (1, 2));
      expect(found.address, 'https://a.com/#top');
    });

    test('to files, and cut off ones, are left out', () {
      expect(xlsLink(link(0x01, List.filled(40, 3))), isNull);
      expect(xlsLink(link(0x08, [9, 0, 0, 0, 1])), isNull);
      expect(xlsLink(Uint8List(5)), isNull);
    });
  });

  test('packed numbers are whole or fractions, or hundredths of them', () {
    expect(xlsCompactNumber(0xFFFFFFF6), -3);
    expect(xlsCompactNumber(0xFFFFF4AF), -7.25);
    expect(xlsCompactNumber(0x80000002), -536870912);
    expect(xlsCompactNumber(0xC0290000), -12.5);
  });

  test('a cursor reads across chunks and skips formatting', () {
    final read = XlsCursor([
      Uint8List.fromList([2, 0, 0x0C, 1, 0, 3, 0, 0, 0, 65]),
      Uint8List.fromList([1, 66, 0, 9, 9, 9, 9]),
      Uint8List.fromList([7, 7, 7, 5]),
    ]);
    expect(read.text(), 'AB');
    expect(read.u8(), 5);
    expect(read.atEnd, isTrue);
    expect(read.u8, throwsRangeError);
    expect(() => read.skip(1), throwsRangeError);
  });
}
