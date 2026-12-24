import 'dart:convert';
import 'dart:typed_data';

import '../../models/document_exception.dart';
import '../office/office_art.dart';
import '../office/office_bytes.dart';
import 'ppt_binary.dart';
import 'ppt_text.dart';

/// Writes the PowerPoint 97-2003 presentation in [bytes] as the parts of a
/// PPTX package, by name, so that both formats are drawn by the same code.
///
/// A presentation with more than [maxSlides] slides is refused.
Map<String, Uint8List> pptParts(Uint8List bytes, {required int maxSlides}) {
  try {
    return _PptPackage(PptBinary(bytes)).write(maxSlides);
  } on RangeError {
    throw pptInvalid;
  }
}

/// A slide or a master.
final class _Sheet {
  _Sheet(ArtRecord? record) {
    final body = record?.body;
    if (body == null) {
      return;
    }
    for (final part in pptRecords(body)) {
      switch (part.type) {
        case _sheetAtom:
          layout = leUint32(part.body, 0);
          masterId = leUint32(part.body, _masterIdAt);
          flags = leUint16(part.body, _sheetFlagsAt);
        case _schemeRecord when part.instance == 1:
          scheme = [
            for (var i = 0; i < _schemeColors; i++)
              pptDigits(leUint32(part.body, i * 4)),
          ];
        case _footersRecord:
          footers = part;
        case _drawingRecord:
          _readDrawing(part.body);
      }
    }
    styles.addAll(pptRecords(body));
  }

  /// The kind of slide; 0 is a title slide.
  int layout = 0;
  int masterId = 0;
  int flags = 0;
  List<String> scheme = const [];
  ArtRecord? footers;
  final List<ArtShape> shapes = [];
  ArtShape? background;
  final List<ArtRecord> styles = [];

  /// The texts that shapes refer to by number.
  List<PptText> texts = const [];

  void _readDrawing(Uint8List drawing) {
    for (final part in artRecords(drawing)) {
      for (final record in artRecords(part.body)) {
        try {
          if (record.type == artGroupContainer) {
            // The first shape stands for the slide.
            shapes.addAll([
              for (final shape in artRecords(record.body).skip(1))
                ?ArtShape.read(shape),
            ]);
          } else if (record.type == artShapeContainer) {
            background = ArtShape.read(record);
          }
        } on RangeError {
          // A damaged shape and those after it are left out.
          continue;
        }
      }
    }
  }

  /// Every shape, also those in groups, by id.
  late final Map<int, ArtShape> byId = {
    for (final shape in shapes) ..._family(shape),
  };

  static Map<int, ArtShape> _family(ArtShape shape) => {
    shape.id: shape,
    for (final child in shape.children) ..._family(child),
  };
}

/// The relations of a part.
final class _Relations {
  final Map<String, String> _ids = {};

  String add(String target) =>
      _ids.putIfAbsent(target, () => 'rId${_ids.length + 1}');

  String get xml =>
      '<Relationships>${[
        for (final MapEntry(key: target, value: id) in _ids.entries) '<Relationship Id="$id" Target="${pptEscape(target)}"/>', //
      ].join()}</Relationships>';
}

/// What the shapes of a sheet are written with.
typedef _Surroundings = ({
  _Sheet sheet,
  List<String> scheme,
  PptTextContext text,
  _Relations relations,
});

final class _PptPackage {
  _PptPackage(this.binary);

  final PptBinary binary;
  final Map<String, Uint8List> _parts = {};
  final Map<int, _Sheet> _masters = {};
  final Map<int, String> _fonts = {};
  final Map<int, ({String target, String place})> _links = {};
  final Map<int, String> _media = {};
  final List<ArtRecord> _baseStyles = [];
  final List<int> _slideIds = [];

  /// The layout parts, by master and colors.
  final Map<String, String> _layouts = {};
  late final ArtStore _store = ArtStore(OfficePictures(), binary.pictures);
  final ArtShape _defaults = ArtShape();
  ArtRecord? _footers;

  /// How many shapes and characters may still be written.
  int _shapesLeft = _mostShapes;
  int _textLeft = _mostText;

