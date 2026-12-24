import 'dart:typed_data';

import 'package:document_viewer_plus/document_viewer_plus.dart';
import 'package:document_viewer_plus/src/exchange/document_file.dart';
import 'package:document_viewer_plus/src/rendering/rendering_engine.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers.dart';

void main() {
  test('share names keep the file name and add a missing extension', () {
    expect(
      documentShareName(
        const DocumentSource.file(r'C:\docs\Quarterly Report.PDF'),
        DocumentFormat.pdf,
      ),
      'Quarterly Report.PDF',
    );
    expect(
      documentShareName(
        DocumentSource.network(
          Uri.parse('https://example.com/files/notes?token=secret'),
        ),
        DocumentFormat.docx,
      ),
      'notes.docx',
    );
    expect(documentShareName(null, DocumentFormat.xlsx), 'document.xlsx');
    expect(documentShareName(null, DocumentFormat.xls), 'document.xls');
    expect(documentMimeType(DocumentFormat.xls), 'application/vnd.ms-excel');
    expect(documentShareName(null, DocumentFormat.ppt), 'document.ppt');
    expect(
      documentMimeType(DocumentFormat.ppt),
      'application/vnd.ms-powerpoint',
    );
    expect(
      documentShareName(
        const DocumentSource.file('blob:http://localhost/abc'),
        DocumentFormat.pdf,
      ),
      'abc.pdf',
    );
    expect(documentCanPrint(DocumentFormat.pdf), isTrue);
    expect(documentCanPrint(DocumentFormat.docx), isFalse);
    expect(documentCanPrint(null), isFalse);
    expect(documentMimeType(DocumentFormat.doc), 'application/msword');
    expect(documentMimeType(null), 'application/octet-stream');
  });

  test('byte sources are returned unchanged', () async {
    final engine = RenderingEngine(
      config: const DocumentRendererConfig(diskCacheBytes: 0),
    );
    final bytes = Uint8List.fromList(const [1, 2, 3]);
    final read = await readDocumentBytes(
      DocumentSource.bytes(bytes, name: 'a.pdf'),
      engine,
    );
    expect(identical(read, bytes), isTrue);
  });

  test('a file source is read from disk', () async {
    final engine = testEngine(
      config: const DocumentRendererConfig(diskCacheBytes: 0),
    );
    final read = await readDocumentBytes(
      DocumentSource.file(fixturePath('sample.pdf')),
      engine,
    );
    expect(read, fixtureBytes('sample.pdf'));
  });
}
