import 'dart:typed_data';

import 'package:document_viewer_plus/document_viewer_plus.dart';
import 'package:document_viewer_plus/src/rendering/docx/docx_adapter.dart';
import 'package:document_viewer_plus/src/rendering/docx/docx_page_adapter.dart';
import 'package:document_viewer_plus/src/rendering/rendering_engine.dart';
import 'package:document_viewer_plus/src/rendering/source_loader.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers.dart';

/// How long a document may take to open.
const Duration _openLimit = Duration(seconds: 30);

LoadedBytes _file(String name) => LoadedBytes(
  bytes: fixtureBytes(name),
  format: DocumentFormat.docx,
  cacheKey: name,
);

Future<void> _show(
  WidgetTester tester,
  Uint8List bytes, {
  DocumentController? controller,
  void Function(Uri uri)? onLinkTap,
}) async {
  final source = DocumentSource.bytes(bytes, name: 'file.docx');
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: DocumentViewer(
          source: source,
          controller: controller,
          onLinkTap: onLinkTap,
        ),
      ),
    ),
  );
  // Files are read outside the test's own clock.
  final clock = Stopwatch()..start();
  while (find.byType(ListView).evaluate().isEmpty) {
    if (clock.elapsed > _openLimit) {
      fail('The document was not shown');
    }
    const step = Duration(milliseconds: 20);
    await tester.runAsync(() => Future<void>.delayed(step));
    // The layout pauses with a timer, which needs the test's clock to move.
    await tester.pump(step);
  }
}

void main() {
  setUp(() {
    RenderingEngine.instance = testEngine(
      adapters: const [DocxPageAdapter()],
      config: const DocumentRendererConfig(diskCacheBytes: 0),
    );
  });
  tearDown(() => RenderingEngine.instance = null);

  test('opens with pages, text, search, outline and thumbnails', () async {
    const adapter = DocxPageAdapter();
    expect(adapter.format, DocumentFormat.docx);
    expect(adapter.capabilities, docxCapabilities);
    final opened = await adapter.open(_file('features.docx'));
    expect(opened.info.pageCount, 3);
    expect(opened.withPageSize(DocumentPageSize.a4), opened);
    final text = await opened.extractText();
    for (var page = 0; page < 3; page++) {
      expect(text[page], contains('HARBOR GUIDE'));
      expect(text[page], contains('Page ${page + 1} of 3'));
    }
    expect(text.first, contains('Total: 430'));
    final matches = await opened.search('tides');
    expect(matches.single.pageIndex, 1);
    final outline = await opened.loadOutline();
    expect(
      [for (final entry in outline) entry.title],
      ['Harbor guide', 'Wide chart of tides', 'After the trip'],
    );
    expect(outline.first.children.single.title, 'Before you sail');
    final png = await opened.renderThumbnail(
      pageIndex: 0,
      maxWidth: 200,
      maxHeight: 200,
    );
    expect(png.sublist(1, 4), 'PNG'.codeUnits);
    Matcher fails(DocumentErrorCode code) => throwsA(
      isA<DocumentException>().having((error) => error.code, 'code', code),
    );
    await expectLater(
      opened.renderThumbnail(pageIndex: 3, maxWidth: 9, maxHeight: 9),
      fails(DocumentErrorCode.pageOutOfRange),
    );
    await opened.dispose();
    await expectLater(
      opened.renderThumbnail(pageIndex: 0, maxWidth: 9, maxHeight: 9),
      fails(DocumentErrorCode.renderFailed),
    );
  });

  testWidgets('shows pages, marks matches and goes to them', (tester) async {
    final controller = DocumentController();
    addTearDown(controller.dispose);
    await _show(tester, fixtureBytes('features.docx'), controller: controller);
    expect(controller.pageCount, 3);
    expect(find.text('Harbor guide', findRichText: true), findsOneWidget);
    await tester.runAsync(() => controller.search('log'));
    await tester.pump();
    await tester.pump();
    expect(controller.pageIndex, 2);
    expect(find.text('After the trip', findRichText: true), findsOneWidget);
    await controller.setZoom(2);
    await tester.pump();
    expect(controller.zoom, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('opens links, also those to a bookmark', (tester) async {
    final opened = <Uri>[];
    final controller = DocumentController();
    addTearDown(controller.dispose);
    await _show(
      tester,
      wordFile(
        '<w:p><w:hyperlink r:id="web"><w:r><w:t>Web</w:t></w:r></w:hyperlink>'
        '</w:p><w:p><w:hyperlink w:anchor="far"><w:r><w:t>Far</w:t></w:r>'
        '</w:hyperlink></w:p><w:p><w:r><w:br w:type="page"/></w:r></w:p>'
        '<w:p><w:bookmarkStart w:name="far"/><w:r><w:t>Here</w:t></w:r></w:p>',
        links: {'web': 'https://example.com/weather'},
      ),
      controller: controller,
      onLinkTap: opened.add,
    );
    await tester.tapOnText(find.textRange.ofSubstring('Web'));
    expect(opened, [Uri.parse('https://example.com/weather')]);
    await tester.tapOnText(find.textRange.ofSubstring('Far'));
    await tester.pump();
    expect(controller.pageIndex, 1);
  });

  group('the setting', () {
    test('chooses how Word documents are drawn', () {
      final engine = testEngine(adapters: const [DocxRendererAdapter()]);
      expect(
        engine.adapterFor(DocumentFormat.docx),
        isA<DocxRendererAdapter>(),
      );
      engine.config = const DocumentRendererConfig(docxWithoutWebView: true);
      expect(engine.adapterFor(DocumentFormat.docx), isA<DocxPageAdapter>());
      expect(
        const DocumentRendererConfig(docxWithoutWebView: true),
        isNot(const DocumentRendererConfig()),
      );
    });

    test('makes thumbnails of its own', () async {
      final engine = testEngine(
        adapters: const [DocxPageAdapter()],
        config: const DocumentRendererConfig(diskCacheBytes: 0),
      );
      final source = DocumentSource.bytes(
        fixtureBytes('sample.docx'),
        name: 'sample.docx',
      );
      Future<void> make() =>
          engine.thumbnail(source, maxWidth: 40, maxHeight: 40);
      await make();
      await make();
      expect(engine.memoryCache.length, 1);
      engine.config = const DocumentRendererConfig(
        diskCacheBytes: 0,
        docxWithoutWebView: true,
      );
      await make();
      expect(engine.memoryCache.length, 2);
    });
  });
}
