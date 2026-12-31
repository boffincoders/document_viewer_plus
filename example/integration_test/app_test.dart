import 'dart:async';

import 'package:document_viewer_plus/document_viewer_plus.dart';
import 'package:document_viewer_plus_example/main.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

/// Pumps frames until [finder] matches, using real time (works on devices).
Future<void> pumpUntil(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 20),
}) async {
  final end = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 100));
    if (finder.evaluate().isNotEmpty) {
      return;
    }
  }
  final shown = find
      .byType(Text)
      .evaluate()
      .map((element) => (element.widget as Text).data)
      .nonNulls
      .toSet();
  fail('Timed out waiting for $finder. Texts on screen: $shown');
}

/// Fills the password field with [password].
///
/// A real keyboard that is open can put the text it knows back after
/// `enterText`, so without the fake one the field is filled directly.
Future<void> typePassword(WidgetTester tester, String password) async {
  final field = find.byKey(const ValueKey('password-field'));
  if (tester.testTextInput.isRegistered) {
    await tester.enterText(field, password);
    return;
  }
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pump(const Duration(milliseconds: 400));
  tester.widget<TextField>(field).controller!.text = password;
  await tester.pump();
}

/// Submits the password field.
///
/// Simulators register a fake keyboard, so the field's action submits.
/// A phone uses the real keyboard, which that fake input must not drive, so
/// the test dismisses focus and taps Unlock.
Future<void> submitPassword(WidgetTester tester) async {
  if (tester.testTextInput.isRegistered) {
    await tester.testTextInput.receiveAction(TextInputAction.done);
    return;
  }
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pump(const Duration(milliseconds: 400));
  final button = find.byKey(const ValueKey('unlock'));
  await tester.ensureVisible(button);
  await tester.tap(button);
}

/// Lets the page-push transition finish, so taps land where buttons rest.
Future<void> settleRoute(WidgetTester tester) =>
    tester.pump(const Duration(seconds: 1));

/// Waits for the gallery, scrolls the tile for [title] into view and opens
/// it.
Future<void> openTile(WidgetTester tester, String title) async {
  await pumpUntil(tester, find.byType(GridView));
  final tile = find.byKey(ValueKey('tile-$title'));
  // Center the tile. A tile that is only partly on screen has its
  // center below the display, and the tap misses.
  await tester.scrollUntilVisible(
    tile,
    200,
    scrollable: find.byType(Scrollable).first,
  );
  // scrollUntilVisible stops when any part of the tile is visible. Center
  // it so the tap hits the tile instead of the area below the screen.
  await Scrollable.ensureVisible(tile.evaluate().single, alignment: 0.5);
  await tester.pump();
  await tester.tap(tile);
}

/// Taps a toolbar control: [button] when it is in the toolbar, else the
/// entry labelled [label] in the "More" menu, where narrow phones put it.
Future<void> useToolbar(
  WidgetTester tester,
  Finder button,
  String label,
) async {
  if (button.evaluate().isNotEmpty) {
    await tester.tap(button);
    return;
  }
  await tester.tap(find.byKey(DocumentToolbar.moreKey));
  await pumpUntil(tester, find.text(label));
  await tester.pump(const Duration(milliseconds: 400));
  await tester.tap(find.text(label).last);
}

/// Taps the toolbar's back button.
Future<void> goBack(WidgetTester tester) => tester.tap(find.byTooltip('Back'));

