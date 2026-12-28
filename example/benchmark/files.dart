import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// The color at the top of the first page of every PDF and Office file. The
/// first page counts as drawn once it is on screen.
const int markerColor = 0xC8145A;

/// A word that is only at the end of each file.
const String lastWord = 'zebrafish';

const String _marker = 'C8145A';
const String _sentence =
    'The orchard had a dry spring and a wet summer, so the early trees '
    'carried little fruit while the late ones did better than before.';

/// A file to measure: its [name], and how to [build] it.
typedef BenchmarkFile = ({String name, Uint8List Function() build});

/// The files, from small to large in each format.
final List<BenchmarkFile> benchmarkFiles = [
  (name: 'pages-10.pdf', build: () => pdf(pages: 10)),
  (name: 'pages-100.pdf', build: () => pdf(pages: 100)),
  (name: 'pages-1000.pdf', build: () => pdf(pages: 1000)),
  (name: 'scanned-20.pdf', build: () => scannedPdf(pages: 20)),
  (name: 'pages-10.docx', build: () => docx(pages: 10)),
  (name: 'pages-100.docx', build: () => docx(pages: 100)),
  (name: 'pages-500.docx', build: () => docx(pages: 500)),
  (name: 'slides-10.pptx', build: () => pptx(slides: 10)),
  (name: 'slides-100.pptx', build: () => pptx(slides: 100)),
  (name: 'rows-1k.xlsx', build: () => xlsx(rows: 1000, columns: 10)),
  (name: 'rows-10k.xlsx', build: () => xlsx(rows: 10000, columns: 10)),
  (name: 'rows-100k.xlsx', build: () => xlsx(rows: 100000, columns: 10)),
  (name: 'wide-500.xlsx', build: () => xlsx(rows: 200, columns: 500)),
  (name: 'rows-10k.csv', build: () => csv(rows: 10000)),
  (name: 'rows-100k.csv', build: () => csv(rows: 100000)),
  (name: 'lines-10k.txt', build: () => text(lines: 10000)),
  (name: 'sections-500.md', build: () => markdown(sections: 500)),
];

String _ending(bool last) => last ? ' $lastWord' : '';

// --- PDF ------------------------------------------------------------------

/// A PDF with [pages] pages of text.
Uint8List pdf({required int pages}) => _pdf([
  for (var page = 0; page < pages; page++)
    (
      content: ascii.encode(
        [
          '0.784 0.078 0.353 rg 72 700 468 40 re f 0 g',
          'BT /F1 11 Tf 14 TL 72 670 Td',
          for (var line = 0; line < 42; line++)
            '(${page + 1}.${line + 1} ${_sentence.substring(0, 80)}) Tj T*',
          '(Page ${page + 1}${_ending(page == pages - 1)}) Tj ET',
        ].join('\n'),
      ),
      image: null,
    ),
]);

/// A PDF with [pages] pages that are pictures, as a scanner makes them.
Uint8List scannedPdf({required int pages}) {
  const width = 1240;
  const height = 1754;
  final pixels = Uint8List(width * height * 3);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final at = (y * width + x) * 3;
      final marker = y > 120 && y < 220 && x > 120 && x < width - 120;
      final ink = y % 28 < 12 && x > 120 && x < width - 120 && x * y % 7 < 3;
      final paper = 236 + (x * 31 + y * 17) % 16;
      pixels[at] = marker ? 0xC8 : (ink ? 40 : paper);
      pixels[at + 1] = marker ? 0x14 : (ink ? 40 : paper);
      pixels[at + 2] = marker ? 0x5A : (ink ? 40 : paper);
    }
  }
  final image = Uint8List.fromList(zlib.encode(pixels));
  return _pdf([
    for (var page = 0; page < pages; page++)
      (
        content: ascii.encode('q 612 0 0 792 0 0 cm /Im0 Do Q'),
        image: (data: image, width: width, height: height),
      ),
  ]);
}

