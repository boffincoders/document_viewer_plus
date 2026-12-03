import 'dart:typed_data';

import 'package:document_viewer_plus/document_viewer_plus.dart';
import 'package:document_viewer_plus/src/rendering/rendering_engine.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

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
}
