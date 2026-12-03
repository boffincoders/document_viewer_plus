// Runs real PDFium (through pdfrx's Dart initialisation) on the host.
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:document_viewer_plus/document_viewer_plus.dart';
import 'package:document_viewer_plus/src/rendering/cancellation.dart';
import 'package:document_viewer_plus/src/rendering/pdf/pdf_adapter.dart';
import 'package:document_viewer_plus/src/rendering/source_loader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart' show PdfException, PdfPasswordException;

import '../helpers.dart';

TypeMatcher<DocumentException> _code(DocumentErrorCode code) =>
    isA<DocumentException>().having((e) => e.code, 'code', code);

Future<ui.Size> _pngSize(List<int> png) async {
  final codec = await ui.instantiateImageCodec(Uint8List.fromList(png));
  final frame = await codec.getNextFrame();
  final size = ui.Size(
    frame.image.width.toDouble(),
    frame.image.height.toDouble(),
  );
  frame.image.dispose();
  codec.dispose();
  return size;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final loader = SourceLoader(const DocumentRendererConfig());

  Future<LoadedDocument> load(DocumentSource source) => loader.load(source);

  test('opens files and bytes and reports pages', () async {
    for (final source in [
      DocumentSource.file(fixturePath('sample.pdf')),
      DocumentSource.bytes(fixtureBytes('sample.pdf')),
    ]) {
      final opened = await testPdfAdapter.open(await load(source));
      expect(opened.info.format, DocumentFormat.pdf);
      expect(opened.info.pageCount, 3);
      expect(opened.info.isEncrypted, isFalse);
      expect(opened.info.capabilities, pdfCapabilities);
      await opened.dispose();
      await opened.dispose(); // safe twice
    }
    expect(testPdfAdapter.format, DocumentFormat.pdf);
    expect(testPdfAdapter.capabilities.anyPageThumbnail, isTrue);
  });

  test('renders PNG thumbnails that preserve the aspect ratio', () async {
    final opened = await testPdfAdapter.open(
      await load(DocumentSource.file(fixturePath('sample.pdf'))),
    );
    addTearDown(opened.dispose);
    // Page 2 is A5 portrait (420 x 595), page 3 is landscape (792 x 612).
    final portrait = await opened.renderThumbnail(
      pageIndex: 1,
      maxWidth: 200,
      maxHeight: 200,
    );
    expect(portrait.sublist(0, 4), [137, 80, 78, 71]);
    final pSize = await _pngSize(portrait);
    expect(pSize.height, 200);
    expect(pSize.width, closeTo(200 * 420 / 595, 1));
    final landscape = await opened.renderThumbnail(
      pageIndex: 2,
      maxWidth: 200,
      maxHeight: 200,
    );
    final lSize = await _pngSize(landscape);
    expect(lSize.width, 200);
    expect(lSize.height, closeTo(200 * 612 / 792, 1));
  });

  test('rotated pages render with swapped dimensions', () async {
    final opened = await testPdfAdapter.open(
      await load(DocumentSource.file(fixturePath('rotated.pdf'))),
    );
    addTearDown(opened.dispose);
    final size = await _pngSize(
      await opened.renderThumbnail(pageIndex: 0, maxWidth: 300, maxHeight: 300),
    );
    expect(size.width, 300);
    expect(size.height, closeTo(300 * 612 / 792, 1));
  });

  test('page indices outside the document fail', () async {
    final opened = await testPdfAdapter.open(
      await load(DocumentSource.file(fixturePath('sample.pdf'))),
    );
    addTearDown(opened.dispose);
    for (final index in [-1, 3]) {
      await expectLater(
        opened.renderThumbnail(pageIndex: index, maxWidth: 10, maxHeight: 10),
        throwsA(_code(DocumentErrorCode.pageOutOfRange)),
      );
    }
  });

  test('a cancelled render reports cancellation', () async {
    final opened = await testPdfAdapter.open(
      await load(DocumentSource.file(fixturePath('sample.pdf'))),
    );
    addTearDown(opened.dispose);
    final token = CancellationToken()..cancel();
    await expectLater(
      opened.renderThumbnail(
        pageIndex: 0,
        maxWidth: 100,
        maxHeight: 100,
        cancellation: token,
      ),
      throwsA(_code(DocumentErrorCode.cancelled)),
    );
  });

  test('damaged files are invalidFile', () async {
    await expectLater(
      testPdfAdapter.open(
        await load(DocumentSource.file(fixturePath('corrupt.pdf'))),
      ),
      throwsA(_code(DocumentErrorCode.invalidFile)),
    );
  });

  test('encrypted files need the right password', () async {
    final loaded = await load(
      DocumentSource.file(fixturePath('encrypted.pdf')),
    );
    await expectLater(
      testPdfAdapter.open(loaded),
      throwsA(
        _code(DocumentErrorCode.passwordRequired)
            .having((e) => e.message, 'message', contains('needs a password')),
      ),
    );
    await expectLater(
      testPdfAdapter.open(loaded, password: 'wrong'),
      throwsA(
        _code(DocumentErrorCode.passwordRequired)
            .having((e) => e.message, 'message', contains('not correct')),
      ),
    );
    final opened = await testPdfAdapter.open(loaded, password: 'secret');
    expect(opened.info.isEncrypted, isTrue);
    expect(opened.info.pageCount, 3);
    await opened.dispose();
  });

  test('maps open errors to typed exceptions', () {
    const existing = DocumentException(DocumentErrorCode.tooLarge, 'x');
    expect(mapPdfOpenError(existing, passwordGiven: false), same(existing));
    expect(
      mapPdfOpenError(const PdfPasswordException('p'), passwordGiven: false),
      _code(DocumentErrorCode.passwordRequired),
    );
    expect(
      mapPdfOpenError(const FileSystemException('gone'), passwordGiven: false),
      _code(DocumentErrorCode.fileNotFound),
    );
    expect(
      mapPdfOpenError(const PdfException('bad'), passwordGiven: false),
      _code(DocumentErrorCode.invalidFile),
    );
  });
}
