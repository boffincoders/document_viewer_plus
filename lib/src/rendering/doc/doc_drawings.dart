import 'dart:typed_data';

import '../office/office_art.dart';
import '../office/office_bytes.dart';
import 'doc_binary.dart';

/// What drawings need from the part they are written into.
typedef DocDrawingTarget = ({
  /// Stores a picture and returns the id of its relation.
  String Function(OfficePicture picture) store,

  /// The blocks of the text from one CP to another.
  String Function(int from, int to) story,

  /// Text safe to write as XML.
  String Function(String text) escape,
});

/// The floating drawings of a Word 97-2003 document: pictures, shapes,
/// groups and text boxes with a place of their own on the page.
final class DocDrawings {
  /// Reads the drawings of [binary], with their pictures from [pictures].
  DocDrawings(this.binary, this.pictures);

  /// The document.
  final DocBinary binary;

  /// Finds pictures.
  final OfficePictures pictures;

  int _ids = _firstDrawingId;

  /// How many shapes and characters of text boxes may still be shown.
  int _shapesLeft = _mostShapes;
  int _textLeft = _mostBoxText;

  late final Map<int, Uint8List> _mainAnchors = _anchors(docMainAnchors);
  late final Map<int, Uint8List> _headerAnchors = _anchors(docHeaderAnchors);
  late final ArtStore _store = ArtStore(pictures, binary.word);
  late final Map<int, ArtShape> _shapes = _read();

  /// The drawing whose anchor is the character at [cp], as the contents of a
  /// run, or null when there is none that can be shown.
  String? at(int cp, DocDrawingTarget target) {
    // Only the main text and the headers have drawings. In a text box, one
    // could hold itself.
    final headers = binary.start(docHeaderText);
    final header = cp >= headers;
    final anchor = header
        ? cp < headers + binary.lengths[docHeaderText]
              ? _headerAnchors[cp - headers]
              : null
        : cp < binary.lengths[docMainText]
        ? _mainAnchors[cp]
        : null;
    if (anchor == null) {
      return null;
    }
    try {
      final shape = _shapes[leUint32(anchor, 0)];
      return shape == null || shape.deleted
          ? null
          : _anchored(anchor, shape, target, header: header);
    } on RangeError {
      // A damaged drawing is left out. The text around it can still be read.
      return null;
    }
  }

  Map<int, Uint8List> _anchors(int index) {
    final anchors = binary.plc(index, _anchorBytes);
    return {
      for (final (i, entry) in anchors.entries.indexed) anchors.cps[i]: entry,
    };
  }

  // Records ------------------------------------------------------------------

  /// The shapes by id, and the pictures they share in [_store].
  Map<int, ArtShape> _read() {
    final bytes = binary.slice(docDrawings);
    final found = <int, ArtShape>{};
    try {
      final shared = artRecords(bytes).firstOrNull;
      if (shared == null) {
        return found;
      }
      for (final child in artRecords(shared.body)) {
        if (child.type == artStoreContainer) {
          _store.add(child);
        }
      }
      var at = shared.end;
      // Then the drawings of the text and of the headers, each after a byte
      // that says which.
      while (at + 1 + _recordHead <= bytes.length) {
        final drawing = artRecords(Uint8List.sublistView(bytes, at + 1))
            .firstOrNull;
        if (drawing == null) {
          break;
        }
        for (final group in artRecords(drawing.body)) {
          if (group.type == artGroupContainer) {
            // The first shape stands for the page.
            for (final record in artRecords(group.body).skip(1)) {
              final shape = ArtShape.read(record);
              if (shape != null) {
                found[shape.id] = shape;
              }
            }
          }
        }
        at += 1 + drawing.end;
      }
    } on RangeError {
      // The drawings before the damage can still be shown.
      return found;
    }
    return found;
  }

  // Drawings -----------------------------------------------------------------

  String? _anchored(
    Uint8List anchor,
    ArtShape shape,
    DocDrawingTarget target, {
    required bool header,
  }) {
    final place = artBounds(Uint8List.sublistView(anchor, 4));
    final flags = leUint16(anchor, _anchorFlagsAt);
    final wrap = flags >> 5 & 0x0F;
    final behind = wrap == _noWrap && flags & _belowText != 0;
    final cx = place.width * _emuPerTwip;
    final cy = place.height * _emuPerTwip;
    if (cx < 0 || cy < 0 || cx + cy == 0) {
      return null;
    }
    final horizontal = _position(
      'positionH',
      const ['margin', 'page', 'column', 'character'],
      const {1: 'left', 2: 'center', 3: 'right', 4: 'inside', 5: 'outside'},
      shape.options[_horizontalFrom] ?? (flags >> 1 & 3),
      shape.options[_horizontalAlign] ?? 0,
      place.left,
    );
    final vertical = _position(
      'positionV',
      const ['margin', 'page', 'paragraph', 'line'],
      const {1: 'top', 2: 'center', 3: 'bottom', 4: 'inside', 5: 'outside'},
      shape.options[_verticalFrom] ?? (flags >> 3 & 3),
      shape.options[_verticalAlign] ?? 0,
      place.top,
    );
    final box = (left: 0, top: 0, width: cx, height: cy);
    final content = _draw(shape, box, target, header: header);
    if (content == null) {
      return null;
    }
    return '<w:drawing><wp:anchor behindDoc="${behind ? 1 : 0}">'
        '$horizontal$vertical<wp:extent cx="$cx" cy="$cy"/>'
        '<wp:${_wraps[wrap] ?? 'wrapSquare'}/>'
        '<wp:docPr id="${_ids++}" name="Drawing"/>'
        '<a:graphic><a:graphicData>$content</a:graphicData></a:graphic>'
        '</wp:anchor></w:drawing>';
  }

