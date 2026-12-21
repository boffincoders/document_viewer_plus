import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui';

import 'package:document_viewer_plus/document_viewer_plus.dart';
import 'package:document_viewer_plus/src/rendering/cancellation.dart';
import 'package:document_viewer_plus/src/rendering/doc/doc_adapter.dart';
import 'package:document_viewer_plus/src/rendering/doc/doc_document.dart';
import 'package:document_viewer_plus/src/rendering/docx/docx_adapter.dart';
import 'package:document_viewer_plus/src/rendering/office/office_format.dart';
import 'package:document_viewer_plus/src/rendering/office/office_raster.dart';
import 'package:document_viewer_plus/src/rendering/pptx/pptx_adapter.dart';
import 'package:document_viewer_plus/src/rendering/pptx/pptx_deck.dart';
import 'package:document_viewer_plus/src/rendering/source_loader.dart';
import 'package:document_viewer_plus/src/rendering/xlsx/xlsx_adapter.dart';
import 'package:document_viewer_plus/src/rendering/xlsx/xlsx_workbook.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers.dart';

Matcher _code(DocumentErrorCode code) =>
    isA<DocumentException>().having((error) => error.code, 'code', code);

void main() {
  test('PPTX text, links, pictures and slide order', () {
    final deck = PptxDeck.parse(fixtureBytes('sample.pptx'));
    expect(deck.slides, hasLength(2));
    expect(deck.size.width, 1280);
    expect(deck.size.height, 720);
    expect(deck.slides.first.text, contains('Rainwater Harvesting'));
    expect(deck.slides.first.text, contains('Grouped note'));
    expect(deck.slides.last.text, contains('storage tank'));
    expect(
      deck.slides.first.shapes.map((shape) => shape.link?.toString()),
      contains('https://example.com/water'),
    );
    expect(
      deck.slides.first.shapes.every(
        (shape) => shape.link?.scheme != 'javascript',
      ),
      isTrue,
    );
    expect(
      deck.slides.last.shapes.any((shape) => shape.slideLink == 0),
      isTrue,
    );
    expect(
      deck.slides.first.shapes.any((shape) => shape.imageBytes != null),
      isTrue,
    );
    final grouped = deck.slides.first.shapes.firstWhere(
      (shape) => shape.text == 'Grouped note',
    );
    expect(grouped.rect.top, closeTo(200, 0.1));
  });

  test('PPTX maps group child coordinates and ignores line colors', () {
    const a = 'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"';
    const deckXml =
        '<p:presentation $a><p:sldIdLst><p:sldId r:id="rId1"/></p:sldIdLst>'
        '<p:sldSz cx="9144000" cy="5143500"/></p:presentation>';
    const deckRels =
        '<Relationships><Relationship Id="rId1" Target="slides/slide1.xml"/>'
        '</Relationships>';
    const slideXml =
        '<p:sld $a><p:cSld><p:spTree>'
        '<p:sp><p:spPr><a:xfrm><a:off x="0" y="0"/>'
        '<a:ext cx="952500" cy="952500"/></a:xfrm>'
        '<a:ln><a:solidFill><a:srgbClr val="FF0000"/></a:solidFill></a:ln>'
        '<a:effectLst><a:outerShdw><a:srgbClr val="00FF00"/></a:outerShdw>'
        '</a:effectLst></p:spPr>'
        '<p:txBody><a:p><a:r><a:rPr sz="1800"><a:solidFill>'
        '<a:srgbClr val="0000FF"/></a:solidFill></a:rPr><a:t>Outlined</a:t>'
        '</a:r></a:p></p:txBody></p:sp>'
        '<p:grpSp><p:grpSpPr><a:xfrm><a:off x="952500" y="952500"/>'
        '<a:ext cx="1905000" cy="952500"/><a:chOff x="952500" y="952500"/>'
        '<a:chExt cx="952500" cy="476250"/></a:xfrm></p:grpSpPr>'
        '<p:sp><p:spPr><a:xfrm><a:off x="1428750" y="1190625"/>'
        '<a:ext cx="476250" cy="238125"/></a:xfrm><a:solidFill>'
        '<a:srgbClr val="FFCC00"/></a:solidFill></p:spPr>'
        '<p:txBody><a:p><a:r><a:t>Scaled</a:t></a:r></a:p></p:txBody>'
        '</p:sp></p:grpSp></p:spTree></p:cSld></p:sld>';
    final deck = PptxDeck.parse(
      zipStored([
        ('ppt/presentation.xml', utf8.encode(deckXml)),
        ('ppt/_rels/presentation.xml.rels', utf8.encode(deckRels)),
        ('ppt/slides/slide1.xml', utf8.encode(slideXml)),
      ]),
    );
    final [outlined, scaled] = deck.slides.single.shapes;
    expect(outlined.text, 'Outlined');
    expect(outlined.fill, isNull);
    expect(outlined.color, const Color(0xFF0000FF));
    expect(outlined.fontSize, 24);
    expect(scaled.text, 'Scaled');
    expect(scaled.fill, const Color(0xFFFFCC00));
    // Child (150, 125) in a group whose child space starts at (100, 100)
    // and is drawn twice as large from (100, 100).
    expect(scaled.rect.left, closeTo(200, 0.01));
    expect(scaled.rect.top, closeTo(150, 0.01));
    expect(scaled.rect.width, closeTo(100, 0.01));
    expect(scaled.rect.height, closeTo(50, 0.01));
  });

  test('PPTX placeholders inherit from the layout, master and theme', () {
    final deck = PptxDeck.parse(themedPptx());
    final [first, second] = deck.slides;
    expect(first.backgroundImage, fakePng);
    // The layout's picture wins over the master's color; the theme's
    // background color shows only where the picture is transparent.
    expect(first.background, const Color(0xFFFFFFFF));
    final [logo, title] = first.shapes;
    expect(logo.text, 'Master logo');
    expect(logo.end, logo.start);
    expect(first.text, isNot(contains('Master')));
    expect(title.text, 'Deck title\nsecond line');
    expect(title.rect, const Rect.fromLTWH(10, 20, 200, 100));
    expect(title.fontSize, closeTo(4000 / 75, 0.01));
    expect(title.bold, isTrue);
    expect(title.color, const Color(0xFFABCDEF));
    expect(title.textAlign, TextAlign.right);
    expect(title.verticalAlign, 1);
    expect(deck.slides.first.text, startsWith('Deck title'));

    // The second slide hides the master's own shapes.
    expect(second.shapes.single.text, startsWith('Plain title'));
    expect(second.shapes.single.rect, title.rect);
  });

  test('PPTX shapes without a theme keep their own style', () {
    final deck = PptxDeck.parse(fixtureBytes('sample.pptx'));
    final heading = deck.slides.first.shapes.first;
    expect(heading.color, const Color(0xFFFFFFFF));
    expect(heading.bold, isTrue);
    expect(heading.textAlign, TextAlign.left);
    expect(heading.verticalAlign, -1);
    expect(deck.slides.first.backgroundImage, isNull);
  });

  test('XLSX reads fonts, fills and alignment from cell styles', () {
    final [heading, plain, unknown] = XlsxWorkbook.parse(styledXlsx())
        .sheets
        .single
        .rows
        .single;
    expect(heading.text, 'Heading');
    expect(heading.style.bold, isTrue);
    expect(heading.style.italic, isTrue);
    expect(heading.style.underline, isTrue);
    expect(heading.style.color, const Color(0xFF4F81BD));
    expect(heading.style.fill, const Color(0xFFFFFF00));
    expect(heading.style.align, TextAlign.center);
    expect(plain.style.bold, isFalse);
    expect(plain.style.fill, isNull);
    expect(plain.style.color, const Color(0xFF000000));
    expect(unknown.style, same(XlsxCellStyle.plain));
  });

  test('XLSX without a styles part uses plain cells', () {
    final book = XlsxWorkbook.parse(fixtureBytes('sample.xlsx'));
    expect(
      book.sheets.first.rows.expand((row) => row).map((cell) => cell.style),
      everyElement(same(XlsxCellStyle.plain)),
    );
  });

  test('XLSX cached formulas, strings and links', () {
    final book = XlsxWorkbook.parse(fixtureBytes('sample.xlsx'));
    expect(book.sheets.map((sheet) => sheet.name), ['Budget', 'Notes']);
    final budget = book.sheets.first;
    expect(budget.rows[0][0].text, 'Rainwater');
    expect(budget.rows[0][0].link, Uri.parse('https://example.com/water'));
    expect(budget.rows[0][1].text, 'Cost');
    expect(budget.rows[0][1].link, isNull);
    expect(budget.rows[1][1].text, '120');
    expect(budget.rows[2][0].text, 'Pump');
    expect(budget.rows[2][1].text, '240');
    expect(book.sheets.last.text, contains('Drinking water needs filtration.'));
  });

  test('XLSX shows error values and rounds binary noise', () {
    const sheet =
        '<worksheet><sheetData><row r="1">'
        '<c r="A1"><v>0.30000000000000004</v></c>'
        '<c r="B1" t="e"><f>1/0</f><v>#DIV/0!</v></c>'
        '<c r="C1"><v>2.5</v></c><c r="D1"><v>1E+20</v></c>'
        '<c r="E1"><v>3.0000000000000004</v></c>'
        '</row></sheetData></worksheet>';
    final book = XlsxWorkbook.parse(
      zipStored([
        (
          'xl/workbook.xml',
          utf8.encode(
            '<workbook><sheets><sheet name="Calc" r:id="rId1"/></sheets>'
            '</workbook>',
          ),
        ),
        (
          'xl/_rels/workbook.xml.rels',
          utf8.encode(
            '<Relationships><Relationship Id="rId1" '
            'Target="worksheets/sheet1.xml"/></Relationships>',
          ),
        ),
        ('xl/worksheets/sheet1.xml', utf8.encode(sheet)),
      ]),
    );
    expect(book.sheets.single.rows.single.map((cell) => cell.text), [
      '0.3',
      '#DIV/0!',
      '2.5',
      '1e+20',
      '3',
    ]);
  });

  test('DOC reading pages follow the stored page break', () {
    final text = readDocText(fixtureBytes('sample.doc'));
    expect(text.pages, hasLength(2));
    expect(text.pages.first, contains('Rainwater harvesting'));
    expect(text.pages.first, contains('storage tank'));
    expect(text.pages.last, contains('Maintenance is simple.'));
  });

  test('XLSX sheets split into paper pages down, then across', () {
    XlsxCell cell(String text) => XlsxCell(
      text: text,
      start: 0,
      end: 0,
      link: text == 'b2' ? Uri.parse('https://example.com/') : null,
      style: const XlsxCellStyle(bold: true),
    );
    final sheet = XlsxSheet(
      name: 'Data',
      rows: [
        for (var r = 1; r <= 5; r++)
          [
            for (final c in ['a', 'b', 'c']) cell('$c$r'),
          ],
      ],
      text: '',
    );
    const small = XlsxSheet(name: 'Tiny', rows: [], text: '');
    final pages = xlsxPages(
      XlsxWorkbook([sheet, small]),
      (sheet) => sheet == small
          ? (columns: const [0], rows: const [0])
          : (columns: const [0, 2], rows: const [0, 2, 4]),
    );
    // 3 row bands × 2 column bands, then the empty sheet.
    expect(pages.sheets.map((s) => s.name), [
      'Data (1/6)',
      'Data (2/6)',
      'Data (3/6)',
      'Data (4/6)',
      'Data (5/6)',
      'Data (6/6)',
      'Tiny',
    ]);
    final first = pages.sheets.first;
    expect(first.text, 'a1\tb1\na2\tb2\n');
    final b2 = first.rows[1][1];
    expect(first.text.substring(b2.start, b2.end), 'b2');
    expect(b2.link, Uri.parse('https://example.com/'));
    expect(b2.style.bold, isTrue);
    expect(pages.sheets[2].text, 'a5\tb5\n');
    expect(pages.sheets[3].text, 'c1\nc2\n');
    expect(pages.sheets.last.rows, isEmpty);
  });

  test('XLSX paper pages hold whole cells and search by page', () async {
    final opened = XlsxOpenedDocument(
      XlsxWorkbook.parse(fixtureBytes('sample.xlsx')),
    );
    final paper = opened.withPageSize(const DocumentPageSize(170, 150));
    expect(identical(opened.withPageSize(null), opened), isTrue);
    expect(paper.info.pageCount, greaterThan(opened.info.pageCount!));
    expect(
      identical(paper.withPageSize(const DocumentPageSize(170, 150)), paper),
      isTrue,
    );
    final back = paper.withPageSize(null);
    expect(back.info.pageCount, opened.info.pageCount);
    final pages = await paper.extractText();
    expect(pages.join(), contains('Pump'));
    final matches = await paper.search('pump');
    expect(matches, isNotEmpty);
    expect(
      pages[matches.first.pageIndex].substring(
        matches.first.start,
        matches.first.end,
      ),
      'Pump',
    );
  });

  test('DOC text flows over paper pages', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final long = List.generate(80, (i) => 'Line $i of the report.').join('\n');
    final text = DocText(const ['x'], sections: [long, '', 'Annex']);
    final pages = docPaperPages(text.sections, DocumentPageSize.a5);
    expect(pages.length, greaterThan(3));
    expect(pages.last, 'Annex');
    expect(pages[pages.length - 2], '');
    expect(pages.sublist(0, pages.length - 2).join(), long);
    expect(docPaperPages(const [], DocumentPageSize.a4), ['']);

    final opened = DocOpenedDocument(text);
    expect(opened.info.pageCount, 1);
    final paper = opened.withPageSize(DocumentPageSize.a5);
    expect(paper.info.pageCount, pages.length);
    expect(await paper.extractText(), pages);
    expect(identical(paper.withPageSize(DocumentPageSize.a5), paper), isTrue);
    final thumbnail = await paper.renderThumbnail(
      pageIndex: 0,
      maxWidth: 60,
      maxHeight: 60,
    );
    expect(thumbnail, isNotEmpty);
    expect(readDocText(fixtureBytes('sample.doc')).sections, hasLength(2));
  });

  test('encrypted and pre-Word-97 documents fail closed', () {
    final original = fixtureBytes('sample.doc');
    final encrypted = Uint8List.fromList(original);
    final older = Uint8List.fromList(original);
    final start = _wordStart(original);
    ByteData.sublistView(encrypted)
        .setUint16(start + 0x0A, 0x1200 | 0x0100, Endian.little);
    ByteData.sublistView(older).setUint16(start + 2, 0x00C0, Endian.little);
    expect(
      () => readDocText(encrypted),
      throwsA(_code(DocumentErrorCode.passwordRequired)),
    );
    final obfuscated = Uint8List.fromList(original);
    ByteData.sublistView(obfuscated)
        .setUint16(start + 0x0A, 0x1200 | 0x8000, Endian.little);
    expect(
      () => readDocText(obfuscated),
      throwsA(_code(DocumentErrorCode.passwordRequired)),
    );
    expect(
      () => readDocText(older),
      throwsA(_code(DocumentErrorCode.invalidFile)),
    );
    expect(
      () => readDocText(older),
      throwsA(
        isA<DocumentException>().having(
          (error) => error.message,
          'message',
          contains('older than Word 97'),
        ),
      ),
    );
  });

  test(
    'an encrypted workbook is not opened with the supplied password',
    () async {
      final bytes = fixtureBytes('encrypted.xlsx');
      expect(identifyOffice(bytes), isNull);
      final loaded = LoadedBytes(
        bytes: bytes,
        format: DocumentFormat.xlsx,
        cacheKey: 'locked',
        name: 'encrypted.xlsx',
      );
      await expectLater(
        const XlsxRendererAdapter().open(loaded, password: 'secret'),
        throwsA(_code(DocumentErrorCode.passwordRequired)),
      );
      await expectLater(
        const PptxRendererAdapter().open(
          LoadedBytes(bytes: bytes, format: DocumentFormat.pptx, cacheKey: 'p'),
          password: 'secret',
        ),
        throwsA(_code(DocumentErrorCode.passwordRequired)),
      );
    },
  );

  test('adapters reject a file that is not their format', () async {
    final pdf = fixtureBytes('sample.pdf');
    await expectLater(
      const XlsxRendererAdapter().open(
        LoadedBytes(bytes: pdf, format: DocumentFormat.xlsx, cacheKey: 'p'),
      ),
      throwsA(_code(DocumentErrorCode.invalidFile)),
    );
    await expectLater(
      const DocRendererAdapter().open(
        LoadedBytes(bytes: pdf, format: DocumentFormat.doc, cacheKey: 'd'),
      ),
      throwsA(_code(DocumentErrorCode.invalidFile)),
    );
    await expectLater(
      const PptxRendererAdapter().open(
        LoadedBytes(bytes: pdf, format: DocumentFormat.pptx, cacheKey: 's'),
      ),
      throwsA(_code(DocumentErrorCode.invalidFile)),
    );
  });

  test('files and bytes open with text and a page count', () async {
    final xlsx = await const XlsxRendererAdapter().open(
      LoadedFile(
        path: fixturePath('sample.xlsx'),
        format: DocumentFormat.xlsx,
        cacheKey: 'x',
      ),
    );
    expect(xlsx.info.pageCount, 2);
    expect((await xlsx.extractText()).first, contains('Pump'));
    expect((await xlsx.search('240')).single.pageIndex, 0);
    expect(
      () => xlsx.renderThumbnail(pageIndex: 4, maxWidth: 10, maxHeight: 10),
      throwsA(_code(DocumentErrorCode.pageOutOfRange)),
    );
    await xlsx.dispose();

    final doc = await const DocRendererAdapter().open(
      LoadedBytes(
        bytes: fixtureBytes('sample.doc'),
        format: DocumentFormat.doc,
        cacheKey: 'd',
      ),
    );
    expect(doc.info.format, DocumentFormat.doc);
    expect(doc.info.capabilities, docxCapabilities);
    expect((await doc.search('Maintenance')).single.pageIndex, 1);
    await doc.dispose();
    await doc.dispose();
  });

  test('PPTX reads a file, draws pictures and honours cancellation', () async {
    expect(const PptxRendererAdapter().format, DocumentFormat.pptx);
    final opened = await const PptxRendererAdapter().open(
      LoadedFile(
        path: fixturePath('sample.pptx'),
        format: DocumentFormat.pptx,
        cacheKey: 'deck',
      ),
    );
    final deck = opened as PptxOpenedDocument;
    expect(deck.info.pageCount, 2);
    expect(deck.info.capabilities, pptxCapabilities);
    expect((await deck.extractText()).first, contains('Rainwater Harvesting'));
    expect((await deck.search('Harvesting')).single.pageIndex, 0);
    final png = await deck.renderThumbnail(
      pageIndex: 0,
      maxWidth: 160,
      maxHeight: 90,
    );
    expect(png.sublist(0, 8), [137, 80, 78, 71, 13, 10, 26, 10]);
    final picture = deck.deck.slides.first.shapes
        .firstWhere((shape) => shape.imageBytes != null)
        .imageBytes!;
    final decoded = await decodeOfficeImage(picture, width: 3, height: 2);
    expect((decoded!.width, decoded.height), (3, 2));
    decoded.dispose();
    expect(
      await decodeOfficeImage(
        Uint8List.fromList([1, 2, 3]),
        width: 4,
        height: 4,
      ),
      isNull,
    );

    final token = CancellationToken();
    final cancelled = deck.renderThumbnail(
      pageIndex: 0,
      maxWidth: 32,
      maxHeight: 32,
      cancellation: token,
    );
    token.cancel();
    await expectLater(cancelled, throwsA(_code(DocumentErrorCode.cancelled)));
    await expectLater(
      deck.renderThumbnail(pageIndex: 8, maxWidth: 10, maxHeight: 10),
      throwsA(_code(DocumentErrorCode.pageOutOfRange)),
    );

    await deck.dispose();
    await deck.dispose();
    await expectLater(
      deck.renderThumbnail(pageIndex: 0, maxWidth: 10, maxHeight: 10),
      throwsA(_code(DocumentErrorCode.renderFailed)),
    );
  });
}

int _wordStart(Uint8List bytes) {
  for (var i = 0; i + 1 < bytes.length; i++) {
    if (bytes[i] == 0xEC && bytes[i + 1] == 0xA5) {
      return i;
    }
  }
  fail('WordDocument FIB was not found');
}
