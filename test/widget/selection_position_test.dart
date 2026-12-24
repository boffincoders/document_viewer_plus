import 'package:document_viewer_plus/document_viewer_plus.dart';
import 'package:document_viewer_plus/src/rendering/doc/doc_adapter.dart';
import 'package:document_viewer_plus/src/rendering/pptx/pptx_adapter.dart';
import 'package:document_viewer_plus/src/rendering/rendering_engine.dart';
import 'package:document_viewer_plus/src/rendering/text/text_adapters.dart';
import 'package:document_viewer_plus/src/rendering/xlsx/xlsx_adapter.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers.dart';

Future<void> _open(
  WidgetTester tester,
  DocumentController controller,
  String name, {
  DocumentPosition? initialPosition,
  DocumentPositionCallback? onPositionChanged,
  bool enableTextSelection = true,
  Axis? scrollDirection,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: DocumentViewer.bytes(
          bytes: fixtureBytes(name),
          name: name,
          controller: controller,
          initialPosition: initialPosition,
          onPositionChanged: onPositionChanged,
          enableTextSelection: enableTextSelection,
          scrollDirection: scrollDirection,
        ),
      ),
    ),
  );
  for (var i = 0; i < 100 && controller.zoom == null; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  expect(controller.isReady, isTrue, reason: '${controller.error}');
  await tester.pump();
  await tester.pump();
}

/// Drags the mouse from the start of [from] to the end of [to].
Future<void> _drag(WidgetTester tester, Finder from, Finder to) async {
  final gesture = await tester.startGesture(
    tester.getTopLeft(from) + const Offset(1, 6),
    kind: PointerDeviceKind.mouse,
  );
  await tester.pump();
  await gesture.moveTo(tester.getBottomRight(to) - const Offset(1, 6));
  await tester.pump();
  await gesture.up();
  await tester.pump();
}

