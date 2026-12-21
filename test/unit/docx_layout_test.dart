import 'package:document_viewer_plus/src/rendering/docx/docx_layout.dart';
import 'package:document_viewer_plus/src/rendering/docx/docx_reader.dart';
import 'package:document_viewer_plus/src/rendering/pptx/pptx_model.dart';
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
String _page([String more = '', String before = '']) =>
    '<w:sectPr>$before<w:pgSz w:w="6000" w:h="4500"/><w:pgMar w:top="750" '
    'w:bottom="750" w:left="750" w:right="750" w:header="150" '
    'w:footer="150"/>$more</w:sectPr>';

Future<DocxPages> _layout(
  String body, {
  String? page,
  Map<String, String> parts = const {},
  Map<String, List<int>> media = const {},
}) => layoutDocx(
  parseDocx(
    wordFile(
      '$body${page ?? _page()}',
      parts: {'word/styles.xml': _styles, ...parts},
      media: media,
    ),
  ),
);

List<String> _texts(DocxPages pages) => [
  for (final page in pages.pages) page.text,
];

PptxShape _shape(DocxPage page, String text) =>
    page.shapes.firstWhere((shape) => shape.text.contains(text));

String _lines(int count, [String properties = '']) =>
    [for (var i = 1; i <= count; i++) wordParagraph('L$i', properties)].join();