Uint8List _pdf(
  List<({List<int> content, ({Uint8List data, int width, int height})? image})>
  pages,
) {
  final out = BytesBuilder(copy: false);
  final offsets = <int>[];
  void object(String head, [List<int>? stream]) {
    offsets.add(out.length);
    out.add(ascii.encode('${offsets.length} 0 obj\n$head'));
    if (stream != null) {
      out
        ..add(ascii.encode('\nstream\n'))
        ..add(stream)
        ..add(ascii.encode('\nendstream'));
    }
    out.add(ascii.encode('\nendobj\n'));
  }

  // Objects: catalog, page tree, font, then page, content and image of each
  // page. Every page has a picture of its own, as in a scanned file.
  const first = 4;
  const each = 3;
  out.add(ascii.encode('%PDF-1.4\n'));
  object('<< /Type /Catalog /Pages 2 0 R >>');
  final kids = [
    for (var i = 0; i < pages.length; i++) '${first + i * each} 0 R',
  ];
  object('<< /Type /Pages /Kids [${kids.join(' ')}] /Count ${kids.length} >>');
  object('<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>');
  for (final (index, page) in pages.indexed) {
    final id = first + index * each;
    final image = page.image;
    final picture = image == null ? '' : '/XObject << /Im0 ${id + 2} 0 R >>';
    object(
      '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents '
      '${id + 1} 0 R /Resources << /Font << /F1 3 0 R >> $picture >> >>',
    );
    object('<< /Length ${page.content.length} >>', page.content);
    if (image == null) {
      object('null');
    } else {
      object(
        '<< /Type /XObject /Subtype /Image /Width ${image.width} /Height '
        '${image.height} /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter '
        '/FlateDecode /Length ${image.data.length} >>',
        image.data,
      );
    }
  }
  final xref = out.length;
  out.add(
    ascii.encode(
      [
        'xref\n0 ${offsets.length + 1}\n0000000000 65535 f \n',
        for (final offset in offsets)
          '${offset.toString().padLeft(10, '0')} 00000 n \n',
        'trailer\n<< /Size ${offsets.length + 1} /Root 1 0 R >>\n'
            'startxref\n$xref\n%%EOF\n',
      ].join(),
    ),
  );
  return out.takeBytes();
}

// --- Office Open XML ------------------------------------------------------

const String _xml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>';
const String _relations =
    'http://schemas.openxmlformats.org/package/2006/relationships';
const String _office =
    'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
const String _types =
    'http://schemas.openxmlformats.org/package/2006/content-types';

Uint8List _package(Map<String, String> overrides, Map<String, String> parts) {
  final archive = Archive();
  void add(String name, String content) =>
      archive.addFile(ArchiveFile.bytes(name, utf8.encode('$_xml$content')));
  add(
    '[Content_Types].xml',
    [
      '<Types xmlns="$_types"><Default Extension="rels" ContentType="'
          'application/vnd.openxmlformats-package.relationships+xml"/>'
          '<Default Extension="xml" ContentType="application/xml"/>',
      for (final MapEntry(:key, :value) in overrides.entries)
        '<Override PartName="/$key" ContentType="application/'
            'vnd.openxmlformats-officedocument.$value+xml"/>',
      '</Types>',
    ].join(),
  );
  parts.forEach(add);
  return ZipEncoder().encodeBytes(archive);
}

/// Relationships: id to type and target.
String _rels(Map<String, (String, String)> entries) => [
  '<Relationships xmlns="$_relations">',
  for (final MapEntry(:key, value: (type, target)) in entries.entries)
    '<Relationship Id="$key" Type="$_office/$type" Target="$target"/>',
  '</Relationships>',
].join();

