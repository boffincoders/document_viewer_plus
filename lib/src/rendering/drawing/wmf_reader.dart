import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import '../office/ansi_text.dart';
import 'metafile_surface.dart';

/// Reads the WMF picture [bytes] onto [surface] and returns the area it
/// fills there, or null when it is not one.
///
/// Reading stops at damage, and keeps what came before it.
Rect? readWmf(Uint8List bytes, MetafileSurface surface) {
  try {
    return _WmfReader(bytes, surface)._read();
  } on RangeError {
    return null;
  }
}

final class _WmfReader {
  _WmfReader(this.bytes, this.surface);

  final Uint8List bytes;
  final MetafileSurface surface;
  late final ByteData view = ByteData.sublistView(bytes);
  final List<Object?> objects = [];

  int _short(int at) => view.getInt16(at, Endian.little);
  int _word(int at) => view.getUint16(at, Endian.little);

  Rect? _read() {
    var at = 0;
    Rect? stated;
    if (view.getUint32(0, Endian.little) == _placeableKey) {
      stated = Rect.fromLTRB(
        _short(6).toDouble(),
        _short(8).toDouble(),
        _short(10).toDouble(),
        _short(12).toDouble(),
      );
      at = _placeableHead;
    }
    at += _word(at + 2) * 2;
    final window = _window(at);
    final area = window ?? stated;
    if (area == null || area.width == 0 || area.height == 0) {
      return null;
    }
    // The picture is as large as its own coordinates.
    final size = Size(area.width.abs(), area.height.abs());
    surface.state
      ..windowOrigin = area.topLeft
      ..windowExtent = Size(area.width, area.height)
      ..viewportExtent = size;
    try {
      for (final (type, start, end) in _records(at)) {
        _play(type, start, end);
        if (surface.full) {
          break;
        }
      }
    } on RangeError {
      // What came before the damage is still shown.
    }
    return Offset.zero & size;
  }

  /// The type of each record, and where its parameters start and end.
  Iterable<(int, int, int)> _records(int at) sync* {
    while (at + _recordHead <= bytes.length) {
      final size = view.getUint32(at, Endian.little) * 2;
      final type = _word(at + 4);
      if (size < _recordHead || type == 0) {
        return;
      }
      final end = math.min(at + size, bytes.length);
      yield (type, at + _recordHead, end);
      at = end;
    }
  }

  /// The first coordinates the drawing sets for itself.
  Rect? _window(int from) {
    var origin = Offset.zero;
    for (final (type, at, end) in _records(from)) {
      if (end - at < 4) {
        continue;
      }
      if (type == _setWindowOrigin) {
        origin = Offset(_short(at + 2).toDouble(), _short(at).toDouble());
      } else if (type == _setWindowExtent) {
        return Rect.fromLTWH(
          origin.dx,
          origin.dy,
          _short(at + 2).toDouble(),
          _short(at).toDouble(),
        );
      }
    }
    return null;
  }

  void _keep(Object? object) {
    final free = objects.indexOf(null);
    if (free < 0) {
      objects.add(object);
    } else {
      objects[free] = object;
    }
  }

