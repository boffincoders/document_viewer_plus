import 'dart:io';

import 'package:document_viewer_plus/document_viewer_plus.dart';
import 'package:document_viewer_plus/src/platform/platform_io.dart';
import 'package:document_viewer_plus/src/rendering/docx/docx_adapter.dart';
import 'package:document_viewer_plus/src/rendering/docx/docx_page_adapter.dart';
import 'package:document_viewer_plus/src/rendering/pdf/pdf_adapter.dart';
import 'package:document_viewer_plus/src/rendering/rendering_engine.dart';
import 'package:document_viewer_plus/src/rendering/source_loader.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers.dart';

void main() {
  test('the WebView adapter fails clearly where there is none', () async {
    // Nothing registers a WebView here, as on Windows and Linux.
    await expectLater(
      const DocxRendererAdapter().open(
        LoadedBytes(
          bytes: fixtureBytes('sample.docx'),
          format: DocumentFormat.docx,
          cacheKey: 'docx',
        ),
      ),
      throwsA(
        isA<DocumentException>()
            .having(
              (error) => error.code,
              'code',
              DocumentErrorCode.unsupportedFormat,
            )
            .having((error) => error.message, 'message', contains('DOCX')),
      ),
    );
  });

  test('DOCX is drawn by Flutter where there is no WebView', () {
    expect(hasDocxSurface, isFalse);
    final engine = RenderingEngine();
    expect(engine.adapterFor(DocumentFormat.docx), isA<DocxPageAdapter>());
    expect(engine.supportedFormats, {
      for (final format in DocumentFormat.values)
        if (format != DocumentFormat.unknown) format,
    });
  });

  test('a saved copy never replaces a file', () async {
    final folder = Directory.systemTemp.createTempSync('dvp_copy_');
    addTearDown(() => folder.deleteSync(recursive: true));
    final first = await saveDocumentCopy(
      Uint8List.fromList([1]),
      'Report.pdf',
      folder,
    );
    final second = await saveDocumentCopy(
      Uint8List.fromList([2]),
      'Report.pdf',
      folder,
    );
    final bare = await saveDocumentCopy(Uint8List(0), 'notes', folder);
    final again = await saveDocumentCopy(Uint8List(0), 'notes', folder);
    expect(first, 'Report.pdf');
    expect(second, 'Report (1).pdf');
    expect([bare, again], ['notes', 'notes (1)']);
    Uint8List read(String name) =>
        File.fromUri(folder.uri.resolve(Uri.encodeComponent(name)))
            .readAsBytesSync();
    expect(read(first), [1]);
    expect(read(second), [2]);
  });

  group('whilePdfiumIsIdle', () {
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    test('runs the action on Windows and elsewhere', () async {
      await testPdfAdapter.initialize!();
      for (final platform in [TargetPlatform.windows, TargetPlatform.macOS]) {
        debugDefaultTargetPlatformOverride = platform;
        expect(await whilePdfiumIsIdle(() async => 7), 7);
      }
    });

    test('PDFs still render after a failed action on Windows', () async {
      await testPdfAdapter.initialize!();
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      await expectLater(
        whilePdfiumIsIdle<void>(() async => throw StateError('printer')),
        throwsStateError,
      );
      final opened = await testPdfAdapter.open(
        LoadedFile(
          path: fixturePath('sample.pdf'),
          format: DocumentFormat.pdf,
          cacheKey: 'pdf',
        ),
      );
      expect(opened.info.pageCount, greaterThan(0));
      await opened.dispose();
    });
  });
}