  Map<String, Uint8List> write(int maxSlides) {
    final document = binary.document;
    ArtRecord? atom;
    ArtRecord? slideList;
    for (final part in pptRecords(document.body)) {
      switch (part.type) {
        case _documentAtom:
          atom = part;
        case _environment:
          _readEnvironment(part.body);
        case _drawingGroup:
          _readDrawingGroup(part.body);
        case _linkList:
          _readLinks(part.body);
        case _footersRecord when part.instance == _slideFooters:
          _footers = part;
        case _sheetList when part.instance == 0:
          slideList = part;
        case _sheetList when part.instance == 1:
          for (final entry in _entries(part)) {
            _masters[entry.id] = _Sheet(binary.object(entry.object));
          }
      }
    }
    final slides = slideList == null
        ? const <({int id, int object, List<ArtRecord> texts})>[]
        : _entries(slideList);
    if (atom == null || slides.isEmpty) {
      throw pptInvalid;
    }
    if (slides.length > maxSlides) {
      throw const DocumentException(
        DocumentErrorCode.tooLarge,
        'The presentation has too many slides.',
      );
    }
    _masters.values.forEach(_inherit);
    _slideIds.addAll([for (final slide in slides) slide.id]);

    final relations = _Relations();
    final list = StringBuffer();
    final firstNumber = leUint16(atom.body, _firstNumberAt);
    final bare = atom.body.length > _omitAt && atom.body[_omitAt] != 0;
    for (final (i, slide) in slides.indexed) {
      final sheet = _Sheet(binary.object(slide.object))
        ..texts = PptText.read(slide.texts);
      _inherit(sheet);
      _writeSlide(
        sheet,
        i,
        firstNumber + i,
        footers: !(bare && sheet.layout == 0),
      );
      list.write('<p:sldId r:id="${relations.add('slides/slide$i.xml')}"/>');
    }
    final width = leUint32(atom.body, 0) * pptEmus;
    final height = leUint32(atom.body, 4) * pptEmus;
    _put(
      'ppt/presentation.xml',
      '<p:presentation><p:sldIdLst>$list</p:sldIdLst>'
          '<p:sldSz cx="${width.round()}" cy="${height.round()}"/>'
          '</p:presentation>',
      relations,
    );
    return _parts;
  }

  void _put(String name, String xml, [_Relations? relations]) {
    _parts[name] = utf8.encode(xml);
    if (relations != null) {
      final slash = name.lastIndexOf('/') + 1;
      _parts['${name.substring(0, slash)}_rels/${name.substring(slash)}.rels'] =
          utf8.encode(relations.xml);
    }
  }

  // The document -------------------------------------------------------------

  /// The slides or masters in [list], each with the texts that follow it.
  static List<({int id, int object, List<ArtRecord> texts})> _entries(
    ArtRecord list,
  ) {
    final found = <({int id, int object, List<ArtRecord> texts})>[];
    for (final record in pptRecords(list.body)) {
      if (record.type == _sheetEntry) {
        found.add((
          id: leUint32(record.body, _sheetIdAt),
          object: leUint32(record.body, 0),
          texts: [],
        ));
      } else if (found.isNotEmpty) {
        found.last.texts.add(record);
      }
    }
    return found;
  }

  void _readEnvironment(Uint8List body) {
    _baseStyles.addAll(pptRecords(body));
    final fonts = pptRecord(body, _fontList);
    for (final font
        in fonts == null ? const <ArtRecord>[] : pptRecords(fonts.body)) {
      if (font.type == _fontRecord) {
        final name = leUtf16(font.body, 0, _fontNameLength);
        final end = name.indexOf('\u0000');
        _fonts[font.instance] = end < 0 ? name : name.substring(0, end);
      }
    }
  }

  void _readDrawingGroup(Uint8List body) {
    for (final group in artRecords(body)) {
      for (final part in artRecords(group.body)) {
        if (part.type == artStoreContainer) {
          _store.add(part);
        } else if (part.type == artOptions) {
          _defaults.readOptions(part);
        }
      }
    }
  }

