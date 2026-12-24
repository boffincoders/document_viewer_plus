import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:document_viewer_plus/src/rendering/doc/doc_binary.dart';
import 'package:document_viewer_plus/src/rendering/doc/doc_parts.dart';
import 'package:document_viewer_plus/src/rendering/docx/docx_layout.dart';
import 'package:document_viewer_plus/src/rendering/drawing/metafile_picture.dart';
import 'package:document_viewer_plus/src/rendering/office/office_art.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers.dart';

/// The drawing of [document] that has [text] in it.
String _drawing(String document, String text) {
  final at = document.indexOf(text);
  expect(at, isNonNegative, reason: text);
  final start = document.lastIndexOf('<w:drawing>', at);
  return document.substring(start, document.indexOf('</w:drawing>', at));
}

/// Where [pattern] stands in [bytes].
int _find(Uint8List bytes, List<int> pattern) {
  for (var i = 0; i + pattern.length <= bytes.length; i++) {
    var same = 0;
    while (same < pattern.length && bytes[i + same] == pattern[same]) {
      same++;
    }
    if (same == pattern.length) {
      return i;
    }
  }
  throw StateError('Not found');
}

List<int> _uint32(int value) => [
  for (var shift = 0; shift < 32; shift += 8) value >> shift & 0xFF,
];

List<int> _utf16(String text) => [
  for (final unit in text.codeUnits) ...[unit & 0xFF, unit >> 8],
];

Uint8List _record(int type, int instance, List<int> body) =>
    Uint8List.fromList([
      ...[instance << 4 & 0xFF, instance >> 4],
      ...[type & 0xFF, type >> 8],
      ..._uint32(body.length),
      ...body,
    ]);

/// A drawing of [data] as documents store it; [size] is what it says it
/// unpacks to.
Uint8List _metafile(
  List<int> data, {
  int type = 0xF01A,
  int instance = 0x3D4,
  int? size,
  bool zip = true,
}) {
  final stored = zip ? const ZLibEncoder().encodeBytes(data) : data;
  return _record(type, instance, [
    ...List.filled(instance.isOdd ? 32 : 16, 0),
    ..._uint32(size ?? data.length),
    ...[..._uint32(0), ..._uint32(0), ..._uint32(300), ..._uint32(120)],
    ...[..._uint32(0), ..._uint32(0)],
    ..._uint32(stored.length),
    ...[if (zip) 0 else 0xFE, 0xFE],
    ...stored,
  ]);
}

