import 'package:document_viewer_plus/document_viewer_plus.dart';
import 'package:document_viewer_plus/src/rendering/rendering_engine.dart';
import 'package:flutter/material.dart' as classic;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers.dart';

final _pdf = fixtureBytes('sample.pdf');

void main() {
  late FakeAdapter adapter;

  setUp(() {
    adapter = FakeAdapter(pageTexts: ['cat one', 'dog', 'cat two cat']);
    RenderingEngine.instance = testEngine(
      adapters: [adapter],
      config: const DocumentRendererConfig(diskCacheBytes: 0),
    );
  });
  tearDown(() => RenderingEngine.instance = null);

  Future<DocumentController> pump(
    WidgetTester tester,
    DocumentToolbarOptions options, {
    bool classicApp = false,
  }) async {
    final controller = DocumentController();
    addTearDown(controller.dispose);
    final viewer = DocumentViewer.bytes(
      bytes: _pdf,
      controller: controller,
      toolbar: options,
    );
    await tester.pumpWidget(
      classicApp
          ? classic.MaterialApp(home: classic.Scaffold(body: viewer))
          : MaterialApp(home: Scaffold(body: viewer)),
    );
    await tester.pump();
    return controller;
  }

  testWidgets('shows the title, page and every control by default', (
    tester,
  ) async {
    final controller = await pump(
      tester,
      const DocumentToolbarOptions(title: 'Report.pdf'),
    );
    expect(find.text('Report.pdf'), findsOneWidget);
    expect(find.text('1 / 3'), findsOneWidget);
    for (final key in [
      DocumentToolbar.zoomInKey,
      DocumentToolbar.zoomOutKey,
      DocumentToolbar.searchButtonKey,
      DocumentToolbar.summaryButtonKey,
    ]) {
      expect(find.byKey(key), findsOneWidget);
    }
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Semantics && widget.properties.label == 'Report.pdf',
      ),
      findsOneWidget,
    );

    await tester.tap(find.byKey(DocumentToolbar.zoomInKey));
    await tester.tap(find.byKey(DocumentToolbar.zoomOutKey));
    expect(adapter.documents.single.viewer!.calls, ['zoomIn', 'zoomOut']);
    expect(controller.isReady, isTrue);
  });

  testWidgets('app actions are shown and run', (tester) async {
    var taps = 0;
    await pump(
      tester,
      DocumentToolbarOptions(
        actions: [
          DocumentToolbarAction(
            icon: Icons.ios_share,
            tooltip: 'Share',
            onPressed: () => taps++,
          ),
          const DocumentToolbarAction(icon: Icons.print, tooltip: 'Print'),
        ],
      ),
    );
    expect(find.byTooltip('Share'), findsOneWidget);
    expect(find.byTooltip('Print'), findsOneWidget);
    await tester.tap(find.byTooltip('Share'));
    expect(taps, 1);
    await tester.tap(find.byTooltip('Print'));
    await tester.pump();
    expect(taps, 1);
  });

  testWidgets('controls can be turned off', (tester) async {
    await pump(
      tester,
      const DocumentToolbarOptions(
        showZoom: false,
        showSearch: false,
        showSummary: false,
        showPageIndicator: false,
      ),
    );
    expect(find.byKey(DocumentToolbar.zoomInKey), findsNothing);
    expect(find.byKey(DocumentToolbar.searchButtonKey), findsNothing);
    expect(find.byKey(DocumentToolbar.summaryButtonKey), findsNothing);
    expect(find.byKey(DocumentToolbar.pageIndicatorKey), findsNothing);
    expect(find.byTooltip('Back'), findsNothing);
  });

  testWidgets('searches and moves between matches', (tester) async {
    final controller = await pump(tester, const DocumentToolbarOptions());
    await tester.tap(find.byKey(DocumentToolbar.searchButtonKey));
    await tester.pump();
    await tester.enterText(find.byKey(DocumentToolbar.searchFieldKey), 'cat');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    expect(find.text('1 of 3'), findsOneWidget);
    await tester.tap(find.byKey(DocumentToolbar.nextMatchKey));
    await tester.pump();
    expect(find.text('2 of 3'), findsOneWidget);
    await tester.tap(find.byKey(DocumentToolbar.previousMatchKey));
    await tester.pump();
    expect(find.text('1 of 3'), findsOneWidget);

    await tester.enterText(find.byKey(DocumentToolbar.searchFieldKey), 'zz');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    expect(find.text('No matches'), findsOneWidget);

    await tester.tap(find.byKey(DocumentToolbar.searchButtonKey));
    await tester.pump();
    expect(find.byKey(DocumentToolbar.searchFieldKey), findsNothing);
    expect(controller.searchQuery, isNull);
  });

  testWidgets('search failures show a message', (tester) async {
    await pump(tester, const DocumentToolbarOptions());
    adapter.textError = const DocumentException(
      DocumentErrorCode.renderFailed,
      'boom',
    );
    await tester.tap(find.byKey(DocumentToolbar.searchButtonKey));
    await tester.pump();
    await tester.enterText(find.byKey(DocumentToolbar.searchFieldKey), 'cat');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    expect(
      find.text(DefaultDocumentError.describe(DocumentErrorCode.renderFailed)),
      findsOneWidget,
    );
  });

  testWidgets('summary lists sentences and opens their page', (tester) async {
    adapter.pageTexts = [
      'Solar panels turn sunlight into electricity for homes.',
      'Weather.',
      'Batteries store solar electricity for the evening hours.',
    ];
    final controller = await pump(
      tester,
      const DocumentToolbarOptions(summarySentences: 2),
    );
    await tester.tap(find.byKey(DocumentToolbar.summaryButtonKey));
    await tester.pumpAndSettle();
    expect(find.text('Summary'), findsOneWidget);
    expect(find.text('Page 3'), findsOneWidget);
    expect(find.byType(Chip), findsWidgets);
    await tester.tap(find.byKey(DocumentToolbar.summarySentenceKey(1)));
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 2);
  });

  testWidgets('summary reports documents without text', (tester) async {
    adapter.pageTexts = ['', '', ''];
    await pump(tester, const DocumentToolbarOptions());
    await tester.tap(find.byKey(DocumentToolbar.summaryButtonKey));
    await tester.pumpAndSettle();
    expect(
      find.text(DefaultDocumentError.describe(DocumentErrorCode.noText)),
      findsOneWidget,
    );
  });

  testWidgets('works in an app built with package:flutter/material.dart', (
    tester,
  ) async {
    await pump(
      tester,
      const DocumentToolbarOptions(title: 'Classic'),
      classicApp: true,
    );
    expect(tester.takeException(), isNull);
    expect(find.text('Classic'), findsOneWidget);
    await tester.tap(find.byKey(DocumentToolbar.summaryButtonKey));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Summary'), findsOneWidget);
    // Tapping outside the sheet closes it.
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.text('Summary'), findsNothing);
  });

  testWidgets('shows a back button on pushed routes', (tester) async {
    final key = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(navigatorKey: key, home: const SizedBox()),
    );
    unawaitedPush(key, _pdf);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Back'), findsOneWidget);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.byType(DocumentViewer), findsNothing);
  });

  test('options compare by value', () {
    expect(
      const DocumentToolbarOptions(title: 'a'),
      const DocumentToolbarOptions(title: 'a'),
    );
    expect(
      const DocumentToolbarOptions(title: 'a').hashCode,
      const DocumentToolbarOptions(title: 'a').hashCode,
    );
    expect(
      const DocumentToolbarOptions(title: 'a'),
      isNot(const DocumentToolbarOptions(title: 'b')),
    );
    const share = DocumentToolbarAction(icon: Icons.share, tooltip: 'Share');
    expect(
      const DocumentToolbarOptions(actions: [share]),
      const DocumentToolbarOptions(actions: [share]),
    );
    expect(
      const DocumentToolbarOptions(actions: [share]),
      isNot(
        const DocumentToolbarOptions(
          actions: [DocumentToolbarAction(icon: Icons.print, tooltip: 'Print')],
        ),
      ),
    );
  });
}

void unawaitedPush(GlobalKey<NavigatorState> key, List<int> pdf) {
  key.currentState!
      .push(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            body: DocumentViewer.bytes(
              bytes: _pdf,
              toolbar: const DocumentToolbarOptions(title: 'Pushed'),
            ),
          ),
        ),
      )
      .ignore();
}
