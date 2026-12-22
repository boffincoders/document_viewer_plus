import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../office/bitmap_file.dart';
import 'doc_binary.dart';

/// A picture file found among drawing records.
typedef DocPicture = ({Uint8List bytes, String extension});

/// What drawings need from the part they are written into.
typedef DocDrawingTarget = ({
  /// Stores a picture and returns the id of its relation.
  String Function(DocPicture picture) store,

  /// The blocks of the text from one CP to another.
  String Function(int from, int to) story,

  /// Text safe to write as XML.
  String Function(String text) escape,
});

/// The most bytes the drawings of a document may expand to: 64 MiB.
const int docMaxDrawingBytes = 64 * 1024 * 1024;

/// The floating drawings of a Word 97-2003 document: pictures, shapes,
/// groups and text boxes with a place of their own on the page.
final class DocDrawings {
  /// Reads the drawings of [binary], with their pictures from [pictures].
  DocDrawings(this.binary, this.pictures);

  /// The document.
  final DocBinary binary;

  /// Finds pictures.
  final DocPictures pictures;

  int _ids = _firstDrawingId;

  /// How many shapes and characters of text boxes may still be shown.
  int _shapesLeft = _mostShapes;
  int _textLeft = _mostBoxText;
  final Map<int, DocPicture?> _found = {};