  void _play(int type, int at, int end) {
    final state = surface.state;

    /// The parameter [index], counted from the last, which comes first in
    /// the call this record stands for.
    double last(int index) => _short(end - 2 - index * 2).toDouble();
    double number(int index) => _short(at + index * 2).toDouble();
    Offset point(int index) => surface.place(number(index), number(index + 1));
    Rect box(int index) => surface.rect(
      number(index + 3),
      number(index + 2),
      number(index + 1),
      number(index),
    );
    Offset pair(int index) => Offset(number(index + 1), number(index));

    switch (type) {
      case _setWindowOrigin:
        state.windowOrigin = pair(0);
      case _setWindowExtent:
        state.windowExtent = Size(number(1), number(0));
      case 0x020F: // OffsetWindowOrg
        state.windowOrigin += pair(0);
      case 0x0410: // ScaleWindowExt
        state.windowExtent = Size(
          state.windowExtent.width * number(3) / _notZero(number(2)),
          state.windowExtent.height * number(1) / _notZero(number(0)),
        );
      case 0x001E:
        surface.save();
      case 0x0127:
        surface.restore(_short(at));
      case 0x0201:
        state.background = metafileColor(view.getUint32(at, Endian.little));
      case 0x0209:
        state.textColor = metafileColor(view.getUint32(at, Endian.little));
      case 0x0102:
        state.opaque = _word(at) == _opaque;
      case 0x0104:
        state.silent = _word(at) == _noOperation;
      case 0x0106:
        state.winding = _word(at) == _winding;
      case 0x012E:
        state.textAlign = _word(at);
      case 0x02FA:
        _keep(
          metafilePen(
                _word(at),
                number(1).abs(),
                view.getUint32(at + 6, Endian.little),
              ) ??
              const MetafileNoPen(),
        );
      case 0x02FB:
        _keep(_font(at, end));
      case 0x02FC:
        _keep(surface.brush(_word(at), view.getUint32(at + 2, Endian.little)));
      case 0x0142:
        _keep(
          MetafileSurface.pattern(Uint8List.sublistView(bytes, at + 4, end)),
        );
      case 0x01F9 || 0x00F7 || 0x06FF:
        // Patterns of an old kind, palettes and regions take a number too.
        _keep(const Object());
      case 0x012D:
        final index = _word(at);
        metafileSelect(state, index < objects.length ? objects[index] : null);
      case 0x01F0:
        final index = _word(at);
        if (index < objects.length) {
          objects[index] = null;
        }
      case 0x0214:
        surface.moveTo(number(1), number(0));
      case 0x0213:
        surface.lineTo(number(1), number(0));
      case 0x041B:
        surface.draw(Path()..addRect(box(0)));
      case 0x0418:
        surface.draw(Path()..addOval(box(0)));
      case 0x061C:
        surface.draw(
          Path()..addRRect(
            RRect.fromRectAndRadius(
              box(2),
              Radius.elliptical(
                surface.width(number(1).abs()) / 2,
                surface.height(number(0).abs()) / 2,
              ),
            ),
          ),
        );
      case 0x0817 || 0x081A || 0x0830:
        surface.arc(
          box(4),
          surface.place(number(3), number(2)),
          surface.place(number(1), number(0)),
          pie: type == 0x081A,
          chord: type == 0x0830,
        );
      case 0x0324 || 0x0325:
        surface.polygon([
          for (var i = 0; i < _word(at); i++) point(1 + i * 2),
        ], close: type == 0x0324);
      case 0x0538:
        final count = _word(at);
        var next = 1 + count;
        final shape = Path();
        for (var i = 0; i < count; i++) {
          final corners = _word(at + 2 + i * 2);
          shape.addPolygon([
            for (var p = 0; p < corners; p++) point(next + p * 2),
          ], true);
          next += corners * 2;
        }
        surface.draw(shape);
      case 0x0521:
        final length = _word(at);
        final text = ansiText(bytes, at + 2, length);
        final after = at + 2 + (length + 1) ~/ 2 * 2;
        surface.text(
          text,
          _short(after + 2).toDouble(),
          _short(after).toDouble(),
        );
      case 0x0A32:
        _text(at, end);
      case 0x061D:
        surface.blank(
          Rect.fromPoints(
            surface.place(last(0), last(1)),
            surface.place(last(0) + last(2), last(1) + last(3)),
          ),
          view.getUint32(at, Endian.little),
        );
      case 0x0416:
        surface.clipTo(Path()..addRect(box(0)));
      case 0x0415:
        surface.clipOut(Path()..addRect(box(0)));
      case 0x012C:
        state.clip = null;
      case 0x0F43 || 0x0B41 || 0x0940:
        _bitmap(type, at, end);
    }
  }

