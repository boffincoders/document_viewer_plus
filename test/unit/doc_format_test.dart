import 'dart:convert';
import 'dart:typed_data';

import 'package:document_viewer_plus/document_viewer_plus.dart';
import 'package:document_viewer_plus/src/rendering/doc/doc_adapter.dart';
import 'package:document_viewer_plus/src/rendering/doc/doc_binary.dart';
import 'package:document_viewer_plus/src/rendering/doc/doc_document.dart';
import 'package:document_viewer_plus/src/rendering/doc/doc_parts.dart';
import 'package:document_viewer_plus/src/rendering/docx/docx_adapter.dart';
import 'package:document_viewer_plus/src/rendering/docx/docx_layout.dart';
import 'package:document_viewer_plus/src/rendering/docx/docx_page_adapter.dart';
import 'package:document_viewer_plus/src/rendering/office/office_bytes.dart';
import 'package:document_viewer_plus/src/rendering/source_loader.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers.dart';

Matcher _code(DocumentErrorCode code) =>
    isA<DocumentException>().having((error) => error.code, 'code', code);

/// Where the WordDocument stream of [bytes] starts.
int _wordStart(Uint8List bytes) {
  for (var i = 0; i + 4 <= bytes.length; i += 512) {
    if (bytes[i] == 0xEC &&
        bytes[i + 1] == 0xA5 &&
        bytes[i + 2] == 0xC1 &&
        bytes[i + 3] == 0) {
      return i;
    }
  }
  throw StateError('No Word file header');
}

/// Where the bytes of [part] start in [bytes].
int _tableStart(Uint8List bytes, Uint8List part) {
  for (var i = 0; i + part.length <= bytes.length; i++) {
    var same = 0;
    while (same < part.length && bytes[i + same] == part[same]) {
      same++;
    }
    if (same == part.length) {
      return i;
    }
  }
  throw StateError('Not in the file');
}

String _part(Map<String, Uint8List> parts, String name) =>
    utf8.decode(parts[name]!);

/// The text of the run that shows [text], with its formatting.
String _run(String document, String text) {
  final at = document.indexOf('>$text</w:t>');
  return document.substring(document.lastIndexOf('<w:r>', at), at);
}

LoadedBytes _loaded(Uint8List bytes) =>
    LoadedBytes(bytes: bytes, format: DocumentFormat.doc, cacheKey: 'doc');

