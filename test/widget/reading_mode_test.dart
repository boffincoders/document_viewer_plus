import 'dart:async';
import 'dart:typed_data';

import 'package:document_viewer_plus/document_viewer_plus.dart';
import 'package:document_viewer_plus/src/controllers/document_controller.dart'
    show controllerDocument;
import 'package:document_viewer_plus/src/rendering/doc/doc_adapter.dart';
import 'package:document_viewer_plus/src/rendering/docx/docx_page_adapter.dart';
import 'package:document_viewer_plus/src/rendering/docx/docx_reading_view.dart';
import 'package:document_viewer_plus/src/rendering/pptx/pptx_shape_view.dart';
import 'package:document_viewer_plus/src/rendering/renderer_adapter.dart';
import 'package:document_viewer_plus/src/rendering/rendering_engine.dart';
import 'package:document_viewer_plus/src/rendering/source_loader.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers.dart';

/// How long a document may take to open.
const Duration _openLimit = Duration(seconds: 30);
const Duration _step = Duration(milliseconds: 20);

/// The size of a phone.
const Size _phone = Size(360, 640);

/// A document of [pages] pages with a heading and [lines] paragraphs each.
Uint8List _long({int pages = 6, int lines = 12}) => wordFile(
  [
    for (var page = 1; page <= pages; page++) ...[
      wordParagraph(
        'Chapter $page',
        '<w:outlineLvl w:val="0"/>'
            '${page > 1 ? '<w:pageBreakBefore/>' : ''}',
      ),
      for (var line = 1; line <= lines; line++)
        wordParagraph('Line $page.$line is here. ' * 4),
      wordParagraph('Middle $page', '<w:outlineLvl w:val="1"/>'),
    ],
  ].join(),
);

Finder get _column => find.byType(CustomScrollView);

Future<void> _until(WidgetTester tester, bool Function() done) async {
  final clock = Stopwatch()..start();
  while (!done()) {
    if (clock.elapsed > _openLimit) {
      fail('Nothing was shown');
    }
    // Files are read outside the test's own clock.
    await tester.runAsync(() => Future<void>.delayed(_step));
    await tester.pump(_step);
  }
  await tester.pump();
  await tester.pump();
}

Future<void> _show(
  WidgetTester tester,
  Uint8List bytes, {
  DocumentController? controller,
  bool? readingMode = true,
  DocumentPosition? initialPosition,
  DocumentToolbarOptions? toolbar,
  DocumentPageOverlayBuilder? pageOverlayBuilder,
  double textScale = 1,
  String name = 'file.docx',
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: MediaQuery.withClampedTextScaling(
        minScaleFactor: textScale,
        maxScaleFactor: textScale,
        child: Scaffold(
          body: DocumentViewer.bytes(
            bytes: bytes,
            name: name,
            controller: controller,
            readingMode: readingMode,
            initialPosition: initialPosition,
            toolbar: toolbar,
            pageOverlayBuilder: pageOverlayBuilder,
          ),
        ),
      ),
    ),
  );
}

Future<void> _shown(WidgetTester tester) =>
    _until(tester, () => _column.evaluate().isNotEmpty);

/// Where the shape with [text] is on the screen, or null.
Rect? _rectOf(WidgetTester tester, String text) {
  final found = find.byWidgetPredicate(
    (widget) => widget is PptxShapeView && widget.shape.text.startsWith(text),
  );
  if (found.evaluate().isEmpty) {
    return null;
  }
  final box = found.evaluate().first.findRenderObject()! as RenderBox;
  return MatrixUtils.transformRect(
    box.getTransformTo(null),
    Offset.zero & box.size,
  );
}

double _topOf(WidgetTester tester, String text) => _rectOf(tester, text)!.top;

void _usePhone(WidgetTester tester, [Size size = _phone]) {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.reset);
}

DocumentController _controller() {
  final controller = DocumentController();
  addTearDown(controller.dispose);
  return controller;
}

class _BrokenAdapter extends DocxPageAdapter {
  const _BrokenAdapter();

  @override
  Future<OpenedDocument> open(
    LoadedDocument document, {
    String? password,
  }) async => _Broken(
    await super.open(document, password: password) as DocxPagesDocument,
  );
}

/// A document that opens but cannot be shown in reading mode.
class _Broken extends DocxPagesDocument {
  _Broken(DocxPagesDocument document) : super(document.file, document.content);

