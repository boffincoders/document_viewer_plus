import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' show PointerDeviceKind;

import 'package:document_viewer_plus/document_viewer_plus.dart';
import 'package:document_viewer_plus/src/rendering/doc/doc_adapter.dart';
import 'package:document_viewer_plus/src/rendering/pptx/pptx_adapter.dart';
import 'package:document_viewer_plus/src/rendering/rendering_engine.dart';
import 'package:document_viewer_plus/src/rendering/source_loader.dart';
import 'package:document_viewer_plus/src/rendering/xlsx/xlsx_adapter.dart';
import 'package:document_viewer_plus/src/rendering/xlsx/xlsx_cell_box.dart';
import 'package:document_viewer_plus/src/rendering/xlsx/xlsx_layout.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers.dart';

Widget _host(Widget child) => MaterialApp(home: Scaffold(body: child));

/// Matches a box that is filled with a color other than white.
final _filled = paints
  ..something((method, arguments) {
    if (method != #drawRect) {
      return false;
    }
    final paint = arguments.last as Paint;
    return paint.color != const Color(0xFFFFFFFF);
  });

void main() {
  setUp(() {
    RenderingEngine.instance = testEngine(
      adapters: const [
        PptxRendererAdapter(),
        XlsxRendererAdapter(),
        DocRendererAdapter(),
      ],
      config: const DocumentRendererConfig(diskCacheBytes: 0),
    );
  });
  tearDown(() => RenderingEngine.instance = null);

  testWidgets('thumbnails are PNG images of the requested page', (
    tester,
  ) async {
    final opened = await tester.runAsync(() async {
      final xlsx = await const XlsxRendererAdapter().open(
        LoadedBytes(
          bytes: fixtureBytes('sample.xlsx'),
          format: DocumentFormat.xlsx,
          cacheKey: 'x',
        ),
      );
      final pptx = await const PptxRendererAdapter().open(
        LoadedBytes(
          bytes: fixtureBytes('sample.pptx'),
          format: DocumentFormat.pptx,
          cacheKey: 'p',
        ),
      );
      final doc = await const DocRendererAdapter().open(
        LoadedBytes(
          bytes: fixtureBytes('sample.doc'),
          format: DocumentFormat.doc,
          cacheKey: 'd',
        ),
      );
      final pngs = [
        for (final document in [xlsx, pptx, doc])
          await document.renderThumbnail(
            pageIndex: 1,
            maxWidth: 160,
            maxHeight: 120,
          ),
      ];
      return (xlsx, pptx, doc, pngs);
    });
    final (xlsx, pptx, doc, pngs) = opened!;
    addTearDown(xlsx.dispose);
    addTearDown(pptx.dispose);
    addTearDown(doc.dispose);
    for (final png in pngs) {
      expect(png.sublist(0, 8), [137, 80, 78, 71, 13, 10, 26, 10]);
    }
  });

  testWidgets('XLSX shows sheets, highlights, links and zoom', (tester) async {
    final uris = <Uri>[];
    final controller = DocumentController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _host(
        DocumentViewer.bytes(
          bytes: fixtureBytes('sample.xlsx'),
          name: 'sample.xlsx',
          controller: controller,
          onLinkTap: uris.add,
          pageOverlayBuilder: (context, page) => Align(
            alignment: Alignment.topLeft,
            child: Text('stamp', key: ValueKey('stamp-${page.pageIndex}')),
          ),
        ),
      ),
    );
    await _until(tester, find.text('Budget'));
    await tester.pump();
    expect(controller.info!.format, DocumentFormat.xlsx);
    expect(controller.pageCount, 2);
    expect(controller.zoom, 1);
    expect(find.byKey(const ValueKey('stamp-0')), findsOneWidget);
    expect(find.text('Pump'), findsOneWidget);
    expect(find.text('240'), findsOneWidget);

    // "water" matches the next sheet, which this page view has not built.
    // "t" matches several cells on the visible sheet.
    expect(await controller.search('t'), greaterThan(1));
    await tester.pump();
    expect(find.byKey(const ValueKey('office-hit')), findsWidgets);

    await tester.tap(find.text('Rainwater'));
    await tester.pump();
    expect(uris, [Uri.parse('https://example.com/water')]);
    await tester.tap(find.text('Cost'));
    await tester.pump();
    expect(uris, hasLength(1));

    await controller.goToPage(1);
    await tester.pump();
    await _until(tester, find.textContaining('filtration'));
    expect(controller.pageIndex, 1);
    await controller.zoomIn();
    await tester.pump();
    expect(controller.zoom, closeTo(1.25, 0.001));
  });

  testWidgets('zoom stays within the limits the app sets', (tester) async {
    final controller = DocumentController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _host(
        DocumentViewer.bytes(
          bytes: fixtureBytes('sample.xlsx'),
          name: 'sample.xlsx',
          controller: controller,
          minZoom: 1.5,
          maxZoom: 2,
        ),
      ),
    );
    await _until(tester, find.text('Budget'));
    await tester.pump();
    expect(controller.zoom, 1.5);
    await controller.setZoom(9);
    await tester.pump();
    expect(controller.zoom, 2);
    await controller.setZoom(0.1);
    await tester.pump();
    expect(controller.zoom, 1.5);
  });

  testWidgets('office pages scroll vertically one after another', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(400, 300)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = DocumentController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _host(
        DocumentViewer.bytes(
          bytes: fixtureBytes('sample.doc'),
          name: 'sample.doc',
          controller: controller,
          scrollDirection: Axis.vertical,
          initialPageIndex: 1,
          // Tall pages, so the list scrolls.
          minZoom: 3,
        ),
      ),
    );
    await _until(tester, find.byType(ListView));
    await tester.pump();
    expect(controller.scrollDirection, Axis.vertical);
    expect(find.byType(PageView), findsNothing);
    expect(controller.pageIndex, 1);
    final list = tester.state<ScrollableState>(
      find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(list.position.pixels, greaterThan(0));

    await controller.goToPage(0);
    await tester.pump();
    expect(list.position.pixels, 0);
    expect(controller.pageIndex, 0);

    // Scrolling down to the next page reports it.
    list.position.jumpTo(list.position.maxScrollExtent);
    await tester.pump();
    expect(controller.pageIndex, 1);

    // Zooming keeps the page in view.
    await controller.zoomIn();
    await tester.pump();
    await tester.pump();
    expect(controller.pageIndex, 1);

    // Switching to horizontal brings the same page into the pager.
    controller.setScrollDirection(Axis.horizontal);
    await tester.pump();
    await tester.pump();
    expect(find.byType(PageView), findsOneWidget);
    expect(tester.widget<PageView>(find.byType(PageView)).controller!.page, 1);
    expect(controller.pageIndex, 1);

    controller.setScrollDirection(Axis.vertical);
    await tester.pump();
    await tester.pump();
    expect(find.byType(ListView), findsOneWidget);
    expect(controller.pageIndex, 1);
  });

  testWidgets('XLSX in a vertical list builds cells and finds matches', (
    tester,
  ) async {
    final controller = DocumentController()..setScrollDirection(Axis.vertical);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _host(
        DocumentViewer.bytes(
          bytes: fixtureBytes('sample.xlsx'),
          name: 'sample.xlsx',
          controller: controller,
          pageOverlayBuilder: (context, page) =>
              Text('p${page.pageIndex}', key: ValueKey('p${page.pageIndex}')),
        ),
      ),
    );
    await _until(tester, find.text('Budget'));
    await tester.pump();
    expect(find.byType(ListView), findsOneWidget);
    expect(find.byKey(const ValueKey('p0')), findsOneWidget);
    expect(await controller.search('filtration'), greaterThan(0));
    await tester.pump();
    await tester.pump();
    expect(controller.pageIndex, 1);
    expect(
      find.byWidgetPredicate(
        (widget) => '${widget.key}'.contains('office-current-match'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a paper size lays sheets out on fixed pages', (tester) async {
    final controller = DocumentController();
    addTearDown(controller.dispose);
    Widget viewer(DocumentPageSize? size) => _host(
      DocumentViewer.bytes(
        bytes: fixtureBytes('sample.xlsx'),
        name: 'sample.xlsx',
        controller: controller,
        pageSize: size,
      ),
    );
    const paper = DocumentPageSize(170, 150);
    await tester.pumpWidget(viewer(paper));
    await _until(tester, find.textContaining('Budget'));
    await tester.pump();
    expect(controller.pageSize, paper);
    final pages = controller.pageCount!;
    expect(pages, greaterThan(2));
    expect(find.byType(FittedBox), findsWidgets);

    // Searching, then going back to the screen layout, searches again.
    expect(await controller.search('pump'), 1);
    await controller.goToPage(pages - 1);
    await tester.pump();
    await controller.setPageSize(null);
    await tester.pump();
    await tester.pump();
    expect(controller.pageCount, 2);
    expect(controller.pageIndex, 1);
    expect(controller.searchQuery, 'pump');
    expect(controller.searchMatches, hasLength(1));
    expect(controller.currentMatchIndex, isNull);

    // A new size from the widget replaces the controller's choice.
    // The widget also gets new bytes here, so the document opens again.
    await tester.pumpWidget(viewer(DocumentPageSize.a4));
    await _until(tester, find.textContaining('Budget'));
    expect(controller.pageSize, DocumentPageSize.a4);
    expect(controller.pageCount, 2);
    await tester.pumpWidget(viewer(null));
    await tester.pump();
    expect(controller.pageSize, isNull);
  });

  testWidgets('a paper size lays Word 97-2003 text out on fixed pages', (
    tester,
  ) async {
    final controller = DocumentController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _host(
        DocumentViewer.bytes(
          bytes: fixtureBytes('sample.doc'),
          name: 'sample.doc',
          controller: controller,
          pageSize: DocumentPageSize.a5,
        ),
      ),
    );
    await _until(tester, find.textContaining('Rainwater', findRichText: true));
    await tester.pump();
    expect(controller.pageCount, greaterThanOrEqualTo(2));
    expect(find.byType(FittedBox), findsWidgets);
    expect(await controller.search('tank'), greaterThan(0));
    await tester.pump();
    expect(
      find.byWidgetPredicate(
        (widget) => '${widget.key}'.contains('office-current-match'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('PPTX draws slides and follows a slide link', (tester) async {
    final uris = <Uri>[];
    final controller = DocumentController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _host(
        DocumentViewer.bytes(
          bytes: fixtureBytes('sample.pptx'),
          name: 'sample.pptx',
          controller: controller,
          onLinkTap: uris.add,
        ),
      ),
    );
    await _until(tester, find.text('Rainwater Harvesting'));
    await tester.pump();
    expect(controller.zoom, 1);
    expect(find.text('Grouped note'), findsOneWidget);
    await tester.tap(find.text('Read more'));
    await tester.pump();
    expect(uris, [Uri.parse('https://example.com/water')]);
    await tester.tap(find.text('Do not run'));
    await tester.pump();
    expect(uris, hasLength(1));

    await controller.goToPage(1);
    await tester.pump();
    await _until(tester, find.textContaining('storage tank'));
    await tester.tap(find.text('Back to start'));
    await tester.pump();
    expect(controller.pageIndex, 0);
    expect(find.text('Rainwater Harvesting'), findsOneWidget);
  });

  testWidgets('PPTX draws inherited styles over the background picture', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(DocumentViewer.bytes(bytes: themedPptx(), name: 'themed.pptx')),
    );
    final title = find.text('Deck title\nsecond line');
    await _until(tester, title);
    await tester.pump();
    final text = tester.widget<Text>(title);
    expect(text.textAlign, TextAlign.right);
    final style = text.textSpan?.style;
    expect(style?.fontWeight, FontWeight.w700);
    expect(style?.color, const Color(0xFFABCDEF));
    expect(find.text('Master logo'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (widget) => widget is Image && widget.fit == BoxFit.fill,
      ),
      findsOneWidget,
    );
  });

  testWidgets('XLSX sizes cells, runs long text over and wraps', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = DocumentController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _host(
        DocumentViewer.bytes(
          bytes: fixtureBytes('formats.xlsx'),
          name: 'formats.xlsx',
          controller: controller,
        ),
      ),
    );
    await _until(tester, find.text('Formats'));
    // Numbers sit on the right unless the cell says otherwise.
    final number = tester.widget<Text>(find.text('100.00'));
    expect(number.textAlign, TextAlign.right);

    await controller.goToPage(1);
    await tester.pump();
    final runOver = find.text('This text runs across the empty cells');
    await _until(tester, runOver);
    Size boxOf(Finder text) => tester.getSize(
      find.ancestor(of: text, matching: find.byType(XlsxCellBox)).first,
    );
    // B4 is 35 pixels wide in Excel; its text covers C4 to E4 as well.
    expect(boxOf(runOver).width, greaterThan(xlsxCellWidth * 2));
    final wrapped = find.text('Wrapped text that needs several lines');
    expect(tester.widget<Text>(wrapped).softWrap, isTrue);
    expect(tester.widget<Text>(wrapped).maxLines, isNull);
    expect(boxOf(wrapped).height, greaterThan(xlsxCellHeight * 2));
    // A number too wide for its column shows #, as in Excel.
    expect(find.textContaining('##'), findsOneWidget);
    expect(find.text('123456789'), findsNothing);
    // The hidden row is not drawn.
    expect(find.text('Hidden row'), findsNothing);
    final top = tester.widget<XlsxCellBox>(
      find
          .ancestor(of: find.text('Top'), matching: find.byType(XlsxCellBox))
          .first,
    );
    expect(top.alignment, Alignment.topLeft);
  });

  testWidgets('XLSX draws bold, colored and filled cells', (tester) async {
    await tester.pumpWidget(
      _host(DocumentViewer.bytes(bytes: styledXlsx(), name: 'styled.xlsx')),
    );
    final heading = find.text('Heading');
    await _until(tester, heading);
    final text = tester.widget<Text>(heading);
    expect(text.style?.fontWeight, FontWeight.w700);
    expect(text.style?.fontStyle, FontStyle.italic);
    expect(text.style?.decoration, TextDecoration.underline);
    expect(text.style?.color, const Color(0xFF4F81BD));
    final box = tester.widget<XlsxCellBox>(
      find.ancestor(of: heading, matching: find.byType(XlsxCellBox)).first,
    );
    expect(box.alignment, Alignment.bottomCenter);
    expect(
      find.ancestor(of: heading, matching: find.byType(XlsxCellBox)).first,
      paints..rect(color: const Color(0xFFFFFF00)),
    );
    expect(
      tester.widget<Text>(find.text('2')).style?.fontWeight,
      FontWeight.w400,
    );
  });

  testWidgets('XLSX fills every empty cell in a row, not just the first', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        DocumentViewer.bytes(
          bytes: fixtureBytes('colorful.xlsx'),
          name: 'colorful.xlsx',
        ),
      ),
    );
    await _until(tester, find.text('Coral'));
    // Below the header every cell is empty and filled. Each column must
    // keep its own filled box (a shared "no owner" id used to drop all but
    // the first one in each row).
    final emptyFilledColumns = <double>{};
    for (final positioned in find.byType(Positioned).evaluate()) {
      final widget = positioned.widget as Positioned;
      final child = widget.child;
      if (child is XlsxCellBox &&
          child.child == null &&
          widget.left != null &&
          (_filled as Matcher).matches(positioned.findRenderObject(), {})) {
        emptyFilledColumns.add(widget.left!);
      }
    }
    expect(emptyFilledColumns.length, greaterThanOrEqualTo(4));
  });

  testWidgets('XLSX draws gridlines past the last value of a row', (
    tester,
  ) async {
    final controller = DocumentController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _host(
        DocumentViewer.bytes(
          bytes: fixtureBytes('features.xlsx'),
          name: 'features.xlsx',
          controller: controller,
        ),
      ),
    );
    await _until(tester, find.text('Jan'));
    unawaited(controller.goToPage(1));
    await _until(tester, find.text('Thick box'));
    await tester.pumpAndSettle();
    // Row 2 has no cells at all, between the title and "Thick box" (row 3).
    final title = tester.getRect(
      find.text('Formats, borders and merged cells'),
    );
    final box = tester.getRect(find.text('Thick box'));
    final between = find
        .byWidgetPredicate((w) => w is XlsxCellBox)
        .evaluate()
        .map((e) => tester.getRect(find.byElementPredicate((x) => x == e)))
        .where((r) => r.top > title.bottom && r.bottom < box.top + 1);
    expect({for (final r in between) r.left}.length, greaterThanOrEqualTo(5));
  });

  testWidgets('XLSX keeps turned text inside its cell', (tester) async {
    final controller = DocumentController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _host(
        DocumentViewer.bytes(
          bytes: fixtureBytes('features.xlsx'),
          name: 'features.xlsx',
          controller: controller,
        ),
      ),
    );
    await _until(tester, find.text('Jan'));
    unawaited(controller.goToPage(1));
    await _until(tester, find.text('Turned'));
    await tester.pumpAndSettle();
    final turned = find.text('Turned');
    final cell = tester.getRect(
      find.ancestor(of: turned, matching: find.byType(XlsxCellBox)).first,
    );
    final text = tester.renderObject<RenderBox>(turned);
    for (final corner in [
      Offset.zero,
      text.size.topRight(Offset.zero),
      text.size.bottomLeft(Offset.zero),
      text.size.bottomRight(Offset.zero),
    ]) {
      expect(cell.inflate(1).contains(text.localToGlobal(corner)), isTrue);
    }
  });

  testWidgets(
    'DOC without readable formatting pages its text and highlights a match',
    (tester) async {
      final controller = DocumentController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _host(
          DocumentViewer.bytes(
            bytes: fixtureBytes('damaged.doc'),
            name: 'damaged.doc',
            controller: controller,
          ),
        ),
      );
      await _until(tester, find.textContaining('Formatted Word file'));
      await tester.pump();
      expect(controller.pageCount, 3);
      expect(controller.zoom, 1);
      expect(await controller.search('Landscape'), 1);
      await controller.goToPage(2);
      await tester.pump();
      await _until(tester, find.textContaining('Last paragraph'));
      expect(
        find.byWidgetPredicate((widget) {
          final text = widget is Text ? widget.style?.backgroundColor : null;
          return text != null;
        }),
        findsOneWidget,
      );
    },
  );
  testWidgets('DOC pages are tall enough for wide characters', (tester) async {
    final page = List.filled(120, '雨水收集系统把屋顶的雨水储存起来。').join();
    const style = TextStyle(fontSize: 16, height: 1.4);
    const view = Size(400, 300);
    final size = docPageSize(page, style, TextScaler.noScaling, 1, view);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: size.width - 48,
            child: Text(page, key: const Key('text'), style: style),
          ),
        ),
      ),
    );
    final laidOut = tester.getSize(find.byKey(const Key('text'))).height;
    expect(laidOut, greaterThan(view.height));
    expect(size.height, greaterThanOrEqualTo(laidOut + 48));
  });
  testWidgets('XLSX builds only the cells in view of a large sheet', (
    tester,
  ) async {
    final bytes = _bigWorkbook();
    final controller = DocumentController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _host(
        DocumentViewer.bytes(
          bytes: bytes,
          name: 'big.xlsx',
          controller: controller,
        ),
      ),
    );
    await _until(tester, find.text('Big'));
    await tester.pump();
    expect(find.text('101'), findsOneWidget);
    expect(find.byType(Text).evaluate().length, lessThan(1000));

    await tester.drag(find.text('101'), const Offset(0, -600));
    await tester.pump();
    expect(find.text('101'), findsNothing);
    expect(find.text('2001'), findsOneWidget);

    expect(await controller.search('needle'), 1);
    await tester.pump();
    await tester.pump();
    final needle = find.text('needle');
    expect(needle, findsOneWidget);
    expect(
      tester
          .getRect(needle)
          .overlaps(
            Offset.zero &
                tester.view.physicalSize / tester.view.devicePixelRatio,
          ),
      isTrue,
    );
    expect(find.text('199901'), findsOneWidget);
  });

  testWidgets('XLSX keeps the cells that stay in view while scrolling', (
    tester,
  ) async {
    for (final axis in Axis.values) {
      final controller = DocumentController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _host(
          DocumentViewer.bytes(
            key: ValueKey(axis),
            bytes: _bigWorkbook(),
            name: 'big.xlsx',
            controller: controller,
            scrollDirection: axis,
          ),
        ),
      );
      await _until(tester, find.text('Big'));
      await tester.pump();
      final cell = find.text('1201');
      final widget = tester.widget(cell);
      final paragraph = tester.renderObject(cell);
      final top = tester.getTopLeft(cell).dy;
      expect(find.text('3001'), findsNothing);

      await tester.drag(cell, const Offset(0, -200));
      await tester.pump();
      await tester.pump();
      expect(tester.getTopLeft(cell).dy, lessThan(top));
      expect(find.text('3001'), findsOneWidget, reason: 'new rows are built');
      expect(tester.widget(cell), same(widget), reason: '$axis');
      expect(tester.renderObject(cell), same(paragraph));

      // A cell that is kept still changes when it has to.
      expect(await controller.search('1201'), greaterThan(0));
      await tester.pump();
      expect(tester.widget(cell), isNot(same(widget)));
      final before = tester.getSize(cell).height;
      await controller.setZoom(2);
      await tester.pump();
      await tester.pump();
      expect(tester.getSize(cell).height, greaterThan(before));
    }
  });

  testWidgets('XLSX copies cells in reading order after scrolling', (
    tester,
  ) async {
    final controller = DocumentController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _host(
        DocumentViewer.bytes(
          bytes: _bigWorkbook(),
          name: 'big.xlsx',
          controller: controller,
        ),
      ),
    );
    await _until(tester, find.text('Big'));
    await tester.pump();
    await tester.drag(find.text('1201'), const Offset(0, -400));
    await tester.pumpAndSettle();

    // Cells show the text cursor of a mouse.
    final first = tester.getRect(find.text('2000'));
    final last = tester.getRect(find.text('2101'));
    final mouse = await tester.startGesture(
      first.centerLeft + const Offset(1, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    expect(
      RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1),
      SystemMouseCursors.text,
    );
    await mouse.moveTo(last.centerRight - const Offset(1, 0));
    await tester.pump();
    await mouse.up();
    await tester.pumpAndSettle();
    final lines = controller.selectedText.split('\n');
    expect(lines, hasLength(2));
    expect(lines.first, startsWith('2000\t2001\t2002\t2003'));
    expect(lines.last, '2100\t2101');
  });

  testWidgets('XLSX cells follow the bold text setting of the system', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(800, 600), boldText: true),
          child: Scaffold(
            body: DocumentViewer.bytes(bytes: _bigWorkbook(), name: 'big.xlsx'),
          ),
        ),
      ),
    );
    await _until(tester, find.text('Big'));
    await tester.pump();
    final text = tester.widget<RichText>(
      find.descendant(of: find.text('201'), matching: find.byType(RichText)),
    );
    expect(text.text.style?.fontWeight, FontWeight.bold);
  });
}

