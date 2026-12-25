import 'package:document_viewer_plus/src/rendering/doc/doc_parts.dart';
import 'package:document_viewer_plus/src/rendering/docx/docx_layout.dart';
import 'package:document_viewer_plus/src/rendering/docx/docx_reader.dart';
import 'package:document_viewer_plus/src/rendering/docx/docx_reading.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers.dart';

/// Text of 15 pixels in the square test font, with lines 20 pixels high.
const String _styles =
    '<w:styles><w:docDefaults><w:rPrDefault><w:rPr>'
    '<w:rFonts w:ascii="Test"/><w:sz w:val="22.5"/></w:rPr></w:rPrDefault>'
    '<w:pPrDefault><w:pPr>'
    '<w:spacing w:line="300" w:lineRule="exact"/></w:pPr></w:pPrDefault>'
    '</w:docDefaults></w:styles>';

/// A page 400 by 300 with margins of 50: ten lines of 20 letters.
const String _page =
    '<w:sectPr><w:pgSz w:w="6000" w:h="4500"/><w:pgMar w:top="750" '
    'w:bottom="750" w:left="750" w:right="750"/></w:sectPr>';

const double _slack = 0.1;

Future<DocxReading> _reading(DocxFile file) async =>
    DocxReading(file, await layoutDocx(file));

Future<DocxReading> _read(
  String body, {
  Map<String, String> parts = const {},
}) => _reading(
  parseDocx(
    wordFile('$body$_page', parts: {'word/styles.xml': _styles, ...parts}),
  ),
);

String _cell(String text) => '<w:tc>${wordParagraph(text)}</w:tc>';

String _table(List<List<String>> rows) =>
    '<w:tbl><w:tblGrid>'
    '${rows.first.map((_) => '<w:gridCol w:w="${4500 ~/ rows.first.length}"/>').join()}'
    '</w:tblGrid>'
    '${rows.map((row) => '<w:tr>${row.map(_cell).join()}</w:tr>').join()}'
    '</w:tbl>';

