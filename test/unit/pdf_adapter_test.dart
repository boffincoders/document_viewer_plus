// Runs real PDFium (through pdfrx's Dart initialisation) on the host.
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:document_viewer_plus/document_viewer_plus.dart';
import 'package:document_viewer_plus/src/rendering/cancellation.dart';
import 'package:document_viewer_plus/src/rendering/pdf/pdf_adapter.dart';
import 'package:document_viewer_plus/src/rendering/renderer_adapter.dart';
import 'package:document_viewer_plus/src/rendering/source_loader.dart';
import 'package:flutter/widgets.dart' show Axis, Offset, Rect, Size;
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart';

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

  group('zoom limits', () {
    ViewerBinding binding({double? min, double? max}) => ViewerBinding(
      initialPageIndex: 0,
      onAttach: (_) {},
      onDetach: (_) {},
      onPageChanged: (_) {},
      onZoomChanged: (_) {},
      minZoom: min,
      maxZoom: max,
    );

    test('canvas color follows the theme unless the app sets one', () {
      expect(pdfCanvasColor(null, darkMode: false), pdfViewerBackground);
      expect(pdfCanvasColor(null, darkMode: true), pdfDarkViewerBackground);
      const custom = ui.Color(0xFF112233);
      expect(pdfCanvasColor(custom, darkMode: true), custom);
    });

    test('keep pdfrx defaults when the app sets none', () {
      expect(pdfSizeDelegate(binding()), isNull);
    });

    test('use the app limits', () {
      final both =
          pdfSizeDelegate(binding(min: 0.5, max: 3))!
              as PdfViewerSizeDelegateProviderLegacy;
      expect(both.minScale, 0.5);
      expect(both.maxScale, 3);
      expect(both.useAlternativeFitScaleAsMinScale, isFalse);

      final maxOnly =
          pdfSizeDelegate(binding(max: 2))!
              as PdfViewerSizeDelegateProviderLegacy;
      expect(maxOnly.maxScale, 2);
      expect(maxOnly.useAlternativeFitScaleAsMinScale, isTrue);
    });

    test('clampZoom falls back to the format defaults', () {
      expect(binding().clampZoom(9, 0.25, 5), 5);
      expect(binding(min: 2).clampZoom(1, 0.25, 5), 2);
      expect(binding(max: 0.1).clampZoom(1, 0.25, 5), 0.25);
    });
  });

  group('current page', () {
    // Three 100-wide pages side by side with 10 between them.
    const pages = [
      Rect.fromLTWH(10, 0, 100, 140),
      Rect.fromLTWH(120, 0, 100, 140),
      Rect.fromLTWH(230, 0, 100, 140),
    ];
    const document = Size(340, 140);

    test('is the page under the line 30% into the view', () {
      expect(
        pdfCurrentPage(
          const Rect.fromLTWH(0, 0, 150, 140),
          pages,
          document,
          Axis.horizontal,
        ),
        1,
      );
      expect(
        pdfCurrentPage(
          const Rect.fromLTWH(110, 0, 150, 140),
          pages,
          document,
          Axis.horizontal,
        ),
        2,
      );
    });

    test('is the last page at the end and the first when all fits', () {
      // Scrolled to the end: page 1 is cut off, every page is in view.
      expect(
        pdfCurrentPage(
          const Rect.fromLTWH(40, 0, 300, 140),
          pages,
          document,
          Axis.horizontal,
        ),
        3,
      );
      expect(
        pdfCurrentPage(
          const Rect.fromLTWH(0, 0, 340, 140),
          pages,
          document,
          Axis.horizontal,
        ),
        1,
      );
      expect(
        pdfCurrentPage(Rect.zero, const [], document, Axis.horizontal),
        isNull,
      );
    });

    test('reads down the page when vertical', () {
      const column = [
        Rect.fromLTWH(0, 10, 100, 140),
        Rect.fromLTWH(0, 160, 100, 140),
      ];
      expect(
        pdfCurrentPage(
          const Rect.fromLTWH(0, 140, 100, 100),
          column,
          const Size(100, 310),
          Axis.vertical,
        ),
        2,
      );
    });
  });

  group('turned pages', () {
    test('a point turns with the page', () {
      const point = Offset(0.2, 0.1);
      expect(turnPoint(point, 0), point);
      expect(turnPoint(point, 1), const Offset(0.9, 0.2));
      expect(turnPoint(point, 2), const Offset(0.8, 0.9));
      expect(turnPoint(point, 3), const Offset(0.1, 0.8));
      for (var turns = 0; turns < 4; turns++) {
        final back = turnPoint(turnPoint(point, turns), -turns);
        expect(back.dx, closeTo(point.dx, 1e-9));
        expect(back.dy, closeTo(point.dy, 1e-9));
      }
    });

    test('fit the width, or the whole page when scrolling sideways', () {
      const view = Size(400, 800);
      expect(pdfFitZoom(const Size(800, 400), view, Axis.vertical), 0.5);
      expect(pdfFitZoom(const Size(400, 1600), view, Axis.vertical), 1);
      expect(pdfFitZoom(const Size(400, 1600), view, Axis.horizontal), 0.5);
    });

    test('a short page starts at its start, a long one fills the view', () {
      const page = Rect.fromLTWH(10, 1000, 400, 600);
      const middle = Offset(0.5, 0.5);
      expect(
        pdfViewCenter(page, middle, const Size(400, 800), Axis.vertical),
        const Offset(210, 1400),
      );
      expect(
        pdfViewCenter(page, middle, const Size(400, 200), Axis.vertical),
        const Offset(210, 1300),
      );
      expect(
        pdfViewCenter(
          page,
          const Offset(0.5, 1),
          const Size(400, 200),
          Axis.vertical,
        ),
        const Offset(210, 1500),
      );
      expect(
        pdfViewCenter(page, Offset.zero, const Size(100, 600), Axis.horizontal),
        const Offset(60, 1000),
      );
    });

    test('text, search and thumbnails do not depend on the turn', () async {
      final opened = await testPdfAdapter.open(
        await load(DocumentSource.file(fixturePath('article.pdf'))),
      ) as PdfOpenedDocument;
      addTearDown(opened.dispose);
      final upright = await opened.document.pages.first.loadStructuredText();
      final size = opened.document.pages.first.size;
      opened.quarterTurns = 1;
      expect(opened.document.pages.first.size, size.flipped);
      expect(opened.document.pages, hasLength(3));
      final turned = await opened.document.pages.first.loadStructuredText();
      expect(turned.fullText, upright.fullText);
      expect(turned.charRects, upright.charRects);
      expect(await opened.search('rainwater harvesting'), hasLength(4));
      final thumbnail = await _pngSize(
        await opened.renderThumbnail(
          pageIndex: 0,
          maxWidth: 200,
          maxHeight: 200,
        ),
      );
      expect(thumbnail.height, 200);

      opened.quarterTurns = 0;
      expect(opened.document.pages.first.size, size);
    });

    test('turn on from the rotation the file gives them', () async {
      final opened = await testPdfAdapter.open(
        await load(DocumentSource.file(fixturePath('rotated.pdf'))),
      ) as PdfOpenedDocument;
      addTearDown(opened.dispose);
      final before = opened.document.pages.first;
      opened.quarterTurns = 3;
      final after = opened.document.pages.first;
      expect(after.rotation.index, (before.rotation.index + 3) % 4);
      expect(after.size, before.size.flipped);
    });
  });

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

  test('an unclear open error is tried again, a clear one is not', () async {
    Future<int> attempts(List<PdfException> errors) async {
      var opens = 0;
      try {
        await withClearPdfError(() async {
          if (opens < errors.length) {
            throw errors[opens++];
          }
          opens++;
        });
      } on PdfException catch (error) {
        expect(error, same(errors[opens - 1]));
      }
      return opens;
    }

    const overwritten = PdfException('unclear', 126);
    const damaged = PdfException('damaged', 3);
    const locked = PdfPasswordException('locked');
    expect(await attempts([overwritten, locked]), 2);
    expect(await attempts([overwritten]), 2);
    expect(await attempts([damaged, overwritten]), 1);
    expect(await attempts([locked, overwritten]), 1);
    expect(await attempts([const PdfException('no code'), locked]), 1);
    expect(await attempts(List.filled(9, overwritten)), 5);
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

  group('text', () {
    late PdfOpenedDocument article;

    setUp(() async {
      article = await testPdfAdapter.open(
        await load(DocumentSource.file(fixturePath('article.pdf'))),
      ) as PdfOpenedDocument;
    });
    tearDown(() => article.dispose());

    test('extracts the text of every page', () async {
      final pages = await article.extractText();
      expect(pages, hasLength(3));
      expect(pages.first, startsWith('Rainwater Harvesting in Small Towns'));
      expect(pages[1], contains('Costs and Savings'));
      expect(pages.last, contains('more resilient during droughts'));
      expect(article.info.capabilities.text, isTrue);
    });

    test('finds matches with their positions on the page', () async {
      final matches = await article.search('rainwater harvesting');
      expect(matches.map((m) => m.pageIndex), [0, 0, 1, 2]);
      expect(matches.first.text, 'Rainwater Harvesting');
      for (final match in matches) {
        final bounds = (await article.boundsOf(match))!;
        expect(bounds.right, greaterThan(bounds.left));
        expect(bounds.top, greaterThan(bounds.bottom));
      }
      // A phrase that wraps onto the next line still matches.
      expect(await article.search('stores it for later use'), hasLength(1));
      expect(await article.search('RAINWATER', caseSensitive: true), isEmpty);
      expect(await article.search('tank', maxMatches: 2), hasLength(2));
    });

    test('finds the lines a highlight marks', () async {
      final text = (await article.extractText()).first;
      final start = text.indexOf('Rainwater Harvesting in');
      final one = await article.highlightLines(
        DocumentHighlight(pageIndex: 0, start: start, end: start + 9),
      );
      expect(one, isNotEmpty);
      final match = (await article.search('Rainwater')).first;
      final word = (await article.boundsOf(match))!;
      expect(one.first.left, closeTo(word.left, 0.5));
      expect(one.last.right, closeTo(word.right, 0.5));

      // Text over several lines has an area for each, not one large box.
      final many = await article.highlightLines(
        DocumentHighlight(pageIndex: 0, start: start, end: start + 300),
      );
      final heights = [for (final line in many) line.height];
      expect(
        {for (final line in many) line.bottom.round()}.length,
        greaterThan(2),
      );
      expect(heights.every((height) => height < 40), isTrue);

      // Places that are not in the document mark nothing.
      for (final (page, from, to) in [(9, 0, 4), (0, 1 << 20, 1 << 21)]) {
        expect(
          await article.highlightLines(
            DocumentHighlight(pageIndex: page, start: from, end: to),
          ),
          isEmpty,
        );
      }
    });

    test('searches the same text that has the places', () async {
      for (final name in ['article.pdf', 'colorful.pdf', 'rotated.pdf']) {
        final opened = await testPdfAdapter.open(
          await load(DocumentSource.file(fixturePath(name))),
        ) as PdfOpenedDocument;
        final texts = await opened.extractText();
        for (final (index, page) in opened.document.pages.indexed) {
          final structured = await page.loadStructuredText();
          expect(texts[index], structured.fullText, reason: '$name $index');
        }
        await opened.dispose();
        // Nothing is read from a closed document.
        expect(
          await opened.boundsOf(
            const DocumentSearchMatch(
              pageIndex: 0,
              start: 0,
              end: 1,
              text: 'a',
              context: 'a',
            ),
          ),
          isNull,
        );
      }
    });

    test('finds places on more pages than it keeps', () async {
      final opened = await testPdfAdapter.open(
        await load(
          DocumentSource.bytes(
            pdfWithPages([for (var i = 0; i < 40; i++) 'needle $i']),
            name: 'many.pdf',
          ),
        ),
      ) as PdfOpenedDocument;
      addTearDown(opened.dispose);
      final matches = await opened.search('needle');
      expect(matches, hasLength(40));
      final first = await opened.boundsOf(matches.first);
      expect(first!.left, closeTo(20, 2));
      for (final match in matches) {
        expect(await opened.boundsOf(match), isNotNull);
      }
      expect(await opened.boundsOf(matches.first), first);
    });

    test('stops when cancelled', () async {
      final token = CancellationToken()..cancel();
      await expectLater(
        article.search('tank', cancellation: token),
        throwsA(_code(DocumentErrorCode.cancelled)),
      );
    });
  });
}