  void _readLinks(Uint8List body) {
    for (final record in pptRecords(body)) {
      final atom = record.type == _linkRecord
          ? pptRecord(record.body, _linkAtom)
          : null;
      if (atom != null) {
        _links[leUint32(atom.body, 0)] = (
          target: pptString(record.body, _linkTarget) ?? '',
          place: pptString(record.body, _linkPlace) ?? '',
        );
      }
    }
  }

  // Sheets -------------------------------------------------------------------

  /// Gives the shapes of [sheet] what they take from the master's.
  void _inherit(_Sheet sheet) {
    final master = _masters[sheet.masterId];
    final main = _masters[master?.masterId];
    for (final shape in sheet.byId.values) {
      final id = shape.options[_masterShape];
      final parent = id == null ? null : master?.byId[id] ?? main?.byId[id];
      if (parent != null && !identical(parent, shape)) {
        shape
          ..inherit(parent)
          ..anchor ??= parent.anchor;
      }
      if (shape.picture == 0) {
        shape.inherit(_defaults);
      }
    }
  }

  /// The colors of [sheet]: its own, or those of the master it follows.
  List<String> _scheme(_Sheet sheet, [int depth = 0]) {
    final master = _masters[sheet.masterId];
    return sheet.flags & _masterColors != 0 &&
            master != null &&
            depth < _mostMasters
        ? _scheme(master, depth + 1)
        : sheet.scheme;
  }

  void _writeSlide(
    _Sheet sheet,
    int index,
    int number, {
    required bool footers,
  }) {
    final scheme = _scheme(sheet);
    final relations = _Relations();
    final master = _masters[sheet.masterId];
    if (master != null) {
      relations.add('../${_layout(sheet.masterId, master, scheme)}');
    }
    final stated = sheet.footers ?? _footers;
    final atom = stated == null ? null : pptRecord(stated.body, _footersAtom);
    final shown = atom == null ? 0 : leUint16(atom.body, 2);
    String text(int flag, int instance) =>
        shown & flag == 0 ? '' : pptString(stated!.body, instance) ?? '';
    final around = (
      sheet: sheet,
      scheme: scheme,
      relations: relations,
      text: PptTextContext(
        styles: _styles(master),
        fonts: _fonts,
        scheme: scheme,
        number: number,
        date: text(_writtenDate, 0),
        footer: text(_footer, _footerText),
        link: (action) => _link(action, index, relations),
      ),
    );
    final shapes = StringBuffer();
    for (final shape in sheet.shapes) {
      shapes.write(_topShape(shape, around));
    }
    if (footers && sheet.flags & _masterShapes != 0) {
      // The master says where the date, footer and number go; the slide
      // says which of them it shows.
      final own = {for (final shape in sheet.shapes) _placeholder(shape)};
      final main = _masters[master?.masterId];
      for (final (place, flag) in const [
        (_datePlace, _anyDate),
        (_footerPlace, _footer),
        (_numberPlace, _slideNumber),
      ]) {
        if (shown & flag != 0 && !own.contains(place)) {
          final found = [
            for (final shape in [...?master?.shapes, ...?main?.shapes])
              if (_placeholder(shape) == place) shape,
          ];
          if (found.isNotEmpty) {
            shapes.write(_topShape(found.first, around));
          }
        }
      }
    }
    _put(
      'ppt/slides/slide$index.xml',
      '<p:sld showMasterSp="${sheet.flags & _masterShapes == 0 ? 0 : 1}">'
          '<p:cSld>${_background(sheet, around)}'
          '<p:spTree>$shapes</p:spTree></p:cSld></p:sld>',
      relations,
    );
  }

  final Map<_Sheet?, PptStyles> _styleCache = {};

  /// The text styles of [master], which a title master takes from its own.
  PptStyles _styles(_Sheet? master) => _styleCache.putIfAbsent(
    master,
    () => PptStyles()
      ..add(_baseStyles)
      ..add(_masters[master?.masterId]?.styles ?? const [])
      ..add(master?.styles ?? const []),
  );