/// A Word file with [pages] pages: a heading, text and a table on each.
Uint8List docx({required int pages}) {
  const word = 'http://schemas.openxmlformats.org/wordprocessingml/2006/main';
  String paragraph(String text, {String properties = ''}) =>
      '<w:p>$properties<w:r><w:t xml:space="preserve">$text</w:t></w:r></w:p>';
  String cell(String text, [String shade = '']) =>
      '<w:tc><w:tcPr><w:tcW w:w="3000" w:type="dxa"/>$shade</w:tcPr>'
      '${paragraph(text)}</w:tc>';
  String table(List<String> rows) =>
      '<w:tbl><w:tblPr><w:tblW w:w="9000" w:type="dxa"/></w:tblPr><w:tblGrid>'
      '${'<w:gridCol w:w="3000"/>' * 3}</w:tblGrid>${rows.join()}</w:tbl>';
  const shade = '<w:shd w:val="clear" w:color="auto" w:fill="$_marker"/>';
  final body = StringBuffer();
  for (var page = 0; page < pages; page++) {
    body
      ..write(table(['<w:tr>${cell('Part ${page + 1}', shade) * 3}</w:tr>']))
      ..write(
        paragraph(
          'Chapter ${page + 1}',
          properties: '<w:pPr><w:pStyle w:val="Heading1"/></w:pPr>',
        ),
      );
    for (var i = 0; i < 8; i++) {
      body.write(paragraph('$_sentence $_sentence'));
    }
    body
      ..write(
        table([
          for (var row = 0; row < 6; row++)
            '<w:tr>${cell('Row $row')}${cell('Pears')}${cell('860 kg')}</w:tr>',
        ]),
      )
      ..write(paragraph('End of part${_ending(page == pages - 1)}'));
    if (page < pages - 1) {
      body.write('<w:p><w:r><w:br w:type="page"/></w:r></w:p>');
    }
  }
  return _package(
    {
      'word/document.xml': 'wordprocessingml.document.main',
      'word/styles.xml': 'wordprocessingml.styles',
    },
    {
      '_rels/.rels': _rels({'rId1': ('officeDocument', 'word/document.xml')}),
      'word/_rels/document.xml.rels': _rels({'rId1': ('styles', 'styles.xml')}),
      'word/styles.xml':
          '<w:styles xmlns:w="$word"><w:style w:type="paragraph" '
          'w:styleId="Heading1"><w:name w:val="heading 1"/><w:rPr><w:b/>'
          '<w:sz w:val="32"/></w:rPr></w:style></w:styles>',
      'word/document.xml':
          '<w:document xmlns:w="$word"><w:body>$body<w:sectPr><w:pgSz '
          'w:w="12240" w:h="15840"/><w:pgMar w:top="1440" w:right="1440" '
          'w:bottom="1440" w:left="1440"/></w:sectPr></w:body></w:document>',
    },
  );
}

/// An Excel file with one sheet of [rows] rows and [columns] columns, a third
/// of them text.
Uint8List xlsx({required int rows, required int columns}) {
  const main = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main';
  String name(int column) {
    var rest = column + 1;
    var letters = '';
    while (rest > 0) {
      letters = String.fromCharCode(65 + (rest - 1) % 26) + letters;
      rest = (rest - 1) ~/ 26;
    }
    return letters;
  }

  final names = [for (var i = 0; i < columns; i++) name(i)];
  String cell(int row, int column) {
    final at = '${names[column]}$row';
    if (row == 1) {
      return '<c r="$at" s="1" t="inlineStr"><is><t>Field ${column + 1}</t>'
          '</is></c>';
    }
    if (column % 3 == 0) {
      final end = _ending(row == rows && column == 0);
      return '<c r="$at" t="inlineStr"><is><t>Tree $row$end</t></is></c>';
    }
    return '<c r="$at"><v>${(row * 37 + column * 11) % 10000 / 4}</v></c>';
  }

  final data = StringBuffer();
  for (var row = 1; row <= rows; row++) {
    data.write('<row r="$row">');
    for (var column = 0; column < columns; column++) {
      data.write(cell(row, column));
    }
    data.write('</row>');
  }
  return _package(
    {
      'xl/workbook.xml': 'spreadsheetml.sheet.main',
      'xl/worksheets/sheet1.xml': 'spreadsheetml.worksheet',
      'xl/styles.xml': 'spreadsheetml.styles',
    },
    {
      '_rels/.rels': _rels({'rId1': ('officeDocument', 'xl/workbook.xml')}),
      'xl/_rels/workbook.xml.rels': _rels({
        'rId1': ('worksheet', 'worksheets/sheet1.xml'),
        'rId2': ('styles', 'styles.xml'),
      }),
      'xl/workbook.xml':
          '<workbook xmlns="$main" xmlns:r="$_office"><sheets><sheet '
          'name="Trees" sheetId="1" r:id="rId1"/></sheets></workbook>',
      'xl/styles.xml':
          '<styleSheet xmlns="$main"><fonts count="1"><font><sz val="11"/>'
          '<name val="Calibri"/></font></fonts><fills count="3"><fill>'
          '<patternFill patternType="none"/></fill><fill><patternFill '
          'patternType="gray125"/></fill><fill><patternFill '
          'patternType="solid"><fgColor rgb="FF$_marker"/></patternFill>'
          '</fill></fills><borders count="1"><border/></borders>'
          '<cellStyleXfs count="1"><xf/></cellStyleXfs><cellXfs count="2">'
          '<xf xfId="0"/><xf fillId="2" applyFill="1" xfId="0"/></cellXfs>'
          '</styleSheet>',
      'xl/worksheets/sheet1.xml':
          '<worksheet xmlns="$main"><sheetData>$data</sheetData></worksheet>',
    },
  );
}

