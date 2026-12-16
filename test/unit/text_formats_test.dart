import 'dart:convert';
import 'dart:typed_data';

import 'package:document_viewer_plus/document_viewer_plus.dart';
import 'package:document_viewer_plus/src/exchange/document_file.dart';
import 'package:document_viewer_plus/src/rendering/cancellation.dart';
import 'package:document_viewer_plus/src/rendering/office/heading_outline.dart';
import 'package:document_viewer_plus/src/rendering/pptx/pptx_model.dart';
import 'package:document_viewer_plus/src/rendering/source_loader.dart';
import 'package:document_viewer_plus/src/rendering/text/csv_parser.dart';
import 'package:document_viewer_plus/src/rendering/text/flow_document.dart';
import 'package:document_viewer_plus/src/rendering/text/flow_layout.dart';
import 'package:document_viewer_plus/src/rendering/text/markdown_parser.dart';
import 'package:document_viewer_plus/src/rendering/text/text_adapters.dart';
import 'package:document_viewer_plus/src/rendering/text/text_decoding.dart';
import 'package:flutter/painting.dart' show TextAlign;
import 'package:flutter_test/flutter_test.dart';

import '../helpers.dart';

List<FlowBlock> _blocks(String markdown) => [
  for (final page in parseMarkdown(markdown).pages) ...page.blocks,
];

List<PptxRun> _runs(String markdown) =>
    (_blocks(markdown).first as FlowText).paragraph.runs;