  /// The name of the layout for slides of [master] in the colors [scheme].
  /// A master for title slides is one; the others get an empty one.
  String _layout(
    int id,
    _Sheet master,
    List<String> scheme,
  ) => _layouts.putIfAbsent('$id ${scheme.join()}', () {
    final number = _layouts.length;
    final name = 'slideLayouts/slideLayout$number.xml';
    final main = _masters[master.masterId];
    final masterName = 'slideMasters/slideMaster$number.xml';
    if (main == null) {
      _put(
        'ppt/$name',
        '<p:sldLayout><p:cSld><p:spTree/></p:cSld></p:sldLayout>',
        _Relations()..add('../$masterName'),
      );
    } else {
      _writeMaster(name, 'sldLayout', master, scheme, '../$masterName');
    }
    final theme = 'theme/theme$number.xml';
    _writeMaster(masterName, 'sldMaster', main ?? master, scheme, '../$theme');
    _put(
      'ppt/$theme',
      '<a:theme><a:themeElements><a:clrScheme>${[
        for (final (i, color) in scheme.indexed) '<a:${_themeColors[i]}><a:srgbClr val="$color"/></a:${_themeColors[i]}>', //
      ].join()}</a:clrScheme></a:themeElements></a:theme>',
    );
    return name;
  });

  void _writeMaster(
    String name,
    String kind,
    _Sheet sheet,
    List<String> scheme,
    String parent,
  ) {
    final relations = _Relations()..add(parent);
    final around = (
      sheet: sheet,
      scheme: scheme,
      relations: relations,
      text: PptTextContext(
        styles: _styles(sheet),
        fonts: _fonts,
        scheme: scheme,
        number: 0,
        date: '',
        footer: '',
        link: (_) => null,
      ),
    );
    final shapes = StringBuffer();
    for (final shape in sheet.shapes) {
      // Placeholders only show where text goes.
      if (_placeholder(shape) == 0) {
        shapes.write(_topShape(shape, around));
      }
    }
    _put(
      'ppt/$name',
      '<p:$kind showMasterSp="${sheet.flags & _masterShapes == 0 ? 0 : 1}">'
          '<p:cSld>${_background(sheet, around)}'
          '<p:spTree>$shapes</p:spTree></p:cSld></p:$kind>',
      relations,
    );
  }

  String _background(_Sheet sheet, _Surroundings around) {
    final shape = sheet.background;
    final follows =
        sheet.flags & _masterBackground != 0 &&
        _masters.containsKey(sheet.masterId);
    if (shape == null || follows) {
      return '';
    }
    shape.scheme = around.scheme;
    return '<p:bg><p:bgPr>${_fill(shape, around)}</p:bgPr></p:bg>';
  }

  // Shapes -------------------------------------------------------------------

  static int _placeholder(ArtShape shape) {
    final data = shape.data;
    final atom = data == null ? null : pptRecord(data, _placeholderAtom)?.body;
    return atom == null ||
            atom.length <= _placementAt ||
            leUint32(atom, 0) == _noPlace
        ? 0
        : atom[_placementAt];
  }

  /// A shape that is not in a group.
  String _topShape(ArtShape shape, _Surroundings around) {
    final anchor = shape.anchor;
    if (anchor == null) {
      return '';
    }
    final small = anchor.length < _largeAnchor;
    int side(int index) => small
        ? leInt16(anchor, index * 2)
        : leUint32(anchor, index * 4).toSigned(32);
    int emus(int units) => (units * pptEmus).round();
    // The top comes first.
    final (top, left, right, bottom) = (side(0), side(1), side(2), side(3));
    return _shape(shape, (
      left: emus(left),
      top: emus(top),
      width: emus(right - left),
      height: emus(bottom - top),
    ), around);
  }

  /// [shape] in [box], in the units of what it is in.
  String _shape(ArtShape shape, ArtBox box, _Surroundings around) {
    if (shape.deleted || _shapesLeft-- <= 0) {
      return '';
    }
    shape.scheme = around.scheme;
    if (shape.children.isNotEmpty) {
      final children = StringBuffer();
      for (final child in shape.children) {
        if (child.place case final ArtBox place) {
          children.write(_shape(child, place, around));
        }
      }
      final transform = artTransform(shape, box, space: shape.space ?? box);
      return '<p:grpSp><p:grpSpPr>$transform</p:grpSpPr>$children</p:grpSp>';
    }
    final data = shape.data;
    final act = data == null
        ? null
        : pptRecord(data, _actionRecord, instance: 0);
    final action = act == null ? null : pptAction(act);
    final link = action == null ? null : around.text.link(action);
    final about =
        '<p:cNvPr>${link == null ? '' : '<a:hlinkClick r:id="$link"/>'}'
        '</p:cNvPr>';
    final transform = artTransform(shape, box);
    final line = artLine(shape);
    if (shape.picture > 0) {
      final picture = _picture(shape.picture, around.relations);
      return picture == null
          ? ''
          : '<p:pic><p:nvPicPr>$about</p:nvPicPr><p:blipFill>'
                '<a:blip r:embed="$picture"/>${artCrop(shape)}</p:blipFill>'
                '<p:spPr>$transform<a:prstGeom prst="rect"/>$line</p:spPr>'
                '</p:pic>';
    }
    final kind = _kinds[_placeholder(shape)];
    final head =
        '<p:sp><p:nvSpPr>$about<p:nvPr>'
        '${kind == null ? '' : '<p:ph type="$kind"/>'}</p:nvPr></p:nvSpPr>';
    final words = artWords(shape);
    if (words != null) {
      // The colors of decorative writing are those of its letters.
      return '$head<p:spPr>$transform<a:prstGeom prst="rect"/></p:spPr>'
          '<p:txBody><a:bodyPr anchor="ctr" lIns="0" tIns="0" rIns="0" '
          'bIns="0"/><a:p><a:pPr algn="ctr"/><a:r>'
          '<a:rPr sz="${words.halfPoints * 50}"><a:solidFill>'
          '<a:srgbClr val="${words.color}"/></a:solidFill></a:rPr>'
          '<a:t>${pptEscape(words.text)}</a:t></a:r></a:p></p:txBody></p:sp>';
    }
    return '$head<p:spPr>$transform${artGeometry(shape)}'
        '${_fill(shape, around)}$line</p:spPr>${_text(shape, around)}</p:sp>';
  }

  String _text(ArtShape shape, _Surroundings around) {
    final box = shape.textbox;
    if (box == null) {
      return '';
    }
    final reference = pptRecord(box, _textReference);
    final text = reference == null
        ? PptText.read(pptRecords(box)).firstOrNull
        : around.sheet.texts.elementAtOrNull(leUint32(reference.body, 0));
    if (text == null || text.characters.isEmpty) {
      return '';
    }
    _textLeft -= text.characters.length;
    if (_textLeft < 0) {
      return '';
    }
    text.numbering ??= _numbering(shape.data);
    final wraps = shape.options[_wrap] != _noWrap;
    return '<p:txBody><a:bodyPr ${artBody(shape)}'
        '${wraps ? '' : ' wrap="none"'}/>'
        '${pptParagraphs(text, around.text)}</p:txBody>';
  }

  /// The numbering of the text of a shape, which later versions keep apart.
  static Uint8List? _numbering(Uint8List? data) {
    final tags = data == null ? null : pptRecord(data, _tagList);
    if (tags == null) {
      return null;
    }
    for (final tag in pptRecords(tags.body)) {
      if (tag.type == _tagRecord && pptString(tag.body, 0) == _numberingTag) {
        final blob = pptRecord(tag.body, _tagData);
        return blob == null
            ? null
            : pptRecord(blob.body, _numberingRecord)?.body;
      }
    }
    return null;
  }

  String _fill(ArtShape shape, _Surroundings around) {
    if (shape.filled && shape.fillPicture > 0) {
      final picture = _picture(shape.fillPicture, around.relations);
      if (picture != null) {
        return '<a:blipFill><a:blip r:embed="$picture"/></a:blipFill>';
      }
    }
    return artFill(shape);
  }

  /// The id of the relation to picture [index], or null when it is missing.
  String? _picture(int index, _Relations relations) {
    var name = _media[index];
    if (name == null) {
      final picture = _store[index];
      if (picture == null) {
        return null;
      }
      name = _media[index] = 'media/image$index.${picture.extension}';
      _parts['ppt/$name'] = picture.bytes;
    }
    return relations.add('../$name');
  }

  String? _link(PptAction action, int index, _Relations relations) {
    String? slide(int other) => other >= 0 && other < _slideIds.length
        ? relations.add('slide$other.xml')
        : null;
    if (action.kind == _jump) {
      return switch (action.jump) {
        1 => slide(index + 1),
        2 => slide(index - 1),
        3 => slide(0),
        4 => slide(_slideIds.length - 1),
        _ => null,
      };
    }
    final link = action.kind == _follow ? _links[action.link] : null;
    if (link == null) {
      return null;
    }
    if (link.target.contains('://') || link.target.startsWith('mailto:')) {
      return relations.add(link.target);
    }
    // Slides are named by id, number and title.
    final id = int.tryParse(link.place.split(',').first);
    return link.target.isEmpty && id != null
        ? slide(_slideIds.indexOf(id))
        : null;
  }
}

