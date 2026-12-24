import 'dart:math';
import 'dart:typed_data';

import 'package:document_viewer_plus/document_viewer_plus.dart';
import 'package:document_viewer_plus/src/rendering/office/compound_file.dart';
import 'package:document_viewer_plus/src/rendering/office/office_art.dart';
import 'package:document_viewer_plus/src/rendering/office/office_format.dart';
import 'package:document_viewer_plus/src/rendering/ppt/ppt_package.dart';
import 'package:document_viewer_plus/src/rendering/pptx/pptx_adapter.dart';
import 'package:document_viewer_plus/src/rendering/pptx/pptx_deck.dart';
import 'package:document_viewer_plus/src/rendering/source_loader.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers.dart';

Matcher _fails(DocumentErrorCode code) => throwsA(
  isA<DocumentException>().having((error) => error.code, 'code', code),
);

/// Where the bytes [pattern] stand in [bytes], from [from] on.
int _find(Uint8List bytes, List<int> pattern, [int from = 0]) {
  for (var at = from; at + pattern.length <= bytes.length; at++) {
    if ([for (var i = 0; i < pattern.length; i++) bytes[at + i] == pattern[i]]
        .every((same) => same)) {
      return at;
    }
  }
  throw StateError('Not found');
}

List<int> _utf16(String text) => [
  for (final unit in text.codeUnits) ...[unit & 0xFF, unit >> 8],
];

/// sample.ppt after [change].
Uint8List _changed(void Function(Uint8List bytes) change) {
  final bytes = Uint8List.fromList(fixtureBytes('sample.ppt'));
  change(bytes);
  return bytes;
}

/// The token of the stream with the last edit: it says that nothing is
/// encrypted.
const List<int> _openToken = [0x5F, 0xC0, 0x91, 0xE3];

