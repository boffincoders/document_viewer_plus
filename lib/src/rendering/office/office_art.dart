import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../../models/document_exception.dart';
import 'bitmap_file.dart';
import 'office_bytes.dart';

/// A picture file found among drawing records.
typedef OfficePicture = ({Uint8List bytes, String extension});

/// The most bytes the pictures of a file may expand to: 64 MiB.
const int officeMaxPictureBytes = 64 * 1024 * 1024;

/// The four sides in [bytes] as a place.
ArtBox artBounds(Uint8List bytes) {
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

/// Where [shape] goes, in [box], as `xfrm`. [space] has the units of the
/// shapes in a group.
String artTransform(ArtShape shape, ArtBox box, {ArtBox? space}) {
  final turned = (shape.options[_rotation] ?? 0).toSigned(32) / artFixed % 360;
  var (:left, :top, :width, :height) = box;
  // The place of a shape on its side is that of the turned shape.
  if (turned >= 45 && turned < 135 || turned >= 225 && turned < 315) {
    left += (width - height) ~/ 2;
    top += (height - width) ~/ 2;
    (width, height) = (height, width);
  }
  return '<a:xfrm rot="${(turned * _angleUnit).round()}"'
      '${shape._flags & _flippedX != 0 ? ' flipH="1"' : ''}'
      '${shape._flags & _flippedY != 0 ? ' flipV="1"' : ''}>'
      '<a:off x="$left" y="$top"/><a:ext cx="$width" cy="$height"/>'
      '${space == null ? '' : '<a:chOff x="${space.left}" y="${space.top}"/>'
                '<a:chExt cx="${space.width}" cy="${space.height}"/>'}'
      '</a:xfrm>';
}

/// What is cut off the picture of [shape], as `srcRect`.
String artCrop(ArtShape shape) {
  String side(String name, int option) {
    final share = (shape.options[option] ?? 0).toSigned(32) / artFixed;
    return share == 0 ? '' : ' $name="${(share * _percent).round()}"';
  }

  return '<a:srcRect${side('t', _cropTop)}${side('b', _cropBottom)}'
      '${side('l', _cropLeft)}${side('r', _cropRight)}/>';
}

/// Whether the flag [bit] of [option] is on; [fallback] when unstated.
bool _on(ArtShape shape, int option, int bit, bool fallback) {
  final value = shape.options[option] ?? 0;
  return value & bit << 16 == 0 ? fallback : value & bit != 0;
}

/// The color [value] of [shape] as six digits, or null for no color or one
/// that only a scheme the file does not state names.
String? artRgb(ArtShape shape, int? value) {
  if (value == null) {
    return null;
  }
  switch (value >> 24) {
    case 0:
      return _digits([value & 0xFF, value >> 8 & 0xFF, value >> 16 & 0xFF]);
    case _schemeColor:
      return shape.scheme.elementAtOrNull(value & 0xFF);
    case _madeColor:
      final base = shape.options[_colorSources[value & 0xFF]];
      if (base == null || base >> 24 == _madeColor) {
        return null;
      }
      final from = artRgb(shape, base);
      final share = (value >> 16 & 0xFF) / 0xFF;
      return from == null
          ? null
          : _digits([
              for (var i = 0; i < from.length; i += 2)
                switch ((
                  int.parse(from.substring(i, i + 2), radix: 16),
                  value >> 8 & 0x0F,
                )) {
                  (final part, _darker) => (part * share).round(),
                  (final part, _lighter) =>
                    0xFF - ((0xFF - part) * share).round(),
                  (final part, _) => part,
                },
            ]);
  }
  return null;
}

String _digits(List<int> parts) =>
    parts.map((part) => part.toRadixString(16).padLeft(2, '0')).join();

String _color(ArtShape shape, int? value, String fallback, {int? opacity}) {
  final rgb = artRgb(shape, value) ?? fallback;
  final alpha = opacity == null || opacity >= artFixed
      ? ''
      : '<a:alpha val="${(opacity / artFixed * _percent).round()}"/>';
  return '<a:srgbClr val="$rgb">$alpha</a:srgbClr>';
}

