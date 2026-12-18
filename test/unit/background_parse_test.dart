import 'dart:isolate';
import 'dart:typed_data';

import 'package:document_viewer_plus/document_viewer_plus.dart';
import 'package:document_viewer_plus/src/rendering/background_parse.dart';
import 'package:document_viewer_plus/src/rendering/doc/doc_adapter.dart';
import 'package:document_viewer_plus/src/rendering/pptx/pptx_adapter.dart';
import 'package:document_viewer_plus/src/rendering/renderer_adapter.dart';
import 'package:document_viewer_plus/src/rendering/source_loader.dart';
import 'package:document_viewer_plus/src/rendering/text/text_adapters.dart';
import 'package:document_viewer_plus/src/rendering/xlsx/xlsx_adapter.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers.dart';

String? _isolateName(Uint8List bytes) =>
    '${Isolate.current.hashCode}:${bytes.length}';

Never _fails(Uint8List bytes) => throw const DocumentException(
  DocumentErrorCode.invalidFile,
  'The file is damaged.',
);

LoadedBytes _loaded(String name, DocumentFormat format) =>
    LoadedBytes(bytes: fixtureBytes(name), format: format, cacheKey: name);

void main() {
  const csv = DocumentFormat.csv;

  test(
    'parses away from the main isolate, from bytes and from a file',
    () async {
      final bytes = _loaded('sample.csv', csv);
      final here = _isolateName(bytes.bytes);
      expect(await parseInBackground(bytes, _isolateName), isNot(here));
      final file = LoadedFile(
        path: fixturePath('sample.csv'),
        format: csv,
        cacheKey: 'file',
      );
      final there = await parseInBackground(file, _isolateName);
      expect(there, isNot(here));
      expect(there, endsWith(':${bytes.bytes.length}'));
    },
  );

  test('a failure keeps its type and code', () async {
    await expectLater(
      parseInBackground(_loaded('sample.csv', csv), _fails),
      throwsA(
        isA<DocumentException>().having(
          (error) => error.code,
          'code',
          DocumentErrorCode.invalidFile,
        ),
      ),
    );
    await expectLater(
      parseInBackground(
        const LoadedFile(path: 'missing.csv', format: csv, cacheKey: 'm'),
        _isolateName,
      ),
      throwsA(
        isA<DocumentException>().having(
          (error) => error.code,
          'code',
          DocumentErrorCode.fileNotFound,
        ),
      ),
    );
  });

  // Charts, shapes, pictures and links all have to survive the way back.
  const adapters = <String, RendererAdapter>{
    'features.pptx': PptxRendererAdapter(),
    'colorful.pptx': PptxRendererAdapter(),
    'features.xlsx': XlsxRendererAdapter(),
    'colorful.xlsx': XlsxRendererAdapter(),
    'formats.xlsx': XlsxRendererAdapter(),
    'sample.xls': XlsRendererAdapter(),
    'sample.doc': DocRendererAdapter(),
    'sample.csv': CsvRendererAdapter(),
    'sample.txt': TextRendererAdapter(),
    'sample.md': MarkdownRendererAdapter(),
  };
  for (final MapEntry(key: name, value: adapter) in adapters.entries) {
    testWidgets('$name opens in the background and draws every page', (
      tester,
    ) async {
      await tester.runAsync(() async {
        final opened = await adapter.open(_loaded(name, adapter.format));
        final pages = opened.info.pageCount!;
        expect(pages, greaterThan(0));
        expect((await opened.extractText()).join(), isNotEmpty);
        for (var page = 0; page < pages; page++) {
          final png = await opened.renderThumbnail(
            pageIndex: page,
            maxWidth: 160,
            maxHeight: 160,
          );
          expect(png, isNotEmpty);
        }
        await opened.dispose();
      });
    });
  }
}