void main() {
  final deck = PptxDeck.parsePpt(fixtureBytes('sample.ppt'));
  final [title, lists, shapes, dark] = deck.slides;

  PptxShape shape(PptxSlide slide, String text) =>
      slide.shapes.firstWhere((shape) => shape.text.startsWith(text));

  test('the slides, their size and the text of the last save are read', () {
    expect(deck.size, const Size(960, 720));
    expect(
      [for (final slide in deck.slides) slide.title],
      ['Rain & wind', 'Harvesting rainwater', 'Shapes', 'The end'],
    );
    expect(title.text, contains('A presentation of PowerPoint 97\nSecond'));
  });

  test('titles take their place in the style of the master', () {
    final heading = shape(lists, 'Harvesting');
    expect(heading.rect.topLeft.dx, 48);
    expect(heading.rect.top, closeTo(173 / 6, 0.01));
    expect(heading.rect.size, const Size(864, 120));
    expect(heading.fillStyle, isNull);
    final paragraph = heading.body!.paragraphs.single;
    expect(heading.body!.verticalAlign, 0);
    expect(paragraph.align, TextAlign.center);
    expect(paragraph.lineHeight, 0.9);
    final run = paragraph.runs.single;
    expect(run.bold, isTrue);
    expect(run.font, 'Georgia');
    expect(run.fontSize, 44 * 4 / 3);
    expect(run.color, const Color(0xFF1E3A8A));
  });

  test('title slides follow the title master', () {
    final [dot, ...] = title.shapes;
    expect(dot.geometry, 'ellipse');
    // This master leaves out the bar of the other one.
    expect(title.shapes, hasLength(3));
    expect(title.backgroundFill!.colors, [
      const Color(0xFFFFFFFF),
      const Color(0xFFD8E8FF),
    ]);
    // Centered text has a size of its own and no bullets.
    final second = shape(title, 'A presentation').body!.paragraphs.single;
    expect(second.bullet, isNull);
    expect(second.align, TextAlign.center);
    expect(second.runs.first.fontSize, 32 * 4 / 3);
  });

  test('lists have the bullets, numbers and levels of the file', () {
    final paragraphs = shape(lists, 'Collect').body!.paragraphs;
    expect(
      [for (final paragraph in paragraphs) paragraph.bullet?.text],
      ['•', '–', '✓', '3)', '4)', '5)'],
    );
    expect(paragraphs[0].bullet!.color, const Color(0xFFF59E0B));
    // The text itself moved the first level; the second is the master's.
    expect((paragraphs[0].indent, paragraphs[0].hanging), (40, 40));
    expect((paragraphs[1].indent, paragraphs[1].hanging), (78, 30));
    expect(paragraphs[5].runs.single.text, 'Store – 1,000 litres');
  });

  test('formatted text keeps its formatting and its links', () {
    final [first, last] = shape(lists, 'Bold').body!.paragraphs;
    PptxRun run(String text) =>
        first.runs.firstWhere((run) => run.text == text);
    expect(run('Bold,').bold, isTrue);
    expect(run('italic,').italic, isTrue);
    expect(run('red').underline, isTrue);
    expect(run('red').color, const Color(0xFFDC2626));
    expect(run('2').raised, -1);
    expect(
      run('Read more').link,
      Uri.parse('https://example.com/rain?a=1&b=2'),
    );
    expect(run('Read more').color, const Color(0xFF0369A1));
    expect(run('the end').slideLink, 3);
    expect(first.exactLineHeight, 40);
    expect(first.spaceAfter, first.runs.first.fontSize / 2);
    expect(last.align, TextAlign.right);
  });

  test('the date, footer and number stand where the master puts them', () {
    expect(lists.text, endsWith('24 December\nBoffin Coders\n2\n'));
    final number = lists.shapes.last;
    expect(number.rect, const Rect.fromLTWH(688, 656, 224, 50));
    // This slide shows only its number, and the title slide nothing.
    expect(shapes.text, isNot(contains('Boffin')));
    expect(shapes.text, endsWith('\n3\n'));
    expect(title.text, isNot(contains('Boffin')));
  });

  test('shapes keep their outline, colors, turn and links', () {
    final button = shape(shapes, 'To the start');
    expect(button.geometry, 'roundRect');
    expect(button.adjust['adj'], 25000);
    expect(button.fillStyle!.colors.single, const Color(0xFFF59E0B));
    expect(button.line!.width, 2);
    expect(button.slideLink, 0);
    final ellipse = shapes.shapes.firstWhere(
      (shape) => shape.geometry == 'ellipse',
    );
    expect(ellipse.rotation, closeTo(pi / 6, 0.001));
    // The second color is the first one, half as dark.
    expect(ellipse.fillStyle!.colors, [
      const Color(0xFF2563EB),
      const Color(0xFF92B1F5),
    ]);
    final arrow = shapes.shapes.firstWhere((shape) => shape.geometry == 'line');
    expect(arrow.line!.endArrow, isTrue);
    expect(arrow.line!.dashes, isNotEmpty);
    final drawn = shapes.shapes.firstWhere((shape) => shape.outline != null);
    expect(drawn.outline!(const Size(100, 160))!.getBounds().height, 160);
    final words = shape(shapes, 'Water').body!.paragraphs.single.runs.single;
    expect(words.color, const Color(0xFFFF0000));
    expect(words.fontSize, 48);
  });

  test('faces, buttons and round ends are not drawn as rectangles', () {
    expect(
      shapes.shapes.map((shape) => shape.geometry),
      containsAll(['smileyFace', 'flowChartDelay', 'actionButtonForwardNext']),
    );
  });

  test('outlines are read when their size leaves out the head', () {
    final sign = shapes.shapes.lastWhere((shape) => shape.outline != null);
    expect(sign.rect.left, 304);
    final path = sign.outline!(const Size(100, 100))!;
    expect(path.getBounds(), const Rect.fromLTWH(0, 0, 100, 100));
    expect(path.contains(const Offset(50, 50)), isTrue);
    expect(path.contains(const Offset(10, 10)), isFalse);
  });

  test('hidden shapes stay hidden', () {
    expect(shapes.text, isNot(contains('Hidden')));
    expect(shapes.shapes.where((shape) => shape.text == 'Hidden'), isEmpty);
  });

  test('characters of symbol fonts become ordinary ones', () {
    expect(shape(lists, 'Bold').text, endsWith('Right →'));
  });

  test('tables are groups of cells', () {
    final month = shape(shapes, 'Month');
    final july = shape(shapes, '515');
    expect(month.rect, const Rect.fromLTWH(48, 300, 200, 60));
    expect(july.rect, const Rect.fromLTWH(248, 420, 200, 60));
    expect(month.fillStyle!.colors.single, const Color(0xFF2563EB));
    expect(
      month.body!.paragraphs.single.runs.single.color,
      const Color(0xFFFFFFFF),
    );
  });

  test('pictures are read, also as a fill, and missing ones left out', () {
    final pictures = shapes.shapes
        .where((shape) => shape.imageBytes != null)
        .toList();
    expect(pictures, hasLength(3));
    expect(pictures[0].imageBytes!.sublist(1, 4), 'PNG'.codeUnits);
    expect(pictures[0].crop.left, 0.25);
    expect(pictures[0].link!.host, 'example.com');
    expect(pictures[1].imageBytes!.sublist(0, 4), [0xD7, 0xCD, 0xC6, 0x9A]);
    expect(pictures[2].imageBytes, same(pictures[0].imageBytes));
    expect(pictures[2].line, isNotNull);
  });

  test('a slide can have colors and a background of its own', () {
    expect(lists.background, const Color(0xFFFFFFFF));
    expect(dark.background, const Color(0xFF111827));
    expect(
      shape(dark, 'The end').body!.paragraphs.single.runs.single.color,
      const Color(0xFFFBBF24),
    );
    final box = shape(dark, 'Colors');
    expect(box.fillStyle!.colors.single, const Color(0xFF10B981));
    expect(box.body!.wrap, isFalse);
    // The bar of the master follows.
    expect(dark.shapes.first.fillStyle!.colors.single, const Color(0xFF10B981));
  });

  test('the adapter searches and draws slides', () async {
    const adapter = PptRendererAdapter();
    expect(DocumentRenderer.isSupported(adapter.format), isTrue);
    final opened = await adapter.open(
      LoadedFile(
        path: fixturePath('sample.ppt'),
        format: DocumentFormat.ppt,
        cacheKey: 'ppt',
      ),
    );
    addTearDown(opened.dispose);
    expect(opened.info.format, DocumentFormat.ppt);
    expect(opened.info.capabilities, adapter.capabilities);
    expect(opened.info.pageCount, 4);
    expect((await opened.search('gutters')).single.pageIndex, 1);
  });

  test('a presentation with a password says so', () {
    expect(
      () => PptxDeck.parsePpt(
        _changed(
          (bytes) => bytes.setAll(_find(bytes, _openToken), const [
            0xDF, 0xC4, 0xD1, 0xF3, //
          ]),
        ),
      ),
      _fails(DocumentErrorCode.passwordRequired),
    );
    expect(
      () => PptxDeck.parsePpt(fixtureBytes('encrypted.xlsx')),
      _fails(DocumentErrorCode.passwordRequired),
    );
  });

  test('a file that does not say where its last edit is can be read', () {
    final bytes = _changed((bytes) {
      final token = _find(bytes, _openToken);
      bytes.fillRange(token + 4, token + 8, 0);
    });
    expect(PptxDeck.parsePpt(bytes).slides.first.title, 'Rain & wind');
  });

  test('other files, damaged ones and too many slides are refused', () {
    for (final bytes in [
      fixtureBytes('sample.doc'),
      fixtureBytes('sample.pdf'),
      // The records of all edits have another type.
      _changed((bytes) {
        for (var i = 0; i < 2; i++) {
          bytes[_find(bytes, const [0, 0, 0xF5, 0x0F, 0x1C]) + 2] = 0xF4;
        }
      }),
    ]) {
      expect(
        () => PptxDeck.parsePpt(bytes),
        _fails(DocumentErrorCode.invalidFile),
      );
    }
    expect(
      () => pptParts(fixtureBytes('sample.ppt'), maxSlides: 3),
      _fails(DocumentErrorCode.tooLarge),
    );
  });

  test('the format is found from the contents', () {
    final bytes = fixtureBytes('sample.ppt');
    expect(identifyOffice(bytes), DocumentFormat.ppt);
    expect(CompoundFile(bytes).hasStream('Pictures'), isTrue);
    expect(_find(bytes, _utf16('The first title')), isPositive);
    expect(title.text, isNot(contains('The first title')));
  });

  // Two halves, so that they can run beside each other.
  for (final seed in [1, 2]) {
    test('random damage only fails with a DocumentException ($seed)', () {
      final original = fixtureBytes('sample.ppt');
      final random = Random(seed);
      for (var round = 0; round < 750; round++) {
        final bytes = Uint8List.fromList(original);
        for (var i = 0; i < 1 + round % 8; i++) {
          bytes[random.nextInt(bytes.length)] = random.nextInt(256);
        }
        try {
          PptxDeck.parsePpt(
            round % 4 != 0
                ? bytes
                : bytes.sublist(0, 1 + random.nextInt(bytes.length)),
          );
        } on DocumentException {
          // Expected for some damage.
        }
      }
    });
  }

  group('drawing settings', () {
    test('a shape takes only what it leaves out', () {
      final parent = ArtShape()
        ..options.addAll({0x181: 1, 0x1BF: 0x00110011, 0x85: 2})
        ..long[0xC0] = Uint8List(2);
      final shape = ArtShape()
        ..options.addAll({0x181: 7, 0x1BF: 0x00100000})
        ..inherit(parent);
      expect(shape.options[0x181], 7);
      expect(shape.options[0x85], 2);
      expect(shape.long, contains(0xC0));
      expect(shape.filled, isFalse);
      expect(shape.options[0x1BF], 0x00110001);
    });

    test('colors come from the scheme and from other colors', () {
      final shape = ArtShape()
        ..scheme = const ['ffffff', '102030']
        ..options[0x181] = 0x08000001;
      expect(artRgb(shape, 0x00332211), '112233');
      expect(artRgb(shape, 0x08000000), 'ffffff');
      expect(artRgb(shape, 0x08000009), isNull);
      expect(artRgb(shape, 0x108001F0), '081018');
      expect(artRgb(shape, 0x100000F0), '102030');
      expect(artRgb(shape, 0x108001F2), isNull);
      expect(artRgb(shape, null), isNull);
    });

    test('a shape filled with the background is see-through', () {
      final shape = ArtShape()..options[0x180] = 9;
      expect(artFill(shape), '<a:noFill/>');
    });
  });
}
