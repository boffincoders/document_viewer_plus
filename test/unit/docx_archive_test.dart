import 'dart:typed_data';

import 'package:document_viewer_plus/document_viewer_plus.dart';
import 'package:document_viewer_plus/src/rendering/docx/docx_archive.dart';
import 'package:document_viewer_plus/src/rendering/office/office_format.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers.dart';

Matcher _throwsCode(DocumentErrorCode code) =>
    throwsA(isA<DocumentException>().having((e) => e.code, 'code', code));

void main() {
  test('accepts the DOCX fixture and reports its expanded size', () {
    final bytes = fixtureBytes('sample.docx');
    expect(checkDocxArchive(bytes), greaterThan(bytes.length));
    expect(identifyOffice(bytes), DocumentFormat.docx);
  });

  test('rejects data that is not a ZIP archive', () {
    expect(
      () => checkDocxArchive(fixtureBytes('sample.pdf')),
      _throwsCode(DocumentErrorCode.invalidFile),
    );
    expect(
      () => checkDocxArchive(Uint8List(4)),
      _throwsCode(DocumentErrorCode.invalidFile),
    );
    expect(identifyOffice(fixtureBytes('sample.pdf')), isNull);
  });

  test('rejects ZIP archives without a Word document part', () {
    final zip = zipStored([
      ('xl/workbook.xml', [1, 2, 3]),
    ]);
    expect(
      () => checkDocxArchive(zip),
      _throwsCode(DocumentErrorCode.invalidFile),
    );
    expect(identifyOffice(zip), DocumentFormat.xlsx);
  });

  test('rejects archives that expand beyond the limit', () {
    final zip = zipStored([
      ('word/document.xml', List.filled(100, 1)),
      ('word/media/big.png', List.filled(200, 2)),
    ]);
    expect(checkDocxArchive(zip), 300);
    expect(
      () => checkDocxArchive(zip, maxExpandedBytes: 250),
      _throwsCode(DocumentErrorCode.tooLarge),
    );
  });

  test('rejects a damaged central directory', () {
    final zip = zipStored([
      ('word/document.xml', [1]),
    ]);
    // Point the directory offset past the end of the data.
    final damaged = Uint8List.fromList(zip);
    final end = damaged.length - 22;
    ByteData.sublistView(damaged).setUint32(end + 16, 0xFFFF, Endian.little);
    expect(
      () => checkDocxArchive(damaged),
      _throwsCode(DocumentErrorCode.invalidFile),
    );
  });

  test('flags ZIP64 sizes as too large', () {
    final zip = Uint8List.fromList(
      zipStored([
        ('word/document.xml', [1]),
      ]),
    );
    final data = ByteData.sublistView(zip);
    final end = zip.length - 22;
    final directory = data.getUint32(end + 16, Endian.little);
    data.setUint32(directory + 24, 0xFFFFFFFF, Endian.little);
    expect(
      () => checkDocxArchive(zip),
      _throwsCode(DocumentErrorCode.tooLarge),
    );
    expect(identifyOffice(zip), DocumentFormat.docx);
  });
}