  static String _position(
    String name,
    List<String> origins,
    Map<int, String> alignments,
    int origin,
    int align,
    int offset,
  ) {
    final place = switch (alignments[align]) {
      final String side => '<wp:align>$side</wp:align>',
      null => '<wp:posOffset>${offset * _emuPerTwip}</wp:posOffset>',
    };
    final from = origins[origin.clamp(0, origins.length - 1)];
    return '<wp:$name relativeFrom="$from">$place</wp:$name>';
  }

  /// [shape] in [box], in the units of what it is in.
  String? _draw(
    ArtShape shape,
    ArtBox box,
    DocDrawingTarget target, {
    required bool header,
    bool inner = false,
  }) {
    if (_shapesLeft-- <= 0) {
      return null;
    }
    if (shape.children.isNotEmpty) {
      final space = shape.space ?? box;
      final children = StringBuffer();
      for (final child in shape.children) {
        final place = child.place;
        if (place != null && !child.deleted) {
          children.write(
            _draw(child, place, target, header: header, inner: true) ?? '',
          );
        }
      }
      final tag = inner ? 'wpg:grpSp' : 'wpg:wgp';
      return '<$tag><wpg:grpSpPr>'
          '${artTransform(shape, box, space: space)}</wpg:grpSpPr>'
          '$children</$tag>';
    }
    final transform = artTransform(shape, box);
    final line = artLine(shape);
    if (shape.picture > 0) {
      final picture = _store[shape.picture];
      if (picture == null) {
        return null;
      }
      return '<pic:pic><pic:blipFill><a:blip r:embed="${target.store(picture)}"/>'
          '${artCrop(shape)}<a:stretch><a:fillRect/></a:stretch></pic:blipFill>'
          '<pic:spPr>$transform<a:prstGeom prst="rect"/>$line</pic:spPr>'
          '</pic:pic>';
    }
    final words = _words(shape, target);
    if (words != null) {
      // The colors of decorative writing are those of its letters.
      return '<wps:wsp><wps:spPr>$transform<a:prstGeom prst="rect"/>'
          '</wps:spPr>${_textbox(words)}<wps:bodyPr lIns="0" tIns="0" '
          'rIns="0" bIns="0" anchor="ctr"/></wps:wsp>';
    }
    final blocks = _boxText(shape, target, header);
    return '<wps:wsp><wps:spPr>$transform${artGeometry(shape)}'
        '${artFill(shape)}$line</wps:spPr>'
        '${blocks == null ? '' : _textbox(blocks)}<wps:bodyPr ${artBody(shape)}/></wps:wsp>';
  }

  static String _textbox(String blocks) =>
      '<wps:txbx><w:txbxContent>$blocks</w:txbxContent></wps:txbx>';

  // Text ---------------------------------------------------------------------

  String? _boxText(ArtShape shape, DocDrawingTarget target, bool header) {
    final own = shape.textbox;
    final box = own == null ? 0 : leUint16(own, 2);
    if (box == 0) {
      return null;
    }
    final texts = binary
        .plc(header ? docHeaderTextboxes : docTextboxes, _textboxBytes)
        .cps;
    final start = binary.start(header ? docHeaderTextboxText : docTextboxText);
    // The last story is one of Word's own.
    if (box + 1 >= texts.length) {
      return null;
    }
    final from = texts[box - 1];
    final to = texts[box];
    if (from < 0 || to <= from || to - from > _textLeft) {
      return null;
    }
    _textLeft -= to - from;
    return target.story(start + from, start + to);
  }

  /// The text of decorative writing, as plain text.
  static String? _words(ArtShape shape, DocDrawingTarget target) {
    final words = artWords(shape);
    if (words == null) {
      return null;
    }
    final size = words.halfPoints;
    return '<w:p><w:pPr><w:jc w:val="center"/></w:pPr><w:r><w:rPr>'
        '<w:color w:val="${words.color}"/>'
        '${size > 2 ? '<w:sz w:val="$size"/>' : ''}</w:rPr>'
        '<w:t xml:space="preserve">${target.escape(words.text)}</w:t></w:r></w:p>';
  }
}

const int _firstDrawingId = 1000;
const int _mostShapes = 50000;
const int _mostBoxText = 4000000;
const int _emuPerTwip = 635;
const int _anchorBytes = 26;
const int _anchorFlagsAt = 20;
const int _noWrap = 3;
const int _belowText = 0x4000;
const int _textboxBytes = 22;
const Map<int, String> _wraps = {1: 'wrapTopAndBottom', _noWrap: 'wrapNone'};
const int _horizontalAlign = 0x038F;
const int _horizontalFrom = 0x0390;
const int _verticalAlign = 0x0391;
const int _verticalFrom = 0x0392;
const int _recordHead = 8;