void main() {
  late DocumentController controller;

  setUp(() {
    controller = DocumentController();
    RenderingEngine.instance = testEngine(
      adapters: const [
        PptxRendererAdapter(),
        XlsxRendererAdapter(),
        DocRendererAdapter(),
        CsvRendererAdapter(),
        TextRendererAdapter(),
        MarkdownRendererAdapter(),
      ],
      config: const DocumentRendererConfig(diskCacheBytes: 0),
    );
  });
  tearDown(() {
    controller.dispose();
    RenderingEngine.instance = null;
  });

  group('selection', () {
    testWidgets('copies sheet cells with tabs and line breaks', (tester) async {
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        },
      );
      await _open(tester, controller, 'sample.csv');
      expect(await controller.copySelection(), isFalse);
      await _drag(tester, find.text('Region'), find.text('Lantern').first);
      expect(
        controller.selectedText,
        'Region\tProduct\tUnits\tRevenue\tNote\nNorth\tLantern',
      );
      expect(await controller.copySelection(), isTrue);
      expect(copied, [controller.selectedText]);
    });

    testWidgets('works in Markdown and leaves bullets out', (tester) async {
      await _open(tester, controller, 'sample.md');
      await _drag(
        tester,
        find.text('Spade', findRichText: true),
        find.text('Rake', findRichText: true),
      );
      expect(controller.selectedText, 'Spade\nRake');
    });

    testWidgets('works on slides and Word text', (tester) async {
      for (final name in ['sample.pptx', 'damaged.doc']) {
        controller.dispose();
        controller = DocumentController();
        await _open(tester, controller, name);
        final text = find
            .byWidgetPredicate(
              (w) => w is RichText && w.text.toPlainText().trim().length > 3,
            )
            .first;
        await tester.tapAt(
          tester.getTopLeft(text) + const Offset(8, 8),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tapAt(
          tester.getTopLeft(text) + const Offset(8, 8),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump(const Duration(milliseconds: 400));
        expect(controller.selectedText, isNotEmpty, reason: name);
      }
    });

    testWidgets('can be turned off', (tester) async {
      await _open(tester, controller, 'sample.csv', enableTextSelection: false);
      await _drag(tester, find.text('Region'), find.text('Product'));
      expect(controller.selectedText, isEmpty);
    });

    testWidgets('works without Material widgets above', (tester) async {
      await tester.pumpWidget(
        WidgetsApp(
          color: const Color(0xFF000000),
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar')],
          localizationsDelegates: const [DefaultWidgetsLocalizations.delegate],
          builder: (context, _) => Overlay(
            initialEntries: [
              OverlayEntry(
                builder: (context) => DocumentViewer.bytes(
                  bytes: fixtureBytes('sample.csv'),
                  name: 'sample.csv',
                  controller: controller,
                ),
              ),
            ],
          ),
        ),
      );
      for (var i = 0; i < 50 && controller.zoom == null; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      expect(find.text('Region'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('position', () {
    test('reads and writes JSON', () {
      const position = DocumentPosition(
        pageIndex: 4,
        pageOffset: 0.25,
        zoom: 1.5,
      );
      final copy = DocumentPosition.fromJson(position.toJson());
      expect(copy, position);
      expect(copy.hashCode, position.hashCode);
      expect('$copy', contains('pageIndex: 4'));
      expect(const DocumentPosition(pageIndex: 1).toJson(), {
        'page': 1,
        'offset': 0.0,
      });
      expect(
        DocumentPosition.fromJson(const {'page': -2, 'offset': 'x', 'zoom': 0}),
        const DocumentPosition(pageIndex: 0),
      );
      const turned = DocumentPosition(pageIndex: 1, rotation: 3);
      expect(turned.toJson()['rotation'], 3);
      expect(DocumentPosition.fromJson(turned.toJson()), turned);
      expect(turned, isNot(const DocumentPosition(pageIndex: 1)));
      for (final damaged in [-1, 4, 'x', 1.5]) {
        expect(
          DocumentPosition.fromJson({'page': 0, 'rotation': damaged}).rotation,
          isNull,
        );
      }
    });

    for (final axis in Axis.values) {
      testWidgets('comes back to the same place, ${axis.name}', (tester) async {
        await _open(tester, controller, 'sample.txt', scrollDirection: axis);
        expect(controller.position!.pageIndex, 0);
        const saved = DocumentPosition(
          pageIndex: 1,
          pageOffset: 0.3,
          zoom: 1.25,
        );
        await controller.goToPosition(saved);
        await tester.pump();
        await tester.pump();
        final position = controller.position!;
        expect(position.pageIndex, 1);
        expect(position.pageOffset, closeTo(0.3, 0.02));
        expect(position.zoom, 1.25);

        controller.dispose();
        controller = DocumentController();
        await tester.pumpWidget(const SizedBox());
        await _open(
          tester,
          controller,
          'sample.txt',
          scrollDirection: axis,
          initialPosition: position,
        );
        expect(controller.position!.pageIndex, 1);
        expect(controller.position!.pageOffset, closeTo(0.3, 0.02));
        expect(controller.position!.zoom, 1.25);
      });
    }

    testWidgets('is reported when scrolling settles', (tester) async {
      final reported = <DocumentPosition>[];
      await _open(
        tester,
        controller,
        'sample.txt',
        onPositionChanged: reported.add,
      );
      await tester.pump(const Duration(seconds: 1));
      reported.clear();
      await tester.drag(find.byType(DocumentViewer), const Offset(0, -300));
      await tester.pump(const Duration(milliseconds: 100));
      expect(reported, isEmpty);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      expect(reported, hasLength(1));
      expect(reported.single.pageOffset, greaterThan(0));

      // Leaving before it settles still reports the last place.
      await tester.drag(find.byType(DocumentViewer), const Offset(0, -200));
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      expect(reported, hasLength(2));
      expect(reported.last.pageOffset, greaterThan(reported.first.pageOffset));
    });

    testWidgets('keeps a page inside the document', (tester) async {
      await _open(
        tester,
        controller,
        'sample.txt',
        initialPosition: const DocumentPosition(pageIndex: 99),
      );
      expect(controller.pageIndex, 1);
    });

    test('needs an open document', () {
      final idle = DocumentController();
      addTearDown(idle.dispose);
      expect(idle.position, isNull);
      expect(
        () => idle.goToPosition(const DocumentPosition(pageIndex: 0)),
        throwsStateError,
      );
    });
  });
}
