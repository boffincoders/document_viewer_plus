import 'dart:ui';

import 'package:document_viewer_plus/document_viewer_plus.dart';
import 'package:document_viewer_plus/src/rendering/pdf/pdf_adapter.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final source = DocumentSource.file(fixturePath('scanned.pdf'));

  test('reads pages without text through the OCR hook', () async {
    final pages = <DocumentOcrPage>[];
    final engine = testEngine(
      config: DocumentRendererConfig(
        ocr: (page) async {
          pages.add(page);
          return const DocumentOcrResult(
            'Harbour ledger',
            words: [
              DocumentOcrWord('Harbour', Rect.fromLTWH(200, 100, 300, 50)),
              DocumentOcrWord('ledger', Rect.fromLTWH(520, 100, 200, 50)),
            ],
          );
        },
      ),
    );
    final opened = await engine.open(source) as PdfOpenedDocument;
    addTearDown(opened.dispose);
    final text = await opened.extractText();
    expect(text.first, contains('Typed page'));
    expect(text.last, 'Harbour ledger');

    final page = pages.single;
    expect(page.pageIndex, 1);
    expect((page.width, page.height), (1700, 2200));
    expect(page.png.sublist(1, 4), 'PNG'.codeUnits);

    final match = (await opened.search('ledger')).single;
    expect(match.pageIndex, 1);
    final bounds = (await opened.boundsOf(match))!;
    // 2200 pixels for 792 points, measured from the bottom of the page.
    expect(bounds.left, closeTo(520 * 0.36, 0.5));
    expect(bounds.top, closeTo(792 - 100 * 0.36, 0.5));
    // The page was only read once.
    expect(pages, hasLength(1));
  });

  test('reads every page once, however many there are', () async {
    final read = <int>[];
    final engine = testEngine(
      config: DocumentRendererConfig(
        ocr: (page) async {
          read.add(page.pageIndex);
          return const DocumentOcrResult(
            'ledger',
            words: [DocumentOcrWord('ledger', Rect.fromLTWH(10, 10, 90, 20))],
          );
        },
      ),
    );
    const pages = 40;
    final opened = await engine.open(
      DocumentSource.bytes(
        pdfWithPages(List.filled(pages, '')),
        name: 'blank.pdf',
      ),
    ) as PdfOpenedDocument;
    addTearDown(opened.dispose);
    final matches = await opened.search('ledger');
    expect(matches, hasLength(pages));
    for (var round = 0; round < 2; round++) {
      for (final match in matches) {
        expect(await opened.boundsOf(match), isNotNull);
      }
    }
    expect(read, List.generate(pages, (index) => index));
  });

  test('leaves such pages empty without a hook', () async {
    final opened = await testEngine().open(source);
    addTearDown(opened.dispose);
    expect((await opened.extractText()).last.trim(), isEmpty);
  });

  test('reports a failing engine and finds text without places', () async {
    var fail = true;
    final engine = testEngine(
      config: DocumentRendererConfig(
        ocr: (page) async => fail
            ? throw StateError('no engine')
            : const DocumentOcrResult('ok'),
      ),
    );
    final opened = await engine.open(source) as PdfOpenedDocument;
    addTearDown(opened.dispose);
    await expectLater(
      opened.extractText(),
      throwsA(
        isA<DocumentException>().having(
          (e) => e.code,
          'code',
          DocumentErrorCode.renderFailed,
        ),
      ),
    );
    fail = false;
    final match = (await opened.search('ok')).single;
    expect(await opened.boundsOf(match), isNull);
  });

  test('finds the words a stretch of text covers', () {
    const result = DocumentOcrResult(
      'one two two',
      words: [
        DocumentOcrWord('one', Rect.fromLTWH(0, 0, 10, 10)),
        DocumentOcrWord('gone', Rect.fromLTWH(90, 90, 10, 10)),
        DocumentOcrWord('two', Rect.fromLTWH(20, 0, 10, 10)),
        DocumentOcrWord('two', Rect.fromLTWH(40, 0, 10, 10)),
      ],
    );
    expect(ocrBounds(result, 8, 11), const Rect.fromLTWH(40, 0, 10, 10));
    expect(ocrBounds(result, 2, 5), const Rect.fromLTRB(0, 0, 30, 10));
    expect(ocrBounds(result, 3, 4), isNull);
  });
}