/// A workbook with one sheet of 2,000 rows and 30 columns. Row 12 starts with
/// 1200, 1201; the word "needle" is alone in the last row.
Uint8List _bigWorkbook() {
  final rows = StringBuffer();
  for (var row = 1; row <= 2000; row++) {
    rows.write('<row r="$row">');
    for (var column = 0; column < 30; column++) {
      rows.write('<c><v>${row * 100 + column}</v></c>');
    }
    rows.write('</row>');
  }
  rows.write('<row r="2001"><c t="inlineStr"><is><t>needle</t></is></c></row>');
  return zipStored([
    (
      'xl/workbook.xml',
      utf8.encode(
        '<workbook><sheets><sheet name="Big" r:id="rId1"/></sheets>'
        '</workbook>',
      ),
    ),
    (
      'xl/_rels/workbook.xml.rels',
      utf8.encode(
        '<Relationships><Relationship Id="rId1" '
        'Target="worksheets/sheet1.xml"/></Relationships>',
      ),
    ),
    (
      'xl/worksheets/sheet1.xml',
      utf8.encode('<worksheet><sheetData>$rows</sheetData></worksheet>'),
    ),
  ]);
}

/// Pumps until [finder] finds something. Documents are parsed in another
/// isolate, which needs real time to answer.
Future<void> _until(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 200; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 50));
    if (finder.evaluate().isNotEmpty) {
      return;
    }
  }
  fail('Timed out waiting for $finder');
}
