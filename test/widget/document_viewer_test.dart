import 'dart:async';
import 'dart:typed_data';

import 'package:document_viewer_plus/document_viewer_plus.dart';
import 'package:document_viewer_plus/src/rendering/rendering_engine.dart';
import 'package:document_viewer_plus/src/widgets/highlight_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' as material_ui;

import '../helpers.dart';

// Byte sources and a fake adapter keep everything in microtasks, so the
// fake-async test zone needs no real I/O.
final Uint8List _pdf = fixtureBytes('sample.pdf');

Widget _host(Widget child) => MaterialApp(home: Scaffold(body: child));

void main() {
  late FakeAdapter adapter;

  setUp(() {
    adapter = FakeAdapter();
    RenderingEngine.instance = testEngine(
      adapters: [adapter],
      config: const DocumentRendererConfig(diskCacheBytes: 0),
    );
  });
  tearDown(() => RenderingEngine.instance = null);

  testWidgets('a dark theme turns PDF dark mode on', (tester) async {
    Future<void> pump(Widget app) async {
      await tester.pumpWidget(app);
      await tester.pump();
    }

    bool darkMode() =>
        tester.widget<FakeViewer>(find.byType(FakeViewer)).binding.darkMode;

    await pump(
      material_ui.MaterialApp(
        theme: material_ui.ThemeData(brightness: Brightness.dark),
        home: material_ui.Scaffold(body: DocumentViewer.bytes(bytes: _pdf)),
      ),
    );
    expect(darkMode(), isTrue);

    await pump(_host(DocumentViewer.bytes(bytes: _pdf)));
    expect(darkMode(), isFalse);

    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    await pump(_host(DocumentViewer.bytes(bytes: _pdf)));
    expect(darkMode(), isTrue);
  });

  testWidgets('darkMode overrides the theme', (tester) async {
    bool darkMode() =>
        tester.widget<FakeViewer>(find.byType(FakeViewer)).binding.darkMode;

    await tester.pumpWidget(
      material_ui.MaterialApp(
        theme: material_ui.ThemeData(brightness: Brightness.dark),
        home: material_ui.Scaffold(
          body: DocumentViewer.bytes(bytes: _pdf, darkMode: false),
        ),
      ),
    );
    await tester.pump();
    expect(darkMode(), isFalse);

    await tester.pumpWidget(
      _host(DocumentViewer.bytes(bytes: _pdf, darkMode: true)),
    );
    await tester.pump();
    expect(darkMode(), isTrue);
  });

  testWidgets('text selection is on unless the viewer turns it off', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(DocumentViewer.bytes(bytes: _pdf, enableTextSelection: false)),
    );
    await tester.pump();
    expect(
      tester
          .widget<FakeViewer>(find.byType(FakeViewer))
          .binding
          .enableTextSelection,
      isFalse,
    );
  });

  testWidgets('shows loading, then the document', (tester) async {
    final controller = DocumentController();
    addTearDown(controller.dispose);
    final states = <DocumentLoadState>[];
    controller.addListener(() => states.add(controller.state));

    await tester.pumpWidget(
      _host(
        DocumentViewer.bytes(
          bytes: _pdf,
          name: 'sample.pdf',
          controller: controller,
          initialPageIndex: 1,
          backgroundColor: Colors.black,
          semanticLabel: 'Sample',
        ),
      ),
    );
    expect(find.byType(DefaultDocumentLoading), findsOneWidget);
    await tester.pump();
    expect(controller.state, DocumentLoadState.ready);
    expect(controller.isReady, isTrue);
    expect(controller.pageCount, 3);
    expect(controller.info!.format, DocumentFormat.pdf);
    expect(controller.pageIndex, 1);
    expect(find.text('viewer page 1'), findsOneWidget);
    expect(states, [DocumentLoadState.loading, DocumentLoadState.ready]);
    final semantics = tester.getSemantics(find.byType(DocumentViewer));
    expect(semantics.label, startsWith('Sample'));
    expect(semantics.value, 'Page 2 of 3');
  });

  testWidgets('custom builders and typed errors', (tester) async {
    adapter.openError = const DocumentException(
      DocumentErrorCode.passwordRequired,
      'needs password',
    );
    final controller = DocumentController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _host(
        DocumentViewer.bytes(
          bytes: _pdf,
          controller: controller,
          loadingBuilder: (_) => const Text('custom loading'),
          errorBuilder: (_, error) => Text('custom ${error.code.name}'),
        ),
      ),
    );
    expect(find.text('custom loading'), findsOneWidget);
    await tester.pump();
    expect(controller.state, DocumentLoadState.error);
    expect(controller.error!.code, DocumentErrorCode.passwordRequired);
    expect(find.text('custom passwordRequired'), findsOneWidget);

    // Retrying with a password reaches the adapter.
    adapter.openError = null;
    await controller.reload(password: 'secret');
    await tester.pump();
    expect(controller.isReady, isTrue);
    expect(adapter.documents.last.password, 'secret');
  });

  testWidgets('default error state describes the code', (tester) async {
    await tester.pumpWidget(
      _host(DocumentViewer.bytes(bytes: Uint8List.fromList([1, 2, 3]))),
    );
    await tester.pump();
    expect(find.text('This file type is not supported.'), findsOneWidget);
  });

  testWidgets('controller navigates and zooms the viewer', (tester) async {
    final controller = DocumentController();
    addTearDown(controller.dispose);
    expect(() => controller.goToPage(0), throwsStateError);
    await tester.pumpWidget(
      _host(DocumentViewer.bytes(bytes: _pdf, controller: controller)),
    );
    await tester.pump();
    final viewer = adapter.documents.single.viewer!;

    expect(controller.hasPreviousPage, isFalse);
    await controller.nextPage();
    expect(controller.pageIndex, 1);
    await controller.goToPage(2);
    expect(controller.hasNextPage, isFalse);
    await controller.nextPage(); // no further page: nothing happens
    await controller.previousPage();
    expect(controller.pageIndex, 1);
    expect(() => controller.goToPage(3), throwsRangeError);

    await controller.setZoom(2);
    expect(controller.zoom, 2);
    await controller.zoomIn();
    await controller.zoomOut();
    expect(() => controller.setZoom(0), throwsArgumentError);
    expect(viewer.calls, [
      'goToPage(1)',
      'goToPage(2)',
      'goToPage(1)',
      'setZoom(2.0)',
      'zoomIn',
      'zoomOut',
    ]);

    // User gestures reach the controller.
    viewer
      ..scrollTo(0)
      ..pinchTo(1.5);
    expect(controller.pageIndex, 0);
    expect(controller.zoom, 1.5);
  });

  testWidgets('a page requested before layout is applied on attach', (
    tester,
  ) async {
    final controller = DocumentController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _host(DocumentViewer.bytes(bytes: _pdf, controller: controller)),
    );
    // Ready but not yet built: force the state without a frame.
    await tester.pump(Duration.zero, EnginePhase.build);
    await tester.idle();
    expect(controller.isReady, isTrue);
  });

  testWidgets('changing the source reloads and closes the old document', (
    tester,
  ) async {
    final controller = DocumentController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _host(DocumentViewer.bytes(bytes: _pdf, controller: controller)),
    );
    await tester.pump();
    final first = adapter.documents.single;
    await tester.pumpWidget(
      _host(
        DocumentViewer.bytes(
          bytes: Uint8List.fromList(_pdf),
          controller: controller,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(adapter.documents, hasLength(2));
    expect(first.disposed, isTrue);
    expect(controller.isReady, isTrue);
  });

  testWidgets(
    'a new viewer may reuse a controller another viewer still holds',
    (tester) async {
      // An app that shows a fresh viewer for each picked file, keyed by file,
      // with one controller: the new viewer starts loading while the old one
      // is still mounted and listening.
      final controller = DocumentController();
      addTearDown(controller.dispose);
      Widget page(int file) => _host(
        DocumentViewer.bytes(
          key: ValueKey(file),
          bytes: file == 0 ? _pdf : Uint8List.fromList(_pdf),
          name: 'file$file.pdf',
          controller: controller,
        ),
      );
      await tester.pumpWidget(page(0));
      await tester.pump();
      expect(controller.isReady, isTrue);

      await tester.pumpWidget(page(1));
      expect(tester.takeException(), isNull);
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(controller.isReady, isTrue);
      expect(adapter.documents.first.disposed, isTrue);
    },
  );

  testWidgets('widgets built before the viewer may listen to its controller', (
    tester,
  ) async {
    // A page title that follows the controller, above a viewer that appears
    // once a file is chosen.
    final controller = DocumentController();
    addTearDown(controller.dispose);
    Widget page({required bool open}) => _host(
      Column(
        children: [
          ListenableBuilder(
            listenable: controller,
            builder: (context, _) => Text('state ${controller.state.name}'),
          ),
          if (open)
            Expanded(
              child: DocumentViewer.bytes(bytes: _pdf, controller: controller),
            ),
        ],
      ),
    );
    await tester.pumpWidget(page(open: false));
    expect(find.text('state idle'), findsOneWidget);

    await tester.pumpWidget(page(open: true));
    expect(tester.takeException(), isNull);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('state ready'), findsOneWidget);
  });

  testWidgets('swapping controllers moves the document', (tester) async {
    final a = DocumentController();
    final b = DocumentController();
    addTearDown(a.dispose);
    addTearDown(b.dispose);
    await tester.pumpWidget(
      _host(DocumentViewer.bytes(bytes: _pdf, controller: a)),
    );
    await tester.pump();
    await tester.pumpWidget(
      _host(DocumentViewer.bytes(bytes: _pdf, controller: b)),
    );
    await tester.pump();
    expect(a.state, DocumentLoadState.idle);
    expect(b.isReady, isTrue);

    // Back to an internal controller.
    await tester.pumpWidget(_host(DocumentViewer.bytes(bytes: _pdf)));
    await tester.pump();
    expect(b.state, DocumentLoadState.idle);
    // And to an external one again.
    await tester.pumpWidget(
      _host(DocumentViewer.bytes(bytes: _pdf, controller: a)),
    );
    await tester.pump();
    expect(a.isReady, isTrue);
  });

  testWidgets('disposing the viewer closes the document', (tester) async {
    final controller = DocumentController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _host(DocumentViewer.bytes(bytes: _pdf, controller: controller)),
    );
    await tester.pump();
    await tester.pumpWidget(_host(const SizedBox()));
    await tester.pump();
    expect(adapter.documents.single.disposed, isTrue);
    expect(controller.state, DocumentLoadState.idle);
    expect(controller.info, isNull);
    // Reload without a viewer does nothing.
    await controller.reload();
    expect(controller.state, DocumentLoadState.idle);
  });

  testWidgets('an internal controller is disposed with the viewer', (
    tester,
  ) async {
    await tester.pumpWidget(_host(DocumentViewer.bytes(bytes: _pdf)));
    await tester.pump();
    await tester.pumpWidget(_host(const SizedBox()));
    await tester.pump();
    expect(adapter.documents.single.disposed, isTrue);
  });

  testWidgets('a load finishing after disposal is discarded', (tester) async {
    final controller = DocumentController();
    await tester.pumpWidget(
      _host(DocumentViewer.bytes(bytes: _pdf, controller: controller)),
    );
    controller.dispose();
    await tester.pumpWidget(_host(const SizedBox()));
    await tester.pump();
    await tester.pump();
    expect(adapter.documents.every((d) => d.disposed), isTrue);
    expect(controller.reload, returnsNormally);
  });

  testWidgets('file and network constructors build sources', (tester) async {
    final file = DocumentViewer.file(path: '/a.pdf');
    expect(file.source, const DocumentSource.file('/a.pdf'));
    final network = DocumentViewer.network(
      uri: Uri.parse('https://example.com/a.pdf'),
      headers: const {'A': 'b'},
    );
    expect(network.source, isA<NetworkDocumentSource>());
  });

  group('highlights', () {
    const first = DocumentHighlight(pageIndex: 0, start: 0, end: 4);
    const second = DocumentHighlight(pageIndex: 2, start: 3, end: 8);

    Future<(DocumentController, FakeViewerState)> open(
      WidgetTester tester, {
      List<DocumentHighlight> initialHighlights = const [],
      DocumentHighlightsCallback? onHighlightsChanged,
    }) async {
      final controller = DocumentController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _host(
          DocumentViewer.bytes(
            bytes: _pdf,
            controller: controller,
            initialHighlights: initialHighlights,
            onHighlightsChanged: onHighlightsChanged,
          ),
        ),
      );
      await tester.pumpAndSettle();
      return (controller, adapter.documents.last.viewer!);
    }

    testWidgets('saved ones are shown without reporting them', (tester) async {
      final reports = <List<DocumentHighlight>>[];
      const empty = DocumentHighlight(pageIndex: 0, start: 0, end: 0);
      final (controller, viewer) = await open(
        tester,
        initialHighlights: [first, empty, second],
        onHighlightsChanged: reports.add,
      );
      expect(controller.highlights, [first, second]);
      expect(viewer.highlights, [first, second]);
      expect(reports, isEmpty);

      await controller.reload();
      await tester.pumpAndSettle();
      expect(adapter.documents.last.viewer!.highlights, [first, second]);
      expect(reports, isEmpty);

      controller.removeHighlight(first);
      expect(reports.single, [second]);
      controller
        ..removeHighlight(first)
        ..setHighlights([second]);
      expect(reports, hasLength(1));
    });

    testWidgets('the user highlights the selection in a color', (tester) async {
      final reports = <List<DocumentHighlight>>[];
      final (controller, viewer) = await open(
        tester,
        onHighlightsChanged: reports.add,
      );
      expect(viewer.canHighlight, isTrue);
      viewer
        ..selection = [(0, 5, 9), (1, 0, 3)]
        ..askToHighlight();
      await tester.pumpAndSettle();
      expect(find.byKey(highlightRemoveKey), findsNothing);
      await tester.tap(find.byKey(highlightColorKey(1)));
      await tester.pumpAndSettle();
      final green = DocumentHighlight.defaultColors[1];
      expect(controller.highlights, [
        DocumentHighlight(
          pageIndex: 0,
          start: 5,
          end: 9,
          color: green,
          text: 'marked',
        ),
        DocumentHighlight(
          pageIndex: 1,
          start: 0,
          end: 3,
          color: green,
          text: 'marked',
        ),
      ]);
      expect(reports.single, controller.highlights);
      expect(viewer.highlights, controller.highlights);
      expect(viewer.selection, isEmpty);

      // The same text again changes its color.
      viewer.selection = [(0, 5, 9)];
      await controller.highlightSelection(DocumentHighlight.yellow);
      expect(controller.highlights, hasLength(2));
      expect(controller.highlights.last.color, DocumentHighlight.yellow);

      // Nothing selected, or the sheet closed: nothing changes.
      expect(await controller.highlightSelection(green), isEmpty);
      viewer.askToHighlight();
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(reports, hasLength(2));
    });

    testWidgets('a tapped one changes color or goes away', (tester) async {
      final (controller, viewer) = await open(
        tester,
        initialHighlights: [first, second],
        onHighlightsChanged: (_) {},
      );
      viewer.tapHighlight(first);
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.check), findsOneWidget);
      await tester.tap(find.byKey(highlightColorKey(3)));
      await tester.pumpAndSettle();
      final pink = first.withColor(DocumentHighlight.defaultColors[3]);
      expect(controller.highlights, [pink, second]);

      viewer.tapHighlight(pink);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(highlightRemoveKey));
      await tester.pumpAndSettle();
      expect(controller.highlights, [second]);
    });

    testWidgets('cannot be made when nobody saves them', (tester) async {
      final (controller, viewer) = await open(
        tester,
        initialHighlights: [first],
      );
      expect(viewer.highlights, [first]);
      expect(viewer.canHighlight, isFalse);

      // Another document starts without them.
      await tester.pumpWidget(
        _host(
          DocumentViewer.bytes(
            bytes: fixtureBytes('article.pdf'),
            controller: controller,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(controller.highlights, isEmpty);
    });
  });

  group('rotation', () {
    Future<DocumentController> open(
      WidgetTester tester, {
      DocumentPosition? initialPosition,
      DocumentPositionCallback? onPositionChanged,
    }) async {
      final controller = DocumentController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: DocumentViewer.bytes(
            bytes: fixtureBytes('sample.pdf'),
            controller: controller,
            initialPosition: initialPosition,
            onPositionChanged: onPositionChanged,
          ),
        ),
      );
      await tester.pumpAndSettle();
      return controller;
    }

    testWidgets('turns the pages and tells listeners', (tester) async {
      final positions = <DocumentPosition>[];
      final controller = await open(tester, onPositionChanged: positions.add);
      final viewer = adapter.documents.single.viewer!;
      var notified = 0;
      controller.addListener(() => notified++);
      expect(controller.rotation, 0);
      await controller.rotateClockwise();
      expect(controller.rotation, 1);
      expect(notified, 1);
      await controller.setRotation(5); // The same turn: nothing to do.
      expect(notified, 1);
      await controller.rotateCounterclockwise();
      await controller.rotateCounterclockwise();
      expect(controller.rotation, 3);
      expect(viewer.calls, ['rotate(1)', 'rotate(0)', 'rotate(3)']);
      expect(controller.position!.rotation, 3);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(positions.last.rotation, 3);
    });

    testWidgets('opens a saved position turned, a new document upright', (
      tester,
    ) async {
      final controller = await open(
        tester,
        initialPosition: const DocumentPosition(pageIndex: 1, rotation: 2),
      );
      expect(controller.rotation, 2);
      expect(adapter.documents.single.quarterTurns, 2);
      await controller.goToPosition(const DocumentPosition(pageIndex: 0));
      expect(controller.rotation, 2);
      await controller.goToPosition(
        const DocumentPosition(pageIndex: 0, rotation: 0),
      );
      expect(controller.rotation, 0);

      await controller.setRotation(1);
      await controller.reload();
      await tester.pumpAndSettle();
      expect(controller.rotation, 1);
      expect(adapter.documents.last.quarterTurns, 1);
      await tester.pumpWidget(
        MaterialApp(
          home: DocumentViewer.bytes(
            bytes: fixtureBytes('article.pdf'),
            controller: controller,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(controller.rotation, 0);
    });

    testWidgets('does nothing before the document is ready', (tester) async {
      final controller = DocumentController();
      addTearDown(controller.dispose);
      await controller.rotateClockwise();
      expect(controller.rotation, 0);
    });
  });

  group('search', () {
    Future<(DocumentController, FakeViewerState)> open(
      WidgetTester tester, {
      List<String>? pageTexts,
      int initialPageIndex = 0,
    }) async {
      adapter.pageTexts = pageTexts;
      final controller = DocumentController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _host(
          DocumentViewer.bytes(
            bytes: _pdf,
            controller: controller,
            initialPageIndex: initialPageIndex,
            searchHighlightColor: Colors.green,
            activeSearchHighlightColor: Colors.red,
          ),
        ),
      );
      await tester.pump();
      return (controller, adapter.documents.last.viewer!);
    }

    testWidgets('highlights matches and moves between them', (tester) async {
      final (controller, viewer) = await open(
        tester,
        pageTexts: ['cat one', 'dog', 'cat two cat'],
      );
      expect(controller.searchQuery, isNull);
      expect(viewer.widget.binding.searchHighlightColor, Colors.green);
      expect(viewer.widget.binding.activeSearchHighlightColor, Colors.red);
      final count = await controller.search('cat');
      expect(count, 3);
      expect(controller.searchQuery, 'cat');
      expect(controller.isSearching, isFalse);
      expect(controller.searchMatches, hasLength(3));
      expect(controller.currentMatchIndex, 0);
      expect(viewer.calls, ['showSearchMatches(3, 0)', 'goToMatch(0:0)']);

      viewer.calls.clear();
      await controller.nextMatch();
      await controller.nextMatch();
      expect(controller.currentMatchIndex, 2);
      expect(controller.pageIndex, 2);
      await controller.nextMatch();
      expect(controller.currentMatchIndex, 0, reason: 'wraps forward');
      await controller.previousMatch();
      expect(controller.currentMatchIndex, 2, reason: 'wraps back');
      expect(() => controller.goToMatch(3), throwsRangeError);

      viewer.calls.clear();
      controller.clearSearch();
      expect(controller.searchMatches, isEmpty);
      expect(controller.currentMatchIndex, isNull);
      expect(controller.searchQuery, isNull);
      expect(viewer.calls, ['showSearchMatches(0, null)']);
    });

    testWidgets('starts from the current page', (tester) async {
      final (controller, _) = await open(
        tester,
        pageTexts: ['cat', 'dog', 'cat'],
        initialPageIndex: 1,
      );
      await controller.search('cat');
      expect(controller.currentMatchIndex, 1);

      await controller.goToPage(2);
      adapter.pageTexts = ['cat', 'dog', 'dog'];
      await controller.search('cat');
      expect(controller.currentMatchIndex, 0, reason: 'none after: first');
    });

    testWidgets('no matches and blank queries', (tester) async {
      final (controller, viewer) = await open(tester);
      expect(await controller.search('zebra'), 0);
      expect(controller.searchQuery, 'zebra');
      expect(controller.currentMatchIndex, isNull);
      expect(viewer.calls.last, 'showSearchMatches(0, null)');
      await controller.nextMatch();
      await controller.previousMatch();
      expect(controller.currentMatchIndex, isNull);

      var notified = 0;
      controller.addListener(() => notified++);
      expect(await controller.search('  '), 0);
      expect(controller.searchQuery, isNull);
      expect(notified, 1);
      controller.clearSearch();
      expect(notified, 1, reason: 'nothing to clear');
    });

    testWidgets('a newer search replaces a running one', (tester) async {
      final (controller, _) = await open(tester);
      adapter.textGate = Completer<void>();
      final first = controller.search('Page 1');
      expect(controller.isSearching, isTrue);
      final second = controller.search('Page');
      adapter.textGate!.complete();
      expect(await first, 0);
      expect(await second, 3);
      expect(controller.searchQuery, 'Page');

      adapter.textGate = Completer<void>();
      final cleared = controller.search('Page');
      controller.clearSearch();
      adapter.textGate!.complete();
      expect(await cleared, 0);
      expect(controller.searchMatches, isEmpty);
    });

    testWidgets('errors are reported and reset the search', (tester) async {
      final (controller, _) = await open(tester);
      adapter.textError = const DocumentException(
        DocumentErrorCode.renderFailed,
        'boom',
      );
      await expectLater(
        controller.search('Page'),
        throwsA(isA<DocumentException>()),
      );
      expect(controller.isSearching, isFalse);
      expect(controller.searchMatches, isEmpty);

      // A failure after a newer search started is ignored.
      adapter.textError = null;
      final gate = adapter.textGate = Completer<void>();
      final stale = controller.search('Page');
      adapter.textGate = null;
      expect(await controller.search('Page'), 3);
      adapter.textError = const DocumentException(
        DocumentErrorCode.renderFailed,
        'late',
      );
      gate.complete();
      expect(await stale, 0);
      expect(controller.searchMatches, hasLength(3));
    });

    testWidgets('requires a ready document with text', (tester) async {
      final controller = DocumentController();
      addTearDown(controller.dispose);
      expect(() => controller.search('x'), throwsStateError);

      adapter = FakeAdapter(capabilities: DocumentCapabilities.none);
      RenderingEngine.instance = testEngine(
        adapters: [adapter],
        config: const DocumentRendererConfig(diskCacheBytes: 0),
      );
      await tester.pumpWidget(
        _host(DocumentViewer.bytes(bytes: _pdf, controller: controller)),
      );
      await tester.pump();
      await expectLater(
        controller.search('x'),
        throwsA(
          isA<DocumentException>().having(
            (e) => e.code,
            'code',
            DocumentErrorCode.unsupportedFormat,
          ),
        ),
      );
    });

    testWidgets('matches are re-applied when a viewer attaches', (
      tester,
    ) async {
      final (controller, _) = await open(tester, pageTexts: ['a', 'b', 'a']);
      await controller.search('a');
      await controller.nextMatch();
      // Changing the highlight color rebuilds the binding: a new attach.
      await tester.pumpWidget(
        _host(
          DocumentViewer.bytes(
            bytes: _pdf,
            controller: controller,
            searchHighlightColor: Colors.blue,
          ),
        ),
      );
      final viewer = adapter.documents.last.viewer!;
      expect(
        viewer.calls,
        containsAllInOrder(['showSearchMatches(2, 1)', 'goToMatch(2:0)']),
      );

      // Reloading the document forgets the search.
      await controller.reload();
      await tester.pump();
      expect(controller.searchMatches, isEmpty);
      expect(controller.searchQuery, isNull);
    });
  });

  group('overlays and links', () {
    testWidgets('overlayBuilder draws over the viewer and rebuilds', (
      tester,
    ) async {
      final controller = DocumentController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _host(
          DocumentViewer.bytes(
            bytes: _pdf,
            name: 'sample.pdf',
            controller: controller,
            overlayBuilder: (context, controller) => Text(
              'state ${controller.state.name} '
              'page ${controller.pageIndex + 1}',
            ),
          ),
        ),
      );
      expect(find.text('state loading page 1'), findsOneWidget);
      await tester.pump();
      expect(find.text('state ready page 1'), findsOneWidget);
      adapter.documents.single.viewer!.scrollTo(2);
      await tester.pump();
      expect(find.text('state ready page 3'), findsOneWidget);
    });

    testWidgets('pageOverlayBuilder reaches the adapter and updates', (
      tester,
    ) async {
      Widget viewer(String label) => _host(
        DocumentViewer.bytes(
          bytes: _pdf,
          name: 'sample.pdf',
          pageOverlayBuilder: (context, page) =>
              Text('$label ${page.pageIndex} ${page.size.width.round()}'),
        ),
      );
      await tester.pumpWidget(viewer('stamp'));
      await tester.pump();
      expect(find.text('stamp 0 100'), findsOneWidget);
      final state = adapter.documents.single.viewer!;
      // A new closure keeps the same binding, so the viewer stays attached.
      await tester.pumpWidget(viewer('draft'));
      expect(find.text('draft 0 100'), findsOneWidget);
      expect(identical(adapter.documents.single.viewer, state), isTrue);
      expect(state.calls, isEmpty);
      expect(
        const DocumentPageOverlay(pageIndex: 0, size: Size(1, 2)),
        const DocumentPageOverlay(pageIndex: 0, size: Size(1, 2)),
      );
      expect(
        const DocumentPageOverlay(pageIndex: 1, size: Size(1, 2)).toString(),
        contains('page 1'),
      );
    });

    testWidgets('links reach onLinkTap when openable and enabled', (
      tester,
    ) async {
      final tapped = <Uri>[];
      Widget viewer({required bool enabled}) => _host(
        DocumentViewer.bytes(
          bytes: _pdf,
          name: 'sample.pdf',
          enableLinks: enabled,
          onLinkTap: tapped.add,
        ),
      );
      await tester.pumpWidget(viewer(enabled: true));
      await tester.pump();
      final state = adapter.documents.single.viewer!
        ..tapLink(Uri.parse('https://example.com/'))
        ..tapLink(Uri.parse('javascript:alert(1)'))
        ..tapLink(Uri.parse('file:///etc/hosts'))
        ..tapLink(Uri.parse('tel:+15550100'));
      expect(tapped, [
        Uri.parse('https://example.com/'),
        Uri.parse('tel:+15550100'),
      ]);
      await tester.pumpWidget(viewer(enabled: false));
      state.tapLink(Uri.parse('https://example.com/b'));
      adapter.documents.single.viewer!.tapLink(
        Uri.parse('https://example.com/c'),
      );
      expect(tapped, hasLength(2));
    });

    testWidgets('passes zoom limits to the format viewer', (tester) async {
      Widget viewer(double? max) => _host(
        DocumentViewer.bytes(
          bytes: _pdf,
          name: 'sample.pdf',
          minZoom: 0.5,
          maxZoom: max,
        ),
      );
      await tester.pumpWidget(viewer(2));
      await tester.pump();
      final state = adapter.documents.single.viewer!;
      expect(state.widget.binding.minZoom, 0.5);
      expect(state.widget.binding.maxZoom, 2);
      await tester.pumpWidget(viewer(4));
      expect(adapter.documents.single.viewer!.widget.binding.maxZoom, 4);
      expect(
        () => DocumentViewer.bytes(bytes: _pdf, minZoom: 3, maxZoom: 2),
        throwsAssertionError,
      );
      expect(
        () => DocumentViewer.file(path: 'a.pdf', minZoom: 0),
        throwsAssertionError,
      );
      expect(
        () => DocumentViewer.network(
          uri: Uri.parse('https://example.com/a.pdf'),
          maxZoom: -1,
        ),
        throwsAssertionError,
      );
    });

    testWidgets('scroll direction and page size from the widget and API', (
      tester,
    ) async {
      final controller = DocumentController();
      addTearDown(controller.dispose);
      expect(controller.scrollDirection, Axis.vertical);
      var notified = 0;
      controller.addListener(() => notified++);
      controller.setScrollDirection(Axis.vertical);
      expect(notified, 0);
      await controller.setPageSize(DocumentPageSize.a4);
      expect(controller.pageSize, DocumentPageSize.a4);
      expect(notified, 1);
      await controller.setPageSize(DocumentPageSize.a4);
      expect(notified, 1);

      Widget viewer(Axis? direction, DocumentPageSize? size) => _host(
        DocumentViewer.bytes(
          bytes: _pdf,
          name: 'sample.pdf',
          controller: controller,
          scrollDirection: direction,
          pageSize: size,
        ),
      );
      await tester.pumpWidget(viewer(Axis.horizontal, null));
      await tester.pump();
      // A widget without a page size keeps the controller's.
      expect(controller.pageSize, DocumentPageSize.a4);
      expect(controller.scrollDirection, Axis.horizontal);
      final first = adapter.documents.single.viewer!;
      expect(first.widget.binding.scrollDirection, Axis.horizontal);

      // The user's choice holds until the widget asks for something else.
      controller.setScrollDirection(Axis.vertical);
      await tester.pump();
      expect(
        adapter.documents.single.viewer!.widget.binding.scrollDirection,
        Axis.vertical,
      );
      await tester.pumpWidget(viewer(Axis.horizontal, null));
      expect(controller.scrollDirection, Axis.vertical);

      final before = notified;
      await tester.pumpWidget(viewer(null, DocumentPageSize.letter));
      expect(controller.pageSize, DocumentPageSize.letter);
      // The format's default once the widget stops asking.
      expect(controller.scrollDirection, Axis.vertical);
      await tester.pump();
      expect(notified, greaterThan(before));
      // PDF keeps its own pages.
      expect(controller.pageCount, 3);

      // A new controller gets the widget's layout.
      final other = DocumentController();
      addTearDown(other.dispose);
      await tester.pumpWidget(
        _host(
          DocumentViewer.bytes(
            bytes: _pdf,
            controller: other,
            scrollDirection: Axis.horizontal,
            pageSize: DocumentPageSize.legal,
          ),
        ),
      );
      expect(other.scrollDirection, Axis.horizontal);
      expect(other.pageSize, DocumentPageSize.legal);
    });
  });
}
