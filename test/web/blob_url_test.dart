@TestOn('browser')
library;

import 'dart:convert';
import 'dart:js_interop';

import 'package:document_viewer_plus/document_viewer_plus.dart';
import 'package:document_viewer_plus/src/rendering/source_loader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:web/web.dart' as web;

// Run with: flutter test --platform chrome test/web
void main() {
  final loader = SourceLoader(const DocumentRendererConfig());
  final pdf = utf8.encode('%PDF-1.4\n%%EOF\n');

  /// A blob: URL like the path of a file picked in a browser.
  String blobUrl() => web.URL.createObjectURL(web.Blob([pdf.toJS].toJS));

  test('a blob: file path is fetched like a picked file', () async {
    final url = blobUrl();
    addTearDown(() => web.URL.revokeObjectURL(url));
    final loaded = await loader.load(DocumentSource.file(url));
    expect(loaded, isA<LoadedBytes>());
    expect((loaded as LoadedBytes).bytes, pdf);
    expect(loaded.format, DocumentFormat.pdf);
    expect(
      await loader.cacheKeyOf(DocumentSource.file(url)),
      startsWith('url:$url'),
    );
  });

  test('a blob: URL is accepted as a network source', () async {
    final url = blobUrl();
    addTearDown(() => web.URL.revokeObjectURL(url));
    final loaded = await loader.load(DocumentSource.network(Uri.parse(url)));
    expect(loaded.format, DocumentFormat.pdf);
  });

  test('other file paths are still refused on the web', () async {
    await expectLater(
      loader.load(const DocumentSource.file('/tmp/report.pdf')),
      throwsA(
        isA<DocumentException>().having(
          (error) => error.code,
          'code',
          DocumentErrorCode.fileNotFound,
        ),
      ),
    );
  });
}
