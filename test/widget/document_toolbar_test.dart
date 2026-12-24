import 'dart:async';
import 'dart:io';

import 'package:document_viewer_plus/document_viewer_plus.dart';
import 'package:document_viewer_plus/src/rendering/rendering_engine.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' as classic;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import '../helpers.dart';

final _pdf = fixtureBytes('sample.pdf');

/// The menu entry labelled [label], so taps land on the entry itself.
Finder _menuEntry(String label) => find
    .ancestor(
      of: find.text(label),
      matching: find.byWidgetPredicate((widget) => widget is PopupMenuEntry),
    )
    .first;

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

  testWidgets('style sets colors, text styles and size', (tester) async {
    const style = DocumentToolbarStyle(
      backgroundColor: Color(0xFF123456),
      foregroundColor: Color(0xFFFFFFFF),
      iconColor: Color(0xFFFFEE00),
      titleTextStyle: TextStyle(fontSize: 22),
      pageIndicatorTextStyle: TextStyle(fontStyle: FontStyle.italic),
      elevation: 3,
      height: 72,
    );
    await pump(
      tester,
      const DocumentToolbarOptions(title: 'Styled', style: style),
    );
    await tester.pumpAndSettle();
    final bar = tester.widget<Material>(
      find
          .ancestor(of: find.text('Styled'), matching: find.byType(Material))
          .first,
    );
    expect(bar.color, style.backgroundColor);
    expect(bar.elevation, 3);
    final title = tester.widget<Text>(find.text('Styled'));
    expect(title.style!.color, style.foregroundColor);
    expect(title.style!.fontSize, 22);
    final page = tester.widget<Text>(find.text('1 / 3'));
    expect(page.style!.fontStyle, FontStyle.italic);
    expect(page.style!.color, style.foregroundColor);
    expect(
      tester.getSize(find.byKey(DocumentToolbar.zoomInKey)).height,
      lessThanOrEqualTo(72),
    );
    final row = find.ancestor(
      of: find.byKey(DocumentToolbar.zoomInKey),
      matching: find.byType(SizedBox),
    );
    expect(
      tester.widgetList<SizedBox>(row).any((box) => box.height == 72),
      isTrue,
    );
    final icon = tester.widget<RichText>(
      find.descendant(
        of: find.byKey(DocumentToolbar.zoomInKey),
        matching: find.byType(RichText),
      ),
    );
    expect(icon.text.style!.color, style.iconColor);

    await tester.tap(find.byKey(DocumentToolbar.searchButtonKey));
    await tester.pump();
    final field = tester.widget<TextField>(
      find.byKey(DocumentToolbar.searchFieldKey),
    );
    expect(field.style!.color, style.foregroundColor);
    expect(
      style,
      const DocumentToolbarStyle(
        backgroundColor: Color(0xFF123456),
        foregroundColor: Color(0xFFFFFFFF),
        iconColor: Color(0xFFFFEE00),
        titleTextStyle: TextStyle(fontSize: 22),
        pageIndicatorTextStyle: TextStyle(fontStyle: FontStyle.italic),
        elevation: 3,
        height: 72,
      ),
    );
    expect(style.hashCode, isNot(const DocumentToolbarStyle().hashCode));
    expect(
      const DocumentToolbarOptions(style: style),
      isNot(const DocumentToolbarOptions()),
    );
  });

  testWidgets('the rotate button turns documents that can turn', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(2400, 1800);
    addTearDown(tester.view.reset);
    final controller = await pump(tester, const DocumentToolbarOptions());
    await tester.tap(find.byKey(DocumentToolbar.rotateButtonKey));
    await tester.pump();
    expect(controller.rotation, 1);
    await pump(tester, const DocumentToolbarOptions(showRotate: false));
    expect(find.byKey(DocumentToolbar.rotateButtonKey), findsNothing);
  });

  testWidgets('foreground color also colors the icons', (tester) async {
    await pump(
      tester,
      const DocumentToolbarOptions(
        style: DocumentToolbarStyle(foregroundColor: Color(0xFF00AA00)),
      ),
    );
    // Buttons animate from disabled to enabled once the document is ready.
    await tester.pumpAndSettle();
    final icon = tester.widget<RichText>(
      find.descendant(
        of: find.byKey(DocumentToolbar.zoomInKey),
        matching: find.byType(RichText),
      ),
    );
    expect(icon.text.style!.color, const Color(0xFF00AA00));
  });

  testWidgets('layout menu switches the scroll direction', (tester) async {
    final controller = await pump(tester, const DocumentToolbarOptions());
    await tester.pumpAndSettle();
    expect(controller.scrollDirection, Axis.vertical);
    await tester.tap(find.byKey(DocumentToolbar.layoutKey));
    await tester.pumpAndSettle();
    expect(find.text('Scroll vertically'), findsOneWidget);
    // PDF pages keep their own size: no paper sizes.
    expect(find.text('Fit to screen'), findsNothing);
    await tester.tap(_menuEntry('Scroll horizontally'));
    await tester.pumpAndSettle();
    expect(controller.scrollDirection, Axis.horizontal);
    expect(
      adapter.documents.single.viewer!.widget.binding.scrollDirection,
      Axis.horizontal,
    );
    expect(find.byIcon(Icons.view_week_outlined), findsOneWidget);
  });

  testWidgets('layout menu offers paper sizes where the format uses them', (
    tester,
  ) async {
    adapter = FakeAdapter(
      capabilities: const DocumentCapabilities(
        pagination: true,
        zoom: true,
        thumbnails: true,
        anyPageThumbnail: true,
        text: true,
        scrollDirection: Axis.horizontal,
        pageSize: true,
      ),
    );
    RenderingEngine.instance = testEngine(
      adapters: [adapter],
      config: const DocumentRendererConfig(diskCacheBytes: 0),
    );
    final controller = await pump(
      tester,
      const DocumentToolbarOptions(
        pageSizes: [DocumentPageSize.a4, DocumentPageSize(100, 200)],
      ),
    );
    await tester.pumpAndSettle();
    expect(controller.scrollDirection, Axis.horizontal);
    await tester.tap(find.byKey(DocumentToolbar.layoutKey));
    await tester.pumpAndSettle();
    expect(find.text('Fit to screen'), findsOneWidget);
    expect(find.text('100 × 200 pt'), findsOneWidget);
    await tester.tap(_menuEntry('A4'));
    await tester.pumpAndSettle();
    expect(controller.pageSize, DocumentPageSize.a4);
    await tester.tap(find.byKey(DocumentToolbar.layoutKey));
    await tester.pumpAndSettle();
    await tester.tap(_menuEntry('Fit to screen'));
    await tester.pumpAndSettle();
    expect(controller.pageSize, isNull);

    await pump(tester, const DocumentToolbarOptions(showLayout: false));
    expect(find.byKey(DocumentToolbar.layoutKey), findsNothing);
    expect(
      const DocumentToolbarOptions(pageSizes: []),
      isNot(const DocumentToolbarOptions()),
    );
  });

  testWidgets('controls that do not fit move into the More menu', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(360, 640)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var shared = 0;
    final controller = await pump(
      tester,
      DocumentToolbarOptions(
        title: 'Annual report.pdf',
        actions: [
          DocumentToolbarAction(
            icon: Icons.send,
            tooltip: 'Send',
            onPressed: () => shared++,
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    // Search stays; summary, layout and the app action move.
    expect(find.byKey(DocumentToolbar.searchButtonKey), findsOneWidget);
    expect(find.byKey(DocumentToolbar.moreKey), findsOneWidget);
    expect(find.byKey(DocumentToolbar.summaryButtonKey), findsNothing);
    expect(find.byKey(DocumentToolbar.layoutKey), findsNothing);
    expect(find.byTooltip('Send'), findsNothing);
    final title = tester.getSize(find.text('Annual report.pdf'));
    expect(title.width, greaterThan(0));

    await tester.tap(find.byKey(DocumentToolbar.moreKey));
    await tester.pumpAndSettle();
    expect(find.text('Summary'), findsOneWidget);
    expect(find.text('Scroll vertically'), findsOneWidget);
    await tester.tap(_menuEntry('Send'));
    await tester.pumpAndSettle();
    expect(shared, 1);

    await tester.tap(find.byKey(DocumentToolbar.moreKey));
    await tester.pumpAndSettle();
    await tester.tap(_menuEntry('Scroll horizontally'));
    await tester.pumpAndSettle();
    expect(controller.scrollDirection, Axis.horizontal);

    await tester.tap(find.byKey(DocumentToolbar.moreKey));
    await tester.pumpAndSettle();
    await tester.tap(_menuEntry('Summary'));
    await tester.pumpAndSettle();
    // The menu has closed; this is the summary sheet's title.
    expect(find.text('Summary'), findsOneWidget);
  });

  testWidgets('a very narrow toolbar keeps only the More menu', (tester) async {
    tester.view
      ..physicalSize = const Size(200, 640)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = await pump(
      tester,
      const DocumentToolbarOptions(title: 'Report'),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(DocumentToolbar.zoomInKey), findsNothing);
    await tester.tap(find.byKey(DocumentToolbar.moreKey));
    await tester.pumpAndSettle();
    await tester.tap(_menuEntry('Zoom in'));
    await tester.pumpAndSettle();
    expect(adapter.documents.single.viewer!.calls, contains('zoomIn'));
    await tester.tap(find.byKey(DocumentToolbar.moreKey));
    await tester.pumpAndSettle();
    await tester.tap(_menuEntry('Zoom out'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(DocumentToolbar.moreKey));
    await tester.pumpAndSettle();
    await tester.tap(_menuEntry('Search'));
    await tester.pumpAndSettle();
    expect(find.byKey(DocumentToolbar.searchFieldKey), findsOneWidget);
    expect(controller.isReady, isTrue);
  });

  testWidgets('a wide toolbar has no More menu', (tester) async {
    await pump(tester, const DocumentToolbarOptions(title: 'Report'));
    await tester.pumpAndSettle();
    expect(find.byKey(DocumentToolbar.moreKey), findsNothing);
  });

  testWidgets('app actions are shown and run', (tester) async {
    var taps = 0;
    await pump(
      tester,
      DocumentToolbarOptions(
        actions: [
          DocumentToolbarAction(
            icon: Icons.send,
            tooltip: 'Send',
            onPressed: () => taps++,
          ),
          const DocumentToolbarAction(icon: Icons.flag, tooltip: 'Flag'),
        ],
      ),
    );
    expect(find.byTooltip('Send'), findsOneWidget);
    expect(find.byTooltip('Flag'), findsOneWidget);
    await tester.tap(find.byTooltip('Send'));
    expect(taps, 1);
    await tester.tap(find.byTooltip('Flag'));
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
    expect(
      const DocumentToolbarOptions(showOutline: false, showPrint: false),
      isNot(const DocumentToolbarOptions()),
    );
  });

  testWidgets('share and print keep the document open', (tester) async {
    await pump(tester, const DocumentToolbarOptions(title: 'Report.pdf'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(DocumentToolbar.shareButtonKey));
    await tester.pump();
    await tester.tap(find.byKey(DocumentToolbar.printButtonKey));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('1 / 3'), findsOneWidget);
  });

  testWidgets('share and print are disabled while a share is open', (
    tester,
  ) async {
    // share_plus first asks path_provider for a folder to write the file
    // to; holding that reply keeps the share open.
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final reply = Completer<Object?>();
    var calls = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) {
      calls++;
      return reply.future;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    await pump(tester, const DocumentToolbarOptions(title: 'Report.pdf'));
    await tester.pumpAndSettle();

    IconButton button(Key key) => tester.widget<IconButton>(find.byKey(key));

    await tester.tap(find.byKey(DocumentToolbar.shareButtonKey));
    await tester.pump();
    expect(calls, 1);
    expect(button(DocumentToolbar.shareButtonKey).onPressed, isNull);
    expect(button(DocumentToolbar.printButtonKey).onPressed, isNull);

    reply.completeError(PlatformException(code: 'failed'));
    await tester.pumpAndSettle();
    expect(find.text('The document could not be shared.'), findsOneWidget);
    expect(button(DocumentToolbar.shareButtonKey).onPressed, isNotNull);
    expect(button(DocumentToolbar.printButtonKey).onPressed, isNotNull);
  });

  testWidgets('Linux saves a copy, as it has no share sheet', (tester) async {
    final folder = Directory.systemTemp.createTempSync('dvp_downloads_');
    addTearDown(() => folder.deleteSync(recursive: true));
    // Not a fake method channel: a Linux host uses a plugin without one.
    final paths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _FakePaths(folder.path);
    addTearDown(() => PathProviderPlatform.instance = paths);
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    try {
      await pump(tester, const DocumentToolbarOptions(title: 'Report.pdf'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Share'), findsNothing);
      await tester.tap(find.byTooltip('Save a copy'));
      for (var i = 0; i < 50 && find.byType(SnackBar).evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      expect(find.textContaining('Saved to dvp_downloads_'), findsOneWidget);
      expect(folder.listSync(), hasLength(1));
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets(
    'no outline button without bookmarks; share and print are ready',
    (tester) async {
      await pump(tester, const DocumentToolbarOptions(title: 'Report.pdf'));
      await tester.pumpAndSettle();
      // No bookmarks: no outline button at all.
      expect(find.byKey(DocumentToolbar.outlineButtonKey), findsNothing);
      expect(
        tester
            .widget<IconButton>(find.byKey(DocumentToolbar.shareButtonKey))
            .onPressed,
        isNotNull,
      );
      expect(
        tester
            .widget<IconButton>(find.byKey(DocumentToolbar.printButtonKey))
            .onPressed,
        isNotNull,
      );
    },
  );

  testWidgets('the outline sheet jumps to the chosen page', (tester) async {
    adapter = FakeAdapter(
      pageTexts: ['cat one', 'dog', 'cat two cat'],
      outline: const [
        DocumentOutlineEntry(title: 'Start', pageIndex: 0),
        DocumentOutlineEntry(
          title: 'Middle',
          pageIndex: 1,
          children: [DocumentOutlineEntry(title: 'Detail', pageIndex: 2)],
        ),
        DocumentOutlineEntry(title: 'Loose'),
      ],
    );
    RenderingEngine.instance = testEngine(
      adapters: [adapter],
      config: const DocumentRendererConfig(diskCacheBytes: 0),
    );
    final controller = await pump(tester, const DocumentToolbarOptions());
    await tester.pumpAndSettle();
    expect(controller.outline, adapter.outline);
    await tester.tap(find.byKey(DocumentToolbar.outlineButtonKey));
    await tester.pumpAndSettle();
    expect(find.text('Detail'), findsOneWidget);
    expect(find.text('Loose'), findsOneWidget);
    await tester.tap(find.byKey(DocumentToolbar.outlineEntryKey('1.0')));
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 2);
    expect(find.text('Outline'), findsNothing);
  });

  testWidgets('print is disabled for a document that is not a PDF', (
    tester,
  ) async {
    adapter = FakeAdapter(
      pageTexts: ['cat one', 'dog', 'cat two cat'],
      openedFormat: DocumentFormat.docx,
    );
    RenderingEngine.instance = testEngine(
      adapters: [adapter],
      config: const DocumentRendererConfig(diskCacheBytes: 0),
    );
    await pump(tester, const DocumentToolbarOptions());
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<IconButton>(find.byKey(DocumentToolbar.printButtonKey))
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<IconButton>(find.byKey(DocumentToolbar.shareButtonKey))
          .onPressed,
      isNotNull,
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

class _FakePaths extends PathProviderPlatform {
  _FakePaths(this.downloads);

  final String downloads;

  @override
  Future<String?> getDownloadsPath() async => downloads;
}
