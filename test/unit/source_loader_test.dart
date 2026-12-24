import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:document_viewer_plus/document_viewer_plus.dart';
import 'package:document_viewer_plus/src/rendering/cancellation.dart';
import 'package:document_viewer_plus/src/rendering/source_loader.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers.dart';

Matcher _code(DocumentErrorCode code) =>
    isA<DocumentException>().having((e) => e.code, 'code', code);

void main() {
  final loader = SourceLoader(const DocumentRendererConfig());

  group('files', () {
    test('reads only the header and detects the format', () async {
      final loaded = await loader.load(
        DocumentSource.file(fixturePath('sample.pdf')),
      );
      expect(loaded, isA<LoadedFile>());
      expect(loaded.format, DocumentFormat.pdf);
      expect(loaded.cacheKey, startsWith('file:'));
      expect(loaded.name, fixturePath('sample.pdf'));
    });

    test('missing files and directories are fileNotFound', () async {
      await expectLater(
        loader.load(const DocumentSource.file('/no/such/file.pdf')),
        throwsA(_code(DocumentErrorCode.fileNotFound)),
      );
      await expectLater(
        loader.load(const DocumentSource.file('test')),
        throwsA(_code(DocumentErrorCode.fileNotFound)),
      );
    });

    test('files over the limit are tooLarge', () async {
      final small = SourceLoader(
        const DocumentRendererConfig(maxDocumentBytes: 10),
      );
      await expectLater(
        small.load(DocumentSource.file(fixturePath('sample.pdf'))),
        throwsA(_code(DocumentErrorCode.tooLarge)),
      );
    });

    test('the cache key changes when the file changes', () async {
      final dir = Directory.systemTemp.createTempSync('dvp_key_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/a.pdf')..writeAsBytesSync([1, 2, 3]);
      final source = DocumentSource.file(file.path);
      final before = await loader.cacheKeyOf(source);
      file.writeAsBytesSync([1, 2, 3, 4]);
      expect(await loader.cacheKeyOf(source), isNot(before));
    });

    test('honours cancellation', () async {
      final token = CancellationToken()..cancel();
      await expectLater(
        loader.load(
          DocumentSource.file(fixturePath('sample.pdf')),
          cancellation: token,
        ),
        throwsA(_code(DocumentErrorCode.cancelled)),
      );
    });
  });

  group('bytes', () {
    test('detects the format and keys by content hash or id', () async {
      final bytes = fixtureBytes('sample.pdf');
      final loaded = await loader.load(DocumentSource.bytes(bytes));
      expect(loaded, isA<LoadedBytes>());
      expect(loaded.format, DocumentFormat.pdf);
      expect(loaded.cacheKey, startsWith('sha256:'));
      expect(
        await loader.cacheKeyOf(DocumentSource.bytes(bytes, id: 'doc-1')),
        'id:doc-1',
      );
    });

    test('a whole Office package wins over a misleading name', () async {
      final deck = fixtureBytes('sample.pptx');
      final loaded = await loader.load(
        DocumentSource.bytes(deck, name: 'notes.docx'),
      );
      expect(loaded.format, DocumentFormat.pptx);
      expect(
        (await loader.load(DocumentSource.bytes(deck))).format,
        DocumentFormat.pptx,
      );
      final zip = Uint8List.fromList([0x50, 0x4B, 0x03, 0x04, 0, 0]);
      expect(
        (await loader.load(DocumentSource.bytes(zip, name: 'Letter.DOCX')))
            .format,
        DocumentFormat.docx,
      );
      final ambiguous = zipStored([
        ('word/document.xml', [1]),
        ('xl/workbook.xml', [1]),
      ]);
      expect(
        (await loader.load(DocumentSource.bytes(ambiguous, name: 'deck.pptx')))
            .format,
        DocumentFormat.pptx,
      );
      expect(
        (await loader.load(DocumentSource.bytes(ambiguous))).format,
        DocumentFormat.unknown,
      );
      final pdf = fixtureBytes('sample.pdf');
      expect(
        (await loader.load(DocumentSource.bytes(pdf, name: 'slides.pptx')))
            .format,
        DocumentFormat.pdf,
      );
    });

    test('a ZIP or OLE file is recognised from its contents', () async {
      final dir = Directory.systemTemp.createTempSync('dvp_office_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/report.bin';
      File(path).writeAsBytesSync(fixtureBytes('sample.xlsx'));
      final loaded = await loader.load(DocumentSource.file(path));
      expect(loaded, isA<LoadedFile>());
      expect(loaded.format, DocumentFormat.xlsx);
      File(path).writeAsBytesSync(fixtureBytes('sample.doc'));
      expect(
        (await loader.load(DocumentSource.file(path))).format,
        DocumentFormat.doc,
      );
      File(path).writeAsBytesSync(fixtureBytes('sample.xls'));
      expect(
        (await loader.load(DocumentSource.file(path))).format,
        DocumentFormat.xls,
      );
      File(path).writeAsBytesSync(fixtureBytes('sample.ppt'));
      expect(
        (await loader.load(DocumentSource.file(path))).format,
        DocumentFormat.ppt,
      );
    });

    test('empty and oversized bytes fail', () async {
      await expectLater(
        loader.load(DocumentSource.bytes(Uint8List(0))),
        throwsA(_code(DocumentErrorCode.invalidFile)),
      );
      final small = SourceLoader(
        const DocumentRendererConfig(maxDocumentBytes: 2),
      );
      await expectLater(
        small.load(DocumentSource.bytes(Uint8List(3))),
        throwsA(_code(DocumentErrorCode.tooLarge)),
      );
    });
  });

  group('network', () {
    late HttpServer server;
    late Uri base;
    final pdf = fixtureBytes('sample.pdf');
    Completer<void>? hold;
    Map<String, String> seenHeaders = {};

    setUp(() async {
      hold = null;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      base = Uri.parse('http://${server.address.host}:${server.port}');
      server.listen((request) async {
        seenHeaders = {
          'authorization': request.headers.value('authorization') ?? '',
        };
        final response = request.response;
        switch (request.uri.path) {
          case '/doc.pdf':
            response.add(pdf);
          case '/missing.pdf':
            response.statusCode = HttpStatus.notFound;
          case '/empty.pdf':
            break;
          case '/big.pdf':
            response.contentLength = pdf.length;
            response.add(pdf);
          case '/chunked.pdf':
            response.add(pdf);
            response.add(pdf);
          case '/slow.pdf':
            await hold?.future;
            response.add(pdf);
        }
        await response.close();
      });
    });

    tearDown(() async {
      hold?.complete();
      await server.close(force: true);
    });

    test('downloads into memory and sends headers', () async {
      final source = DocumentSource.network(
        base.resolve('/doc.pdf'),
        headers: const {'Authorization': 'Bearer t'},
      );
      final loaded = await loader.load(source);
      expect(loaded, isA<LoadedBytes>());
      expect((loaded as LoadedBytes).bytes, pdf);
      expect(loaded.format, DocumentFormat.pdf);
      expect(seenHeaders['authorization'], 'Bearer t');
      expect(loaded.cacheKey, isNot(contains('Bearer')));
      final other = await loader.cacheKeyOf(
        DocumentSource.network(base.resolve('/doc.pdf')),
      );
      expect(other, isNot(loaded.cacheKey));
    });

    test('error statuses and empty bodies fail', () async {
      await expectLater(
        loader.load(DocumentSource.network(base.resolve('/missing.pdf'))),
        throwsA(_code(DocumentErrorCode.network)),
      );
      await expectLater(
        loader.load(DocumentSource.network(base.resolve('/empty.pdf'))),
        throwsA(_code(DocumentErrorCode.invalidFile)),
      );
    });

    test('enforces the size limit by header and while streaming', () async {
      final small = SourceLoader(
        DocumentRendererConfig(maxDocumentBytes: pdf.length + 1),
      );
      final tiny = SourceLoader(
        DocumentRendererConfig(maxDocumentBytes: pdf.length - 1),
      );
      await expectLater(
        tiny.load(DocumentSource.network(base.resolve('/big.pdf'))),
        throwsA(_code(DocumentErrorCode.tooLarge)),
      );
      await expectLater(
        small.load(DocumentSource.network(base.resolve('/chunked.pdf'))),
        throwsA(_code(DocumentErrorCode.tooLarge)),
      );
    });

    test('times out and can be cancelled', () async {
      hold = Completer<void>();
      final impatient = SourceLoader(
        const DocumentRendererConfig(
          downloadTimeout: Duration(milliseconds: 100),
        ),
      );
      await expectLater(
        impatient.load(DocumentSource.network(base.resolve('/slow.pdf'))),
        throwsA(_code(DocumentErrorCode.network)),
      );
      final token = CancellationToken();
      final pending = loader.load(
        DocumentSource.network(base.resolve('/slow.pdf')),
        cancellation: token,
      );
      token.cancel();
      await expectLater(pending, throwsA(_code(DocumentErrorCode.cancelled)));
    });

    test('rejects other schemes and unreachable hosts', () async {
      await expectLater(
        loader.load(DocumentSource.network(Uri.parse('ftp://x/y.pdf'))),
        throwsA(_code(DocumentErrorCode.network)),
      );
      // blob: URLs exist only in a browser (see test/web/blob_url_test.dart).
      await expectLater(
        loader.load(DocumentSource.network(Uri.parse('blob:http://x/1'))),
        throwsA(_code(DocumentErrorCode.network)),
      );
      await expectLater(
        loader.load(const DocumentSource.file('blob:http://x/1')),
        throwsA(_code(DocumentErrorCode.fileNotFound)),
      );
      final closed = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = closed.port;
      await closed.close();
      await expectLater(
        loader.load(
          DocumentSource.network(Uri.parse('http://127.0.0.1:$port/x.pdf')),
        ),
        throwsA(_code(DocumentErrorCode.network)),
      );
    });
  });
}
