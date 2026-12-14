import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:document_viewer_plus/document_viewer_plus.dart';
import 'package:document_viewer_plus/src/rendering/pptx/pptx_adapter.dart';
import 'package:document_viewer_plus/src/rendering/pptx/pptx_deck.dart';
import 'package:document_viewer_plus/src/rendering/source_loader.dart';
import 'package:document_viewer_plus/src/rendering/xlsx/xlsx_adapter.dart';
import 'package:document_viewer_plus/src/rendering/xlsx/xlsx_workbook.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers.dart';

/// How many clearly different colors a thumbnail shows.
///
/// Nearby pixels are grouped so anti-aliasing does not inflate the count.
Future<int> _colorCount(Uint8List png) async {
  final codec = await ui.instantiateImageCodec(png);
  final frame = await codec.getNextFrame();
  final image = frame.image;
  final bytes = await image.toByteData();
  final colors = <int>{};
  final stepX = math.max(1, image.width ~/ 24);
  final stepY = math.max(1, image.height ~/ 24);
  for (var y = 0; y < image.height; y += stepY) {
    for (var x = 0; x < image.width; x += stepX) {
      final index = (y * image.width + x) * 4;
      final red = bytes!.getUint8(index) >> 4;
      final green = bytes.getUint8(index + 1) >> 4;
      final blue = bytes.getUint8(index + 2) >> 4;
      colors.add((red << 8) | (green << 4) | blue);
    }
  }
  image.dispose();
  codec.dispose();
  return colors.length;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('colorful Office samples keep several painted fills', () async {
    final deck = PptxDeck.parse(fixtureBytes('colorful.pptx'));
    expect(deck.slides, hasLength(2));
    expect(deck.slides.first.text, contains('Color Studio'));
    expect(deck.slides.last.text, contains('Spring'));
    final slideFills = <ui.Color>{
      for (final slide in deck.slides) ...[
        slide.background,
        for (final shape in slide.shapes)
          if (shape.fill != null) shape.fill!,
      ],
    };
    expect(slideFills.length, greaterThanOrEqualTo(6));

    final book = XlsxWorkbook.parse(fixtureBytes('colorful.xlsx'));
    expect(book.sheets, hasLength(2));
    expect(book.sheets.first.text, contains('Coral'));
    expect(book.sheets.last.text, contains('Summer'));
    final cellFills = <ui.Color>{
      for (final row in book.sheets.first.rows)
        for (final cell in row)
          if (cell.style.fill != null) cell.style.fill!,
    };
    expect(cellFills.length, greaterThanOrEqualTo(6));

    final archive = ZipDecoder().decodeBytes(fixtureBytes('colorful.docx'));
    final document = archive.findFile('word/document.xml');
    final picture = archive.findFile('word/media/bands.png');
    expect(document, isNotNull);
    expect(picture, isNotNull);
    final xml = utf8.decode(document!.content);
    expect(xml, contains('Color Studio'));
    expect(xml, contains('w:fill="E15A4A"'));
    expect(picture!.content.first, 0x89);

    final pptx = await const PptxRendererAdapter().open(
      LoadedFile(
        path: fixturePath('colorful.pptx'),
        format: DocumentFormat.pptx,
        cacheKey: 'colorful-pptx',
      ),
    );
    final pptxPng = await pptx.renderThumbnail(
      pageIndex: 0,
      maxWidth: 640,
      maxHeight: 360,
    );
    expect(await _colorCount(pptxPng), greaterThanOrEqualTo(6));
    await pptx.dispose();

    final xlsx = await const XlsxRendererAdapter().open(
      LoadedFile(
        path: fixturePath('colorful.xlsx'),
        format: DocumentFormat.xlsx,
        cacheKey: 'colorful-xlsx',
      ),
    );
    final xlsxPng = await xlsx.renderThumbnail(
      pageIndex: 0,
      maxWidth: 640,
      maxHeight: 360,
    );
    expect(await _colorCount(xlsxPng), greaterThanOrEqualTo(6));
    await xlsx.dispose();
  });

  test('colorful PDF renders more than one color', () async {
    final loader = SourceLoader(const DocumentRendererConfig());
    final opened = await testPdfAdapter.open(
      await loader.load(DocumentSource.file(fixturePath('colorful.pdf'))),
    );
    expect(opened.info.pageCount, 2);
    final text = (await opened.extractText()).join('\n');
    expect(text, contains('Color Studio'));
    expect(text, contains('Spring'));
    // Bookmarks, so the example's Outline button is usable.
    final outline = await opened.loadOutline();
    expect(outline.map((e) => (e.title, e.pageIndex)), [
      ('Color Studio', 0),
      ('Seasons', 1),
    ]);
    expect(outline.first.children.single.title, 'Swatches');
    final png = await opened.renderThumbnail(
      pageIndex: 0,
      maxWidth: 480,
      maxHeight: 640,
    );
    expect(await _colorCount(png), greaterThanOrEqualTo(6));
    final second = await opened.renderThumbnail(
      pageIndex: 1,
      maxWidth: 480,
      maxHeight: 640,
    );
    expect(await _colorCount(second), greaterThanOrEqualTo(4));
    await opened.dispose();
  });
}