  late final Map<int, Uint8List> _mainAnchors = _anchors(docMainAnchors);
  late final Map<int, Uint8List> _headerAnchors = _anchors(docHeaderAnchors);
  final List<Uint8List> _store = [];
  late final Map<int, _Shape> _shapes = _read();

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
      final shape = _shapes[docUint32(anchor, 0)];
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
  Map<int, _Shape> _read() {
    final bytes = binary.slice(docDrawings);
    final found = <int, _Shape>{};
    try {
      final shared = _records(bytes).firstOrNull;
      if (shared == null) {
        return found;
      }
      for (final child in _records(shared.body)) {
        if (child.type == _storeContainer) {
          _store.addAll([
            for (final entry in _records(child.body)) entry.whole,
          ]);
        }
      }
      var at = shared.end;
      // Then the drawings of the text and of the headers, each after a byte
      // that says which.
      while (at + 1 + _recordHead <= bytes.length) {
        final drawing = _records(Uint8List.sublistView(bytes, at + 1))
            .firstOrNull;
        if (drawing == null) {
          break;
        }
        for (final group in _records(drawing.body)) {
          if (group.type == _groupContainer) {
            // The first shape stands for the page.
            for (final record in _records(group.body).skip(1)) {
              final shape = _shape(record, 0);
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

  _Shape? _shape(_Record record, int depth) {
    if (record.type == _groupContainer && depth < _deepestRecords) {
      final members = _records(record.body).toList();
      final own = members.isEmpty ? null : _shape(members.first, depth + 1);
      own?.children.addAll([
        for (final member in members.skip(1)) ?_shape(member, depth + 1),
      ]);
      return own;
    }
    if (record.type != _shapeContainer) {
      return null;
    }
    final shape = _Shape();
    for (final part in _records(record.body)) {
      switch (part.type) {
        case _shapeRecord:
          shape
            ..kind = part.instance
            ..id = docUint32(part.body, 0)
            ..flags = docUint32(part.body, 4);
        case _groupBounds:
          shape.space = _bounds(part.body);
        case _childAnchor:
          shape.place = _bounds(part.body);
        case _textboxRecord:
          shape.box = docUint16(part.body, 2);
        case _options || _moreOptions || _wordOptions:
          _readOptions(part, shape);
      }
    }
    return shape;
  }

  void _readOptions(_Record record, _Shape shape) {
    final body = record.body;
    var extra = record.instance * _optionBytes;
    for (var i = 0; i < record.instance; i++) {
      final code = docUint16(body, i * _optionBytes);
      final value = docUint32(body, i * _optionBytes + 2);
      final id = code & _optionMask;
      if (code & _longOption != 0) {
        final end = math.min(extra + value, body.length);
        if (extra < end) {
          shape.long[id] = Uint8List.sublistView(body, extra, end);
        }
        extra = end;
      } else {
        shape.options[id] = value;
      }
    }
  }

  static _Box _bounds(Uint8List bytes) {
    final view = ByteData.sublistView(bytes);
    final left = view.getInt32(0, Endian.little);
    final top = view.getInt32(4, Endian.little);
    return (
      left: left,
      top: top,
      width: view.getInt32(8, Endian.little) - left,
      height: view.getInt32(12, Endian.little) - top,
    );
  }

  // Drawings -----------------------------------------------------------------

  String? _anchored(
    Uint8List anchor,
    _Shape shape,
    DocDrawingTarget target, {
    required bool header,
  }) {
    final place = _bounds(Uint8List.sublistView(anchor, 4));
    final flags = docUint16(anchor, _anchorFlagsAt);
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
    _Shape shape,
    _Box box,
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
          '${_transform(shape, box, space: space)}</wpg:grpSpPr>'
          '$children</$tag>';
    }
    final transform = _transform(shape, box);
    final line = _line(shape);
    final index = shape.options[_pictureIndex] ?? 0;
    if (index > 0) {
      final picture = _found.putIfAbsent(index, () => _pictureOf(index));
      if (picture == null) {
        return null;
      }
      return '<pic:pic><pic:blipFill><a:blip r:embed="${target.store(picture)}"/>'
          '${_crop(shape)}<a:stretch><a:fillRect/></a:stretch></pic:blipFill>'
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
    return '<wps:wsp><wps:spPr>$transform${_geometry(shape)}'
        '${_fill(shape)}$line</wps:spPr>'
        '${blocks == null ? '' : _textbox(blocks)}${_body(shape)}</wps:wsp>';
  }

  static String _textbox(String blocks) =>
      '<wps:txbx><w:txbxContent>$blocks</w:txbxContent></wps:txbx>';

  static String _transform(_Shape shape, _Box box, {_Box? space}) {
    final turned = (shape.options[_rotation] ?? 0).toSigned(32) / _fixed % 360;
    var (:left, :top, :width, :height) = box;
    // The place of a shape on its side is that of the turned shape.
    if (turned >= 45 && turned < 135 || turned >= 225 && turned < 315) {
      left += (width - height) ~/ 2;
      top += (height - width) ~/ 2;
      (width, height) = (height, width);
    }
    return '<a:xfrm rot="${(turned * _angleUnit).round()}"'
        '${shape.flags & _flippedX != 0 ? ' flipH="1"' : ''}'
        '${shape.flags & _flippedY != 0 ? ' flipV="1"' : ''}>'
        '<a:off x="$left" y="$top"/><a:ext cx="$width" cy="$height"/>'
        '${space == null ? '' : '<a:chOff x="${space.left}" y="${space.top}"/>'
                  '<a:chExt cx="${space.width}" cy="${space.height}"/>'}'
        '</a:xfrm>';
  }

  DocPicture? _pictureOf(int index) {
    if (index > _store.length) {
      return null;
    }
    final entry = _store[index - 1];
    final own = pictures.find(entry);
    if (own != null) {
      return own;
    }
    // The picture itself stands in the stream of the text.
    final at = docUint32(entry, _recordHead + _storeOffsetAt);
    return at >= binary.word.length
        ? null
        : pictures.find(Uint8List.sublistView(binary.word, at), first: true);
  }

  static String _crop(_Shape shape) {
    String side(String name, int option) {
      final share = (shape.options[option] ?? 0).toSigned(32) / _fixed;
      return share == 0 ? '' : ' $name="${(share * _percent).round()}"';
    }

    return '<a:srcRect${side('t', _cropTop)}${side('b', _cropBottom)}'
        '${side('l', _cropLeft)}${side('r', _cropRight)}/>';
  }

  /// Whether the flag [bit] of [option] is on; [fallback] when unstated.
  static bool _on(_Shape shape, int option, int bit, bool fallback) {
    final value = shape.options[option] ?? 0;
    return value & bit << 16 == 0 ? fallback : value & bit != 0;
  }

  /// Six digits, or null for no color or one that a scheme names.
  static String? _rgb(int? value) => value == null || value >> 24 != 0
      ? null
      : [
          value & 0xFF,
          value >> 8 & 0xFF,
          value >> 16 & 0xFF,
        ].map((part) => part.toRadixString(16).padLeft(2, '0')).join();

  static String _color(int? value, String fallback, {int? opacity}) {
    final rgb = _rgb(value) ?? fallback;
    final alpha = opacity == null || opacity >= _fixed
        ? ''
        : '<a:alpha val="${(opacity / _fixed * _percent).round()}"/>';
    return '<a:srgbClr val="$rgb">$alpha</a:srgbClr>';
  }

  static String _fill(_Shape shape) {
    if (!_on(shape, _fillFlags, _filled, true)) {
      return '<a:noFill/>';
    }
    final front = _color(
      shape.options[_fillColor],
      'ffffff',
      opacity: shape.options[_fillOpacity],
    );
    final kind = shape.options[_fillKind] ?? 0;
    if (kind < _firstShade) {
      return '<a:solidFill>$front</a:solidFill>';
    }
    final back = _color(shape.options[_fillBack], 'ffffff');
    final angle = (shape.options[_fillAngle] ?? 0).toSigned(32) / _fixed;
    final focus = (shape.options[_fillFocus] ?? 0).toSigned(32).abs();
    final stops = switch (focus) {
      0 => [front, back],
      _wholeFocus => [back, front],
      // The second color is in the middle.
      _ => [front, back, front],
    };
    final list = [
      for (final (i, stop) in stops.indexed)
        '<a:gs pos="${i * _percent ~/ (stops.length - 1)}">$stop</a:gs>',
    ].join();
    return '<a:gradFill><a:gsLst>$list</a:gsLst>'
        '<a:lin ang="${((_upwards - angle) % 360 * _angleUnit).round()}"/>'
        '</a:gradFill>';
  }

  static String _line(_Shape shape) {
    if (!_on(shape, _lineFlags, _lined, shape.kind != _pictureKind)) {
      return '<a:ln><a:noFill/></a:ln>';
    }
    String end(String name, int option) =>
        switch (_arrows[shape.options[option]]) {
          final String type => '<a:$name type="$type"/>',
          null => '',
        };
    final dash = _dashes[shape.options[_lineDash]];
    return '<a:ln w="${shape.options[_lineWidth] ?? _thinLine}">'
        '<a:solidFill>${_color(shape.options[_lineColor], '000000')}'
        '</a:solidFill>'
        '${dash == null ? '' : '<a:prstDash val="$dash"/>'}'
        '${end('headEnd', _lineStart)}${end('tailEnd', _lineEnd)}</a:ln>';
  }

  static String _geometry(_Shape shape) {
    final outline = shape.kind == 0 ? _outline(shape) : null;
    if (outline != null) {
      return outline;
    }
    final adjust = shape.options[_adjust];
    final rounded = shape.kind == _roundRectangle && adjust != null
        ? '<a:avLst><a:gd name="adj" fmla="val '
              '${(adjust / _shapeSpace * _percent).round()}"/></a:avLst>'
        : '';
    return '<a:prstGeom prst="${_kinds[shape.kind] ?? 'rect'}">$rounded'
        '</a:prstGeom>';
  }

  /// The outline of a shape drawn by hand.
  static String? _outline(_Shape shape) {
    final points = shape.long[_vertices];
    final steps = shape.long[_segments];
    if (points == null || points.length <= _arrayHead) {
      return null;
    }
    // This size stands for two short numbers.
    final short = docUint16(points, 4) == _shortPoints;
    final size = short ? 4 : 8;
    final count = math.min(
      docUint16(points, 0),
      (points.length - _arrayHead) ~/ size,
    );
    final view = ByteData.sublistView(points, _arrayHead);
    String point(int index) {
      final at = index * size;
      final x = short
          ? view.getInt16(at, Endian.little)
          : view.getInt32(at, Endian.little);
      final y = short
          ? view.getInt16(at + 2, Endian.little)
          : view.getInt32(at + 4, Endian.little);
      return '<a:pt x="${x - (shape.options[_spaceLeft] ?? 0).toSigned(32)}" '
          'y="${y - (shape.options[_spaceTop] ?? 0).toSigned(32)}"/>';
    }

    final path = StringBuffer();
    var next = 0;
    void draw(String name, int each, int times) {
      for (var i = 0; i < times && next + each <= count; i++) {
        path.write('<a:$name>');
        for (var p = 0; p < each; p++) {
          path.write(point(next++));
        }
        path.write('</a:$name>');
      }
    }

    if (steps == null) {
      draw('moveTo', 1, 1);
      draw('lnTo', 1, count);
    } else {
      final stated = docUint16(steps, 0);
      for (var i = 0; i < stated; i++) {
        final at = _arrayHead + i * 2;
        if (at + 2 > steps.length) {
          break;
        }
        final step = docUint16(steps, at);
        final times = step & 0x1FFF;
        switch (step >> 13) {
          case 0:
            draw('lnTo', 1, times == 0 ? 1 : times);
          case 1:
            draw('cubicBezTo', 3, times == 0 ? 1 : times);
          case 2:
            draw('moveTo', 1, 1);
          case 3:
            path.write('<a:close/>');
        }
      }
    }
    final width =
        (shape.options[_spaceRight] ?? _shapeSpace).toSigned(32) -
        (shape.options[_spaceLeft] ?? 0).toSigned(32);
    final height =
        (shape.options[_spaceBottom] ?? _shapeSpace).toSigned(32) -
        (shape.options[_spaceTop] ?? 0).toSigned(32);
    return width <= 0 || height <= 0
        ? null
        : '<a:custGeom><a:pathLst><a:path w="$width" h="$height">$path'
              '</a:path></a:pathLst></a:custGeom>';
  }

  // Text ---------------------------------------------------------------------

  String? _boxText(_Shape shape, DocDrawingTarget target, bool header) {
    final box = shape.box;
    if (box == null || box == 0) {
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
  static String? _words(_Shape shape, DocDrawingTarget target) {
    final bytes = shape.long[_artText];
    if (bytes == null) {
      return null;
    }
    final words = docUtf16(
      bytes,
      0,
      bytes.length ~/ 2,
    ).replaceAll('\u0000', '');
    if (words.trim().isEmpty) {
      return null;
    }
    final size = ((shape.options[_artSize] ?? 0) / _fixed * 2).round();
    final value = _rgb(shape.options[_fillColor]) ?? '000000';
    return '<w:p><w:pPr><w:jc w:val="center"/></w:pPr><w:r><w:rPr>'
        '<w:color w:val="$value"/>'
        '${size > 2 ? '<w:sz w:val="$size"/>' : ''}</w:rPr>'
        '<w:t xml:space="preserve">${target.escape(words)}</w:t></w:r></w:p>';
  }

  static String _body(_Shape shape) {
    int inset(int option, int fallback) => shape.options[option] ?? fallback;
    final anchor = switch (shape.options[_textAnchor]) {
      1 || 4 => 'ctr',
      2 || 5 => 'b',
      _ => 't',
    };
    final turn = switch (shape.options[_textFlow]) {
      1 || 3 => 'vert',
      2 => 'vert270',
      _ => 'horz',
    };
    return '<wps:bodyPr lIns="${inset(_insetLeft, _sideInset)}" '
        'tIns="${inset(_insetTop, _topInset)}" '
        'rIns="${inset(_insetRight, _sideInset)}" '
        'bIns="${inset(_insetBottom, _topInset)}" '
        'anchor="$anchor" vert="$turn"/>';
  }
}

/// Finds the pictures of a document among its drawing records.
///
/// Pictures that have to be unpacked or copied share one limit, so a small
/// file cannot fill the memory by naming a large one again and again.
final class DocPictures {
  int _left = docMaxDrawingBytes;

  bool _take(int size) {
    if (size > _left) {
      return false;
    }
    _left -= size;
    return true;
  }

  /// The first picture among the drawing records in [bytes]; only that of the
  /// [first] record when asked. PNG, JPEG, bitmap, WMF and EMF pictures count.
  DocPicture? find(Uint8List bytes, {bool first = false, int depth = 0}) {
    if (depth >= _deepestRecords) {
      return null;
    }
    for (final record in _records(bytes)) {
      final body = record.body;
      DocPicture? found;
      if (record.container) {
        found = find(body, depth: depth + 1);
      } else if (record.type == _storeEntry) {
        if (body.length > _storeEntryBytes) {
          final skip = _storeEntryBytes + body[_storeNameAt];
          found = find(
            Uint8List.sublistView(body, skip.clamp(0, body.length)),
            depth: depth + 1,
          );
        }
      } else {
        // One or two checksums come first.
        final checksums = _checksum * (record.instance.isOdd ? 2 : 1);
        if (_bitmaps[record.type] case final String extension
            when body.length > checksums + 1) {
          final picture = Uint8List.sublistView(body, checksums + 1);
          if (extension != 'bmp') {
            found = (bytes: picture, extension: extension);
          } else if (_take(picture.length)) {
            found = (bytes: bitmapFile(picture), extension: extension);
          }
        } else if (_metafiles[record.type] case final String extension
            when body.length > checksums + _metafileHead) {
          final drawing = _metafile(
            Uint8List.sublistView(body, checksums),
            extension,
          );
          found = drawing == null
              ? null
              : (bytes: drawing, extension: extension);
        }
      }
      if (found != null || first) {
        return found;
      }
    }
    return null;
  }

  /// The WMF or EMF file after the header in [bytes].
  Uint8List? _metafile(Uint8List bytes, String extension) {
    final view = ByteData.sublistView(bytes);
    final size = view.getUint32(0, Endian.little);
    final stored = view.getUint32(_storedSizeAt, Endian.little);
    final data = Uint8List.sublistView(
      bytes,
      _metafileHead,
      math.min(_metafileHead + stored, bytes.length),
    );
    if (size > _left) {
      return null;
    }
    var file = data;
    if (bytes[_compressionAt] == 0) {
      try {
        final output = _LimitedOutput(_left);
        const ZLibDecoder().decodeStream(InputMemoryStream(data), output);
        file = output.getBytes();
        _take(file.length);
        if (file.isEmpty) {
          return null;
        }
      } on Object {
        return null;
      }
    }
    if (extension != 'wmf' ||
        file.length < 4 ||
        docUint32(file, 0) == _placeableKey) {
      return file;
    }
    // Without the header that says how large it is, which stands apart here.
    final head = ByteData(_placeableHead)
      ..setUint32(0, _placeableKey, Endian.little);
    for (var i = 0; i < 4; i++) {
      head.setInt16(
        6 + i * 2,
        view.getInt32(4 + i * 4, Endian.little).clamp(-0x8000, 0x7FFF),
        Endian.little,
      );
    }
    head.setUint16(14, _unitsPerInch, Endian.little);
    return (BytesBuilder(copy: false)
          ..add(head.buffer.asUint8List())
          ..add(file))
        .takeBytes();
  }
}

/// Stops unpacking data that turns out larger than it said.
final class _LimitedOutput extends OutputMemoryStream {
  _LimitedOutput(this.limit);

  final int limit;

  void _check(int more) {
    if (length + more > limit) {
      throw docInvalid;
    }
  }

  @override
  void writeByte(int value) {
    _check(1);
    super.writeByte(value);
  }

  @override
  void writeBytes(List<int> bytes, {int? length}) {
    _check(length ?? bytes.length);
    super.writeBytes(bytes, length: length);
  }

  @override
  void writeBackReference(int distance, int count) {
    _check(count);
    super.writeBackReference(distance, count);
  }
}

typedef _Box = ({int left, int top, int width, int height});

final class _Shape {
  int kind = 0;
  int id = 0;
  int flags = 0;

  /// The number of the text box, from one.
  int? box;

  /// The units of the shapes in this group.
  _Box? space;

  /// The place in the group around it.
  _Box? place;
  final Map<int, int> options = {};
  final Map<int, Uint8List> long = {};
  final List<_Shape> children = [];

  bool get deleted => flags & _deleted != 0;
}

final class _Record {
  _Record(this.whole, this.type, this.instance, this.end, this.container);

  /// The record with its header.
  final Uint8List whole;
  final int type;
  final int instance;

  /// Where the next record starts.
  final int end;
  final bool container;

  late final Uint8List body = Uint8List.sublistView(whole, _recordHead);
}

Iterable<_Record> _records(Uint8List bytes) sync* {
  var at = 0;
  while (at + _recordHead <= bytes.length) {
    final head = docUint16(bytes, at);
    final type = docUint16(bytes, at + 2);
    if (type < _firstRecord) {
      return;
    }
    final end = math.min(
      at + _recordHead + docUint32(bytes, at + 4),
      bytes.length,
    );
    yield _Record(
      Uint8List.sublistView(bytes, at, end),
      type,
      head >> 4,
      end,
      head & 0x0F == _container,
    );
    at = end;
  }
}

const int _firstDrawingId = 1000;
const int _mostShapes = 50000;
const int _mostBoxText = 4000000;
const int _emuPerTwip = 635;
const int _percent = 100000;
const int _angleUnit = 60000;
const int _fixed = 0x10000;

// Anchors.
const int _anchorBytes = 26;
const int _anchorFlagsAt = 20;
const int _noWrap = 3;
const int _belowText = 0x4000;
const int _textboxBytes = 22;
const Map<int, String> _wraps = {1: 'wrapTopAndBottom', _noWrap: 'wrapNone'};

// Records.
const int _recordHead = 8;
const int _container = 0x0F;
const int _deepestRecords = 8;
const int _firstRecord = 0xF000;
const int _storeContainer = 0xF001;
const int _groupContainer = 0xF003;
const int _shapeContainer = 0xF004;
const int _storeEntry = 0xF007;
const int _groupBounds = 0xF009;
const int _shapeRecord = 0xF00A;
const int _options = 0xF00B;
const int _textboxRecord = 0xF00D;
const int _childAnchor = 0xF00F;
const int _moreOptions = 0xF121;
const int _wordOptions = 0xF122;
const int _optionBytes = 6;
const int _optionMask = 0x3FFF;
const int _longOption = 0x8000;
const int _deleted = 0x08;
const int _flippedX = 0x40;
const int _flippedY = 0x80;

// Pictures.
const int _storeEntryBytes = 36;
const int _storeNameAt = 33;
const int _storeOffsetAt = 28;
const int _checksum = 16;
const Map<int, String> _bitmaps = {
  0xF01D: 'jpeg',
  0xF02A: 'jpeg',
  0xF01E: 'png',
  0xF01F: 'bmp',
};
const Map<int, String> _metafiles = {0xF01A: 'emf', 0xF01B: 'wmf'};
const int _metafileHead = 34;
const int _storedSizeAt = 28;
const int _compressionAt = 32;
const int _placeableKey = 0x9AC6CDD7;
const int _placeableHead = 22;
const int _unitsPerInch = 96;

// Options of shapes.
const int _rotation = 0x0004;
const int _insetLeft = 0x0081;
const int _insetTop = 0x0082;
const int _insetRight = 0x0083;
const int _insetBottom = 0x0084;
const int _textAnchor = 0x0087;
const int _textFlow = 0x0088;
const int _artText = 0x00C0;
const int _artSize = 0x00C3;
const int _cropTop = 0x0100;
const int _cropBottom = 0x0101;
const int _cropLeft = 0x0102;
const int _cropRight = 0x0103;
const int _pictureIndex = 0x0104;
const int _spaceLeft = 0x0140;
const int _spaceTop = 0x0141;
const int _spaceRight = 0x0142;
const int _spaceBottom = 0x0143;
const int _vertices = 0x0145;
const int _segments = 0x0146;
const int _adjust = 0x0147;
const int _fillKind = 0x0180;
const int _fillColor = 0x0181;
const int _fillOpacity = 0x0182;
const int _fillBack = 0x0183;
const int _fillAngle = 0x018B;
const int _fillFocus = 0x018C;
const int _fillFlags = 0x01BF;
const int _filled = 0x10;
const int _lineColor = 0x01C0;
const int _lineWidth = 0x01CB;
const int _lineDash = 0x01CE;
const int _lineStart = 0x01D0;
const int _lineEnd = 0x01D1;
const int _lineFlags = 0x01FF;
const int _lined = 0x08;
const int _horizontalAlign = 0x038F;
const int _horizontalFrom = 0x0390;
const int _verticalAlign = 0x0391;
const int _verticalFrom = 0x0392;

/// Fills from this kind on go from one color to another.
const int _firstShade = 4;

const int _wholeFocus = 100;

/// The direction of a shade that states no angle.
const int _upwards = 270;
const int _thinLine = 9525;
const int _sideInset = 91440;
const int _topInset = 45720;
const int _shapeSpace = 21600;
const int _arrayHead = 6;
const int _shortPoints = 0xFFF0;

const Map<int, String> _arrows = {
  1: 'triangle',
  2: 'stealth',
  3: 'diamond',
  4: 'oval',
  5: 'arrow',
};

const Map<int, String> _dashes = {
  1: 'sysDash',
  2: 'sysDot',
  3: 'sysDashDot',
  4: 'sysDashDotDot',
  5: 'dot',
  6: 'dash',
  7: 'lgDash',
  8: 'dashDot',
  9: 'lgDashDot',
  10: 'lgDashDotDot',
};

const int _roundRectangle = 2;
const int _pictureKind = 75;

/// Shapes by number. The rest are drawn as rectangles.
const Map<int, String> _kinds = {
  2: 'roundRect',
  3: 'ellipse',
  4: 'diamond',
  5: 'triangle',
  6: 'rtTriangle',
  7: 'parallelogram',
  8: 'trapezoid',
  9: 'hexagon',
  10: 'octagon',
  11: 'plus',
  12: 'star5',
  13: 'rightArrow',
  15: 'homePlate',
  16: 'cube',
  19: 'arc',
  20: 'line',
  21: 'plaque',
  22: 'can',
  23: 'donut',
  32: 'straightConnector1',
  33: 'bentConnector2',
  34: 'bentConnector3',
  37: 'curvedConnector2',
  38: 'curvedConnector3',
  55: 'chevron',
  56: 'pentagon',
  58: 'star8',
  59: 'star16',
  60: 'star32',
  61: 'wedgeRectCallout',
  62: 'wedgeRoundRectCallout',
  63: 'wedgeEllipseCallout',
  65: 'foldedCorner',
  66: 'leftArrow',
  67: 'downArrow',
  68: 'upArrow',
  69: 'leftRightArrow',
  70: 'upDownArrow',
  73: 'lightningBolt',
  74: 'heart',
  85: 'leftBracket',
  86: 'rightBracket',
  87: 'leftBrace',
  88: 'rightBrace',
  92: 'star24',
  95: 'blockArc',
  96: 'smileyFace',
  106: 'cloudCallout',
  109: 'flowChartProcess',
  110: 'flowChartDecision',
  111: 'flowChartInputOutput',
  114: 'flowChartDocument',
  116: 'flowChartTerminator',
  117: 'flowChartPreparation',
  118: 'flowChartManualInput',
  119: 'flowChartManualOperation',
  120: 'flowChartConnector',
  127: 'flowChartExtract',
  128: 'flowChartMerge',
  176: 'flowChartAlternateProcess',
  183: 'sun',
  184: 'moon',
  187: 'star4',
};
