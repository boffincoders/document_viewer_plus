import 'package:document_viewer_plus/document_viewer_plus.dart';
import 'package:document_viewer_plus/src/rendering/pdf/pdf_adapter.dart';
import 'package:document_viewer_plus/src/rendering/rendering_engine.dart';
import 'package:document_viewer_plus/src/rendering/xlsx/xlsx_adapter.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart' show PdfDest, PdfDestCommand, PdfOutlineNode;

import '../helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('page numbers outside the document have no page', () {
    const nodes = [
      PdfOutlineNode(
        title: 'First',
        dest: PdfDest(1, PdfDestCommand.fit, null),
        children: [],
      ),
      PdfOutlineNode(
        title: 'Missing',
        dest: null,
        children: [
          PdfOutlineNode(
            title: 'Zero',
            dest: PdfDest(0, PdfDestCommand.fit, null),
            children: [],
          ),
          PdfOutlineNode(
            title: 'Past the end',
            dest: PdfDest(4, PdfDestCommand.fit, null),
            children: [],
          ),
        ],
      ),
    ];
    expect(outlineFromPdfNodes(nodes, 3), const [
      DocumentOutlineEntry(title: 'First', pageIndex: 0),
      DocumentOutlineEntry(
        title: 'Missing',
        children: [
          DocumentOutlineEntry(title: 'Zero'),
          DocumentOutlineEntry(title: 'Past the end'),
        ],
      ),
    ]);
  });

  test('PDF bookmarks and workbook sheets make an outline', () async {
    RenderingEngine.instance = testEngine(
      adapters: [testPdfAdapter, const XlsxRendererAdapter()],
      config: const DocumentRendererConfig(diskCacheBytes: 0),
    );
    addTearDown(() => RenderingEngine.instance = null);

    expect(
      await DocumentRenderer.outline(
        DocumentSource.file(fixturePath('outline.pdf')),
      ),
      const [
        DocumentOutlineEntry(title: 'Start', pageIndex: 0),
        DocumentOutlineEntry(
          title: 'Middle',
          pageIndex: 1,
          children: [DocumentOutlineEntry(title: 'Detail', pageIndex: 2)],
        ),
        DocumentOutlineEntry(title: 'Loose'),
      ],
    );
    expect(
      await DocumentRenderer.outline(
        DocumentSource.file(fixturePath('sample.pdf')),
      ),
      isEmpty,
    );
    expect(
      await DocumentRenderer.outline(
        DocumentSource.bytes(fixtureBytes('sample.xlsx'), name: 'sample.xlsx'),
      ),
      [
        isA<DocumentOutlineEntry>().having((e) => e.pageIndex, 'page', 0),
        isA<DocumentOutlineEntry>().having((e) => e.pageIndex, 'page', 1),
      ],
    );
  });
}