Rect _rectOf(DocxReadingPart part, String text) {
  for (final block in part.blocks) {
    for (final shape in block.shapes) {
      if (shape.text.contains(text)) {
        final rect = shape.rect;
        return Rect.fromLTWH(
          rect.left * block.scale,
          block.top + rect.top * block.scale,
          rect.width * block.scale,
          rect.height * block.scale,
        );
      }
    }
  }
  fail('"$text" is not in the part');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final name in [
    'report.docx',
    'features.docx',
    'colorful.docx',
    'sample.docx',
    'formatted.doc',
    'drawings.doc',
  ]) {
    test('$name has the same text at every width and fits it', () async {
      final bytes = fixtureBytes(name);
      final reading = await _reading(
        name.endsWith('.doc') ? parseDoc(bytes) : parseDocx(bytes),
      );
      final text = await reading.text();
      expect(text, hasLength(reading.pages.pages.length));
      expect(text.join().trim(), isNotEmpty);
      for (var i = 0; i < reading.length; i++) {
        for (final width in const [90.0, 180.0, 330.0, 640.0]) {
          final part = reading.layout(i, width);
          expect(part.text, text[i], reason: 'part $i at $width');
          var bottom = 0.0;
          for (final block in part.blocks) {
            expect(block.top, greaterThanOrEqualTo(bottom - _slack));
            bottom = block.top + block.size.height * block.scale;
            expect(
              block.size.width * block.scale,
              lessThanOrEqualTo(width + _slack),
            );
            for (final shape in block.shapes) {
              expect(shape.start, lessThanOrEqualTo(shape.end));
              expect(shape.end, lessThanOrEqualTo(part.text.length));
            }
          }
          expect(part.size.height, closeTo(bottom, _slack));
        }
      }
    });
  }

  test('a drawing without height keeps clear of the text', () async {
    final reading = await _reading(parseDoc(fixtureBytes('drawings.doc')));
    final blocks = reading.layout(0, 330).blocks;
    final line = blocks.firstWhere(
      (block) => block.shapes.any((shape) => shape.geometry == 'line'),
    );
    expect(line.shapes.single.rect.bottom, lessThanOrEqualTo(line.size.height));
  });

  test('text wraps at the width of the column', () async {
    final reading = await _read(wordParagraph('one two three four'));
    expect(_rectOf(reading.layout(0, 300), 'one').height, 20);
    expect(_rectOf(reading.layout(0, 150), 'one').height, 40);
  });

  test('parts start where the pages do', () async {
    final reading = await _read(
      [for (var i = 1; i <= 12; i++) wordParagraph('L$i')].join(),
    );
    expect(reading.length, 2);
    expect(await reading.text(), [
      [for (var i = 1; i <= 10; i++) 'L$i'].join('\n'),
      'L11\nL12',
    ]);
  });

  test('a table that goes on over pages is divided between rows', () async {
    final reading = await _read(
      _table([
        for (var i = 1; i <= 12; i++) ['A$i', 'B$i'],
      ]),
    );
    expect(reading.length, 2);
    final text = await reading.text();
    expect(text.first, endsWith('A10\tB10'));
    expect(text.last, 'A11\tB11\nA12\tB12');
  });

  test('rows of empty paragraphs are drawn as one', () async {
    final reading = await _read(
      wordParagraph('Top') +
          [for (var i = 0; i < 5; i++) '<w:p/>'].join() +
          wordParagraph('End'),
    );
    final part = reading.layout(0, 300);
    expect(_rectOf(part, 'End').top, 40);
  });

  test('a column is as wide as its longest word', () async {
    final reading = await _read(
      _table([
        ['abcdefgh', 'x', 'y'],
      ]),
    );
    final part = reading.layout(0, 200);
    expect(part.blocks.first.scale, 1);
    expect(_rectOf(part, 'abcdefgh').height, 20);
  });

  test('a table too wide for the column is drawn smaller', () async {
    final reading = await _read(
      _table([
        ['abcdefgh', 'abcdefgh', 'abcdefgh'],
      ]),
    );
    final part = reading.layout(0, 180);
    final block = part.blocks.first;
    expect(block.scale, lessThan(1));
    expect(block.size.width * block.scale, closeTo(180, _slack));
    // Nothing breaks inside a word.
    expect(_rectOf(part, 'abcdefgh').height, closeTo(20 * block.scale, _slack));
  });

  test('indents shrink with the column and keep room for numbers', () async {
    final reading = await _read(
      wordParagraph('far', '<w:ind w:left="2250"/>') +
          wordParagraph('item', '<w:ind w:left="750" w:hanging="375"/>'),
    );
    final part = reading.layout(0, 150);
    expect(_rectOf(part, 'far').left, closeTo(75, _slack));
    // Half of the 25 pixels before the number, and all 25 after it.
    expect(_rectOf(part, 'item').left, closeTo(12.5, _slack));
  });

  test('justified text is not stretched', () async {
    final reading = await _read(
      wordParagraph('one two three', '<w:jc w:val="both"/>'),
    );
    final shape = reading.layout(0, 150).blocks.first.shapes.first;
    expect(shape.body!.paragraphs.first.align, TextAlign.left);
  });

  test('headings and bookmarks have a place in the column', () async {
    final reading = await _read(
      '${wordParagraph('Intro')}'
      '${wordParagraph('Part', '<w:outlineLvl w:val="0"/>')}'
      '<w:p><w:bookmarkStart w:id="7" w:name="here"/><w:r><w:t>Goal</w:t>'
      '</w:r></w:p>'
      '<w:p><w:hyperlink w:anchor="here"><w:r><w:t>Go</w:t></w:r>'
      '</w:hyperlink></w:p>',
    );
    final part = reading.layout(0, 300);
    final heading = DocxReading.markOf(0);
    expect(reading.partOf(heading), 0);
    expect(part.marks[heading], 20);
    final link =
        part.blocks.last.shapes.first.body!.paragraphs.first.runs.first;
    expect(reading.partOf(link.slideLink!), 0);
    expect(part.marks[link.slideLink], 40);
  });

  test('the place of a character follows the lines', () async {
    final reading = await _read(
      wordParagraph('Top') + wordParagraph('one two three four'),
    );
    final part = reading.layout(0, 150);
    expect(part.topOf(part.text.indexOf('one')), 20);
    expect(part.topOf(part.text.indexOf('four')), 40);
    expect(part.topOf(part.text.length + 5), 0);
  });

  test('notes stand below the part that refers to them', () async {
    final reading = await _read(
      '<w:p><w:r><w:t>Body</w:t></w:r><w:r><w:footnoteReference w:id="2"/>'
      '</w:r></w:p>${wordParagraph('After')}',
      parts: {
        'word/footnotes.xml':
            '<w:footnotes><w:footnote w:id="2">'
            '${wordParagraph('A note')}</w:footnote></w:footnotes>',
      },
    );
    final part = reading.layout(0, 300);
    expect(
      _rectOf(part, 'A note').top,
      greaterThan(_rectOf(part, 'After').bottom),
    );
  });

  test('a page-size drawing behind the text is left out', () async {
    String art(int height, String behind) =>
        '<w:p><w:r><w:drawing><wp:anchor behindDoc="$behind">'
        '<wp:positionH relativeFrom="page"><wp:posOffset>0</wp:posOffset>'
        '</wp:positionH><wp:positionV relativeFrom="page"><wp:posOffset>0'
        '</wp:posOffset></wp:positionV><wp:extent cx="2857500" cy="$height"/>'
        '<a:graphic><a:graphicData><wps:wsp><wps:spPr><a:xfrm><a:off x="0" '
        'y="0"/><a:ext cx="2857500" cy="$height"/></a:xfrm><a:prstGeom '
        'prst="rect"/><a:solidFill><a:srgbClr val="FF0000"/></a:solidFill>'
        '</wps:spPr></wps:wsp></a:graphicData></a:graphic></wp:anchor>'
        '</w:drawing></w:r><w:r><w:t>Text</w:t></w:r></w:p>';
    final behind = (await _read(art(2857500, '1'))).layout(0, 200);
    expect(behind.blocks, hasLength(1));
    // One beside the text stands above it, as wide as the column.
    final beside = (await _read(art(952500, '0'))).layout(0, 200);
    expect(beside.blocks, hasLength(2));
    expect(beside.blocks.first.scale, closeTo(200 / 300, _slack));
    expect(_rectOf(beside, 'Text').top, closeTo(100 * 200 / 300, _slack));
  });

  test('reading the text can be stopped', () async {
    final reading = await _read(wordParagraph('Text'));
    await expectLater(
      reading.text(check: () => throw StateError('stopped')),
      throwsStateError,
    );
  });
}