/// The fill of [shape].
String artFill(ArtShape shape) {
  // A shape can also be filled with what is behind it.
  if (!shape.filled || shape.options[_fillKind] == _backgroundFill) {
    return '<a:noFill/>';
  }
  final front = _color(
    shape,
    shape.options[_fillColor],
    'ffffff',
    opacity: shape.options[_fillOpacity],
  );
  final kind = shape.options[_fillKind] ?? 0;
  if (kind < _firstShade) {
    return '<a:solidFill>$front</a:solidFill>';
  }
  final back = _color(shape, shape.options[_fillBack], 'ffffff');
  final angle = (shape.options[_fillAngle] ?? 0).toSigned(32) / artFixed;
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

/// The line around [shape], as `ln`.
String artLine(ArtShape shape) {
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
      '<a:solidFill>${_color(shape, shape.options[_lineColor], '000000')}'
      '</a:solidFill>'
      '${dash == null ? '' : '<a:prstDash val="$dash"/>'}'
      '${end('headEnd', _lineStart)}${end('tailEnd', _lineEnd)}</a:ln>';
}

/// The outline of [shape].
String artGeometry(ArtShape shape) {
  final outline = _drawnByHand.contains(shape.kind) ? _outline(shape) : null;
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
String? _outline(ArtShape shape) {
  final points = shape.long[_vertices];
  final steps = shape.long[_segments];
  if (points == null || points.length <= _arrayHead) {
    return null;
  }
  // This size stands for two short numbers.
  final short = leUint16(points, 4) == _shortPoints;
  final size = short ? _shortPointSize : 8;
  final count = math.min(
    leUint16(points, 0),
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
    final stated = leUint16(steps, 0);
    for (var i = 0; i < stated; i++) {
      final at = _arrayHead + i * 2;
      if (at + 2 > steps.length) {
        break;
      }
      final step = leUint16(steps, at);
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

/// How the text of [shape] sits in it, as the attributes of `bodyPr`.
String artBody(ArtShape shape) {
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
  return 'lIns="${inset(_insetLeft, _sideInset)}" '
      'tIns="${inset(_insetTop, _topInset)}" '
      'rIns="${inset(_insetRight, _sideInset)}" '
      'bIns="${inset(_insetBottom, _topInset)}" '
      'anchor="$anchor" vert="$turn"';
}

/// Decorative writing: its text, its size in half points or 0, and its
/// color; null when [shape] is none.
({String text, int halfPoints, String color})? artWords(ArtShape shape) {
  final bytes = shape.long[_artText];
  final text = bytes == null
      ? ''
      : leUtf16(bytes, 0, bytes.length ~/ 2).replaceAll('\u0000', '');
  return text.trim().isEmpty
      ? null
      : (
          text: text,
          halfPoints: ((shape.options[_artSize] ?? 0) / artFixed * 2).round(),
          color: artRgb(shape, shape.options[_fillColor]) ?? '000000',
        );
}

/// The pictures that the shapes of a file share.
final class ArtStore {
  /// Creates a store whose pictures may stand in [stream].
  ArtStore(this._pictures, this._stream);

  final OfficePictures _pictures;
  final Uint8List? _stream;
  final List<Uint8List> _entries = [];
  final Map<int, OfficePicture?> _found = {};

  /// Adds the pictures listed in [record], the store of the file.
  void add(ArtRecord record) => _entries.addAll([
    for (final entry in artRecords(record.body)) entry.whole,
  ]);

  /// Picture [index], from one, or null when it is missing or damaged.
  OfficePicture? operator [](int index) =>
      _found.putIfAbsent(index, () => _read(index));

  OfficePicture? _read(int index) {
    if (index < 1 || index > _entries.length) {
      return null;
    }
    final entry = _entries[index - 1];
    final own = _pictures.find(entry);
    if (own != null) {
      return own;
    }
    // The picture itself stands in another stream.
    final at = leUint32(entry, _recordHead + _storeOffsetAt);
    final stream = _stream;
    return stream == null || at >= stream.length
        ? null
        : _pictures.find(Uint8List.sublistView(stream, at), first: true);
  }
}

/// Finds the pictures of a document among its drawing records.
///
/// Pictures that have to be unpacked or copied share one limit, so a small
/// file cannot fill the memory by naming a large one again and again.
final class OfficePictures {
  int _left = officeMaxPictureBytes;

  bool _take(int size) {
    if (size > _left) {
      return false;
    }
    _left -= size;
    return true;
  }

  /// The first picture among the drawing records in [bytes]; only that of the
  /// [first] record when asked. PNG, JPEG, bitmap, WMF and EMF pictures count.
  OfficePicture? find(Uint8List bytes, {bool first = false, int depth = 0}) {
    if (depth >= _deepestRecords) {
      return null;
    }
    for (final record in artRecords(bytes)) {
      final body = record.body;
      OfficePicture? found;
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
        leUint32(file, 0) == _placeableKey) {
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
      // The decoder takes a FormatException for the end of the data.
      throw const DocumentException(
        DocumentErrorCode.tooLarge,
        'A picture expands beyond the size limit.',
      );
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

/// A place, in the units of what it is in.
typedef ArtBox = ({int left, int top, int width, int height});

/// A shape, or a group with the shapes in it.
final class ArtShape {
  /// The number of its kind, such as a rectangle.
  int kind = 0;

  /// The number other records name it by.
  int id = 0;
  int _flags = 0;

  /// The units of the shapes in this group.
  ArtBox? space;

  /// The place in the group around it.
  ArtBox? place;

  /// Its text, as the program that wrote the shape stores it.
  Uint8List? textbox;

  /// Its place outside a group, stored in the same way.
  Uint8List? anchor;

  /// What else that program says about it, such as its links.
  Uint8List? data;

  /// The colors that colors named by number stand for, as six digits.
  List<String> scheme = const [];

  /// The settings, by number.
  final Map<int, int> options = {};

  /// The settings that are longer than a number.
  final Map<int, Uint8List> long = {};

  /// The shapes in this group.
  final List<ArtShape> children = [];

  /// Whether the shape is not drawn: it was deleted and is only kept in the
  /// file, or it is hidden.
  bool get unseen =>
      _flags & _deleted != 0 || _on(this, _groupFlags, _hidden, false);

  /// The number of its picture, from one, or 0.
  int get picture => options[_pictureIndex] ?? 0;

  /// Whether the shape is filled.
  bool get filled => _on(this, _fillFlags, _filled, true);

  /// The number of the picture it is filled with, from one, or 0.
  int get fillPicture =>
      options[_fillKind] == _pictureFill ? options[_fillBlip] ?? 0 : 0;

  /// The shape that [record] describes, or null.
  static ArtShape? read(ArtRecord record, [int depth = 0]) {
    if (record.type == artGroupContainer && depth < _deepestRecords) {
      final members = artRecords(record.body).toList();
      final own = members.isEmpty ? null : read(members.first, depth + 1);
      own?.children.addAll([
        for (final member in members.skip(1)) ?read(member, depth + 1),
      ]);
      return own;
    }
    if (record.type != artShapeContainer) {
      return null;
    }
    final shape = ArtShape();
    for (final part in artRecords(record.body)) {
      switch (part.type) {
        case _shapeRecord:
          shape
            ..kind = part.instance
            ..id = leUint32(part.body, 0)
            .._flags = leUint32(part.body, 4);
        case _groupBounds:
          shape.space = artBounds(part.body);
        case _childAnchor:
          shape.place = artBounds(part.body);
        case _textboxRecord:
          shape.textbox = part.body;
        case _clientAnchor:
          shape.anchor = part.body;
        case _clientData:
          shape.data = part.body;
        case artOptions || _moreOptions || _otherOptions:
          shape.readOptions(part);
      }
    }
    return shape;
  }

  /// Reads the settings in [record].
  void readOptions(ArtRecord record) {
    final body = record.body;
    var extra = record.instance * _optionBytes;
    for (var i = 0; i < record.instance; i++) {
      final code = leUint16(body, i * _optionBytes);
      final value = leUint32(body, i * _optionBytes + 2);
      final id = code & _optionMask;
      if (code & _longOption != 0) {
        final end = math.min(
          extra + value + _missingHead(body, extra, id, value),
          body.length,
        );
        if (extra < end) {
          long[id] = Uint8List.sublistView(body, extra, end);
        }
        extra = end;
      } else {
        // A shape can state its flags in several records, some in each.
        final flags = _flagOptions.contains(id) ? options[id] ?? 0 : 0;
        options[id] = flags | value;
      }
    }
  }

  /// The size of the head of list [id] at [at] in [body] when [size], its
  /// stated size, counts only the items; otherwise nothing.
  static int _missingHead(Uint8List body, int at, int id, int size) {
    if (!_lists.contains(id) || size == 0 || at + _arrayHead > body.length) {
      return 0;
    }
    final stated = leUint16(body, at + 4);
    final item = stated == _shortPoints ? _shortPointSize : stated;
    return leUint16(body, at) * item == size ? _arrayHead : 0;
  }

  /// Takes what this shape leaves out from [other].
  void inherit(ArtShape other) {
    for (final MapEntry(key: id, :value) in other.options.entries) {
      final own = options[id];
      if (own == null) {
        options[id] = value;
      } else if (_flagOptions.contains(id)) {
        // The upper half says which of the flags are stated.
        final stated = own >> 16 | own & ~0xFFFF;
        options[id] = own | value & ~stated;
      }
    }
    for (final MapEntry(:key, :value) in other.long.entries) {
      long.putIfAbsent(key, () => value);
    }
  }
}

/// A record of a file: a header and its contents.
final class ArtRecord {
  ArtRecord._(this.whole, this.type, this.instance, this.end, this.container);

  /// The record with its header.
  final Uint8List whole;

  /// What the record holds.
  final int type;

  /// Which of its kind it is, or how many things it holds.
  final int instance;

  /// Where the next record starts.
  final int end;

  /// Whether it holds other records.
  final bool container;

  /// The contents.

  late final Uint8List body = Uint8List.sublistView(whole, _recordHead);
}

/// The records in [bytes], up to one whose type is below [first]. Those of
/// drawings start at 0xF000.
Iterable<ArtRecord> artRecords(
  Uint8List bytes, {
  int first = _firstRecord,
}) sync* {
  var at = 0;
  while (at + _recordHead <= bytes.length) {
    final head = leUint16(bytes, at);
    final type = leUint16(bytes, at + 2);
    if (type < first) {
      return;
    }
    final end = math.min(
      at + _recordHead + leUint32(bytes, at + 4),
      bytes.length,
    );
    yield ArtRecord._(
      Uint8List.sublistView(bytes, at, end),
      type,
      head >> 4,
      end,
      head & 0x0F == _container,
    );
    at = end;
  }
}

const int _percent = 100000;
const int _angleUnit = 60000;

/// One, in numbers with a fraction of 16 bits.
const int artFixed = 0x10000;

// Records.
const int _recordHead = 8;
const int _container = 0x0F;
const int _deepestRecords = 8;
const int _firstRecord = 0xF000;

/// The list of pictures.
const int artStoreContainer = 0xF001;

/// A group: its own shape, then its members.
const int artGroupContainer = 0xF003;

/// A shape.
const int artShapeContainer = 0xF004;
const int _storeEntry = 0xF007;
const int _groupBounds = 0xF009;
const int _shapeRecord = 0xF00A;

/// The settings of a shape.
const int artOptions = 0xF00B;
const int _textboxRecord = 0xF00D;
const int _clientAnchor = 0xF010;
const int _clientData = 0xF011;
const int _childAnchor = 0xF00F;
const int _moreOptions = 0xF121;
const int _otherOptions = 0xF122;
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
const int _fillBlip = 0x0186;
const int _fillFlags = 0x01BF;
const int _filled = 0x10;
const int _lineColor = 0x01C0;
const int _lineWidth = 0x01CB;
const int _lineDash = 0x01CE;
const int _lineStart = 0x01D0;
const int _lineEnd = 0x01D1;
const int _lineFlags = 0x01FF;
const int _lined = 0x08;
const int _groupFlags = 0x03BF;
const int _hidden = 0x02;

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

/// The settings that are lists.
const Set<int> _lists = {
  _vertices, _segments, 0x0151, 0x0152, 0x0155, 0x0156, 0x0157, //
  0x0197, 0x01CF, 0x0383,
};

/// The kinds of shapes that have an outline of their own.
const Set<int> _drawnByHand = {0, 100};
const int _shortPoints = 0xFFF0;
const int _shortPointSize = 4;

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
  35: 'bentConnector4',
  36: 'bentConnector5',
  37: 'curvedConnector2',
  38: 'curvedConnector3',
  39: 'curvedConnector4',
  40: 'curvedConnector5',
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
  121: 'flowChartPunchedCard',
  127: 'flowChartExtract',
  128: 'flowChartMerge',
  132: 'flowChartMagneticDisk',
  135: 'flowChartDelay',
  176: 'flowChartAlternateProcess',
  177: 'flowChartOffpageConnector',
  183: 'sun',
  184: 'moon',
  187: 'star4',
  189: 'actionButtonBlank',
  190: 'actionButtonHome',
  191: 'actionButtonHelp',
  192: 'actionButtonInformation',
  193: 'actionButtonForwardNext',
  194: 'actionButtonBackPrevious',
  195: 'actionButtonEnd',
  196: 'actionButtonBeginning',
  197: 'actionButtonReturn',
  198: 'actionButtonDocument',
  199: 'actionButtonSound',
  200: 'actionButtonMovie',
};

/// The kind of fill that is one picture.
const int _pictureFill = 3;

/// The kind of fill that shows the background of the slide.
const int _backgroundFill = 9;

/// Settings that are flags, with the stated ones marked in the upper half.
const Set<int> _flagOptions = {0x00BF, _fillFlags, _lineFlags, _groupFlags};

// Colors that are not stated as such.
const int _schemeColor = 0x08;
const int _madeColor = 0x10;
const int _darker = 1;
const int _lighter = 2;

/// The settings that made colors start from.
const Map<int, int> _colorSources = {
  0xF0: _fillColor,
  0xF2: _lineColor,
  0xF5: _fillBack,
  0xF7: _fillColor,
};