/// A PowerPoint file with [slides] slides: a title bar, text and shapes.
Uint8List pptx({required int slides}) {
  const main = 'http://schemas.openxmlformats.org/presentationml/2006/main';
  const drawing = 'http://schemas.openxmlformats.org/drawingml/2006/main';
  String shape(
    int id,
    int y,
    int height,
    String fill,
    String text, [
    int x = 0,
  ]) =>
      '<p:sp><p:nvSpPr><p:cNvPr id="$id" name="Shape $id"/><p:cNvSpPr/>'
      '<p:nvPr/></p:nvSpPr><p:spPr><a:xfrm><a:off x="${457200 + x}" y="$y"/>'
      '<a:ext cx="${x == 0 && id < 4 ? 8229600 : 1800000}" cy="$height"/>'
      '</a:xfrm><a:prstGeom prst="roundRect"><a:avLst/></a:prstGeom>'
      '<a:solidFill><a:srgbClr val="$fill"/></a:solidFill></p:spPr><p:txBody>'
      '<a:bodyPr/><a:p><a:r><a:rPr lang="en-US" sz="1600"/><a:t>$text</a:t>'
      '</a:r></a:p></p:txBody></p:sp>';
  const group =
      '<p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/>'
      '</p:nvGrpSpPr><p:grpSpPr/>';
  return _package(
    {
      'ppt/presentation.xml': 'presentationml.presentation.main',
      for (var i = 1; i <= slides; i++)
        'ppt/slides/slide$i.xml': 'presentationml.slide',
    },
    {
      '_rels/.rels': _rels({
        'rId1': ('officeDocument', 'ppt/presentation.xml'),
      }),
      'ppt/_rels/presentation.xml.rels': _rels({
        for (var i = 1; i <= slides; i++)
          'rId$i': ('slide', 'slides/slide$i.xml'),
      }),
      'ppt/presentation.xml': [
        '<p:presentation xmlns:p="$main" xmlns:r="$_office"><p:sldIdLst>',
        for (var i = 1; i <= slides; i++)
          '<p:sldId id="${255 + i}" r:id="rId$i"/>',
        '</p:sldIdLst><p:sldSz cx="9144000" cy="5143500"/></p:presentation>',
      ].join(),
      for (var i = 1; i <= slides; i++)
        'ppt/slides/slide$i.xml': [
          '<p:sld xmlns:p="$main" xmlns:a="$drawing"><p:cSld><p:spTree>$group',
          shape(2, 300000, 800000, _marker, 'Slide $i'),
          shape(3, 1300000, 1500000, 'F4F1EA', '$_sentence $_sentence'),
          for (var box = 0; box < 4; box++)
            shape(
              4 + box,
              3100000,
              1200000,
              '3A8A80',
              'Box $box',
              box * 2100000,
            ),
          shape(9, 4500000, 400000, 'FFFFFF', 'End${_ending(i == slides)}'),
          '</p:spTree></p:cSld></p:sld>',
        ].join(),
    },
  );
}

// --- Text -----------------------------------------------------------------

/// A CSV file with [rows] rows of ten columns.
Uint8List csv({required int rows}) => utf8.encode(
  [
    'Tree,Field,Weight,Year,Row,Column,Price,Kind,Note,Seen',
    for (var row = 1; row <= rows; row++)
      '$row,North,${row * 37 % 997 / 4},2026,${row % 90},${row % 40},'
          '${row % 13}.50,Pear,"Early, dry${_ending(row == rows)}",yes',
  ].join('\n'),
);

/// A text file with [lines] lines.
Uint8List text({required int lines}) => utf8.encode(
  [
    for (var line = 1; line <= lines; line++)
      '$line $_sentence${_ending(line == lines)}',
  ].join('\n'),
);

/// A Markdown file with [sections] headings, each with text and a list.
Uint8List markdown({required int sections}) => utf8.encode(
  [
    for (var section = 1; section <= sections; section++)
      '# Part $section\n\n$_sentence **$_sentence**\n\n- Pears\n- Plums'
          '${_ending(section == sections)}\n',
  ].join('\n'),
);