const int _mostShapes = 50000;
const int _mostText = 4000000;
const int _mostMasters = 2;

// Records.
const int _documentAtom = 0x03E9;
const int _sheetAtom = 0x03EF;
const int _environment = 0x03F2;
const int _sheetEntry = 0x03F3;
const int _linkList = 0x0409;
const int _drawingGroup = 0x040B;
const int _drawingRecord = 0x040C;
const int _fontList = 0x07D5;
const int _schemeRecord = 0x07F0;
const int _placeholderAtom = 0x0BC3;
const int _textReference = 0x0F9E;
const int _numberingRecord = 0x0FAC;
const int _fontRecord = 0x0FB7;
const int _linkAtom = 0x0FD3;
const int _linkRecord = 0x0FD7;
const int _footersRecord = 0x0FD9;
const int _footersAtom = 0x0FDA;
const int _sheetList = 0x0FF0;
const int _actionRecord = 0x0FF2;
const int _tagList = 0x1388;
const int _tagRecord = 0x138A;
const int _tagData = 0x138B;

const String _numberingTag = '___PPT9';
const int _slideFooters = 3;
const int _linkTarget = 1;
const int _linkPlace = 3;
const int _fontNameLength = 32;
const int _firstNumberAt = 32;
const int _omitAt = 37;
const int _sheetIdAt = 12;
const int _masterIdAt = 12;
const int _sheetFlagsAt = 20;
const int _placementAt = 4;
const int _noPlace = 0xFFFFFFFF;
const int _largeAnchor = 16;