/// Pumps frames until [test] holds.
Future<void> pumpUntilTrue(
  WidgetTester tester,
  bool Function() test, {
  Duration timeout = const Duration(seconds: 60),
}) async {
  final end = DateTime.now().add(timeout);
  while (!test()) {
    if (DateTime.now().isAfter(end)) {
      fail('Timed out waiting for a condition');
    }
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// A viewer without the example's own controls.
Widget _viewer(
  DocumentSource source,
  DocumentController controller, {
  Key? key,
  DocumentPosition? initialPosition,
  DocumentPositionCallback? onPositionChanged,
  DocumentPageOverlayBuilder? pageOverlayBuilder,
}) => MaterialApp(
  home: Scaffold(
    body: SafeArea(
      child: DocumentViewer(
        key: key,
        source: source,
        controller: controller,
        initialPosition: initialPosition,
        onPositionChanged: onPositionChanged,
        pageOverlayBuilder: pageOverlayBuilder,
      ),
    ),
  ),
);

/// Marks a page for [pageRect].
Widget _pageMark(BuildContext context, DocumentPageOverlay page) =>
    SizedBox.expand(key: ValueKey('page-${page.pageIndex}'));

/// Where the first page of a viewer with [_pageMark] is on screen.
Rect pageRect(WidgetTester tester) => tester.getRect(
  find
      .ancestor(
        of: find.byKey(const ValueKey('page-0')),
        matching: find.byType(RotatedBox),
      )
      .first,
);

/// The word "harvesting" on the first page of article.pdf, as a share of the
/// page.
const Offset harvesting = Offset(0.245, 0.128);

String indicator(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(const ValueKey('page-indicator'))).data!;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    readingPositions.clear();
    readingModes.clear();
    await DocumentRenderer.clearCache();
  });

  testWidgets('gallery renders thumbnails and typed errors', (tester) async {
    await tester.pumpWidget(const DocumentViewerPlusExample());
    // sample.pdf, rotated.pdf and the bytes copy render images. A busy or
    // freshly booted emulator can take tens of seconds for the first render.
    await pumpUntil(
      tester,
      find.byWidgetPredicate((_) => find.byType(Image).evaluate().length >= 3),
      timeout: const Duration(seconds: 90),
    );
    // thumbnailBuilder decorates rendered thumbnails with a format badge.
    expect(find.byKey(const ValueKey('badge-sample.pdf')), findsOneWidget);
    // The colorful samples sit in the first rows, so their thumbnails render
    // with the opening screen. DOCX is slower and may sit just off screen.
    for (final name in ['colorful.pdf', 'colorful.pptx', 'colorful.xlsx']) {
      await pumpUntil(
        tester,
        find.byKey(ValueKey('badge-$name')),
        timeout: const Duration(seconds: 90),
      );
    }
    // The locked and damaged tiles come after the colorful samples, below
    // the fold on shorter phones: scroll each into view first.
    for (final (name, text) in [
      ('encrypted.pdf', 'Locked'),
      ('corrupt.pdf', 'The file is damaged or invalid.'),
    ]) {
      await tester.scrollUntilVisible(
        find.byKey(ValueKey('tile-$name')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await pumpUntil(
        tester,
        find.text(text),
        timeout: const Duration(seconds: 90),
      );
    }
  });

  testWidgets('thumbnails are generated and cached', (tester) async {
    final items = await loadGallery();
    final source = items.first.source;
    final stopwatch = Stopwatch()..start();
    final png = await DocumentRenderer.thumbnail(source: source);
    final first = stopwatch.elapsedMilliseconds;
    stopwatch.reset();
    final cached = await DocumentRenderer.thumbnail(source: source);
    final second = stopwatch.elapsedMilliseconds;
    expect(cached, png);
    expect(png.sublist(0, 4), [137, 80, 78, 71]);
    // Report timings without asserting on them; devices vary.
    debugPrint('first thumbnail ${first}ms, cached ${second}ms');
    final info = await DocumentRenderer.inspect(source);
    expect(info.pageCount, 3);
  });

  testWidgets('viewer navigates pages and zooms', (tester) async {
    await tester.pumpWidget(const DocumentViewerPlusExample());
    await openTile(tester, 'sample.pdf');
    await pumpUntil(tester, find.text('1 / 3'));
    await settleRoute(tester);

    await tester.tap(find.byKey(const ValueKey('next-page')));
    await pumpUntil(tester, find.text('2 / 3'));
    await tester.tap(find.byKey(const ValueKey('next-page')));
    await pumpUntil(tester, find.text('3 / 3'));
    await tester.tap(find.byKey(const ValueKey('previous-page')));
    await pumpUntil(tester, find.text('2 / 3'));

    await useToolbar(tester, find.byTooltip('Zoom in'), 'Zoom in');
    await tester.pump(const Duration(milliseconds: 500));
    await useToolbar(tester, find.byTooltip('Zoom out'), 'Zoom out');
    await tester.pump(const Duration(milliseconds: 500));
    expect(indicator(tester), contains('/ 3'));

    await goBack(tester);
    await pumpUntil(tester, find.text('Documents'));
  });

  testWidgets('encrypted documents ask for a password', (tester) async {
    await tester.pumpWidget(const DocumentViewerPlusExample());
    await openTile(tester, 'encrypted.pdf');
    await pumpUntil(tester, find.byKey(const ValueKey('password-field')));
    await settleRoute(tester);

    await typePassword(tester, 'wrong');
    await submitPassword(tester);
    await pumpUntil(tester, find.text('Wrong password'));

    await typePassword(tester, 'secret');
    await submitPassword(tester);
    await pumpUntil(tester, find.text('1 / 3'));
  });

  testWidgets('PDF pages turn and keep the place', (tester) async {
    final controller = DocumentController();
    addTearDown(controller.dispose);
    final overlays = <int, Size>{};
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SafeArea(
            child: DocumentViewer(
              source: DocumentSource.bytes(
                (await rootBundle.load('assets/documents/article.pdf')).buffer
                    .asUint8List(),
              ),
              controller: controller,
              pageOverlayBuilder: (context, page) {
                overlays[page.pageIndex] = page.size;
                return Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    key: ValueKey('corner-${page.pageIndex}'),
                    width: 10,
                    height: 10,
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
    await pumpUntilTrue(tester, () => controller.zoom != null);
    // Animations need frames, so nothing here waits for one directly.
    unawaited(controller.goToPage(1));
    await pumpUntilTrue(tester, () => controller.pageIndex == 1);
    await tester.pump(const Duration(milliseconds: 500));
    final zoom = controller.zoom!;
    final offset = controller.position!.pageOffset;
    final corner = find.byKey(const ValueKey('corner-1'));
    final page = overlays[1]!;
    for (var turn = 1; turn <= 4; turn++) {
      final turned = controller.rotateClockwise();
      await pumpUntilTrue(tester, () => controller.rotation == turn % 4);
      await tester.pump(const Duration(milliseconds: 500));
      await turned;
      await tester.pump(const Duration(milliseconds: 500));
      if (turn.isEven) {
        expect(controller.pageIndex, 1, reason: 'turn $turn');
      }
      // The builder always sees the upright page.
      final size = overlays[1]!;
      expect(size.width / size.height, closeTo(page.width / page.height, 0.02));
      // Its top left corner turns with the page.
      final box = tester.getRect(
        find.ancestor(of: corner, matching: find.byType(RotatedBox)).first,
      );
      // On a tall phone the pages on their side end inside the view. The last
      // one is current then, as after scrolling, but this one stays in sight.
      final view = tester.getRect(find.byType(DocumentViewer));
      expect(view.overlaps(box), isTrue, reason: 'turn $turn');
      final at = tester.getRect(corner).center;
      final (left, top) = (at.dx < box.center.dx, at.dy < box.center.dy);
      expect(
        (left, top),
        switch (turn % 4) {
          1 => (false, true),
          2 => (false, false),
          3 => (true, false),
          _ => (true, true),
        },
        reason: 'turn $turn',
      );
    }
    expect(controller.zoom, closeTo(zoom, 0.01));
    expect(controller.position!.pageOffset, closeTo(offset, 0.02));

    // Two quick turns count as two.
    unawaited(controller.rotateClockwise());
    unawaited(controller.rotateClockwise());
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(milliseconds: 500));
    expect(controller.rotation, 2);
    expect(controller.pageIndex, 1);

    // Search still finds and shows matches.
    unawaited(controller.setRotation(1));
    unawaited(controller.search('rainwater harvesting'));
    await pumpUntilTrue(tester, () => controller.searchMatches.length == 4);
    unawaited(controller.goToMatch(3));
    await pumpUntilTrue(tester, () => controller.pageIndex == 2);
    expect(controller.rotation, 1);
  });

  testWidgets('PDF search colors the matches of the pages in view', (
    tester,
  ) async {
    const color = Color(0xFF00FF00);
    const activeColor = Color(0xFFFF00FF);
    final controller = DocumentController();
    addTearDown(controller.dispose);
    final picture = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        home: RepaintBoundary(
          key: picture,
          child: DocumentViewer(
            source: DocumentSource.bytes(
              (await rootBundle.load('assets/documents/article.pdf')).buffer
                  .asUint8List(),
            ),
            controller: controller,
            searchHighlightColor: color,
            activeSearchHighlightColor: activeColor,
          ),
        ),
      ),
    );
    await pumpUntilTrue(tester, () => controller.zoom != null);
    Future<bool> shows(Color color) async {
      final boundary =
          picture.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage();
      final data = await image.toByteData();
      image.dispose();
      final wanted = color.toARGB32() & 0xFFFFFF;
      for (var i = 0; i < data!.lengthInBytes; i += 4) {
        if (data.getUint32(i) >> 8 == wanted) {
          return true;
        }
      }
      return false;
    }

    Future<void> waitFor(Color color, {required bool shown}) async {
      for (var i = 0; i < 100; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        if (await shows(color) == shown) {
          return;
        }
      }
      fail('$color is ${shown ? 'missing' : 'still there'}');
    }

    expect(await shows(activeColor), isFalse);
    unawaited(controller.search('rainwater harvesting'));
    await pumpUntilTrue(tester, () => controller.searchMatches.length == 4);
    await waitFor(activeColor, shown: true);
    await waitFor(color, shown: true);
    // The only match on the last page: its color shows that the jump worked.
    // A tall screen may still count the page before it as the current one.
    expect(controller.searchMatches[3].pageIndex, 2);
    unawaited(controller.goToMatch(3));
    await pumpUntilTrue(tester, () => controller.currentMatchIndex == 3);
    await waitFor(activeColor, shown: true);
    controller.clearSearch();
    await waitFor(activeColor, shown: false);
    await waitFor(color, shown: false);
  });

  testWidgets('PDF text can be highlighted, also on turned pages', (
    tester,
  ) async {
    final controller = DocumentController();
    addTearDown(controller.dispose);
    var saved = const <DocumentHighlight>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SafeArea(
            child: DocumentViewer(
              source: DocumentSource.bytes(
                (await rootBundle.load('assets/documents/article.pdf')).buffer
                    .asUint8List(),
              ),
              controller: controller,
              onHighlightsChanged: (highlights) => saved = highlights,
              pageOverlayBuilder: _pageMark,
            ),
          ),
        ),
      ),
    );
    await pumpUntilTrue(tester, () => controller.zoom != null);
    await tester.pump(const Duration(seconds: 1));

    // Exactly on a word: a press beside the text opens a menu, and the next
    // press could choose "Select all" in it.
    var page = pageRect(tester);
    await tester.longPressAt(
      page.topLeft + harvesting.scale(page.width, page.height),
    );
    await pumpUntilTrue(tester, () => controller.selectedText.isNotEmpty);
    final word = controller.selectedText;
    expect(word.trim(), 'harvesting');
    await pumpUntil(tester, find.text('Highlight'));
    await tester.tap(find.text('Highlight'));
    final green = find.byKey(
      const ValueKey('document_viewer_plus.highlight.1'),
    );
    await pumpUntil(tester, green);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(green);
    await pumpUntilTrue(tester, () => saved.isNotEmpty);
    expect(saved.single.text, word);
    expect(saved.single.color, DocumentHighlight.defaultColors[1]);
    await pumpUntilTrue(tester, () => controller.selectedText.isEmpty);

    // Tapping it changes the color, also after a turn to the right.
    const spot = harvesting;
    unawaited(controller.rotateClockwise());
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(seconds: 1));
    page = pageRect(tester);
    await tester.tapAt(
      page.topLeft + Offset((1 - spot.dy) * page.width, spot.dx * page.height),
    );
    final remove = find.byKey(
      const ValueKey('document_viewer_plus.highlight.remove'),
    );
    await pumpUntil(tester, remove);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(
      find.byKey(const ValueKey('document_viewer_plus.highlight.2')),
    );
    await pumpUntilTrue(
      tester,
      () => saved.single.color == DocumentHighlight.defaultColors[2],
    );

    // And removes it.
    unawaited(controller.setRotation(0));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(seconds: 1));
    page = pageRect(tester);
    await tester.tapAt(
      page.topLeft + Offset(spot.dx * page.width, spot.dy * page.height),
    );
    await pumpUntil(tester, remove);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(remove);
    await pumpUntilTrue(tester, () => saved.isEmpty);
    expect(controller.highlights, isEmpty);
  });

  testWidgets('a missing password is always reported as one', (tester) async {
    // Windows keeps PDFium's error where other code can overwrite it, so one
    // attempt proves little.
    const attempts = 2000;
    final items = await loadGallery();
    final locked = items
        .firstWhere((item) => item.title == 'encrypted.pdf')
        .source;
    final answers = <String, int>{};
    for (var i = 0; i < attempts; i++) {
      String answer;
      try {
        await DocumentRenderer.inspect(locked);
        answer = 'opened';
      } on DocumentException catch (error) {
        answer = error.code == DocumentErrorCode.passwordRequired
            ? error.code.name
            : '${error.code.name}: ${error.cause}';
      }
      answers[answer] = (answers[answer] ?? 0) + 1;
    }
    expect(answers, {DocumentErrorCode.passwordRequired.name: attempts});
  });

  testWidgets('damaged documents show an error', (tester) async {
    await tester.pumpWidget(const DocumentViewerPlusExample());
    await openTile(tester, 'corrupt.pdf');
    await pumpUntil(tester, find.byIcon(Icons.error_outline));
  });

  testWidgets('repeated open and close stays stable', (tester) async {
    await tester.pumpWidget(const DocumentViewerPlusExample());
    final tile = find.byKey(const ValueKey('tile-rotated.pdf'));
    await pumpUntil(tester, tile);
    for (var i = 0; i < 5; i++) {
      await tester.tap(tile);
      await pumpUntil(tester, find.text('1 / 1'));
      await settleRoute(tester);
      await goBack(tester);
      await pumpUntil(tester, tile);
      await settleRoute(tester);
    }
  });

  testWidgets('search highlights matches and the summary opens a page', (
    tester,
  ) async {
    await tester.pumpWidget(const DocumentViewerPlusExample());
    await openTile(tester, 'article.pdf');
    await pumpUntil(tester, find.text('1 / 3'));
    await settleRoute(tester);

    await tester.tap(find.byKey(DocumentToolbar.searchButtonKey));
    await pumpUntil(tester, find.byKey(DocumentToolbar.searchFieldKey));
    await tester.enterText(
      find.byKey(DocumentToolbar.searchFieldKey),
      'storage tank',
    );
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await pumpUntil(tester, find.textContaining(RegExp(r'^1 of \d+$')));
    final status = tester
        .widget<Text>(find.byKey(DocumentToolbar.searchStatusKey))
        .data!;
    final total = int.parse(status.split(' of ').last);
    expect(total, greaterThan(1));

    await tester.tap(find.byKey(DocumentToolbar.nextMatchKey));
    await pumpUntil(tester, find.text('2 of $total'));
    await tester.tap(find.byKey(DocumentToolbar.previousMatchKey));
    await tester.tap(find.byKey(DocumentToolbar.previousMatchKey));
    await pumpUntil(tester, find.text('$total of $total'));

    // Submitting closed the text input connection; focus the field again.
    await tester.tap(find.byKey(DocumentToolbar.searchFieldKey));
    await tester.pump();
    await tester.enterText(find.byKey(DocumentToolbar.searchFieldKey), 'zz');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await pumpUntil(tester, find.text('No matches'));
    await tester.tap(find.byKey(DocumentToolbar.searchButtonKey));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(DocumentToolbar.searchFieldKey), findsNothing);

    await useToolbar(
      tester,
      find.byKey(DocumentToolbar.summaryButtonKey),
      'Summary',
    );
    await pumpUntil(tester, find.byKey(DocumentToolbar.summarySentenceKey(0)));
    expect(find.byType(Chip), findsWidgets);
    final last = find.byKey(DocumentToolbar.summarySentenceKey(3));
    await tester.ensureVisible(last);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(last);
    await pumpUntil(tester, find.text('3 / 3'));
  });

  testWidgets('PDF page and viewer overlays', (tester) async {
    await tester.pumpWidget(const DocumentViewerPlusExample());
    await openTile(tester, 'sample.pdf');
    await pumpUntil(tester, find.text('1 / 3'));
    await settleRoute(tester);
    expect(find.byKey(const ValueKey('viewer-overlay')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('overlay-toggle')));
    await pumpUntil(tester, find.byKey(const ValueKey('page-overlay-0')));
    await pumpUntil(tester, find.byKey(const ValueKey('viewer-overlay')));
    expect(find.textContaining('PDF ·'), findsOneWidget);
  });

  testWidgets('DOCX renders thumbnails, page count and text', (tester) async {
    final items = await loadGallery();
    for (final title in ['sample.docx', 'sample.docx (bytes)']) {
      final source = items.firstWhere((item) => item.title == title).source;
      final info = await DocumentRenderer.inspect(source);
      expect(info.format, DocumentFormat.docx, reason: title);
      expect(info.pageCount, 2, reason: title);
      final png = await DocumentRenderer.thumbnail(source: source);
      expect(png.sublist(0, 4), [137, 80, 78, 71], reason: title);
      final text = await DocumentRenderer.extractText(source);
      expect(text.pages.first, contains('Quarterly Field Report'));
      expect(text.pages.last, contains('Second page'));
    }
  });

  testWidgets('DOCX without a WebView: pages, text, search and viewer', (
    tester,
  ) async {
    DocumentRenderer.configure(
      const DocumentRendererConfig(docxWithoutWebView: true),
    );
    addTearDown(
      () => DocumentRenderer.configure(const DocumentRendererConfig()),
    );
    final items = await loadGallery();
    DocumentSource source(String title) =>
        items.firstWhere((item) => item.title == title).source;
    for (final title in ['sample.docx', 'sample.docx (bytes)']) {
      expect(
        (await DocumentRenderer.inspect(source(title))).pageCount,
        2,
        reason: title,
      );
    }
    final report = source('report.docx');
    expect((await DocumentRenderer.inspect(report)).pageCount, 3);
    final text = await DocumentRenderer.extractText(report);
    // The first page has a header of its own, without a page number.
    for (var page = 1; page < 3; page++) {
      expect(text.pages[page], contains('Page ${page + 1} of 3'));
    }
    final png = await DocumentRenderer.thumbnail(source: report, pageIndex: 1);
    expect(png.sublist(0, 4), [137, 80, 78, 71]);

    final controller = DocumentController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(_viewer(report, controller));
    await pumpUntilTrue(tester, () => controller.isReady);
    expect(controller.pageCount, 3);
    expect(controller.outline, isNotEmpty);
    expect(await controller.search('log'), greaterThan(0));
    await controller.goToPage(2);
    await pumpUntilTrue(tester, () => controller.pageIndex == 2);
    await controller.setZoom(1.5);
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.takeException(), isNull);
  });

  testWidgets('DOCX viewer pages, search and overlays', (tester) async {
    await tester.pumpWidget(const DocumentViewerPlusExample());
    await openTile(tester, 'sample.docx');
    await pumpUntil(
      tester,
      find.text('1 / 2'),
      timeout: const Duration(seconds: 60),
    );
    await settleRoute(tester);

    await tester.tap(find.byKey(const ValueKey('next-page')));
    await pumpUntil(tester, find.text('2 / 2'));
    await tester.tap(find.byKey(const ValueKey('previous-page')));
    await pumpUntil(tester, find.text('1 / 2'));

    await tester.tap(find.byKey(DocumentToolbar.searchButtonKey));
    await pumpUntil(tester, find.byKey(DocumentToolbar.searchFieldKey));
    await tester.enterText(find.byKey(DocumentToolbar.searchFieldKey), 'page');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await pumpUntil(tester, find.textContaining(RegExp(r'^1 of \d+$')));
    await tester.tap(find.byKey(DocumentToolbar.searchButtonKey));
    await tester.pump(const Duration(milliseconds: 300));

    await useToolbar(tester, find.byTooltip('Zoom in'), 'Zoom in');
    await tester.pump(const Duration(milliseconds: 500));

    await tester.tap(find.byKey(const ValueKey('overlay-toggle')));
    await pumpUntil(tester, find.byKey(const ValueKey('viewer-overlay')));
    expect(find.textContaining('DOCX ·'), findsOneWidget);
    // On a phone the page is fitted to the screen width: below 100%, even
    // after one zoom step.
    final width = tester.view.physicalSize.width / tester.view.devicePixelRatio;
    if (width < 500) {
      final label = tester.widget<Text>(find.textContaining('DOCX ·')).data!;
      final percent = int.parse(RegExp(r'(\d+)%').firstMatch(label)!.group(1)!);
      expect(percent, lessThan(100), reason: label);
    }
    // The page overlay follows the page on screen. Search may leave a
    // later page under the view on a tall window, so either page qualifies.
    await pumpUntil(
      tester,
      find.byWidgetPredicate((widget) {
        final key = widget.key;
        return key == const ValueKey('page-overlay-0') ||
            key == const ValueKey('page-overlay-1');
      }),
    );

    await goBack(tester);
    // Let the gallery finish its return transition so the tap lands.
    await pumpUntil(tester, find.text('Documents'));
    await settleRoute(tester);
    await openTile(tester, 'sample.docx (bytes)');
    await pumpUntil(
      tester,
      find.text('1 / 2'),
      timeout: const Duration(seconds: 60),
    );
  });

  testWidgets('PPTX, PPT, XLSX, XLS and DOC render pages and text', (
    tester,
  ) async {
    final items = await loadGallery();
    const expected = {
      'sample.pptx': DocumentFormat.pptx,
      'sample.xlsx': DocumentFormat.xlsx,
      'sample.xls': DocumentFormat.xls,
      'sample.doc': DocumentFormat.doc,
    };
    for (final entry in expected.entries) {
      for (final title in [entry.key, '${entry.key} (bytes)']) {
        final source = items.firstWhere((item) => item.title == title).source;
        final info = await DocumentRenderer.inspect(source);
        expect(info.format, entry.value, reason: title);
        expect(info.pageCount, 2, reason: title);
        final png = await DocumentRenderer.thumbnail(source: source);
        expect(png.sublist(0, 4), [137, 80, 78, 71], reason: title);
      }
    }
    final deck = await DocumentRenderer.extractText(
      items.firstWhere((item) => item.title == 'sample.pptx').source,
    );
    expect(deck.pages.first, contains('Rainwater Harvesting'));
    expect(deck.pages.last, contains('storage tank'));
    final book = await DocumentRenderer.extractText(
      items.firstWhere((item) => item.title == 'sample.xlsx').source,
    );
    expect(book.pages.first, contains('240'));
    expect(book.pages.last, contains('filtration'));
    final old = await DocumentRenderer.extractText(
      items.firstWhere((item) => item.title == 'sample.xls').source,
    );
    expect(old.pages.first, contains(r'$240.00'));
    expect(old.pages.last, contains('filtration'));
    final oldDeck = items
        .firstWhere((item) => item.title == 'sample.ppt')
        .source;
    final slides = await DocumentRenderer.inspect(oldDeck);
    expect(slides.format, DocumentFormat.ppt);
    expect(slides.pageCount, 4);
    final slideText = await DocumentRenderer.extractText(oldDeck);
    expect(slideText.pages.first, contains('Rain & wind'));
    expect(slideText.pages[2], contains('Litres'));
    final slide = await DocumentRenderer.thumbnail(
      source: oldDeck,
      pageIndex: 2,
    );
    expect(slide.sublist(0, 4), [137, 80, 78, 71]);
    final doc = await DocumentRenderer.extractText(
      items.firstWhere((item) => item.title == 'sample.doc').source,
    );
    expect(doc.pages.first, contains('Rainwater harvesting'));
    expect(doc.pages.last, contains('Maintenance is simple.'));
    // Formatted Word 97-2003 files show Word's own pages.
    final formatted = items
        .firstWhere((item) => item.title == 'formatted.doc')
        .source;
    final word = await DocumentRenderer.inspect(formatted);
    expect(word.format, DocumentFormat.doc);
    expect(word.pageCount, 3);
    final words = await DocumentRenderer.extractText(formatted);
    expect(words.pages.first, contains('Formatted Word file'));
    expect(words.pages.first, contains('A footnote.'));
    expect(words.pages.last, contains('Landscape section'));
    // Text boxes and shapes, with WMF and EMF pictures among them.
    final drawings = items
        .firstWhere((item) => item.title == 'drawings.doc')
        .source;
    final drawn = await DocumentRenderer.extractText(drawings);
    expect(drawn.pages.single, contains('Rainwater first'));
    expect(drawn.pages.single, contains('Header box'));
    final page = await DocumentRenderer.thumbnail(source: drawings);
    expect(page, isNotEmpty);

    await tester.pumpWidget(const DocumentViewerPlusExample());
    await openTile(tester, 'sample.xlsx');
    await pumpUntil(tester, find.text('Budget'));
    await pumpUntil(tester, find.text('1 / 2'));
    await settleRoute(tester);
    await tester.tap(find.byKey(const ValueKey('next-page')));
    await pumpUntil(tester, find.textContaining('filtration'));
    expect(indicator(tester), '2 / 2');
  });

  testWidgets('Open file shows the picked document', (tester) async {
    var picks = 0;
    Future<PickedDocument?> pick() async {
      picks++;
      if (picks == 1) {
        return null; // The user cancelled.
      }
      final data = await rootBundle.load('assets/documents/formats.xlsx');
      return (
        name: 'picked.xlsx',
        source: DocumentSource.bytes(
          data.buffer.asUint8List(),
          name: 'picked.xlsx',
        ),
      );
    }

    await tester.pumpWidget(DocumentViewerPlusExample(pickDocument: pick));
    await pumpUntil(tester, find.byType(GridView));
    await tester.tap(find.byTooltip('Open file'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Documents'), findsOneWidget);

    await tester.tap(find.byTooltip('Open file'));
    await pumpUntil(tester, find.text('picked.xlsx'));
    await pumpUntil(tester, find.text('€1,234.50'));
    expect(find.text('01/01/17'), findsOneWidget);
    expect(find.text('11:00'), findsOneWidget);
    expect(find.text('10.00%'), findsOneWidget);
    expect(picks, 2);
    await settleRoute(tester);
    // The second sheet sizes its cells and runs long text over empty ones.
    await tester.tap(find.byKey(const ValueKey('next-page')));
    await pumpUntil(tester, find.text('This text runs across the empty cells'));
    expect(find.textContaining('###'), findsOneWidget);
    expect(find.text('Hidden row'), findsNothing);
    await goBack(tester);
    await pumpUntil(tester, find.text('Documents'));
  });

  testWidgets('outline jumps to a PDF bookmark', (tester) async {
    Future<PickedDocument?> pick() async {
      final data = await rootBundle.load('assets/documents/outline.pdf');
      return (
        name: 'outline.pdf',
        source: DocumentSource.bytes(
          data.buffer.asUint8List(),
          name: 'outline.pdf',
        ),
      );
    }

    await tester.pumpWidget(DocumentViewerPlusExample(pickDocument: pick));
    await pumpUntil(tester, find.byType(GridView));
    await tester.tap(find.byTooltip('Open file'));
    await pumpUntil(tester, find.text('1 / 3'));
    await settleRoute(tester);

    // The outline button appears once the outline has loaded; on a narrow
    // screen it sits in the More menu instead.
    final button = find.byKey(DocumentToolbar.outlineButtonKey);
    await tester.pump(const Duration(seconds: 3));
    if (button.evaluate().isNotEmpty) {
      await tester.tap(button);
    } else {
      await tester.tap(find.byKey(DocumentToolbar.moreKey));
      await pumpUntil(tester, find.text('Outline'));
      await tester.pump(const Duration(milliseconds: 400));
      final entry = find
          .ancestor(
            of: find.text('Outline').last,
            matching: find.byWidgetPredicate((w) => w is PopupMenuEntry),
          )
          .first;
      await tester.ensureVisible(entry);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(entry);
    }
    await pumpUntil(tester, find.byKey(DocumentToolbar.outlineEntryKey('1.0')));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Loose'), findsOneWidget);
    await tester.tap(find.byKey(DocumentToolbar.outlineEntryKey('1.0')));
    await pumpUntil(tester, find.text('3 / 3'));
    await goBack(tester);
    await pumpUntil(tester, find.text('Documents'));
  });

  testWidgets('layout menu switches direction and paper size', (tester) async {
    Future<void> choose(String label) async {
      final button = find.byKey(DocumentToolbar.layoutKey);
      await tester.tap(
        button.evaluate().isNotEmpty
            ? button
            : find.byKey(DocumentToolbar.moreKey),
      );
      await pumpUntil(tester, find.text(label));
      await tester.pump(const Duration(milliseconds: 400));
      final entry = find
          .ancestor(
            of: find.text(label).last,
            matching: find.byWidgetPredicate((w) => w is PopupMenuEntry),
          )
          .first;
      await tester.ensureVisible(entry);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(entry);
      await tester.pump(const Duration(milliseconds: 600));
    }

    await tester.pumpWidget(const DocumentViewerPlusExample());
    await openTile(tester, 'sample.pdf');
    await pumpUntil(tester, find.text('1 / 3'));
    await settleRoute(tester);
    await choose('Scroll horizontally');
    await tester.tap(find.byKey(const ValueKey('next-page')));
    await pumpUntil(tester, find.text('2 / 3'));
    await choose('Scroll vertically');
    await tester.pump(const Duration(seconds: 1));
    expect(indicator(tester), '2 / 3');
    await goBack(tester);
    await pumpUntil(tester, find.text('Documents'));

    await openTile(tester, 'sample.xlsx');
    await pumpUntil(tester, find.text('Budget'));
    await settleRoute(tester);
    await choose('A4');
    await pumpUntil(tester, find.text('Budget'));
    expect(indicator(tester), '1 / 2');
    await choose('Scroll vertically');
    await pumpUntil(tester, find.byType(ListView));
    expect(find.byType(PopupMenuItem<VoidCallback>), findsNothing);
    expect(find.text('Budget'), findsOneWidget);
  });

  testWidgets('CSV, text and Markdown render pages and text', (tester) async {
    final items = await loadGallery();
    const expected = {
      'sample.csv': (DocumentFormat.csv, 'Lantern'),
      'sample.txt': (DocumentFormat.txt, ' '),
      'sample.md': (DocumentFormat.markdown, 'Spade'),
    };
    for (final MapEntry(:key, value: (format, words)) in expected.entries) {
      final source = items.firstWhere((item) => item.title == key).source;
      expect((await DocumentRenderer.inspect(source)).format, format);
      final png = await DocumentRenderer.thumbnail(source: source);
      expect(png.sublist(0, 4), [137, 80, 78, 71], reason: key);
      final text = await DocumentRenderer.extractText(source);
      expect(text.pages.join(), contains(words), reason: key);
    }
    await tester.pumpWidget(const DocumentViewerPlusExample());
    await openTile(tester, 'sample.md');
    await pumpUntil(tester, find.text('Spade', findRichText: true));
  });

  testWidgets('DOCX shows fields, sections and headings', (tester) async {
    final items = await loadGallery();
    final source = items
        .firstWhere((item) => item.title == 'features.docx')
        .source;
    final info = await DocumentRenderer.inspect(source);
    expect(info.pageCount, 3);
    final text = await DocumentRenderer.extractText(source);
    expect(text.pages.first, contains('Total: 430'));
    for (var page = 0; page < 3; page++) {
      // Later sections take their header and footer from the first one.
      expect(text.pages[page], contains('HARBOR GUIDE'));
      expect(text.pages[page], contains('Page ${page + 1} of 3'));
    }
    final controller = DocumentController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(_viewer(source, controller));
    await pumpUntilTrue(tester, () => controller.outline.isNotEmpty);
    final titles = [for (final entry in controller.outline) entry.title];
    expect(titles, ['Harbor guide', 'Wide chart of tides', 'After the trip']);
    expect(controller.outline.first.children.single.title, 'Before you sail');
  });

  testWidgets('Word documents have a reading mode', (tester) async {
    await tester.pumpWidget(const DocumentViewerPlusExample());
    await openTile(tester, 'report.docx');
    await pumpUntil(tester, find.text('1 / 3'));
    await settleRoute(tester);
    final button = find.byKey(DocumentToolbar.readingModeButtonKey);
    await useToolbar(tester, button, 'Reading view');
    final column = find.byType(CustomScrollView);
    await pumpUntil(tester, column);
    await pumpUntil(tester, find.text('1 / 3'));

    await tester.tap(find.byKey(const ValueKey('next-page')));
    await pumpUntil(tester, find.text('2 / 3'));
    await tester.drag(column, const Offset(0, -200));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byKey(DocumentToolbar.searchButtonKey));
    await pumpUntil(tester, find.byKey(DocumentToolbar.searchFieldKey));
    await tester.enterText(
      find.byKey(DocumentToolbar.searchFieldKey),
      'Cherries',
    );
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await pumpUntil(tester, find.text('1 of 1'));
    await tester.tap(find.byKey(DocumentToolbar.searchButtonKey));
    await tester.pump(const Duration(milliseconds: 300));

    // It opens again as it was left, and goes back to pages.
    await goBack(tester);
    await pumpUntil(tester, find.text('Documents'));
    await settleRoute(tester);
    await openTile(tester, 'report.docx');
    await pumpUntil(tester, column);
    await settleRoute(tester);
    await useToolbar(tester, button, 'Page view');
    await pumpUntilTrue(tester, () => column.evaluate().isEmpty);

    // Word 97-2003, with every page laid out once.
    final items = await loadGallery();
    final source = items
        .firstWhere((item) => item.title == 'formatted.doc')
        .source;
    final controller = DocumentController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(_viewer(source, controller));
    unawaited(controller.setReadingMode(true));
    await pumpUntil(tester, column);
    for (var page = 0; page < controller.pageCount!; page++) {
      await controller.goToPage(page);
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('a document opens again where it was left', (tester) async {
    final items = await loadGallery();
    for (final name in [
      'article.pdf',
      'features.docx',
      'features.pptx',
      'sample.txt',
    ]) {
      final source = items.firstWhere((item) => item.title == name).source;
      final controller = DocumentController();
      DocumentPosition? left;
      await tester.pumpWidget(
        _viewer(
          source,
          controller,
          key: ValueKey('first $name'),
          onPositionChanged: (position) => left = position,
        ),
      );
      await pumpUntilTrue(tester, () => controller.position != null);
      await tester.pump(const Duration(milliseconds: 500));
      // Not awaited: the move ends only as the frames below are drawn.
      unawaited(controller.goToPage(1));
      // Page 2 can be current before the move ends, so wait for it to settle
      // and for the viewer to report the place.
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(milliseconds: 500));
      await pumpUntilTrue(tester, () => left == controller.position);
      final saved = left!;

      final again = DocumentController();
      await tester.pumpWidget(
        _viewer(
          source,
          again,
          key: ValueKey('second $name'),
          initialPosition: DocumentPosition.fromJson(saved.toJson()),
        ),
      );
      await pumpUntilTrue(tester, () => again.position != null);
      await tester.pump(const Duration(seconds: 1));
      expect(saved.pageIndex, 1, reason: name);
      expect(again.position!.pageIndex, 1, reason: name);
      expect(
        again.position!.pageOffset,
        closeTo(saved.pageOffset, 0.05),
        reason: name,
      );
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
      again.dispose();
    }
  });

  testWidgets('the example apps work', (tester) async {
    Future<void> openApp(String id) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(const DocumentViewerPlusExample());
      await tester.tap(find.byKey(const ValueKey('example-apps')));
      await pumpUntil(tester, find.byKey(ValueKey('app-$id')));
      await settleRoute(tester);
      await tester.tap(find.byKey(ValueKey('app-$id')));
      await settleRoute(tester);
    }

    // Library: the cover shows how far the reader got.
    await openApp('library');
    final cover = find.byKey(const ValueKey('cover-Rainwater at home.pdf'));
    await pumpUntil(tester, cover);
    expect(find.text('Not started'), findsWidgets);
    await tester.tap(cover);
    await pumpUntil(tester, find.text('1 / 3'));
    await settleRoute(tester);
    await goBack(tester);
    await settleRoute(tester);
    await pumpUntil(tester, find.text('Continue on page 1 of 3'));

    // Chat: the attachment opens.
    await openApp('chat');
    final attachment = find.byKey(
      const ValueKey('attachment-Rainwater at home.pdf'),
    );
    await pumpUntil(tester, attachment);
    await pumpUntil(tester, find.text('3 pages'));
    await tester.tap(attachment);
    await pumpUntil(tester, find.text('1 / 3'));

    // Search: a result opens its document with the match highlighted.
    await openApp('search');
    await tester.enterText(find.byKey(const ValueKey('search-all')), 'lettuce');
    final result = find.text('Garden guide.md · page 1');
    await pumpUntil(tester, result, timeout: const Duration(seconds: 60));
    await tester.tap(result.first);
    await pumpUntil(tester, find.byType(DocumentViewer));
    await pumpUntil(tester, find.textContaining('Lettuce', findRichText: true));

    // Review: a note and a stamp can be dragged, styled and deleted.
    await openApp('review');
    await pumpUntil(tester, find.text('1 / 3'));
    await tester.tap(find.text('Add note'));
    await pumpUntil(tester, find.byKey(const ValueKey('note-text')));
    await tester.enterText(
      find.byKey(const ValueKey('note-text')),
      'Check this',
    );
    await settleRoute(tester);
    await tester.tap(find.text('Add'));
    final note = find.byIcon(Icons.push_pin);
    await settleRoute(tester);
    await pumpUntil(tester, note);
    await tester.tap(find.text('Add stamp'));
    // The editor shows the same words, so look only on the page.
    Finder onPage(String text) => find.descendant(
      of: find.byType(DocumentViewer),
      matching: find.text(text),
    );
    final stamp = onPage('APPROVED');
    await pumpUntil(tester, stamp);

    for (final mark in [note, stamp]) {
      final before = tester.getCenter(mark);
      await tester.timedDrag(
        mark,
        const Offset(-40, 80),
        const Duration(milliseconds: 400),
      );
      await settleRoute(tester);
      final moved = tester.getCenter(mark) - before;
      // iOS counts the first step twice when two moves arrive in one frame,
      // and the drag has 24 steps, the longest 3.4 pixels.
      const step = 3.5;
      expect(moved.dx, closeTo(-40, step));
      expect(moved.dy, closeTo(80, step));
    }

    // A tap on the pin opens the note.
    await tester.tap(note);
    await pumpUntil(tester, find.text('Check this'));
    await settleRoute(tester);
    await tester.tap(find.byType(FilterChip));
    await settleRoute(tester);
    expect(note, findsNothing); // The pin is an outline now.
    await tester.tap(find.byType(FilterChip));
    await settleRoute(tester);
    expect(note, findsOneWidget);
    await tester.tapAt(const Offset(100, 120)); // Closes the editor.
    await settleRoute(tester);

    await tester.tap(stamp);
    await settleRoute(tester);
    final height = tester.getSize(stamp).height;
    final slider = tester.getRect(find.byType(Slider));
    await tester.tapAt(slider.centerRight - const Offset(40, 0));
    await tester.tap(find.byTooltip('Red'));
    await tester.tap(find.text('REJECTED'));
    await settleRoute(tester);
    final rejected = onPage('REJECTED');
    expect(tester.getSize(rejected).height, greaterThan(height));
    expect(tester.widget<Text>(rejected).style!.color, const Color(0xFFC62828));
    await tester.tap(find.byTooltip('Delete'));
    await settleRoute(tester);
    expect(find.text('REJECTED'), findsNothing);
    expect(note, findsOneWidget);
  });

  testWidgets('PDF text can be selected', (tester) async {
    final items = await loadGallery();
    final source = items
        .firstWhere((item) => item.title == 'article.pdf')
        .source;
    final controller = DocumentController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _viewer(source, controller, pageOverlayBuilder: _pageMark),
    );
    await pumpUntilTrue(tester, () => controller.position != null);
    await tester.pump(const Duration(seconds: 1));
    final page = pageRect(tester);
    await tester.longPressAt(
      page.topLeft + harvesting.scale(page.width, page.height),
    );
    await pumpUntilTrue(tester, () => controller.selectedText.isNotEmpty);
    expect(controller.selectedText.trim(), 'harvesting');
    expect(await controller.copySelection(), isTrue);
  });
}