  @override
  Future<ReadingDocument> reading() async => throw StateError('broken');
}

void main() {
  setUp(() {
    RenderingEngine.instance = testEngine(
      adapters: const [DocxPageAdapter(), DocRendererAdapter()],
      config: const DocumentRendererConfig(diskCacheBytes: 0),
    );
  });
  tearDown(() => RenderingEngine.instance = null);

  testWidgets('shows text that fits the screen, on the same pages', (
    tester,
  ) async {
    _usePhone(tester);
    final controller = _controller();
    await _show(tester, _long(), controller: controller);
    await _shown(tester);
    expect(controller.readingMode, isTrue);
    expect(controller.info!.capabilities.readingMode, isTrue);
    expect(controller.pageCount, 6);
    expect(controller.pageIndex, 0);
    final line = _rectOf(tester, 'Line 1.1')!;
    expect(line.left, 16);
    expect(line.right, closeTo(_phone.width - 16, 0.1));
    // Next pages follow without a gap or a header.
    expect(tester.takeException(), isNull);
  });

  testWidgets('scrolls through all pages and back', (tester) async {
    _usePhone(tester);
    final controller = _controller();
    await _show(tester, _long(), controller: controller);
    await _shown(tester);
    final seen = {controller.pageIndex};
    controller.addListener(() => seen.add(controller.pageIndex));
    for (var i = 0; i < 60 && controller.pageIndex < 5; i++) {
      await tester.drag(_column, const Offset(0, -500));
      await tester.pumpAndSettle();
    }
    expect(seen, {0, 1, 2, 3, 4, 5});
    await controller.goToPage(3);
    await tester.pump();
    for (
      var i = 0;
      i < 60 && (_rectOf(tester, 'Chapter 1')?.top ?? -1) < 0;
      i++
    ) {
      await tester.drag(_column, const Offset(0, 500));
      await tester.pumpAndSettle();
    }
    expect(controller.pageIndex, 0);
    expect(_topOf(tester, 'Chapter 1'), 16);
  });

  testWidgets('goes to a page, and fills the screen at the end', (
    tester,
  ) async {
    _usePhone(tester);
    final controller = _controller();
    await _show(tester, _long(lines: 3), controller: controller);
    await _shown(tester);
    await controller.goToPage(2);
    await tester.pump();
    expect(controller.pageIndex, 2);
    expect(_topOf(tester, 'Chapter 3'), closeTo(0, 0.1));
    await controller.goToPage(5);
    await tester.pump();
    expect(controller.pageIndex, 5);
    final end = _rectOf(tester, 'Middle 6')!;
    expect(end.bottom, closeTo(_phone.height - 16, 0.1));
  });

  testWidgets('zoom changes the text size and keeps the place', (tester) async {
    _usePhone(tester);
    final controller = _controller();
    await _show(tester, _long(), controller: controller);
    await _shown(tester);
    await controller.goToPage(2);
    await tester.pump();
    await tester.drag(_column, const Offset(0, -300));
    await tester.pumpAndSettle();
    final page = controller.pageIndex;
    final before = _rectOf(tester, 'Line 3.')!;
    final top = find.byWidgetPredicate(
      (widget) =>
          widget is PptxShapeView && widget.shape.text.startsWith('Line 3.'),
    );
    final name = tester.widget<PptxShapeView>(top.first).shape.text;
    await controller.zoomIn();
    await controller.zoomIn();
    await tester.pump();
    expect(controller.zoom, closeTo(1.5625, 0.001));
    expect(controller.pageIndex, page);
    final after = _rectOf(tester, name.substring(0, 8))!;
    // The same width holds larger text on more lines.
    expect(after.width, closeTo(before.width, 0.1));
    expect(after.height, greaterThan(before.height));
    await controller.setZoom(100);
    await tester.pump();
    expect(controller.zoom, docxReadingMaxZoom);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a pinch changes the text size', (tester) async {
    _usePhone(tester);
    final controller = _controller();
    await _show(tester, _long(), controller: controller);
    await _shown(tester);
    final center = tester.getCenter(_column);
    final one = await tester.startGesture(center - const Offset(0, 50));
    final two = await tester.startGesture(center + const Offset(0, 50));
    await one.moveBy(const Offset(0, -50));
    await two.moveBy(const Offset(0, 50));
    await tester.pump();
    expect(controller.zoom, closeTo(2, 0.001));
    await one.up();
    await two.up();
    await tester.pumpAndSettle();
  });

  testWidgets('follows the text size of the system', (tester) async {
    _usePhone(tester);
    await _show(tester, _long());
    await _shown(tester);
    final small = _rectOf(tester, 'Chapter 1')!.height;
    await _show(tester, _long(), textScale: 2);
    await _shown(tester);
    expect(_rectOf(tester, 'Chapter 1')!.height, closeTo(small * 2, 0.5));
  });

  testWidgets('turning the phone keeps the place', (tester) async {
    _usePhone(tester);
    final controller = _controller();
    await _show(tester, _long(), controller: controller);
    await _shown(tester);
    await controller.goToOutline(controller.outline[3].children.single);
    await tester.pump();
    expect(_topOf(tester, 'Middle 4'), closeTo(0, 0.5));
    tester.view.physicalSize = _phone.flipped;
    await tester.pump();
    await tester.pump();
    expect(_topOf(tester, 'Middle 4'), closeTo(0, 0.5));
  });

  testWidgets('goes to the exact place of outline entries and matches', (
    tester,
  ) async {
    _usePhone(tester);
    final controller = _controller();
    await _show(tester, _long(), controller: controller);
    await _shown(tester);
    await controller.goToOutline(controller.outline[1]);
    await tester.pump();
    expect(controller.pageIndex, 1);
    expect(_topOf(tester, 'Chapter 2'), closeTo(0, 0.1));
    // An entry the app made itself still opens its page.
    await controller.goToOutline(
      const DocumentOutlineEntry(title: 'Mine', pageIndex: 4),
    );
    await tester.pump();
    expect(_topOf(tester, 'Chapter 5'), closeTo(0, 0.1));

    unawaited(controller.search('Middle 3'));
    await _until(tester, () => controller.searchMatches.isNotEmpty);
    expect(controller.searchMatches.single.pageIndex, 2);
    expect(controller.pageIndex, 2);
    expect(_topOf(tester, 'Middle 3'), inInclusiveRange(0, _phone.height - 40));
  });

  testWidgets('a link goes to its bookmark', (tester) async {
    _usePhone(tester);
    final controller = _controller();
    final lines = [for (var i = 0; i < 60; i++) wordParagraph('Row $i')].join();
    await _show(
      tester,
      wordFile(
        '<w:p><w:hyperlink w:anchor="there"><w:r><w:t>Jump</w:t></w:r>'
        '</w:hyperlink></w:p>$lines'
        '<w:p><w:bookmarkStart w:id="1" w:name="there"/><w:r><w:t>Target'
        '</w:t></w:r></w:p>$lines',
      ),
      controller: controller,
    );
    await _shown(tester);
    await tester.tapAt(
      _rectOf(tester, 'Jump')!.centerLeft + const Offset(10, 0),
    );
    await tester.pumpAndSettle();
    expect(_topOf(tester, 'Target'), closeTo(0, 0.1));
  });

  testWidgets('switches back and forth at the same place', (tester) async {
    _usePhone(tester);
    final controller = _controller();
    await _show(tester, _long(), controller: controller, readingMode: null);
    await _until(tester, () => find.byType(ListView).evaluate().isNotEmpty);
    expect(controller.readingMode, isFalse);
    await controller.goToPage(3);
    await tester.pump();
    unawaited(controller.search('Chapter'));
    await _until(tester, () => controller.searchMatches.length == 6);
    await controller.goToPage(3);

    unawaited(controller.setReadingMode(true));
    await _shown(tester);
    await _until(tester, () => controller.searchMatches.length == 6);
    expect(controller.pageIndex, 3);
    expect(_topOf(tester, 'Chapter 4'), closeTo(0, 40));

    unawaited(controller.setReadingMode(false));
    await _until(tester, () => _column.evaluate().isEmpty);
    expect(controller.pageIndex, 3);
    expect(controller.readingMode, isFalse);
    expect(find.byType(ListView), findsOneWidget);
    await _until(tester, () => controller.searchMatches.length == 6);
  });

  testWidgets('a quick second tap wins', (tester) async {
    _usePhone(tester);
    final controller = _controller();
    await _show(tester, _long(), controller: controller, readingMode: null);
    // One choice while the document opens, then two at once.
    unawaited(controller.setReadingMode(true));
    await _shown(tester);
    unawaited(controller.setReadingMode(false));
    unawaited(controller.setReadingMode(true));
    unawaited(controller.setReadingMode(false));
    await _until(tester, () => find.byType(ListView).evaluate().isNotEmpty);
    expect(controller.readingMode, isFalse);
    expect(controllerDocument(controller), isNot(isA<ReadingDocument>()));
  });

  testWidgets('the viewer option can change', (tester) async {
    _usePhone(tester);
    final bytes = _long(pages: 2);
    await _show(tester, bytes, readingMode: false);
    await _until(tester, () => find.byType(ListView).evaluate().isNotEmpty);
    await _show(tester, bytes);
    await _shown(tester);
    await _show(tester, bytes, readingMode: null);
    await _until(tester, () => _column.evaluate().isEmpty);
  });

  testWidgets('comes back to a saved position', (tester) async {
    _usePhone(tester);
    final first = _controller();
    await _show(tester, _long(), controller: first);
    await _shown(tester);
    await first.setZoom(1.5);
    await first.goToPage(3);
    await tester.pump();
    await tester.drag(_column, const Offset(0, -250));
    await tester.pumpAndSettle();
    final saved = first.position!;
    final top = _topOf(tester, 'Line 4.3');
    await tester.pumpWidget(const SizedBox());

    final second = _controller();
    await _show(tester, _long(), controller: second, initialPosition: saved);
    await _shown(tester);
    expect(second.zoom, 1.5);
    expect(_topOf(tester, 'Line 4.3'), closeTo(top, 1));
  });

  testWidgets('the toolbar button switches the view', (tester) async {
    _usePhone(tester, const Size(1000, 640));
    const button = DocumentToolbar.readingModeButtonKey;
    await _show(
      tester,
      _long(pages: 2),
      readingMode: null,
      toolbar: const DocumentToolbarOptions(),
    );
    await _until(tester, () => find.byKey(button).evaluate().isNotEmpty);
    expect(find.byKey(DocumentToolbar.layoutKey), findsOneWidget);
    expect(find.byTooltip('Reading view'), findsOneWidget);
    await tester.tap(find.byKey(button));
    await _shown(tester);
    expect(find.byTooltip('Page view'), findsOneWidget);
    expect(find.byKey(DocumentToolbar.layoutKey), findsNothing);
    await tester.tap(find.byKey(button));
    await _until(tester, () => _column.evaluate().isEmpty);

    await _show(
      tester,
      _long(pages: 2),
      readingMode: null,
      toolbar: const DocumentToolbarOptions(showReadingMode: false),
    );
    await tester.pump();
    expect(find.byKey(button), findsNothing);
  });

  testWidgets('a document that cannot be reflowed stays on its pages', (
    tester,
  ) async {
    RenderingEngine.instance = testEngine(
      adapters: const [_BrokenAdapter()],
      config: const DocumentRendererConfig(diskCacheBytes: 0),
    );
    _usePhone(tester, const Size(1000, 640));
    final controller = _controller();
    await _show(
      tester,
      _long(pages: 2),
      controller: controller,
      toolbar: const DocumentToolbarOptions(),
    );
    await _until(tester, () => find.byType(ListView).evaluate().isNotEmpty);
    expect(controller.readingMode, isFalse);
    await tester.tap(find.byKey(DocumentToolbar.readingModeButtonKey));
    await _until(
      tester,
      () => find.textContaining('not available').evaluate().isNotEmpty,
    );
    expect(controller.readingMode, isFalse);
    await expectLater(
      controller.setReadingMode(true),
      throwsA(isA<DocumentException>()),
    );
  });

  testWidgets('overlays cover the text of each page', (tester) async {
    _usePhone(tester);
    final pages = <int, Size>{};
    await _show(
      tester,
      _long(lines: 1),
      pageOverlayBuilder: (context, page) {
        pages[page.pageIndex] = page.size;
        return const SizedBox();
      },
    );
    await _shown(tester);
    expect(pages.keys, containsAll([0, 1]));
    expect(pages[0]!.width, _phone.width);
  });

  testWidgets('shows Word 97-2003 files', (tester) async {
    _usePhone(tester);
    final controller = _controller();
    await _show(
      tester,
      fixtureBytes('formatted.doc'),
      name: 'formatted.doc',
      controller: controller,
    );
    await _shown(tester);
    expect(controller.info!.format, DocumentFormat.doc);
    for (var page = 0; page < controller.pageCount!; page++) {
      await controller.goToPage(page);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
    final opened = controllerDocument(controller)!;
    expect(opened.withPageSize(DocumentPageSize.a4), opened);
  });
}