void main() {
  final file = fixtureBytes('drawings.doc');
  final parts = docParts(file);
  final document = utf8.decode(parts['word/document.xml']!);

  test('a floating picture keeps its place, size and crop', () {
    final picture = _drawing(document, '<pic:pic>');
    expect(picture, contains('<wp:anchor behindDoc="0">'));
    expect(
      picture,
      contains(
        '<wp:positionH relativeFrom="column"><wp:align>center</wp:align>',
      ),
    );
    expect(
      picture,
      contains(
        '<wp:positionV relativeFrom="paragraph">'
        '<wp:posOffset>0</wp:posOffset>',
      ),
    );
    expect(picture, contains('<wp:extent cx="914400" cy="609600"/>'));
    expect(picture, contains('<wp:wrapTopAndBottom/>'));
    expect(picture, contains('<a:srcRect t="12500"/>'));
    expect(parts['word/media/image0.png']!.sublist(1, 4), 'PNG'.codeUnits);
    expect(
      utf8.decode(parts['word/_rels/document.xml.rels']!),
      contains('Target="media/image0.png"'),
    );
  });

  test('WMF and EMF pictures in the text are unpacked', () {
    expect(parts['word/media/image2.emf'], fixtureBytes('chart.emf'));
    // The header of a WMF file is put back from what the document says.
    final wmf = parts['word/media/image1.wmf']!;
    expect(wmf.sublist(0, 4), [0xD7, 0xCD, 0xC6, 0x9A]);
    expect(wmf.sublist(22), fixtureBytes('table.wmf'));
    expect(looksLikeMetafile(wmf), isTrue);
  });

  test('shapes keep their form, fill and outline', () {
    final box = _drawing(document, 'Rainwater first');
    expect(box, contains('<wp:wrapNone/>'));
    expect(box, contains('<wp:posOffset>2921000</wp:posOffset>'));
    expect(box, contains('<a:solidFill><a:srgbClr val="fff4d6"></a:srgbClr>'));
    expect(box, contains('<a:ln w="19050">'));
    expect(box, contains('A text box with two paragraphs.'));
    expect(box, contains('lIns="91440" tIns="45720"'));
    expect(box, contains('anchor="ctr" vert="horz"'));

    final ellipse = _drawing(document, 'prst="ellipse"');
    expect(ellipse, contains('behindDoc="1"'));
    expect(ellipse, contains('<a:alpha val="50000"/>'));
    expect(ellipse, contains('<a:ln><a:noFill/></a:ln>'));

    final line = _drawing(document, 'prst="line"');
    expect(line, contains('<a:srgbClr val="c01020">'));
    expect(line, contains('<a:prstDash val="dash"/>'));
    expect(line, contains('<a:headEnd type="oval"/>'));
    expect(line, contains('<a:tailEnd type="triangle"/>'));
  });

  test('a group places its shapes in its own units', () {
    final group = _drawing(document, '<wpg:wgp>');
    expect(group, contains('<a:chOff x="1000" y="1000"/>'));
    expect(group, contains('<a:chExt cx="4000" cy="1000"/>'));
    expect('<wps:wsp>'.allMatches(group), hasLength(3));
    expect(group, contains('In a group'));
    expect(group, contains('<a:gd name="adj" fmla="val 25000"/>'));
    // The shade goes up, and the first color is at its end.
    expect(
      group,
      contains(
        '<a:gs pos="0"><a:srgbClr val="ffffff"></a:srgbClr></a:gs>'
        '<a:gs pos="100000"><a:srgbClr val="1f5499"></a:srgbClr></a:gs>',
      ),
    );
    expect(group, contains('<a:lin ang="16200000"/>'));
    expect(group, contains('<a:xfrm rot="5400000">'));
  });

  test('shapes by hand and decorative writing are read', () {
    final hand = _drawing(document, '<a:custGeom>');
    expect(hand, contains('<a:path w="21600" h="30000">'));
    expect(
      hand,
      contains('<a:moveTo><a:pt x="0" y="21600"/></a:moveTo><a:lnTo>'),
    );
    expect(hand, contains('<a:cubicBezTo><a:pt x="16000" y="30000"/>'));
    expect(hand, contains('<a:close/>'));
    final words = _drawing(document, 'Clean water');
    expect(words, contains('<w:color w:val="2e9e6b"/><w:sz w:val="48"/>'));
    expect(words, isNot(contains('Fill>')));
  });

  test('deleted, missing and empty drawings are left out', () {
    expect('<w:drawing>'.allMatches(document), hasLength(9));
  });

  test('hidden drawings are left out, also in a group', () {
    const hidden = [0xBF, 0x03, 0x02, 0x00, 0x02, 0x00];
    final copy = Uint8List.fromList(file);
    copy
      // The opacity of the ellipse and the turn of the diamond.
      ..setAll(_find(copy, [0x82, 0x01, 0x00, 0x80, 0x00, 0x00]), hidden)
      ..setAll(_find(copy, [0x04, 0x00, 0x00, 0x00, 0x5A, 0x00]), hidden);
    final document = utf8.decode(docParts(copy)['word/document.xml']!);
    expect(document, isNot(contains('prst="ellipse"')));
    expect(document, isNot(contains('prst="diamond"')));
    expect('<w:drawing>'.allMatches(document), hasLength(8));
  });

  test('a drawing in the header has its own text', () async {
    final header = parts.keys.singleWhere(
      (name) => name.startsWith('word/header'),
    );
    final box = _drawing(utf8.decode(parts[header]!), 'Header box');
    expect(box, contains('<wp:positionH relativeFrom="margin">'));
    expect(box, contains('<a:noFill/>'));
    final pages = await layoutDocx(parseDoc(file));
    expect(pages.pages, hasLength(1));
    for (final text in [
      'Header box',
      'Rainwater first',
      'In a group',
      'Clean water',
    ]) {
      expect(pages.pages.single.text, contains(text));
    }
  });

  test('a text box that holds itself is shown once', () {
    final binary = DocBinary(file);
    final copy = Uint8List.fromList(file);
    // The headers get the anchors of the text, of which the first two are
    // moved: to the start of the header and into the box of the header.
    // They all show that box, whose first letter becomes an anchor.
    final pairs = _find(copy, [0xEC, 0xA5, 0xC1, 0x00]) + 154;
    final main = pairs + docMainAnchors * 8;
    copy.setAll(pairs + docHeaderAnchors * 8, copy.sublist(main, main + 8));
    final entries = _find(copy, [
      ...[..._uint32(1026), ..._uint32(0), ..._uint32(0), ..._uint32(1440)],
    ]);
    final cps = binary.plc(docMainAnchors, 26).cps.length;
    final inside =
        binary.start(docHeaderTextboxText) - binary.start(docHeaderText);
    copy
      ..setAll(entries - cps * 4, [..._uint32(0), ..._uint32(inside)])
      ..[_find(copy, _utf16('Header box'))] = 0x08;
    for (var i = 0; i < cps - 1; i++) {
      copy.setAll(entries + i * 26, _uint32(2050));
    }
    final parts = docParts(copy);
    final header = parts.keys.singleWhere(
      (name) => name.startsWith('word/header'),
    );
    final text = utf8.decode(parts[header]!);
    expect('eader box'.allMatches(text), hasLength(1));
  });

  test('damaged drawings leave the text readable', () {
    // The records of the drawings start with this one.
    final start = _find(file, [0x0F, 0x00, 0x00, 0xF0]);
    final length = DocBinary(file).slice(docDrawings).length;
    for (var at = start; at < start + length; at += 5) {
      for (final value in [0x00, 0xFF]) {
        final copy = Uint8List.fromList(file)..[at] = value;
        final document = utf8.decode(docParts(copy)['word/document.xml']!);
        expect(document, contains('Last paragraph'), reason: 'byte $at');
      }
    }
  });

  group('stored pictures', () {
    test('are read with one checksum or two, zipped or not', () {
      final data = fixtureBytes('chart.emf');
      for (final record in [
        _metafile(data),
        _metafile(data, instance: 0x3D5),
        _metafile(data, zip: false),
      ]) {
        final found = OfficePictures().find(record)!;
        expect(found.extension, 'emf');
        expect(found.bytes, data);
      }
      final placeable = _metafile(
        [0xD7, 0xCD, 0xC6, 0x9A, 1, 2, 3, 4],
        type: 0xF01B,
        instance: 0x216,
      );
      expect(OfficePictures().find(placeable)!.bytes, hasLength(8));
    });

    test('that are damaged or unknown are left out', () {
      expect(OfficePictures().find(Uint8List(40)), isNull);
      expect(OfficePictures().find(_record(0xF01A, 0x3D4, [1, 2])), isNull);
      expect(
        OfficePictures().find(_record(0xF01C, 0, List.filled(90, 0))),
        isNull,
      );
      final broken = _metafile(fixtureBytes('chart.emf'));
      broken.fillRange(62, 90, 0xFF);
      expect(OfficePictures().find(broken), isNull);
    });

    test('share a limit, whatever size they say', () {
      final large = Uint8List(40 * 1024 * 1024);
      final record = _metafile(large, size: 10);
      final pictures = OfficePictures();
      expect(pictures.find(record)!.bytes, hasLength(large.length));
      expect(pictures.find(record), isNull);
      expect(pictures.find(_metafile(large)), isNull);
      // Pictures that need no unpacking are not counted.
      final png = _record(0xF01E, 0x6E0, [...List.filled(17, 0), 1, 2, 3]);
      expect(pictures.find(png)!.bytes, [1, 2, 3]);
    });
  });
}