LoadedBytes _loaded(String name, DocumentFormat format) =>
    LoadedBytes(bytes: fixtureBytes(name), format: format, cacheKey: name);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('detection', () {
    final text = utf8.encode('plain words');

    test('uses the extension when the content can be text', () {
      DocumentFormat detect(String name) =>
          DocumentFormat.detect(header: text, name: name);
      expect(detect('a.csv'), DocumentFormat.csv);
      expect(detect('a.TSV'), DocumentFormat.csv);
      expect(detect('a.txt'), DocumentFormat.txt);
      expect(detect('server.log'), DocumentFormat.txt);
      expect(detect('README.md'), DocumentFormat.markdown);
      expect(detect('a.markdown'), DocumentFormat.markdown);
      expect(detect('a.bin'), DocumentFormat.unknown);
      expect(DocumentFormat.detect(name: 'x.md'), DocumentFormat.markdown);
    });

    test('rejects binary content with a text name', () {
      expect(
        DocumentFormat.detect(
          header: Uint8List.fromList([1, 0, 2, 3]),
          name: 'a.txt',
        ),
        DocumentFormat.unknown,
      );
      // UTF-16 text is full of zero bytes but starts with a mark.
      for (final mark in [
        [0xFF, 0xFE],
        [0xFE, 0xFF],
      ]) {
        expect(
          DocumentFormat.detect(
            header: Uint8List.fromList([...mark, 0x41, 0]),
            name: 'a.txt',
          ),
          DocumentFormat.txt,
        );
      }
    });

    test('a PDF named .txt is still a PDF', () {
      expect(
        DocumentFormat.detect(
          header: fixtureBytes('sample.pdf'),
          name: 'a.txt',
        ),
        DocumentFormat.pdf,
      );
    });

    test('sharing uses the right names and types', () {
      expect(documentShareName(null, DocumentFormat.csv), 'document.csv');
      expect(documentShareName(null, DocumentFormat.txt), 'document.txt');
      expect(documentShareName(null, DocumentFormat.markdown), 'document.md');
      expect(documentMimeType(DocumentFormat.csv), 'text/csv');
      expect(documentMimeType(DocumentFormat.txt), 'text/plain');
      expect(documentMimeType(DocumentFormat.markdown), 'text/markdown');
    });
  });

  group('decodeText', () {
    String decode(List<int> bytes) => decodeText(Uint8List.fromList(bytes));

    test('reads UTF-8 with and without a mark', () {
      expect(decode(utf8.encode('naïve ✓')), 'naïve ✓');
      expect(decode([0xEF, 0xBB, 0xBF, ...utf8.encode('é')]), 'é');
    });

    test('reads UTF-16 in both byte orders', () {
      expect(decode([0xFF, 0xFE, 0x41, 0, 0xAC, 0x20]), 'A€');
      expect(decode([0xFE, 0xFF, 0, 0x41, 0x20, 0xAC]), 'A€');
    });

    test('falls back to Windows-1252', () {
      expect(decode([0x63, 0x61, 0x66, 0xE9, 0x20, 0x80, 0x93]), 'café €“');
    });

    test('makes every line end the same', () {
      expect(decode(utf8.encode('a\r\nb\rc\nd')), 'a\nb\nc\nd');
    });
  });

  group('CSV', () {
    test('parses quotes, doubled quotes and line breaks in values', () {
      expect(parseCsv('a,"b, ""c""\nd"\n1,2\n\n'), [
        ['a', 'b, "c"\nd'],
        ['1', '2'],
      ]);
      expect(parseCsv('5" pipe,x'), [
        ['5" pipe', 'x'],
      ]);
      expect(parseCsv(''), isEmpty);
    });

    test('finds the separator', () {
      expect(csvSeparator('a,b\n1,2'), ',');
      expect(csvSeparator('a;b\n1,5;2,5'), ';');
      expect(csvSeparator('a\tb\n1\t2'), '\t');
      expect(csvSeparator('a|b|c\n1|2|3'), '|');
      expect(csvSeparator('one column\nonly'), ',');
      expect(csvSeparator('${'a;b;c\n' * 3000}x'), ';');
    });

    test('lines up numbers and sizes columns', () {
      final sheet = csvWorkbook(
        'Name,Price,Note\nLamp,"1,250.50","two\nlines"\n'
        '${'long ' * 80},-3%,x',
      ).sheets.single;
      expect(sheet.name, isEmpty);
      expect(sheet.rows[1][1].style.align, TextAlign.right);
      expect(sheet.rows[0][1].style.align, isNull);
      expect(sheet.rows[1][2].style.wrap, isTrue);
      expect(sheet.rows[2][1].style.align, TextAlign.right);
      expect(sheet.columnWidths.first, 320);
      final cell = sheet.rows[1][0];
      expect(sheet.text.substring(cell.start, cell.end), 'Lamp');
    });

    test('reads the separator named in the first line', () {
      final sheet = csvWorkbook('sep=;\na;b').sheets.single;
      expect([for (final cell in sheet.rows.single) cell.text], ['a', 'b']);
    });

    test('refuses a file with too many columns', () {
      expect(
        () => parseCsv(',' * (csvMaxColumns + 1)),
        throwsA(
          isA<DocumentException>().having(
            (e) => e.code,
            'code',
            DocumentErrorCode.tooLarge,
          ),
        ),
      );
    });

    test('opens as one sheet that can be searched', () async {
      final opened = await const CsvRendererAdapter().open(
        _loaded('sample.csv', DocumentFormat.csv),
      );
      addTearDown(opened.dispose);
      expect(opened.info.format, DocumentFormat.csv);
      expect(opened.info.pageCount, 1);
      expect(const CsvRendererAdapter().format, DocumentFormat.csv);
      expect(const CsvRendererAdapter().capabilities, opened.info.capabilities);
      expect(await opened.search('lantern'), hasLength(8));
      expect(await opened.loadOutline(), isEmpty);
      final paper = opened.withPageSize(DocumentPageSize.a5);
      expect(paper.info.format, DocumentFormat.csv);
      expect(paper.info.pageCount, greaterThan(1));
    });
  });

  group('plain text', () {
    test('keeps lines, indents and blank lines', () {
      final document = FlowDocument.plain('a\n    b\n\n\nc\td');
      final blocks = document.pages.single.blocks.cast<FlowText>();
      expect(blocks.map((b) => b.paragraph.text), ['a\n    b', 'c    d']);
      expect(blocks.last.gap, greaterThan(blocks.first.gap));
      expect(document.headings, isEmpty);
    });

    test('splits long files and form feeds into pages', () {
      expect(FlowDocument.plain('one\n\ftwo').pages, hasLength(2));
      final long = FlowDocument.plain('word ' * 4000);
      expect(long.pages.length, greaterThan(1));
      expect(
        long.pages.map((p) => p.text.replaceAll('\n', '')).join(),
        'word ' * 4000,
      );
      expect(FlowDocument.plain('x' * 5000).pages, isNotEmpty);
      expect(FlowDocument.plain('').pages.single.text, isEmpty);
    });

    test('opens, searches and draws a thumbnail', () async {
      final opened = await const TextRendererAdapter().open(
        _loaded('sample.txt', DocumentFormat.txt),
      );
      addTearDown(opened.dispose);
      expect(opened.info.format, DocumentFormat.txt);
      expect(opened.info.pageCount, 2);
      expect(opened.withPageSize(DocumentPageSize.a4), same(opened));
      expect(await opened.search('heron'), hasLength(40));
      final png = await opened.renderThumbnail(
        pageIndex: 1,
        maxWidth: 120,
        maxHeight: 160,
      );
      expect(png.sublist(1, 4), 'PNG'.codeUnits);
      await expectLater(
        opened.renderThumbnail(pageIndex: 2, maxWidth: 9, maxHeight: 9),
        throwsA(isA<DocumentException>()),
      );
      await expectLater(
        opened.extractText(cancellation: CancellationToken()..cancel()),
        throwsA(isA<DocumentException>()),
      );
    });
  });

  group('Markdown', () {
    test('reads inline styles', () {
      final runs = _runs(
        'A **b** *c* ***d*** ~~e~~ `f*g*` __h__ _i_ snake_case_x',
      );
      PptxRun run(String text) => runs.singleWhere((r) => r.text == text);
      expect(run('b').bold, isTrue);
      expect(run('c').italic, isTrue);
      expect((run('d').bold, run('d').italic), (true, true));
      expect(run('e').strike, isTrue);
      expect(run('f*g*').font, flowCodeFont);
      expect(run('h').bold, isTrue);
      expect(run('i').italic, isTrue);
      expect(runs.last.text, ' snake_case_x');
    });

    test('nests styles and leaves loose marks alone', () {
      final runs = _runs('**bold and *both* here** 2 * 3 * 4 and **open');
      expect(
        runs.singleWhere((r) => r.text == 'both'),
        isA<PptxRun>()
            .having((r) => r.bold, 'bold', isTrue)
            .having((r) => r.italic, 'italic', isTrue),
      );
      expect(runs.last.text, ' 2 * 3 * 4 and **open');
      expect(_runs('a `open').single.text, 'a `open');
    });

    test('reads links and keeps unsafe ones as text', () {
      final runs = _runs(
        '[site](https://example.com/a_(b) "Title") <https://x.example> '
        'https://y.example/p. <me@example.com> [bad](javascript:alert) '
        '[ref] [named][ref] [missing] ![pic](a.png)\n\n'
        '[ref]: https://z.example',
      );
      Uri? link(String text) => runs.firstWhere((r) => r.text == text).link;
      expect(link('site'), Uri.parse('https://example.com/a_(b)'));
      expect(link('https://x.example'), Uri.parse('https://x.example'));
      expect(link('https://y.example/p'), Uri.parse('https://y.example/p'));
      expect(link('me@example.com'), Uri.parse('mailto:me@example.com'));
      expect(link('bad'), isNull);
      expect(link('ref'), Uri.parse('https://z.example'));
      expect(link('named'), Uri.parse('https://z.example'));
      expect(runs.map((r) => r.text).join(), contains('[missing]'));
      expect(runs.last.text, 'pic');
      expect(runs.last.italic, isTrue);
    });

    test('reads escapes, entities, line breaks and HTML', () {
      String text(String source) => _runs(source).map((r) => r.text).join();
      expect(text(r'\*not\* \& &amp; &lt;'), '*not* & & <');
      expect(text('a  \nb\nc\\\nd<br>e'), 'a\nb c\nd\ne');
      expect(text('<b>x</b> <!-- no -->y'), 'x y');
    });

    test('reads blocks', () {
      final blocks = _blocks(
        '# One #\n\nText\n# Two\n\nUnder\n===\n\n> quoted\nlazy\n>> deep\n\n'
        '---\n\n~~~\ncode *x*\n~~~\n\n    indented\n\n<!-- a\nb -->\nEnd',
      );
      expect(
        [for (final b in blocks.whereType<FlowText>()) b.paragraph.text],
        [
          'One',
          'Text',
          'Two',
          'Under',
          'quoted lazy',
          'deep',
          'code *x*',
          'indented',
          'End',
        ],
      );
      final texts = blocks.whereType<FlowText>().toList();
      expect(texts.map((b) => b.heading).take(4), [1, 0, 1, 1]);
      expect(texts[4].quote, 1);
      expect(texts[5].quote, 2);
      expect(texts[6].code, isTrue);
      expect(texts[7].code, isTrue);
      expect(blocks.whereType<FlowRule>(), hasLength(1));
    });

    test('reads nested, numbered and task lists', () {
      final blocks = _blocks(
        '- a\n  more\n- b\n  - c\n    1. d\n\n    2. e\n\n'
        '- [ ] f\n- [x] g\n-\n\n7) h\n8) i',
      ).cast<FlowText>();
      expect(
        [for (final b in blocks) (b.paragraph.bullet!.text, b.paragraph.text)],
        [
          ('•', 'a more'),
          ('•', 'b'),
          ('◦', 'c'),
          ('1.', 'd'),
          ('2.', 'e'),
          ('☐', 'f'),
          ('☑', 'g'),
          ('•', ''),
          ('7.', 'h'),
          ('8.', 'i'),
        ],
      );
      expect(blocks[2].indent, greaterThan(blocks[1].indent));
      expect(blocks[3].indent, greaterThan(blocks[2].indent));
    });

    test('reads tables with alignment and short rows', () {
      final table =
          _blocks(
                '| a | b | c |\n|:-:|--:|---|\n| 1 | x\\|y | `z` |\n| 2 |\n\nafter',
              ).first
              as FlowTable;
      expect(
        [
          for (final row in table.rows) [for (final cell in row) cell.text],
        ],
        [
          ['a', 'b', 'c'],
          ['1', 'x|y', 'z'],
          ['2', '', ''],
        ],
      );
      expect(
        [for (final cell in table.rows.first) cell.align],
        [TextAlign.center, TextAlign.right, TextAlign.left],
      );
      expect(table.rows.first.first.runs.single.bold, isTrue);
    });

    test('text offsets match the page text', () {
      for (final page in parseMarkdown(
        utf8.decode(fixtureBytes('sample.md')),
      ).pages) {
        void check(PptxParagraph p) => expect(
          page.text.substring(p.start, p.start + p.text.length),
          p.text,
        );
        for (final block in page.blocks) {
          switch (block) {
            case FlowText(:final paragraph):
              check(paragraph);
            case FlowTable(:final rows):
              rows.expand((row) => row).forEach(check);
            case FlowRule():
          }
        }
      }
    });

    test('starts pages at headings and links to them', () {
      final body = 'words here ' * 200;
      final document = parseMarkdown(
        '---\ntitle: hidden\n---\n# First\n[go](#second-part)\n\n$body\n\n'
        '## Second part\n\n$body\n\n### Inside\n\ntext',
      );
      expect(document.pages, hasLength(2));
      expect(document.pages.first.text, isNot(contains('hidden')));
      expect(document.headings.map((h) => (h.title, h.page)), [
        ('First', 0),
        ('Second part', 1),
        ('Inside', 1),
      ]);
      final link = (document.pages.first.blocks[1] as FlowText).paragraph;
      expect(link.runs.first.slideLink, 1);
      expect(_runs('[x](#nowhere)').single.slideLink, isNull);
    });

    test('survives deep nesting', () {
      expect(parseMarkdown('${'> ' * 200}x').pages, isNotEmpty);
      expect(parseMarkdown('${'*a **b ' * 60}x').pages, isNotEmpty);
      expect(parseMarkdown('[' * 2000).pages, isNotEmpty);
      expect(parseMarkdown('').pages.single.blocks, isEmpty);
    });

    test('opens with an outline and a thumbnail', () async {
      final opened = await const MarkdownRendererAdapter().open(
        _loaded('sample.md', DocumentFormat.markdown),
      );
      addTearDown(opened.dispose);
      expect(opened.info.format, DocumentFormat.markdown);
      final outline = await opened.loadOutline();
      expect(outline.single.title, 'Garden guide');
      expect(outline.single.children.map((e) => e.title), [
        'Tools',
        'Plant list',
        'Watering',
      ]);
      final png = await opened.renderThumbnail(
        pageIndex: 0,
        maxWidth: 120,
        maxHeight: 160,
      );
      expect(png.length, greaterThan(200));
    });
  });

  test('a page lays out tables that are wider than it', () {
    final page = parseMarkdown(
      '| a | b |\n|---|---|\n| ${'wide ' * 60} | ${'long ' * 60} |',
    ).pages.single;
    final layout = page.layout(300, 1);
    expect(layout.shapes.single.rect.width, lessThanOrEqualTo(301));
    expect(layout.height, greaterThan(100));
  });

  test('headings nest by level', () {
    final outline = headingOutline([
      (level: 2, title: 'a', page: 0),
      (level: 3, title: 'b', page: 1),
      (level: 1, title: 'c', page: 2),
    ]);
    expect(outline.map((e) => e.title), ['a', 'c']);
    expect(outline.first.children.single.pageIndex, 1);
  });
}