// What a slide takes from its master.
const int _masterShapes = 0x01;
const int _masterColors = 0x02;
const int _masterBackground = 0x04;

// What is shown at the foot of slides, and the string with the footer.
const int _anyDate = 0x01;
const int _writtenDate = 0x04;
const int _slideNumber = 0x08;
const int _footer = 0x20;
const int _footerText = 2;

// Options of shapes.
const int _wrap = 0x0085;
const int _noWrap = 2;
const int _masterShape = 0x0301;

// What happens on a click.
const int _jump = 3;
const int _follow = 4;

// Placeholders by number, as PPTX names them.
const int _datePlace = 7;
const int _numberPlace = 8;
const int _footerPlace = 9;
const Map<int, String> _kinds = {
  _datePlace: 'dt',
  _numberPlace: 'sldNum',
  _footerPlace: 'ftr',
  0x0D: 'title',
  0x0E: 'body',
  0x0F: 'ctrTitle',
  0x10: 'subTitle',
  0x11: 'title',
  0x12: 'body',
};

const int _schemeColors = 8;

/// The theme colors that the colors of a scheme stand for: background, text,
/// shadow, title, fill and accents.
const List<String> _themeColors = [
  'lt1', 'dk1', 'lt2', 'dk2', 'accent1', 'accent2', 'hlink', 'folHlink', //
];