void main() {
  final formatted = fixtureBytes('formatted.doc');
  final parts = docParts(formatted);
  final document = _part(parts, 'word/document.xml');

  test('character formatting becomes run properties', () {
    expect(_run(document, 'bold'), contains('<w:b w:val="1"/>'));
    expect(_run(document, 'italic'), contains('<w:i w:val="1"/>'));
    expect(_run(document, 'underlined'), contains('<w:u w:val="single"/>'));
    expect(_run(document, 'red'), contains('<w:color w:val="C01020"/>'));
    expect(_run(document, 'large Arial'), contains('<w:sz w:val="32"/>'));
    expect(_run(document, 'large Arial'), contains('w:ascii="Arial"'));
    expect(_run(document, 'marked'), contains('<w:highlight w:val="yellow"/>'));
    expect(_run(document, 'Plain, '), isNot(contains('<w:b ')));
    expect(_run(document, '2'), contains('<w:vertAlign w:val="superscript"/>'));
    expect(_run(document, 'old red'), contains('<w:color w:val="FF0000"/>'));
    expect(_run(document, 'shaded'), contains('w:fill="FFFF00"'));
    expect(document, contains('<w:tab/>'));
    expect(document, contains('<w:br/>'));
    expect(document, contains('line\u2011hyphen </w:t>'));
    expect(document, contains('>•</w:t>'));
  });

  test('toggles turn off what their style turns on', () {
    expect(_run(document, 'inside'), contains('<w:i w:val="0"/>'));
    expect(_run(document, 'section'), contains('<w:b w:val="0"/>'));
    expect(_run(document, ' a quote, '), isNot(contains('<w:i ')));
  });

  test('paragraph spacing, keeping and shading are read', () {
    expect(document, contains('w:line="360" w:lineRule="auto"'));
    expect(document, contains('w:line="300" w:lineRule="exact"'));
    expect(document, contains('<w:keepLines w:val="1"/>'));
    expect(document, contains('<w:pageBreakBefore w:val="0"/>'));
    expect(document, contains('<w:ind w:right="720"/>'));
    expect(document, contains('w:fill="C0C0C0"/><w:spacing'));
  });

  test('styles, headings and the default font are read', () {
    final styles = _part(parts, 'word/styles.xml');
    expect(styles, contains('w:ascii="Times New Roman"'));
    expect(styles, contains('<w:name w:val="heading 1"/>'));
    expect(styles, contains('<w:outlineLvl w:val="0"/>'));
    expect('<w:outlineLvl'.allMatches(styles), hasLength(1));
    expect(styles, contains('<w:name w:val="Quote"/>'));
    expect(styles, contains('<w:basedOn w:val="s0"/>'));
    expect(document, contains('<w:pStyle w:val="s15"/>'));
  });

  test('lists keep their levels, bullets and restarts', () {
    final numbering = _part(parts, 'word/numbering.xml');
    expect(numbering, contains('<w:abstractNum w:abstractNumId="101">'));
    expect(numbering, contains('<w:numFmt w:val="bullet"/>'));
    expect(numbering, contains('<w:lvlText w:val="•"/>'));
    expect(numbering, contains('<w:lvlText w:val="%1."/>'));
    expect(numbering, contains('<w:numFmt w:val="lowerLetter"/>'));
    expect(
      numbering,
      contains(
        '<w:num w:numId="3"><w:abstractNumId w:val="202"/>'
        '<w:lvlOverride w:ilvl="0"><w:startOverride w:val="5"/>',
      ),
    );
    // The bullet is a character of the text font, not of Symbol.
    expect(numbering, isNot(contains('w:ascii="Symbol"')));
    expect(document, contains('<w:ilvl w:val="1"/><w:numId w:val="1"/>'));
  });

  test('tables keep their columns, borders and shading', () {
    expect('<w:tbl>'.allMatches(document), hasLength(2));
    expect('<w:tr>'.allMatches(document), hasLength(5));
    expect(document, contains('<w:vMerge w:val="restart"/>'));
    expect(document, contains('<w:vMerge/>'));
    expect(
      document,
      contains('<w:tcW w:w="5760" w:type="dxa"/><w:gridSpan w:val="2"/>'),
    );
    expect(document, contains('w:fill="E0F0FF"'));
    expect(
      document,
      contains(
        '<w:top w:val="single" w:sz="8" '
        'w:color="2060A0"/>',
      ),
    );
    expect(document, contains('<w:trHeight w:val="400" w:hRule="exact"/>'));
    expect(document, contains('<w:gridCol w:w="2880"/>'));
    expect(document, contains('<w:tcW w:w="2880" w:type="dxa"/>'));
    expect(
      document,
      contains(
        '<w:shd w:val="clear" w:color="auto" '
        'w:fill="C0C0C0"/>',
      ),
    );
    expect(
      document,
      contains(
        '<w:top w:val="single" w:sz="4" '
        'w:color="000000"/>',
      ),
    );
    expect(document, contains('<w:trHeight w:val="400" w:hRule="atLeast"/>'));
  });

  test('pictures, links, page breaks and sections are written', () {
    final picture = parts['word/media/image0.png']!;
    expect(picture.sublist(1, 4), 'PNG'.codeUnits);
    final bitmap = parts['word/media/image1.bmp']!;
    expect(bitmap.sublist(0, 2), 'BM'.codeUnits);
    expect(
      ByteData.sublistView(bitmap).getUint32(2, Endian.little),
      bitmap.length,
    );
    expect(ByteData.sublistView(bitmap).getUint32(10, Endian.little), 54);
    expect(document, contains('<wp:extent cx="914400" cy="609600"/>'));
    final relations = _part(parts, 'word/_rels/document.xml.rels');
    expect(relations, contains('Target="https://example.com/doc"'));
    expect(relations, contains('TargetMode="External"'));
    expect(document, contains('<w:hyperlink r:id="r0">'));
    expect(document, contains('<w:br w:type="page"/>'));
    expect(document, contains('<w:pgSz w:w="12240" w:h="15840"/>'));
    expect(document, contains('<w:pgSz w:w="15840" w:h="12240"/>'));
    expect(document, contains('w:left="1440"'));
    expect(document, contains('<w:pgNumType w:fmt="upperRoman" w:start="1"/>'));
    expect(document, contains('<w:titlePg/>'));
    expect(document, contains('<w:pgMar w:top="1080"'));
    expect(document, contains('<w:headerReference w:type="first"'));
    expect(document, contains('<w:endnoteReference w:id="1"/>'));
    expect(_part(parts, 'word/endnotes.xml'), contains('An endnote.'));
    final footer = parts.keys.singleWhere(
      (name) => name.startsWith('word/footer'),
    );
    expect(_part(parts, footer), contains('<w:fldSimple w:instr="PAGE">'));
    expect(document, contains('<w:footerReference w:type="default"'));
  });

  test('the document lays out on Word pages with its parts', () async {
    final pages = await layoutDocx(parseDoc(formatted));
    expect(pages.pages, hasLength(3));
    expect(pages.pages.first.size.width, closeTo(816, 1));
    expect(
      pages.pages.last.size.width,
      greaterThan(pages.pages.last.size.height),
    );
    final first = pages.pages.first.text;
    expect(first, contains('Header text'));
    expect(first, contains('Page 1'));
    expect(first, contains('A footnote.'));
    expect(first, contains('the site'));
    expect(first, isNot(contains('HYPERLINK')));
    expect(pages.pages[1].text, contains('After the break'));
    final last = pages.pages.last.text;
    expect(last, contains('First page header'));
    expect(last, isNot(contains('Header text')));
    // The title page has no footer of its own, as in Word.
    expect(last, isNot(contains('Page')));
    expect(last, contains('An endnote.'));
    expect(pages.headings, [
      (level: 1, title: 'Formatted Word file', page: 0),
      (level: 1, title: 'Landscape section', page: 2),
    ]);
  });

  test('the adapter opens Word pages, searchable as DOC', () async {
    final doc = await const DocRendererAdapter().open(_loaded(formatted));
    expect(doc, isA<DocxPagesDocument>());
    expect(doc.info.format, DocumentFormat.doc);
    expect(doc.info.capabilities, docxCapabilities);
    expect(doc.info.pageCount, 3);
    expect((await doc.search('Landscape')).single.pageIndex, 2);
    expect(const DocRendererAdapter().capabilities, docxCapabilities);
    await doc.dispose();
  });

  test('unreadable formatting falls back to the text of the file', () async {
    final damaged = fixtureBytes('damaged.doc');
    expect(
      () => docParts(damaged),
      throwsA(_code(DocumentErrorCode.invalidFile)),
    );
    final doc = await const DocRendererAdapter().open(_loaded(damaged));
    expect(doc.info.capabilities, docCapabilities);
    expect((await doc.extractText()).join(), contains('Formatted Word file'));
    await doc.dispose();
  });

  test('a file without formatting tables still opens', () async {
    final doc = await const DocRendererAdapter().open(
      _loaded(fixtureBytes('sample.doc')),
    );
    expect(doc.info.capabilities, docxCapabilities);
    expect((await doc.search('Maintenance')).single.pageIndex, 1);
    await doc.dispose();
  });

  test('encrypted, older and damaged files fail closed', () async {
    final start = _wordStart(formatted);
    Uint8List changed(int offset, int value) {
      final copy = Uint8List.fromList(formatted);
      ByteData.sublistView(copy)
          .setUint16(start + offset, value, Endian.little);
      return copy;
    }

    for (final flag in [0x0100, 0x8000]) {
      await expectLater(
        const DocRendererAdapter().open(_loaded(changed(0x0A, 0x1200 | flag))),
        throwsA(_code(DocumentErrorCode.passwordRequired)),
      );
    }
    expect(
      () => DocBinary(changed(2, 0x00C0)),
      throwsA(_code(DocumentErrorCode.invalidFile)),
    );
    expect(
      () => DocBinary(changed(0, 0)),
      throwsA(_code(DocumentErrorCode.invalidFile)),
    );
    // A file that says its table stream is the other one.
    expect(
      () => DocBinary(changed(0x0A, 0x1000)),
      throwsA(_code(DocumentErrorCode.invalidFile)),
    );
    expect(
      () => docParts(fixtureBytes('sample.pdf')),
      throwsA(_code(DocumentErrorCode.invalidFile)),
    );
  });

  test('a damaged file header is refused as one', () {
    // The header says its own numbers go on far past the end of the file.
    final copy = Uint8List.fromList(formatted)
      ..fillRange(_wordStart(formatted) + 32, _wordStart(formatted) + 34, 0xFF);
    expect(() => docParts(copy), throwsA(_code(DocumentErrorCode.invalidFile)));
  });

  test('a header that ends past the text is read to the end of it', () {
    final copy = Uint8List.fromList(formatted);
    final ends = DocBinary(formatted).slice(docHeaders);
    final table = _tableStart(copy, ends);
    ByteData.sublistView(copy)
      ..setInt32(table + ends.length - 8, 0x10000000, Endian.little)
      ..setInt32(table + ends.length - 4, 0x10000000, Endian.little);
    final parts = docParts(copy);
    expect(
      parts.keys.where((name) => name.startsWith('word/header')),
      isNotEmpty,
    );
  }, timeout: const Timeout(Duration(seconds: 10)));

  test('formatting at the very end of its page is left out', () {
    const page = 512;
    final copy = Uint8List.fromList(formatted);
    final table = DocBinary(formatted).slice(docParagraphTable);
    final count = (table.length - 4) ~/ 8;
    final number = leUint32(table, (count + 1) * 4);
    final at = _wordStart(formatted) + number * page;
    final entries = copy[at + page - 1];
    copy
      ..[at + (entries + 1) * 4] = 0xFF
      ..[at + page - 2] = 0;
    final text = _part(docParts(copy), 'word/document.xml');
    expect(text, contains('Formatted Word file'));
    expect(text, contains('<w:tbl>'));
  });

  test('too much text is refused before it is read', () {
    final copy = Uint8List.fromList(formatted);
    ByteData.sublistView(
      copy,
    ).setInt32(_wordStart(formatted) + 76, docMaxCharacters + 1, Endian.little);
    expect(() => DocBinary(copy), throwsA(_code(DocumentErrorCode.tooLarge)));
  });

  test('changes are read whatever their size, and cut ones are left', () {
    final sprms = Uint8List.fromList([
      0x35, 0x08, 1, // a toggle, one byte
      0x43, 0x4A, 24, 0, // a size, two bytes
      0x70, 0x68, 1, 2, 3, 0, // a color, four bytes
      0x03, 0x6A, 9, 0, 0, 0, // a picture, four bytes
      0x15, 0xC6, 0xFF, 1, 0, 0, 0, 0, 1, 0, 0, 0, // tabs, removed and added
      0x08, 0xD6, 3, 0, 1, 0, // a table definition with its own size
      0x22, 0xB0, 1, // cut off
    ]);
    final read = docSprms(sprms).toList();
    expect(
      [for (final sprm in read) sprm.code],
      [0x0835, 0x4A43, 0x6870, 0x6A03, 0xC615, 0xD608],
    );
    expect(read[1].operand, [24, 0]);
    expect(read[4].operand, hasLength(9));
    expect(read[5].operand, [1, 0]);
    expect(leUint32(Uint8List.fromList([1, 0, 0, 0x80]), 0), 0x80000001);
    expect(leInt16(Uint8List.fromList([0xFF, 0xFF]), 0), -1);
    expect(leUint16(Uint8List(1), 0), 0);
    expect(leUtf16(Uint8List.fromList([0x41, 0, 0x42, 0]), 0, 5), 'AB');
  });
}
