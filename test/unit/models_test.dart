import 'dart:typed_data';

import 'package:document_viewer_plus/document_viewer_plus.dart';
import 'package:flutter/widgets.dart' show Axis, Color;
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('DocumentFormat.detect', () {
    final pdf = Uint8List.fromList('%PDF-1.7\n'.codeUnits);
    final zip = Uint8List.fromList([0x50, 0x4B, 0x03, 0x04, 0, 0]);

    test('recognises PDF content regardless of the name', () {
      expect(DocumentFormat.detect(header: pdf), DocumentFormat.pdf);
      expect(
        DocumentFormat.detect(header: pdf, name: 'report.bin'),
        DocumentFormat.pdf,
      );
    });

    test('finds the PDF marker after leading junk', () {
      final bytes = Uint8List.fromList([...List.filled(100, 0x20), ...pdf]);
      expect(DocumentFormat.detect(header: bytes), DocumentFormat.pdf);
    });

    test('ignores a PDF marker beyond the first 1024 bytes', () {
      final bytes = Uint8List.fromList([
        ...List.filled(DocumentFormat.headerLength, 0x20),
        ...pdf,
      ]);
      expect(DocumentFormat.detect(header: bytes), DocumentFormat.unknown);
    });

    test('treats a ZIP as DOCX by extension or word/ part', () {
      expect(
        DocumentFormat.detect(header: zip, name: 'a/b/Letter.DOCX'),
        DocumentFormat.docx,
      );
      final withPart = Uint8List.fromList([
        ...zip,
        ...'word/document.xml'.codeUnits,
      ]);
      expect(DocumentFormat.detect(header: withPart), DocumentFormat.docx);
      expect(
        DocumentFormat.detect(header: zip, name: 'archive.zip'),
        DocumentFormat.unknown,
      );
    });

    test('content that matches nothing is unknown even with a .pdf name', () {
      final text = Uint8List.fromList('hello'.codeUnits);
      expect(
        DocumentFormat.detect(header: text, name: 'fake.pdf'),
        DocumentFormat.unknown,
      );
      expect(
        DocumentFormat.detect(header: Uint8List.fromList([0x50, 0x4B])),
        DocumentFormat.unknown,
      );
    });

    test('recognises presentations, workbooks and Word 97 documents', () {
      expect(
        DocumentFormat.detect(header: zip, name: 'deck.pptx'),
        DocumentFormat.pptx,
      );
      expect(
        DocumentFormat.detect(header: zip, name: 'book.xlsx'),
        DocumentFormat.xlsx,
      );
      final presentation = Uint8List.fromList([
        ...zip,
        ...'ppt/presentation.xml'.codeUnits,
      ]);
      final workbook = Uint8List.fromList([
        ...zip,
        ...'xl/workbook.xml'.codeUnits,
      ]);
      expect(DocumentFormat.detect(header: presentation), DocumentFormat.pptx);
      expect(DocumentFormat.detect(header: workbook), DocumentFormat.xlsx);
      final both = Uint8List.fromList([
        ...zip,
        ...'word/document.xml'.codeUnits,
        ...'xl/workbook.xml'.codeUnits,
      ]);
      expect(
        DocumentFormat.detect(header: both, name: 'book.xlsx'),
        DocumentFormat.xlsx,
      );
      expect(DocumentFormat.detect(header: both), DocumentFormat.unknown);
      final ole = Uint8List.fromList([
        0xD0,
        0xCF,
        0x11,
        0xE0,
        0xA1,
        0xB1,
        0x1A,
        0xE1,
      ]);
      expect(
        DocumentFormat.detect(header: ole, name: 'a.doc'),
        DocumentFormat.doc,
      );
      expect(
        DocumentFormat.detect(header: ole, name: 'a.xlsx'),
        DocumentFormat.xlsx,
      );
      expect(
        DocumentFormat.detect(header: ole, name: 'a.xls'),
        DocumentFormat.xls,
      );
      expect(
        DocumentFormat.detect(header: ole, name: 'a.pps'),
        DocumentFormat.ppt,
      );
      expect(DocumentFormat.detect(header: ole), DocumentFormat.unknown);
      final named = Uint8List.fromList([...ole, ...'WordDocument'.codeUnits]);
      expect(DocumentFormat.detect(header: named), DocumentFormat.doc);
    });

    test('falls back to the extension without content', () {
      expect(DocumentFormat.detect(name: 'x.pdf'), DocumentFormat.pdf);
      expect(
        DocumentFormat.detect(name: 'https://a.com/f.docx?t=1#p'),
        DocumentFormat.docx,
      );
      expect(DocumentFormat.detect(name: 'slides.pptx'), DocumentFormat.pptx);
      expect(DocumentFormat.detect(name: 'book.xlsx'), DocumentFormat.xlsx);
      expect(DocumentFormat.detect(name: 'old.XLS'), DocumentFormat.xls);
      expect(DocumentFormat.detect(name: 'old.ppt'), DocumentFormat.ppt);
      expect(
        DocumentFormat.detect(name: r'C:\docs\old.DOC'),
        DocumentFormat.doc,
      );
      expect(DocumentFormat.detect(name: r'C:\docs\x.Pdf'), DocumentFormat.pdf);
      expect(DocumentFormat.detect(name: '.pdf'), DocumentFormat.unknown);
      expect(DocumentFormat.detect(name: 'file.'), DocumentFormat.unknown);
      expect(DocumentFormat.detect(name: 'noext'), DocumentFormat.unknown);
      expect(DocumentFormat.detect(), DocumentFormat.unknown);
      expect(
        DocumentFormat.detect(header: Uint8List(0), name: 'x.pdf'),
        DocumentFormat.pdf,
      );
    });
  });

  group('DocumentSource', () {
    test('file sources compare by path', () {
      expect(
        const DocumentSource.file('/a.pdf'),
        const DocumentSource.file('/a.pdf'),
      );
      expect(
        const DocumentSource.file('/a.pdf').hashCode,
        const DocumentSource.file('/a.pdf').hashCode,
      );
      expect(
        const DocumentSource.file('/a.pdf'),
        isNot(const DocumentSource.file('/b.pdf')),
      );
      expect(const DocumentSource.file('/a.pdf').name, '/a.pdf');
      expect(
        const DocumentSource.file('/a.pdf').toString(),
        'DocumentSource.file(/a.pdf)',
      );
    });

    test('byte sources compare by identity of the bytes', () {
      final bytes = Uint8List(4);
      final a = DocumentSource.bytes(bytes, name: 'a.pdf', id: '1');
      expect(a, DocumentSource.bytes(bytes, name: 'a.pdf', id: '1'));
      expect(
        a.hashCode,
        DocumentSource.bytes(bytes, name: 'a.pdf', id: '1').hashCode,
      );
      expect(a, isNot(DocumentSource.bytes(Uint8List(4), name: 'a.pdf')));
      expect(a.name, 'a.pdf');
      expect(a.toString(), contains('4 bytes'));
    });

    test('network sources compare by URL and headers', () {
      final uri = Uri.parse('https://example.com/x.pdf?token=abc');
      final a = DocumentSource.network(uri, headers: const {'A': '1'});
      expect(a, DocumentSource.network(uri, headers: const {'A': '1'}));
      expect(
        a.hashCode,
        DocumentSource.network(uri, headers: const {'A': '1'}).hashCode,
      );
      expect(a, isNot(DocumentSource.network(uri)));
      expect(a.name, '/x.pdf');
      expect(a.toString(), isNot(contains('token')));
    });
  });

  group('value types', () {
    test('DocumentException describes itself without content', () {
      const error = DocumentException(
        DocumentErrorCode.invalidFile,
        'broken',
        cause: 'x',
      );
      expect(error.toString(), 'DocumentException(invalidFile): broken');
      expect(error.cause, 'x');
    });

    test('DocumentInfo and DocumentCapabilities have value equality', () {
      const caps = DocumentCapabilities(
        pagination: true,
        zoom: true,
        thumbnails: true,
        anyPageThumbnail: false,
      );
      const info = DocumentInfo(
        format: DocumentFormat.pdf,
        capabilities: caps,
        pageCount: 2,
      );
      expect(
        info,
        const DocumentInfo(
          format: DocumentFormat.pdf,
          capabilities: caps,
          pageCount: 2,
        ),
      );
      expect(info.hashCode, isNot(0));
      expect(caps, isNot(DocumentCapabilities.none));
      expect(caps.hashCode, isNot(DocumentCapabilities.none.hashCode));
      expect(info.toString(), contains('pageCount: 2'));
      expect(caps.toString(), contains('anyPageThumbnail: false'));
      expect(caps.scrollDirection, Axis.vertical);
      expect(caps.pageSize, isFalse);
      const sideways = DocumentCapabilities(
        pagination: true,
        zoom: true,
        thumbnails: true,
        anyPageThumbnail: false,
        scrollDirection: Axis.horizontal,
        pageSize: true,
        rotation: true,
      );
      expect(sideways, isNot(caps));
      expect(sideways.toString(), contains('scrollDirection: horizontal'));
      expect(sideways.toString(), contains('pageSize: true'));
      expect(caps.rotation, isFalse);
      expect(sideways.toString(), contains('rotation: true'));
    });

    test('DocumentHighlight reads and writes JSON', () {
      const highlight = DocumentHighlight(
        pageIndex: 2,
        start: 5,
        end: 9,
        color: Color(0x6642A5F5),
        text: 'rain',
      );
      final copy = DocumentHighlight.fromJson(highlight.toJson());
      expect(copy, highlight);
      expect(copy.hashCode, highlight.hashCode);
      expect(copy.isEmpty, isFalse);
      expect('$copy', isNot(contains('rain')));
      final green = highlight.withColor(DocumentHighlight.defaultColors[1]);
      expect(green, isNot(highlight));
      expect(green.text, 'rain');

      for (final damaged in <Map<String, Object?>>[
        {},
        {'page': -1, 'start': 0, 'end': 4},
        {'page': 0, 'start': 4, 'end': 4},
        {'page': 0, 'start': -4, 'end': 4},
        {'page': 'x', 'start': 0, 'end': 4, 'color': 'red', 'text': 7},
      ]) {
        final read = DocumentHighlight.fromJson(damaged);
        expect(read.isEmpty, isTrue, reason: '$damaged');
        expect(read.color, DocumentHighlight.yellow);
      }
    });

    test('DocumentPageSize sizes, landscape and equality', () {
      expect(DocumentPageSize.a4.width, 595);
      expect(DocumentPageSize.a4.height, 842);
      expect(DocumentPageSize.common.first, DocumentPageSize.a4);
      expect(DocumentPageSize.common, contains(DocumentPageSize.legal));
      final wide = DocumentPageSize.letter.landscape;
      expect(wide.width, 792);
      expect(wide.isLandscape, isTrue);
      expect(wide.name, 'Letter landscape');
      expect(identical(wide.landscape, wide), isTrue);
      expect(const DocumentPageSize(10, 20).landscape.name, isNull);
      expect(DocumentPageSize.a4.isLandscape, isFalse);
      expect(
        const DocumentPageSize(595, 842, name: 'Mine'),
        DocumentPageSize.a4,
      );
      expect(
        const DocumentPageSize(595, 842).hashCode,
        DocumentPageSize.a4.hashCode,
      );
      expect(DocumentPageSize.a5, isNot(DocumentPageSize.a4));
      expect(DocumentPageSize.a3.toString(), contains('A3'));
      expect(const DocumentPageSize(10, 20).toString(), contains('10'));
      expect(() => DocumentPageSize(0, 1), throwsAssertionError);
    });

    test('DocumentRendererConfig has value equality and defaults', () {
      const config = DocumentRendererConfig();
      expect(config, const DocumentRendererConfig());
      expect(config.hashCode, const DocumentRendererConfig().hashCode);
      expect(config, isNot(const DocumentRendererConfig(diskCacheBytes: 0)));
      expect(config.maxConcurrentRenders, 2);
    });
  });
}