  void _text(int at, int end) {
    final length = _word(at + 4);
    final options = _word(at + 6);
    var start = at + 8;
    Rect? box;
    if (options & (_fillBox | _clipBox) != 0) {
      box = surface.rect(
        _short(start).toDouble(),
        _short(start + 2).toDouble(),
        _short(start + 4).toDouble(),
        _short(start + 6).toDouble(),
      );
      start += 8;
    }
    if (options & _glyphs != 0) {
      return;
    }
    final widths = start + (length + 1) ~/ 2 * 2;
    var advance = 0;
    for (var i = 0; i < length && widths + i * 2 + 2 <= end; i++) {
      advance += _short(widths + i * 2);
    }
    surface.text(
      ansiText(bytes, start, length),
      _short(at + 2).toDouble(),
      _short(at).toDouble(),
      advance: advance.toDouble(),
      box: box,
      fillBox: options & _fillBox != 0,
      clipBox: options & _clipBox != 0,
    );
  }

  MetafileFont _font(int at, int end) {
    final name = StringBuffer();
    for (var i = at + _fontNameAt; i < end && bytes[i] != 0; i++) {
      name.writeCharCode(bytes[i]);
    }
    return (
      name: name.isEmpty ? null : name.toString(),
      height: _short(at).toDouble(),
      bold: _short(at + 8) >= _boldWeight,
      italic: bytes[at + 10] != 0,
      underline: bytes[at + 11] != 0,
      strike: bytes[at + 12] != 0,
      angle: _short(at + 4),
    );
  }

  void _bitmap(int type, int at, int end) {
    double number(int index) => _short(at + index * 2).toDouble();
    // The sizes and places come after the operation, the last first.
    final skip = switch (type) {
      0x0F43 => 3,
      _ => 2,
    };
    final copied = type == 0x0940;
    final values = copied ? 6 : 8;
    final data = at + (skip + values) * 2;
    if (data + _bitmapHead > end) {
      // Without a picture it fills the area instead. One more number then
      // stands before the area.
      final area = copied ? skip + 3 : skip + 5;
      surface.blank(
        _area(
          number(area + 3),
          number(area + 2),
          number(area + 1),
          number(area),
        ),
        view.getUint32(at, Endian.little),
      );
      return;
    }
    final Rect from;
    final Rect area;
    if (copied) {
      from = Rect.fromLTWH(
        number(skip + 1),
        number(skip),
        number(skip + 3),
        number(skip + 2),
      );
      area = _area(
        number(skip + 5),
        number(skip + 4),
        number(skip + 3),
        number(skip + 2),
      );
    } else {
      from = Rect.fromLTWH(
        number(skip + 3),
        number(skip + 2),
        number(skip + 1),
        number(skip),
      );
      area = _area(
        number(skip + 7),
        number(skip + 6),
        number(skip + 5),
        number(skip + 4),
      );
    }
    surface.bitmap(
      Uint8List.sublistView(bytes, data, end),
      from,
      area,
      view.getUint32(at, Endian.little),
      upwards: type == 0x0F43,
    );
  }

  Rect _area(double x, double y, double width, double height) =>
      surface.rect(x, y, x + width, y + height);
}

double _notZero(double value) => value == 0 ? 1 : value;

/// Makes [object] the pen, brush or font of [state].
void metafileSelect(MetafileState state, Object? object) {
  switch (object) {
    case final MetafilePen pen:
      state.pen = pen;
    case MetafileNoPen():
      state.pen = null;
    case final MetafileBrush brush:
      state.brush = brush;
    case final MetafileFont font:
      state.font = font;
  }
}

const int _placeableKey = 0x9AC6CDD7;
const int _placeableHead = 22;
const int _recordHead = 6;
const int _bitmapHead = 12;
const int _setWindowOrigin = 0x020B;
const int _setWindowExtent = 0x020C;
const int _opaque = 2;
const int _noOperation = 11;
const int _winding = 2;
const int _fillBox = 2;
const int _clipBox = 4;
const int _glyphs = 0x10;
const int _fontNameAt = 18;
const int _boldWeight = 600;
