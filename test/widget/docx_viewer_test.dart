import 'dart:async';
import 'dart:typed_data';

import 'package:document_viewer_plus/document_viewer_plus.dart';
import 'package:document_viewer_plus/src/platform/docx_surface.dart';
import 'package:document_viewer_plus/src/rendering/docx/docx_adapter.dart';
import 'package:document_viewer_plus/src/rendering/rendering_engine.dart';
import 'package:document_viewer_plus/src/rendering/source_loader.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers.dart';

final Uint8List _docx = fixtureBytes('sample.docx');

Widget _host(Widget child) => MaterialApp(home: Scaffold(body: child));

Matcher _throwsCode(DocumentErrorCode code) =>
    throwsA(isA<DocumentException>().having((e) => e.code, 'code', code));

void main() {
  late List<FakeDocxSurface> surfaces;
  late List<bool> visibility;
  late FakeDocxSurface Function() nextSurface;

  DocxSurface create({required Color background, required bool visible}) {
    visibility.add(visible);
    final surface = nextSurface();
    surfaces.add(surface);
    return surface;
  }

  setUp(() {
    surfaces = [];
    visibility = [];
    nextSurface = FakeDocxSurface.new;
    RenderingEngine.instance = testEngine(
      adapters: [DocxRendererAdapter(createSurface: create)],
      config: const DocumentRendererConfig(diskCacheBytes: 0),
    );
  });
  tearDown(() => RenderingEngine.instance = null);

  group('DocxRendererAdapter', () {
    test('opens bytes and files, with text, search and thumbnails', () async {
      final adapter = DocxRendererAdapter(createSurface: create);
      expect(adapter.format, DocumentFormat.docx);
      expect(adapter.capabilities, docxCapabilities);
      final opened = await adapter.open(
        LoadedBytes(bytes: _docx, format: DocumentFormat.docx, cacheKey: 'k'),
      );
      expect(visibility, [false]);
      expect(opened.info.pageCount, 2);
      expect(opened.info.format, DocumentFormat.docx);
      expect(await opened.extractText(), [
        'First page text.',
        'Second page text.',
      ]);
      // Text is read once and cached.
      await opened.extractText();
      expect(surfaces.single.calls.where((c) => c == 'text'), hasLength(1));
      final matches = await opened.search('page');
      expect(matches.map((m) => m.pageIndex), [0, 1]);
      expect(
        await opened.renderThumbnail(
          pageIndex: 1,
          maxWidth: 100,
          maxHeight: 100,
        ),
        fakePng,
      );
      expect(
        () => opened.renderThumbnail(pageIndex: 2, maxWidth: 1, maxHeight: 1),
        _throwsCode(DocumentErrorCode.pageOutOfRange),
      );
      await opened.dispose();
      await opened.dispose();
      expect(surfaces.single.disposed, isTrue);

      final fromFile = await adapter.open(
        LoadedFile(
          path: fixturePath('sample.docx'),
          format: DocumentFormat.docx,
          cacheKey: 'f',
        ),
      );
      expect(fromFile.info.pageCount, 2);
      await fromFile.dispose();
    });

    test('a failed text read is retried', () async {
      nextSurface = () => FakeDocxSurface(failCalls: {'text'});
      final adapter = DocxRendererAdapter(createSurface: create);
      final opened = await adapter.open(
        LoadedBytes(bytes: _docx, format: DocumentFormat.docx, cacheKey: 'k'),
      );
      await expectLater(
        opened.extractText(),
        _throwsCode(DocumentErrorCode.renderFailed),
      );
      await pumpEventQueue();
      await expectLater(
        opened.extractText(),
        _throwsCode(DocumentErrorCode.renderFailed),
      );
      expect(surfaces.single.calls.where((c) => c == 'text'), hasLength(2));
      await opened.dispose();
    });

    test('rejects archives that are not DOCX before rendering', () async {
      final adapter = DocxRendererAdapter(createSurface: create);
      await expectLater(
        adapter.open(
          LoadedBytes(
            bytes: zipStored([
              ('xl/workbook.xml', [1]),
            ]),
            format: DocumentFormat.docx,
            cacheKey: 'x',
          ),
        ),
        _throwsCode(DocumentErrorCode.invalidFile),
      );
      expect(surfaces, isEmpty);
    });

    test('closes the page when rendering fails', () async {
      nextSurface = () => FakeDocxSurface(failCalls: {'render'});
      final adapter = DocxRendererAdapter(createSurface: create);
      await expectLater(
        adapter.open(
          LoadedBytes(bytes: _docx, format: DocumentFormat.docx, cacheKey: 'k'),
        ),
        _throwsCode(DocumentErrorCode.invalidFile),
      );
      expect(surfaces.single.disposed, isTrue);
    });
  });

  group('DocumentRenderer with DOCX', () {
    test('detects unnamed DOCX bytes', () async {
      // A large first entry pushes the Word part past the detection header.
      final bytes = zipStored([
        ('[Content_Types].xml', List.filled(4096, 0x20)),
        ('word/document.xml', [1]),
      ]);
      final info = await DocumentRenderer.inspect(DocumentSource.bytes(bytes));
      expect(info.format, DocumentFormat.docx);
      expect(info.pageCount, 2);
      expect(DocumentRenderer.isSupported(DocumentFormat.docx), isTrue);
    });
  });

  group('DOCX viewer', () {
    Future<DocumentController> open(
      WidgetTester tester, {
      int initialPageIndex = 0,
      DocumentPageOverlayBuilder? pageOverlayBuilder,
      DocumentLinkHandler? onLinkTap,
      bool enableLinks = true,
      double? minZoom,
      double? maxZoom,
      Axis? scrollDirection,
    }) async {
      final controller = DocumentController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _host(
          DocumentViewer.bytes(
            bytes: _docx,
            name: 'sample.docx',
            controller: controller,
            initialPageIndex: initialPageIndex,
            pageOverlayBuilder: pageOverlayBuilder,
            onLinkTap: onLinkTap,
            enableLinks: enableLinks,
            minZoom: minZoom,
            maxZoom: maxZoom,
            scrollDirection: scrollDirection,
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      return controller;
    }

    FakeDocxSurface viewSurface() => surfaces.last;

    testWidgets('lays pages side by side when horizontal', (tester) async {
      final controller = await open(tester, scrollDirection: Axis.horizontal);
      final surface = viewSurface();
      List<Object?> directions() => [
        for (final r in surface.requests)
          if (r['call'] == 'setDirection') (r['args']! as Map)['horizontal'],
      ];
      expect(directions(), [true]);
      controller.setScrollDirection(Axis.vertical);
      await tester.pump();
      expect(directions(), [true, false]);
      expect(surface.views, 1);
    });

    testWidgets('routes above the viewer get its taps', (tester) async {
      await open(tester);
      final surface = viewSurface();
      expect(surface.interactiveValues.last, isTrue);
      final context = tester.element(
        find.byKey(const ValueKey('fake-docx-view')),
      );
      unawaited(
        showDialog<void>(
          context: context,
          builder: (_) => const Text('dialog'),
        ),
      );
      await tester.pumpAndSettle();
      expect(surface.interactiveValues.last, isFalse);
      Navigator.of(context).pop();
      await tester.pumpAndSettle();
      expect(surface.interactiveValues.last, isTrue);
    });

    testWidgets('keeps zoom within the limits the app sets', (tester) async {
      final controller = await open(tester, minZoom: 0.8, maxZoom: 2);
      final surface = viewSurface();
      final render = surface.requests.firstWhere((r) => r['call'] == 'render');
      // The page fits itself within the limits.
      expect(render['args'], {'minZoom': 0.8, 'maxZoom': 2.0});
      surface.post({'event': 'zoom', 'zoom': 0.8});
      await tester.pump();
      expect(controller.zoom, 0.8);
      await controller.setZoom(100);
      await controller.setZoom(0.1);
      final zooms = [
        for (final r in surface.requests)
          if (r['call'] == 'setZoom') (r['args']! as Map)['zoom'],
      ];
      expect(zooms, [2, 0.8]);
    });

    testWidgets('renders a visible copy and attaches to the controller', (
      tester,
    ) async {
      final controller = await open(tester, initialPageIndex: 1);
      expect(controller.pageCount, 2);
      expect(visibility, [false, true]);
      expect(find.byKey(const ValueKey('fake-docx-view')), findsOneWidget);
      expect(find.byType(DefaultDocumentLoading), findsNothing);
      final surface = viewSurface();
      expect(surface.views, 1);
      expect(surface.calls, containsAllInOrder(['render', 'goToPage']));

      surface
        ..post({'event': 'page', 'index': 1})
        ..post({'event': 'zoom', 'zoom': 0.5});
      await tester.pump();
      expect(controller.pageIndex, 1);
      expect(controller.zoom, 0.5);

      await controller.zoomIn();
      await controller.zoomOut();
      await controller.setZoom(100);
      final zooms = [
        for (final r in surface.requests)
          if (r['call'] == 'setZoom') (r['args']! as Map)['zoom'],
      ];
      expect(zooms, [0.625, 0.4, docxMaxZoom]);

      await controller.goToPage(0);
      expect(surface.calls.last, 'goToPage');

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(surface.disposed, isTrue);
    });

    testWidgets('switches to reading mode, which needs no page', (
      tester,
    ) async {
      final controller = DocumentController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _host(DocumentViewer.bytes(bytes: _docx, controller: controller)),
      );
      Future<void> until(bool Function() done) async {
        for (var i = 0; i < 500 && !done(); i++) {
          // The file is read outside the test's own clock.
          const step = Duration(milliseconds: 20);
          await tester.runAsync(() => Future<void>.delayed(step));
          await tester.pump(step);
        }
        expect(done(), isTrue);
      }

      bool reading() => find.byType(CustomScrollView).evaluate().isNotEmpty;
      await until(() => controller.isReady && surfaces.length == 2);
      unawaited(controller.setReadingMode(true));
      await until(reading);
      expect(surfaces.last.disposed, isTrue);
      expect(surfaces.first.disposed, isFalse);
      unawaited(controller.setReadingMode(false));
      await until(() => !reading());
      expect(surfaces, hasLength(3));
      unawaited(controller.setReadingMode(true));
      await until(reading);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(surfaces.every((surface) => surface.disposed), isTrue);
    });

    testWidgets('search highlights and scrolls to matches', (tester) async {
      final controller = await open(tester);
      final surface = viewSurface();
      await controller.search('page');
      await tester.pump();
      expect(controller.searchMatches, hasLength(2));
      expect(surface.calls, contains('highlight'));
      await controller.nextMatch();
      await tester.pump();
      final goTo = surface.requests.lastWhere((r) => r['call'] == 'goToMatch');
      expect((goTo['args']! as Map)['index'], 1);
    });

    testWidgets('page overlays follow the reported layout', (tester) async {
      await open(
        tester,
        pageOverlayBuilder: (context, page) => page.pageIndex == 0
            ? Text('overlay ${page.size.width.round()}')
            : null,
      );
      final surface = viewSurface();
      expect(surface.calls, contains('trackLayout'));
      surface.post({
        'event': 'layout',
        'pages': [
          {'index': 0, 'left': 0, 'top': 0, 'width': 300, 'height': 400},
          {'index': 1, 'left': 0, 'top': 410, 'width': 300, 'height': 400},
        ],
      });
      await tester.pump();
      expect(find.text('overlay 300'), findsOneWidget);
    });

    testWidgets('openable links go to the handler', (tester) async {
      final tapped = <Uri>[];
      await open(tester, onLinkTap: tapped.add);
      viewSurface()
        ..post({'event': 'link', 'url': 'https://example.com/'})
        ..post({'event': 'link', 'url': 'javascript:alert(1)'})
        ..post({'event': 'link', 'url': 'mailto:team@example.com'});
      await tester.pump();
      expect(tapped, [
        Uri.parse('https://example.com/'),
        Uri.parse('mailto:team@example.com'),
      ]);
    });

    testWidgets('links can be turned off', (tester) async {
      final tapped = <Uri>[];
      await open(tester, onLinkTap: tapped.add, enableLinks: false);
      viewSurface().post({'event': 'link', 'url': 'https://example.com/'});
      await tester.pump();
      expect(tapped, isEmpty);
    });

    testWidgets('shows an error when the visible copy fails', (tester) async {
      var count = 0;
      nextSurface = () => FakeDocxSurface(
        failCalls: count++ == 0 ? const {} : const {'render'},
      );
      await open(tester);
      expect(find.byType(DefaultDocumentError), findsOneWidget);
    });
  });
}