const String _break = '<w:r><w:br w:type="page"/></w:r>';
const String _saved = '<w:r><w:lastRenderedPageBreak/></w:r>';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('pages', () {
    test('are filled line by line', () async {
      final pages = await _layout(_lines(12));
      expect(pages.pages, hasLength(2));
      expect(pages.pages.first.size, const Size(400, 300));
      expect(_texts(pages).last, 'L11\nL12');
      expect(
        _shape(pages.pages.first, 'L1').rect.topLeft,
        const Offset(50, 50),
      );
      expect(_shape(pages.pages.last, 'L12').rect.top, 70);
    });

    test('start at page breaks, wherever they stand', () async {
      final pages = await _layout(
        '${wordParagraph('a')}<w:p>$_break</w:p>${wordParagraph('b')}'
        '<w:p><w:r><w:t>c</w:t></w:r>$_break<w:r><w:t>d</w:t></w:r></w:p>'
        '${wordParagraph('e', '<w:pageBreakBefore/>')}'
        '<w:p>$_break$_break<w:r><w:t>f</w:t></w:r></w:p>',
      );
      expect(_texts(pages), ['a', 'b\nc', 'd', 'e', '', 'f']);
    });

    test('start where Word saved that they do, once', () async {
      final pages = await _layout(
        '${wordParagraph('a')}<w:p>$_break</w:p>'
        '<w:p>$_saved<w:r><w:t xml:space="preserve">b </w:t></w:r>$_saved'
        '<w:r><w:t>c</w:t></w:r></w:p>',
      );
      expect(_texts(pages), ['a', 'b ', 'c']);
    });

    test('with saved breaks grow a little instead of spilling', () async {
      final pages = await _layout(
        '${_lines(11)}<w:p>$_saved<w:r><w:t>Next</w:t></w:r></w:p>',
      );
      expect(pages.pages, hasLength(2));
      expect(pages.pages.first.size.height, 320);
      expect(_texts(pages).last, 'Next');
    });

    test('without saved breaks for long stop growing', () async {
      final pages = await _layout(
        '<w:p>$_saved<w:r><w:t>Start</w:t></w:r></w:p>${_lines(40)}',
      );
      expect(pages.pages.length, greaterThanOrEqualTo(4));
      for (final page in pages.pages) {
        expect(page.size.height, lessThanOrEqualTo(350));
      }
    });

    test('always exist', () async {
      final pages = await _layout('');
      expect(pages.pages.single.text, isEmpty);
    });
  });

  group('long paragraphs', () {
    final words = [for (var i = 0; i < 30; i++) 'word$i'.padRight(19)]
        .join(' ');

    test('go on where they stopped, with every character', () async {
      final pages = await _layout(wordParagraph(words));
      expect(pages.pages, hasLength(3));
      expect(_texts(pages).join(), words);
      expect(_texts(pages)[1], startsWith('word10'));
    });

    test('leave no single line behind', () async {
      final pages = await _layout(
        _lines(9) + wordParagraph(words.substring(0, 60)),
      );
      expect(_texts(pages).first, endsWith('L9'));
      final four = await _layout(
        _lines(7) + wordParagraph(words.substring(0, 80)),
      );
      expect(_shape(four.pages.last, 'word').rect.height, 40);
    });

    test('stay together with the next one when asked to', () async {
      final pages = await _layout(
        _lines(9) +
            wordParagraph('Heading', '<w:keepNext/>') +
            wordParagraph('Body'),
      );
      expect(_texts(pages).last, 'Heading\nBody');
      final whole = await _layout(
        _lines(7) + wordParagraph(words.substring(0, 80), '<w:keepLines/>'),
      );
      expect(_texts(whole).last, startsWith('word0'));
    });
  });

  group('lines', () {
    test('hang and are moved in as the paragraph says', () async {
      final text = 'aaaa ' * 8;
      final hanging = (await _layout(
        wordParagraph(text, '<w:ind w:left="750" w:hanging="375"/>'),
      )).pages.single.shapes;
      expect([for (final line in hanging) line.rect.left], [75, 100]);
      expect(hanging.map((line) => line.text).join(), text);
      final moved = (await _layout(
        wordParagraph(text, '<w:ind w:firstLine="375"/>'),
      )).pages.single.shapes.single;
      expect(moved.rect.left, 50);
      expect(moved.body!.paragraphs.single.runs.first.box!.width, 25);
    });

    test('start at tab stops, with dots that lead there', () async {
      final page = (await _layout(
        '<w:p><w:pPr><w:tabs><w:tab w:val="left" w:pos="1500"/>'
        '<w:tab w:val="right" w:leader="dot" w:pos="4500"/></w:tabs></w:pPr>'
        '<w:r><w:t>a</w:t><w:tab/><w:t>b</w:t><w:tab/><w:t>99</w:t></w:r>'
        '</w:p>',
      )).pages.single;
      expect(page.text, 'a\tb\t99');
      final runs = _shape(page, 'a').body!.paragraphs.single.runs;
      final widths = [for (final run in runs) ?run.box?.width];
      expect(widths.first, 85);
      expect(widths.last, closeTo(155, 0.1));
      expect(
        page.shapes.last.rect,
        rectMoreOrLessEquals(const Rect.fromLTWH(165, 65, 155, 0), epsilon: 5),
      );
    });

    test('of lists have their number in front', () async {
      final page = (await _layout(
        wordParagraph(
          'Item',
          '<w:numPr><w:ilvl w:val="0"/><w:numId w:val="1"/></w:numPr>',
        ),
        parts: {
          'word/numbering.xml':
              '<w:numbering><w:abstractNum w:abstractNumId="0">'
              '<w:lvl w:ilvl="0"><w:start w:val="4"/>'
              '<w:numFmt w:val="upperLetter"/><w:lvlText w:val="%1)"/>'
              '<w:pPr><w:ind w:left="1500" w:hanging="750"/></w:pPr></w:lvl>'
              '</w:abstractNum><w:num w:numId="1">'
              '<w:abstractNumId w:val="0"/></w:num></w:numbering>',
        },
      )).pages.single;
      final [label, text] = page.shapes;
      expect(label.body!.paragraphs.single.text, 'D)');
      expect((label.rect.left, text.rect.left), (100, 150));
      expect(page.text, 'Item');
    });

    test('take their own first line over a hanging one of a list', () async {
      final page = (await _layout(
        wordParagraph(
          'Item',
          '<w:numPr><w:ilvl w:val="0"/><w:numId w:val="1"/></w:numPr>'
              '<w:ind w:left="0" w:firstLine="375"/>',
        ),
        parts: {
          'word/numbering.xml':
              '<w:numbering><w:abstractNum w:abstractNumId="0">'
              '<w:lvl w:ilvl="0"><w:numFmt w:val="none"/>'
              '<w:lvlText w:val=""/>'
              '<w:pPr><w:ind w:left="1500" w:hanging="750"/></w:pPr></w:lvl>'
              '</w:abstractNum><w:num w:numId="1">'
              '<w:abstractNumId w:val="0"/></w:num></w:numbering>',
        },
      )).pages.single;
      final shape = page.shapes.single;
      expect(shape.rect.left, 50);
      expect(shape.body!.paragraphs.single.runs.first.box!.width, 25);
    });

    test('of right-to-left paragraphs are on the right', () async {
      final shape = (await _layout(
        wordParagraph('שלום', '<w:bidi/><w:ind w:left="750"/>'),
      )).pages.single.shapes.single;
      expect(shape.rect, const Rect.fromLTRB(50, 50, 300, 70));
      expect(shape.textAlign, TextAlign.right);
    });

    test('with color and lines around them join up', () async {
      const box =
          '<w:pBdr><w:top w:val="single" w:sz="6"/>'
          '<w:bottom w:val="single" w:sz="6"/></w:pBdr>'
          '<w:shd w:val="clear" w:fill="EEEEEE"/>'
          '<w:spacing w:after="150"/>';
      final page = (await _layout(
        wordParagraph('a', box) + wordParagraph('b', box),
      )).pages.single;
      final fills = page.shapes.where((shape) => shape.fill != null).toList();
      expect(fills.first.rect.bottom, fills.last.rect.top);
      expect(page.shapes.where((shape) => shape.line != null), hasLength(2));
    });
  });

  group('headers and footers', () {
    const number =
        '<w:p><w:r><w:fldChar w:fldCharType="begin"/>'
        '<w:instrText>PAGE</w:instrText><w:fldChar w:fldCharType="end"/>'
        '<w:t>/</w:t></w:r><w:fldSimple w:instr="NUMPAGES"/></w:p>';

    test('differ by page and show its number', () async {
      final pages = await _layout(
        _lines(21),
        page: _page(
          '<w:titlePg/><w:pgNumType w:start="3" w:fmt="lowerRoman"/>',
          '<w:headerReference w:type="first" r:id="header1"/>'
              '<w:headerReference w:type="even" r:id="header2"/>'
              '<w:footerReference w:type="default" r:id="footer1"/>',
        ),
        parts: {
          'word/header1.xml': '<w:hdr>${wordParagraph('First')}</w:hdr>',
          'word/header2.xml': '<w:hdr>${wordParagraph('Even')}</w:hdr>',
          'word/footer1.xml': '<w:ftr>$number</w:ftr>',
          'word/settings.xml':
              '<w:settings><w:evenAndOddHeaders/></w:settings>',
        },
      );
      final [first, second, third] = _texts(pages);
      expect(first, startsWith('First\n'));
      expect(second, startsWith('Even\n'));
      expect(third, 'L21\nv/3');
      expect(_shape(pages.pages.last, 'v/3').rect.bottom, 290);
    });

    test('that are high make the text start lower', () async {
      final pages = await _layout(
        wordParagraph('Body'),
        page: _page('', '<w:headerReference w:type="default" r:id="header1"/>'),
        parts: {'word/header1.xml': '<w:hdr>${_lines(4)}</w:hdr>'},
      );
      expect(_shape(pages.pages.single, 'Body').rect.top, 90);
    });

    test('count all pages also inside the text', () async {
      final pages = await _layout('$number${_lines(10)}');
      expect(_texts(pages).first, startsWith('1/2'));
    });
  });

  test('sections go on or start a page', () async {
    final pages = await _layout(
      '<w:p><w:pPr>${_page()}</w:pPr><w:r><w:t>a</w:t></w:r></w:p>'
      '<w:p><w:pPr>${_page('<w:type w:val="continuous"/>')}</w:pPr>'
      '<w:r><w:t>b</w:t></w:r></w:p>${wordParagraph('c')}',
    );
    expect(_texts(pages), ['a\nb', 'c']);
  });

  group('notes', () {
    const note =
        '<w:p><w:r><w:t>See</w:t><w:footnoteReference w:id="1"/></w:r></w:p>';
    final parts = {
      'word/footnotes.xml':
          '<w:footnotes><w:footnote w:id="1">${wordParagraph('Small')}'
          '</w:footnote></w:footnotes>',
      'word/endnotes.xml':
          '<w:endnotes><w:endnote w:id="1">${wordParagraph('Last')}'
          '</w:endnote></w:endnotes>',
    };

    test('stand at the foot of the page that refers to them', () async {
      final pages = await _layout(_lines(7) + note + _lines(2), parts: parts);
      expect(_texts(pages).first, endsWith('See1\nSmall'));
      expect(_shape(pages.pages.first, 'Small').rect.bottom, 250);
      final moved = await _layout(_lines(9) + note, parts: parts);
      expect(_texts(moved).last, 'See1\nSmall');
    });

    test('at the end follow the text', () async {
      final pages = await _layout(
        '<w:p><w:r><w:t>Text</w:t><w:endnoteReference w:id="1"/></w:r></w:p>',
        parts: parts,
      );
      expect(_texts(pages).single, 'Texti\nLast');
    });
  });

  group('tables', () {
    String cell(String content, [String properties = '']) =>
        '<w:tc><w:tcPr><w:tcW w:w="1500"/>$properties</w:tcPr>'
        '${content.startsWith('<') ? content : wordParagraph(content)}</w:tc>';
    String row(List<String> cells, [String properties = '']) =>
        '<w:tr><w:trPr>$properties</w:trPr>${cells.join()}</w:tr>';
    const lines =
        '<w:tblPr><w:tblBorders><w:top w:val="single"/>'
        '<w:insideH w:val="single"/></w:tblBorders></w:tblPr>';

    test('repeat their heading on every page', () async {
      final pages = await _layout(
        '<w:tbl>$lines${row([cell('H1'), cell('H2')], '<w:tblHeader/>')}'
        '${[
          for (var i = 1; i <= 12; i++) row([cell('a$i'), cell('b$i')]),
        ].join()}'
        '</w:tbl>',
      );
      expect(_texts(pages).first, startsWith('H1\tH2\na1\tb1\n'));
      expect(_texts(pages).last, 'H1\tH2\na10\tb10\na11\tb11\na12\tb12');
    });

    test('give merged cells the room they need', () async {
      final page = (await _layout(
        '<w:tbl>${row([cell('a'), cell(_lines(3), '<w:vMerge w:val="restart"/>')])}${row([cell('b'), cell('', '<w:vMerge/>')])}</w:tbl>'
        '${wordParagraph('After')}',
      )).pages.single;
      expect(_shape(page, 'b').rect.top, 70);
      expect(_shape(page, 'After').rect.top, 110);
    });

    test('divide a row that does not fit, and merged cells', () async {
      final divided = await _layout(
        '${_lines(6)}<w:tbl>${row([cell(_lines(8)), cell('x')])}</w:tbl>',
      );
      expect(divided.pages, hasLength(2));
      expect(_texts(divided).last, 'L5\nL6\nL7\nL8');
      final merged = await _layout(
        '${_lines(8)}<w:tbl>${[
          for (var i = 0; i < 4; i++) row([cell(i == 0 ? _lines(4) : '', '<w:vMerge${i == 0 ? ' w:val="restart"' : ''}/>'), cell('r$i')], '<w:cantSplit/>'),
        ].join()}</w:tbl>',
      );
      expect(_texts(merged).last, contains('r2'));
      expect(_texts(merged).last, contains('L3'));
      expect(_texts(merged).first, isNot(contains('L3\tr')));
    });

    test('with a row higher than a page do not go on forever', () async {
      final pages = await _layout(
        '<w:tbl>${row([cell('tall')], '<w:trHeight w:val="9000" w:hRule="exact"/>')}'
        '${row([cell('next')])}</w:tbl>',
      );
      expect(pages.pages.length, lessThan(4));
      expect(_texts(pages).join(), contains('next'));
    });

    test('start a page where Word saved that a row did', () async {
      final pages = await _layout(
        '<w:tbl>${row([cell('a')])}${row([cell('<w:p>$_saved<w:r><w:t>b</w:t></w:r></w:p>')])}</w:tbl>',
      );
      expect(_texts(pages), ['a', 'b']);
    });

    test('follow their width and place', () async {
      Rect place(DocxPages pages) => _shape(pages.pages.single, 'x').rect;
      String table(String properties) =>
          '<w:tbl><w:tblPr><w:tblCellMar><w:left w:w="0"/><w:right w:w="0"/>'
          '</w:tblCellMar>$properties</w:tblPr>${row([cell('x')])}</w:tbl>';
      expect(place(await _layout(table(''))).width, 100);
      final right = place(await _layout(table('<w:jc w:val="right"/>')));
      expect((right.left, right.right), (250, 350));
      final half = table('<w:tblW w:type="pct" w:w="2500"/>');
      expect(place(await _layout(half)).width, 150);
    });

    test('turn narrow headings', () async {
      final shape = _shape(
        (await _layout(
          '<w:tbl>${row([cell('up', '<w:textDirection w:val="btLr"/>')], '<w:trHeight w:val="1500"/>')}</w:tbl>',
        )).pages.single,
        'up',
      );
      expect(shape.rotation, closeTo(4.71, 0.01));
      expect(shape.rect.center.dy, closeTo(100, 1));
    });
  });

  group('drawings', () {
    String drawing(String holder, int cx, int cy, [String more = '']) =>
        '<w:r><w:drawing><wp:$holder>$more<wp:extent cx="${cx * 9525}" '
        'cy="${cy * 9525}"/><a:graphic><a:graphicData><pic:pic><pic:blipFill>'
        '<a:blip r:embed="dot"/></pic:blipFill><pic:spPr/></pic:pic>'
        '</a:graphicData></a:graphic></wp:$holder></w:drawing></w:r>';
    final media = {'word/media/dot.png': fakePng};
    String place(String x, String y) =>
        '<wp:positionH relativeFrom="$x"><wp:align>right</wp:align>'
        '</wp:positionH><wp:positionV relativeFrom="$y">'
        '<wp:posOffset>0</wp:posOffset></wp:positionV>';

    test('that are too large are made smaller', () async {
      final shape = (await _layout(
        '<w:p>${drawing('inline', 1000, 2000)}</w:p>',
        media: media,
      )).pages.single.shapes.single;
      expect(shape.rect.size, const Size(100, 200));
    });

    test('in a centered line are in the middle', () async {
      final shape = (await _layout(
        '<w:p><w:pPr><w:jc w:val="center"/></w:pPr>'
        '${drawing('inline', 100, 50)}</w:p>',
        media: media,
      )).pages.single.shapes.single;
      expect(shape.rect.left, 150);
    });

    test('that float keep text below them, or not', () async {
      Future<DocxPage> page(String wrap, [String y = 'paragraph']) async =>
          (await _layout(
            '<w:p>${drawing('anchor', 60, 40, '${place('margin', y)}$wrap')}'
            '<w:r><w:t>Text</w:t></w:r></w:p>',
            media: media,
          )).pages.single;
      final below = await page('<wp:wrapSquare/>');
      expect(below.shapes.first.rect, const Rect.fromLTWH(290, 50, 60, 40));
      expect(_shape(below, 'Text').rect.top, 90);
      final over = await page('<wp:wrapNone/>');
      expect(_shape(over, 'Text').rect.top, 50);
      expect(over.shapes.last.imageBytes, isNotNull);
      final fixed = await page('<wp:wrapTopAndBottom/>', 'margin');
      expect(_shape(fixed, 'Text').rect.top, 90);
    });
  });

  test('links to bookmarks and headings know their page', () async {
    final pages = await _layout(
      '<w:p><w:hyperlink w:anchor="far"><w:r><w:t>Go</w:t></w:r>'
      '</w:hyperlink><w:hyperlink w:anchor="none"><w:r><w:t>No</w:t></w:r>'
      '</w:hyperlink></w:p><w:p>$_break</w:p>'
      '<w:p><w:pPr><w:outlineLvl w:val="0"/></w:pPr>'
      '<w:bookmarkStart w:name="far"/><w:r><w:t>Far</w:t><w:tab/>'
      '<w:t>away</w:t></w:r></w:p>',
    );
    final runs = pages.pages.first.shapes.single.body!.paragraphs.single.runs;
    expect([for (final run in runs) run.slideLink], [1, null]);
    expect(pages.headings, [(level: 1, title: 'Far away', page: 1)]);
  });

  test('shape text matches its place in the text of the page', () async {
    final pages = await layoutDocx(parseDocx(fixtureBytes('report.docx')));
    expect(pages.pages.length, greaterThanOrEqualTo(3));
    for (final page in pages.pages) {
      for (final shape in page.shapes) {
        if (shape.end > shape.start) {
          expect(page.text.substring(shape.start, shape.end), shape.text);
        }
      }
    }
  });

  test('layout can be stopped', () async {
    await expectLater(
      layoutDocx(
        parseDocx(fixtureBytes('report.docx')),
        check: () => throw StateError('stop'),
      ),
      throwsStateError,
    );
  });
}
