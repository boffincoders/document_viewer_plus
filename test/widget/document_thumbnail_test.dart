import 'dart:async';
import 'dart:typed_data';

import 'package:document_viewer_plus/document_viewer_plus.dart';
import 'package:document_viewer_plus/src/rendering/rendering_engine.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers.dart';

final Uint8List _pdf = fixtureBytes('sample.pdf');

Widget _host(Widget child) => MaterialApp(
  home: Scaffold(body: Center(child: child)),
);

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

  testWidgets('renders at device pixels and shows the image', (tester) async {
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      _host(
        DocumentThumbnail.bytes(
          bytes: _pdf,
          width: 60,
          height: 80,
          semanticLabel: 'First page',
        ),
      ),
    );
    expect(find.byType(DefaultDocumentLoading), findsOneWidget);
    await tester.pump();
    expect(find.byType(Image), findsOneWidget);
    expect(adapter.lastPageIndex, 0);
    expect(adapter.lastMaxWidth, 120);
    expect(tester.getSize(find.byType(DocumentThumbnail)), const Size(60, 80));
    expect(
      tester.getSemantics(find.byType(DocumentThumbnail)),
      matchesSemantics(label: 'First page', isImage: true),
    );
  });

  testWidgets('shows typed errors with default and custom builders', (
    tester,
  ) async {
    adapter.openError = const DocumentException(
      DocumentErrorCode.invalidFile,
      'bad',
    );
    await tester.pumpWidget(
      _host(DocumentThumbnail.bytes(bytes: _pdf, width: 50, height: 50)),
    );
    await tester.pump();
    expect(find.text('The file is damaged or invalid.'), findsOneWidget);

    await tester.pumpWidget(
      _host(
        DocumentThumbnail.bytes(
          bytes: Uint8List.fromList(_pdf),
          width: 50,
          height: 50,
          loadingBuilder: (_) => const Text('wait'),
          errorBuilder: (_, error) => Text(error.code.name),
        ),
      ),
    );
    expect(find.text('wait'), findsOneWidget);
    await tester.pump();
    expect(find.text('invalidFile'), findsOneWidget);
  });

  testWidgets('changing the page re-renders; removal cancels', (tester) async {
    await tester.pumpWidget(
      _host(DocumentThumbnail.bytes(bytes: _pdf, width: 40, height: 40)),
    );
    await tester.pump();
    await tester.pumpWidget(
      _host(
        DocumentThumbnail.bytes(
          bytes: _pdf,
          width: 40,
          height: 40,
          pageIndex: 2,
        ),
      ),
    );
    await tester.pump();
    expect(adapter.renders, 2);

    adapter.renderGate = Completer<void>();
    await tester.pumpWidget(
      _host(
        DocumentThumbnail.bytes(
          bytes: _pdf,
          width: 40,
          height: 40,
          pageIndex: 1,
        ),
      ),
    );
    await tester.pump();
    await tester.pumpWidget(_host(const SizedBox()));
    adapter.renderGate!.complete();
    await tester.pump();
    expect(find.byType(Image), findsNothing);
  });

  testWidgets('non-typed failures become renderFailed', (tester) async {
    RenderingEngine.instance = testEngine(
      adapters: [_ThrowingAdapter()],
      config: const DocumentRendererConfig(diskCacheBytes: 0),
    );
    await tester.pumpWidget(
      _host(
        DocumentThumbnail.bytes(
          bytes: _pdf,
          width: 40,
          height: 40,
          errorBuilder: (_, error) => Text(error.code.name),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('renderFailed'), findsOneWidget);
  });

  test('file and network constructors build sources', () {
    final file = DocumentThumbnail.file(path: '/a.pdf', width: 1, height: 1);
    expect(file.source, const DocumentSource.file('/a.pdf'));
    final network = DocumentThumbnail.network(
      uri: Uri.parse('https://example.com/a.pdf'),
      width: 1,
      height: 1,
    );
    expect(network.source, isA<NetworkDocumentSource>());
  });

  test('describe covers every error code', () {
    for (final code in DocumentErrorCode.values) {
      expect(DefaultDocumentError.describe(code), isNotEmpty);
    }
  });

  testWidgets('thumbnailBuilder wraps or replaces the image', (tester) async {
    Uint8List? received;
    await tester.pumpWidget(
      _host(
        DocumentThumbnail.bytes(
          bytes: _pdf,
          width: 60,
          height: 80,
          thumbnailBuilder: (context, image, png) {
            received = png;
            return Stack(children: [image, const Text('PDF')]);
          },
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('PDF'), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);
    expect(received, fakePng);
  });
}

class _ThrowingAdapter extends FakeAdapter {
  @override
  Future<Never> open(Object document, {String? password}) async =>
      throw StateError('engine bug');
}
