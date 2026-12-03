import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:document_viewer_plus/document_viewer_plus.dart';
import 'package:document_viewer_plus/src/rendering/cancellation.dart';
import 'package:document_viewer_plus/src/rendering/rendering_engine.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers.dart';

TypeMatcher<DocumentException> _code(DocumentErrorCode code) =>
    isA<DocumentException>().having((e) => e.code, 'code', code);

/// Waits (in real time, bounded) until [condition] holds.
Future<void> _until(bool Function() condition) async {
  for (var i = 0; i < 200 && !condition(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(condition(), isTrue);
}

/// Deletes [dir], retrying while background cache writes finish.
Future<void> _deleteDir(Directory dir) async {
  for (var attempt = 0; ; attempt++) {
    try {
      await dir.delete(recursive: true);
      return;
    } on FileSystemException {
      if (attempt >= 20 || !dir.existsSync()) {
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }
}

int _pngs(Directory dir) =>
    dir.listSync().where((e) => e.path.endsWith('.png')).length;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final sample = DocumentSource.file(fixturePath('sample.pdf'));

  group('with a fake adapter', () {
    late FakeAdapter adapter;
    late RenderingEngine engine;
    late Directory cacheDir;

    setUp(() {
      adapter = FakeAdapter();
      cacheDir = Directory.systemTemp.createTempSync('dvp_engine_');
      engine = testEngine(adapters: [adapter], cacheDirectory: cacheDir);
    });

    tearDown(() => _deleteDir(cacheDir));

    test('caches thumbnails in memory and on disk', () async {
      final first = await engine.thumbnail(
        sample,
        maxWidth: 100,
        maxHeight: 100,
      );
      final second = await engine.thumbnail(
        sample,
        maxWidth: 100,
        maxHeight: 100,
      );
      expect(second, first);
      expect(adapter.renders, 1);
      expect(adapter.documents.single.disposed, isTrue);
      // The disk write is fire-and-forget; wait for the finished file.
      await _until(() => _pngs(cacheDir) == 1);

      // A new engine sharing the disk cache does not render again.
      final fresh = FakeAdapter();
      final other = testEngine(adapters: [fresh], cacheDirectory: cacheDir);
      expect(
        await other.thumbnail(sample, maxWidth: 100, maxHeight: 100),
        first,
      );
      expect(fresh.renders, 0);
      expect(other.memoryCache.length, 1);
    });

    test('different sizes and pages are cached separately', () async {
      await engine.thumbnail(sample, maxWidth: 100, maxHeight: 100);
      await engine.thumbnail(sample, maxWidth: 50, maxHeight: 100);
      await engine.thumbnail(
        sample,
        pageIndex: 1,
        maxWidth: 100,
        maxHeight: 100,
      );
      expect(adapter.renders, 3);
    });

    test('identical concurrent requests share one render', () async {
      adapter.renderGate = Completer<void>();
      final requests = [
        for (var i = 0; i < 3; i++)
          engine.thumbnail(sample, maxWidth: 80, maxHeight: 80),
      ];
      await _until(() => adapter.activeRenders == 1);
      adapter.renderGate!.complete();
      final results = await Future.wait(requests);
      expect(results.toSet(), hasLength(1));
      expect(adapter.renders, 1);
    });

    test('limits concurrent renders', () async {
      engine.config = const DocumentRendererConfig(maxConcurrentRenders: 2);
      adapter.renderGate = Completer<void>();
      final requests = [
        for (var page = 0; page < 3; page++)
          engine.thumbnail(
            sample,
            pageIndex: page,
            maxWidth: 80,
            maxHeight: 80,
          ),
      ];
      // Loading involves real file I/O; wait until the renders have started.
      await _until(() => adapter.activeRenders == 2);
      await pumpEventQueue();
      expect(adapter.activeRenders, 2);
      adapter.renderGate!.complete();
      await Future.wait(requests);
      expect(adapter.maxActiveRenders, 2);
      expect(adapter.renders, 3);
    });

    test('a render is cancelled only when every caller cancels', () async {
      adapter.renderGate = Completer<void>();
      final a = CancellationToken();
      final b = CancellationToken();
      final first = engine.thumbnail(
        sample,
        maxWidth: 80,
        maxHeight: 80,
        cancellation: a,
      );
      final second = engine.thumbnail(
        sample,
        maxWidth: 80,
        maxHeight: 80,
        cancellation: b,
      );
      await pumpEventQueue();
      a.cancel();
      await expectLater(first, throwsA(_code(DocumentErrorCode.cancelled)));
      adapter.renderGate!.complete();
      expect(await second, isNotEmpty);

      // Now cancel every caller: the job is abandoned and nothing is cached.
      adapter.renderGate = Completer<void>();
      final c = CancellationToken();
      final third = engine.thumbnail(
        sample,
        pageIndex: 2,
        maxWidth: 80,
        maxHeight: 80,
        cancellation: c,
      );
      await pumpEventQueue();
      c.cancel();
      await expectLater(third, throwsA(_code(DocumentErrorCode.cancelled)));
      // A new caller does not join the cancelled job.
      final fourth = engine.thumbnail(
        sample,
        pageIndex: 2,
        maxWidth: 80,
        maxHeight: 80,
      );
      adapter.renderGate!.complete();
      expect(await fourth, isNotEmpty);
    });

    test('an already cancelled request fails before rendering', () async {
      final token = CancellationToken()..cancel();
      await expectLater(
        engine.thumbnail(
          sample,
          maxWidth: 80,
          maxHeight: 80,
          cancellation: token,
        ),
        throwsA(_code(DocumentErrorCode.cancelled)),
      );
      await expectLater(
        engine.open(sample, cancellation: token),
        throwsA(_code(DocumentErrorCode.cancelled)),
      );
      expect(adapter.renders, 0);
    });

    test('validates arguments', () async {
      await expectLater(
        engine.thumbnail(sample, pageIndex: -1, maxWidth: 1, maxHeight: 1),
        throwsA(_code(DocumentErrorCode.pageOutOfRange)),
      );
      await expectLater(
        engine.thumbnail(sample, maxWidth: 0, maxHeight: 1),
        throwsArgumentError,
      );
    });

    test('respects format capabilities', () async {
      final firstOnly = FakeAdapter(
        capabilities: const DocumentCapabilities(
          pagination: false,
          zoom: false,
          thumbnails: true,
          anyPageThumbnail: false,
        ),
      );
      final limited = testEngine(adapters: [firstOnly]);
      await expectLater(
        limited.thumbnail(sample, pageIndex: 1, maxWidth: 9, maxHeight: 9),
        throwsA(_code(DocumentErrorCode.pageOutOfRange)),
      );
      final none = testEngine(
        adapters: [FakeAdapter(capabilities: DocumentCapabilities.none)],
      );
      await expectLater(
        none.thumbnail(sample, maxWidth: 9, maxHeight: 9),
        throwsA(_code(DocumentErrorCode.unsupportedFormat)),
      );
    });

    test('disabled caches store nothing', () async {
      engine.config = const DocumentRendererConfig(
        memoryCacheBytes: 0,
        diskCacheBytes: 0,
      );
      await engine.thumbnail(sample, maxWidth: 10, maxHeight: 10);
      await engine.thumbnail(sample, maxWidth: 10, maxHeight: 10);
      expect(adapter.renders, 2);
      expect(cacheDir.listSync(), isEmpty);
    });

    test('clearCache empties both caches', () async {
      await engine.thumbnail(sample, maxWidth: 10, maxHeight: 10);
      await _until(() => _pngs(cacheDir) == 1);
      await engine.clearCache();
      expect(engine.memoryCache.length, 0);
      expect(cacheDir.listSync(), isEmpty);
    });

    test('inspect opens and closes the document', () async {
      final info = await engine.inspect(sample);
      expect(info.pageCount, 3);
      expect(adapter.documents.single.disposed, isTrue);
    });

    test('render failures propagate and are not cached', () async {
      adapter.openError = const DocumentException(
        DocumentErrorCode.invalidFile,
        'bad',
      );
      await expectLater(
        engine.thumbnail(sample, maxWidth: 10, maxHeight: 10),
        throwsA(_code(DocumentErrorCode.invalidFile)),
      );
      adapter.openError = null;
      expect(
        await engine.thumbnail(sample, maxWidth: 10, maxHeight: 10),
        isNotEmpty,
      );
    });
  });

  test('unrecognised and unsupported formats fail clearly', () async {
    final engine = testEngine();
    await expectLater(
      engine.open(DocumentSource.bytes(fixtureBytes('sample.pdf').sublist(9))),
      throwsA(
        _code(DocumentErrorCode.unsupportedFormat)
            .having((e) => e.message, 'message', contains('not recognised')),
      ),
    );
    final docx = DocumentSource.bytes(
      Uint8List.fromList([0x50, 0x4B, 0x03, 0x04]),
      name: 'letter.docx',
    );
    await expectLater(
      engine.open(docx),
      throwsA(
        _code(DocumentErrorCode.unsupportedFormat)
            .having((e) => e.message, 'message', contains('DOCX')),
      ),
    );
    expect(engine.supportedFormats, {DocumentFormat.pdf});
  });

  test('renders real PDF thumbnails end to end', () async {
    final engine = testEngine();
    final png = await engine.thumbnail(sample, maxWidth: 120, maxHeight: 160);
    expect(png.sublist(0, 4), [137, 80, 78, 71]);
  });

  test('the shared instance can be replaced for tests', () {
    final engine = testEngine();
    RenderingEngine.instance = engine;
    addTearDown(() => RenderingEngine.instance = null);
    expect(RenderingEngine.instance, same(engine));
    RenderingEngine.instance = null;
    expect(RenderingEngine.instance, isNot(same(engine)));
  });

  group('text', () {
    final article = DocumentSource.file(fixturePath('article.pdf'));

    test('extracts, searches and summarises a real PDF', () async {
      final engine = testEngine();
      final text = await engine.extractText(article);
      expect(text.pages, hasLength(3));
      expect(text.hasText, isTrue);

      final matches = await engine.search(article, 'storage tank');
      expect(matches, isNotEmpty);
      expect(
        matches.every((m) => m.text.toLowerCase() == 'storage tank'),
        isTrue,
      );

      final summary = await engine.summarize(article, maxSentences: 3);
      expect(summary.sentences, hasLength(3));
      expect(summary.sentences.map((s) => s.pageIndex), [0, 1, 2]);
      expect(summary.keywords, containsAll(['tank', 'water', 'rainwater']));
    });

    test('summarising a document without text fails with noText', () async {
      final adapter = FakeAdapter(pageTexts: ['', '  ', '']);
      final engine = testEngine(adapters: [adapter]);
      await expectLater(
        engine.summarize(sample),
        throwsA(_code(DocumentErrorCode.noText)),
      );
      expect(adapter.documents.single.disposed, isTrue);
    });

    test('formats without text support are rejected', () async {
      final adapter = FakeAdapter(capabilities: DocumentCapabilities.none);
      final engine = testEngine(adapters: [adapter]);
      await expectLater(
        engine.extractText(sample),
        throwsA(_code(DocumentErrorCode.unsupportedFormat)),
      );
      expect(adapter.documents.single.disposed, isTrue);
    });
  });
}
