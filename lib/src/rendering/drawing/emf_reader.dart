import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'metafile_surface.dart';
import 'wmf_reader.dart';

/// Reads the EMF picture [bytes] onto [surface] and returns the area it
/// fills there, or null when it is not one.
///
/// Reading stops at damage, and keeps what came before it. The newer records
/// of EMF+, which stand in comments, are passed over.
Rect? readEmf(Uint8List bytes, MetafileSurface surface) {
  try {
    return _EmfReader(bytes, surface)._read();
  } on RangeError {
    return null;
  }
}

final class _EmfReader {
  _EmfReader(this.bytes, this.surface);

  final Uint8List bytes;
  final MetafileSurface surface;
  late final ByteData view = ByteData.sublistView(bytes);
  final Map<int, Object> objects = {};

  /// The pixels in a millimeter of the device the drawing was made for.
  Offset _perMillimeter = const Offset(1, 1);
  Path? _outline;

  int _int(int at) => view.getInt32(at, Endian.little);
  int _uint(int at) => view.getUint32(at, Endian.little);
  double _number(int at) => _int(at).toDouble();
  double _float(int at) => view.getFloat32(at, Endian.little);

  Rect? _read() {
    final device = Size(_number(_deviceAt), _number(_deviceAt + 4));
    final paper = Size(_number(_deviceAt + 8), _number(_deviceAt + 12));
    if (!device.isEmpty && !paper.isEmpty) {
      _perMillimeter = Offset(
        device.width / paper.width,
        device.height / paper.height,
      );
    }
    // The frame is in hundredths of a millimeter.
    var area = Rect.fromLTRB(
      _number(_frameAt) / 100 * _perMillimeter.dx,
      _number(_frameAt + 4) / 100 * _perMillimeter.dy,
      _number(_frameAt + 8) / 100 * _perMillimeter.dx,
      _number(_frameAt + 12) / 100 * _perMillimeter.dy,
    );
    if (area.isEmpty) {
      area = Rect.fromLTRB(
        _number(8),
        _number(12),
        _number(16) + 1,
        _number(20) + 1,
      );
    }
    if (area.isEmpty) {
      return null;
    }
    try {
      var at = _uint(4);
      while (at + 8 <= bytes.length && !surface.full) {
        final type = _uint(at);
        final size = _uint(at + 4);
        if (type == _end || size < 8) {
          break;
        }
        _play(type, at, math.min(at + size, bytes.length));
        at += size;
      }
    } on RangeError {
      // What came before the damage is still shown.
    }
    return area;
  }

  void _play(int type, int at, int end) {
    final state = surface.state;
    Offset pair(int from) => Offset(_number(at + from), _number(at + from + 4));
    Rect box(int from) => surface.rect(
      _number(at + from),
      _number(at + from + 4),
      _number(at + from + 8),
      _number(at + from + 12),
    );
    Offset point(int from) =>
        surface.place(_number(at + from), _number(at + from + 4));

    switch (type) {
      case 9:
        state.windowExtent = Size(_number(at + 8), _number(at + 12));
      case 10:
        state.windowOrigin = pair(8);
      case 11:
        state.viewportExtent = Size(_number(at + 8), _number(at + 12));
      case 12:
        state.viewportOrigin = pair(8);
      case 31:
        state.viewportExtent = _scaled(state.viewportExtent, at);
      case 32:
        state.windowExtent = _scaled(state.windowExtent, at);
      case 17:
        _mapMode(_uint(at + 8));
      case 18:
        state.opaque = _uint(at + 8) == _opaque;
      case 19:
        state.winding = _uint(at + 8) == _winding;
      case 20:
        state.silent = _uint(at + 8) == _noOperation;
      case 22:
        state.textAlign = _uint(at + 8);
      case 24:
        state.textColor = metafileColor(_uint(at + 8));
      case 25:
        state.background = metafileColor(_uint(at + 8));
      case 33:
        surface.save();
      case 34:
        surface.restore(_int(at + 8));
      case 35:
        state.world = _transform(at + 8);
      case 36:
        final change = _transform(at + 8);
        state.world = switch (_uint(at + 32)) {
          1 => metafileIdentity,
          2 => _times(change, state.world),
          3 => _times(state.world, change),
          _ => change,
        };
      case 27:
        surface.moveTo(_number(at + 8), _number(at + 12));
      case 54:
        surface.lineTo(_number(at + 8), _number(at + 12));
      case 15:
        final spot = pair(8);
        surface.fillRect(
          surface.rect(spot.dx, spot.dy, spot.dx + 1, spot.dy + 1),
          metafileColor(_uint(at + 16)),
        );
      case 29:
        surface.clipOut(Path()..addRect(box(8)));
      case 30:
        surface.clipTo(Path()..addRect(box(8)));
      case 67:
        if (_outline case final Path outline) {
          _clip(outline, _uint(at + 8));
          _outline = null;
        }
      case 75:
        if (_uint(at + 8) == 0) {
          state.clip = null;
        } else {
          _clip(_region(at + 16), _uint(at + 12));
        }
      case 37:
        final index = _uint(at + 8);
        metafileSelect(
          state,
          index & _stock != 0
              ? metafileStock(index & ~_stock & 0xFFFFFFFF)
              : objects[index],
        );
      case 40:
        objects.remove(_uint(at + 8));
      case 38:
        _make(
          at,
          metafilePen(_uint(at + 12), _number(at + 16).abs(), _uint(at + 24)) ??
              const MetafileNoPen(),
        );
      case 95:
        final style = _uint(at + 28);
        _make(
          at,
          metafilePen(
                style,
                // A pen without a real size is one pixel wide.
                style & _realPen == 0 ? 0 : _number(at + 32),
                _uint(at + 40),
              ) ??
              const MetafileNoPen(),
        );
      case 39:
        _make(at, surface.brush(_uint(at + 12), _uint(at + 16)));
      case 93 || 94:
        final from = at + _uint(at + 16);
        _make(
          at,
          MetafileSurface.pattern(
            Uint8List.sublistView(bytes, math.min(from, end), end),
          ),
        );
      case 82:
        _make(at, _font(at + 12));
      case 42:
        surface.draw(Path()..addOval(box(8)));
      case 43:
        surface.draw(Path()..addRect(box(8)));
      case 44:
        surface.draw(
          Path()..addRRect(
            RRect.fromRectAndRadius(
              box(8),
              Radius.elliptical(
                surface.width(_number(at + 24).abs()) / 2,
                surface.height(_number(at + 28).abs()) / 2,
              ),
            ),
          ),
        );
      case 45 || 46 || 47:
        surface.arc(
          box(8),
          point(24),
          point(32),
          chord: type == 46,
          pie: type == 47,
        );
      case 59:
        _outline = null;
        final from = surface.place(state.position.dx, state.position.dy);
        surface.path = Path()..moveTo(from.dx, from.dy);
      case 60:
        _outline = surface.path;
        surface.path = null;
      case 61:
        surface.path?.close();
      case 62 || 63 || 64:
        if (_outline case final Path outline) {
          surface.draw(outline, fill: type != 64, stroke: type != 62);
          _outline = null;
        }
      case 68:
        surface.path = null;
        _outline = null;
      case 71:
        final brush = objects[_uint(at + 28)];
        if (brush is MetafileBrush) {
          for (final area in _rects(at + 32, placed: true)) {
            surface.fillRect(area, brush.color);
          }
        }
      case 74:
        for (final area in _rects(at + 28, placed: true)) {
          surface.fillRect(area, state.brush.color);
        }
      case 118:
        _shade(at);
      case 83 || 84:
        _text(at, end, wide: type == 84);
      case 76 || 77 || 78 || 80 || 81 || 114:
        _bitmap(type, at, end);
      default:
        _lines(type, at);
    }
  }

  Size _scaled(Size size, int at) {
    double share(int from) {
      final under = _number(at + from + 4);
      return under == 0 ? 1 : _number(at + from) / under;
    }

    return Size(size.width * share(8), size.height * share(16));
  }

  void _mapMode(int mode) {
    // Millimeters in a unit, for those that count up from the bottom.
    final unit = switch (mode) {
      2 => 0.1,
      3 => 0.01,
      4 => 0.254,
      5 => 0.0254,
      6 => 25.4 / 1440,
      _ => null,
    };
    surface.state
      ..fixedScale = switch (mode) {
        1 => const Offset(1, 1),
        _ when unit != null => Offset(
          unit * _perMillimeter.dx,
          -unit * _perMillimeter.dy,
        ),
        _ => null,
      }
      ..uniform = mode == _isotropic;
  }

  List<double> _transform(int at) => [
    for (var i = 0; i < 6; i++) _float(at + i * 4),
  ];

  static List<double> _times(List<double> a, List<double> b) => [
    a[0] * b[0] + a[1] * b[2],
    a[0] * b[1] + a[1] * b[3],
    a[2] * b[0] + a[3] * b[2],
    a[2] * b[1] + a[3] * b[3],
    a[4] * b[0] + a[5] * b[2] + b[4],
    a[4] * b[1] + a[5] * b[3] + b[5],
  ];

  void _make(int at, Object object) => objects[_uint(at + 8)] = object;

  void _clip(Path area, int mode) {
    switch (mode) {
      case 1:
        surface.clipTo(area);
      case 4:
        surface.clipOut(area);
      case 5:
        surface.state.clip = area;
      case 2 when surface.state.clip != null:
        surface.state.clip = Path.combine(
          PathOperation.union,
          surface.state.clip!,
          area,
        );
    }
  }

  /// The rectangles of a region: in pixels of the device, or in coordinates
  /// of the drawing that are to be [placed].
  List<Rect> _rects(int at, {bool placed = false}) => [
    for (var i = 0; i < math.min(_uint(at + 8), _mostRects); i++)
      (placed ? surface.rect : Rect.fromLTRB)(
        _number(at + _regionHead + i * 16),
        _number(at + _regionHead + i * 16 + 4),
        _number(at + _regionHead + i * 16 + 8),
        _number(at + _regionHead + i * 16 + 12),
      ),
  ];

  Path _region(int at) {
    final area = Path();
    _rects(at).forEach(area.addRect);
    return area;
  }

  /// Lines, areas and curves, with points of two long or short numbers.
  void _lines(int type, int at) {
    final kind = type >= _firstShort && type <= _lastShort
        ? _shortKinds[type - _firstShort]
        : _longKinds[type];
    if (kind == null) {
      return;
    }
    final short = type >= _firstShort;
    final size = short ? 4 : 8;
    Offset value(int from) => short
        ? Offset(
            view.getInt16(from, Endian.little).toDouble(),
            view.getInt16(from + 2, Endian.little).toDouble(),
          )
        : Offset(_number(from), _number(from + 4));
    Offset placed(int from) {
      final own = value(from);
      return surface.place(own.dx, own.dy);
    }

    final count = _uint(at + 24);
    if (kind == _Lines.lines || kind == _Lines.areas) {
      var next = at + 32 + count * 4;
      final shape = Path();
      for (var i = 0; i < count; i++) {
        final corners = _uint(at + 32 + i * 4);
        shape.addPolygon([
          for (var p = 0; p < corners; p++) placed(next + p * size),
        ], kind == _Lines.areas);
        next += corners * size;
      }
      surface.draw(shape, fill: kind == _Lines.areas);
      return;
    }
    if (count == 0) {
      return;
    }
    final points = [for (var i = 0; i < count; i++) placed(at + 28 + i * size)];
    final state = surface.state;
    switch (kind) {
      case _Lines.area || _Lines.line:
        surface.polygon(points, close: kind == _Lines.area);
      case _Lines.curve:
        surface.curves(points);
      case _Lines.lineOn || _Lines.curveOn:
        final making = surface.path;
        if (making == null) {
          final from = surface.place(state.position.dx, state.position.dy);
          if (kind == _Lines.lineOn) {
            surface.polygon([from, ...points], close: false);
          } else {
            surface.curves([from, ...points]);
          }
        } else if (kind == _Lines.lineOn) {
          for (final point in points) {
            making.lineTo(point.dx, point.dy);
          }
        } else {
          for (var i = 0; i + 2 < points.length; i += 3) {
            making.cubicTo(
              points[i].dx,
              points[i].dy,
              points[i + 1].dx,
              points[i + 1].dy,
              points[i + 2].dx,
              points[i + 2].dy,
            );
          }
        }
        state.position = value(at + 28 + (count - 1) * size);
      case _Lines.lines || _Lines.areas:
    }
  }

  void _shade(int at) {
    final corners = _uint(at + 24);
    final count = _uint(at + 28);
    final mode = _uint(at + 32);
    if (mode > 1) {
      return;
    }
    Color color(int corner) => Color.fromARGB(
      0xFF,
      bytes[corner + 9],
      bytes[corner + 11],
      bytes[corner + 13],
    );
    final list = at + 36 + corners * 16;
    for (var i = 0; i < count; i++) {
      final first = at + 36 + _uint(list + i * 8) * 16;
      final last = at + 36 + _uint(list + i * 8 + 4) * 16;
      surface.shade(
        surface.rect(
          _number(first),
          _number(first + 4),
          _number(last),
          _number(last + 4),
        ),
        color(first),
        color(last),
        down: mode == 1,
      );
    }
  }

  void _text(int at, int end, {required bool wide}) {
    final length = _uint(at + 44);
    final from = at + _uint(at + 48);
    final options = _uint(at + 52);
    if (options & _glyphs != 0 || from + length * (wide ? 2 : 1) > end) {
      return;
    }
    final widths = _uint(at + 72);
    // Widths may come in pairs, with a height each.
    final step = options & _pairs != 0 ? 8 : 4;
    var advance = 0;
    if (widths > 0) {
      for (var i = 0; i < length && at + widths + i * step + 4 <= end; i++) {
        advance += _int(at + widths + i * step);
      }
    }
    surface.text(
      String.fromCharCodes([
        for (var i = 0; i < length; i++)
          wide ? view.getUint16(from + i * 2, Endian.little) : bytes[from + i],
      ]),
      _number(at + 36),
      _number(at + 40),
      advance: advance.toDouble(),
      box: options & (_fillBox | _clipBox) == 0
          ? null
          : surface.rect(
              _number(at + 56),
              _number(at + 60),
              _number(at + 64),
              _number(at + 68),
            ),
      fillBox: options & _fillBox != 0,
      clipBox: options & _clipBox != 0,
    );
  }

  MetafileFont _font(int at) {
    final name = StringBuffer();
    for (var i = 0; i < _fontNameLength; i++) {
      final code = view.getUint16(at + _fontNameAt + i * 2, Endian.little);
      if (code == 0) {
        break;
      }
      name.writeCharCode(code);
    }
    return (
      name: name.isEmpty ? null : name.toString(),
      height: _number(at),
      bold: _int(at + 16) >= _boldWeight,
      italic: bytes[at + 20] != 0,
      underline: bytes[at + 21] != 0,
      strike: bytes[at + 22] != 0,
      angle: _int(at + 8),
    );
  }

  void _bitmap(int type, int at, int end) {
    // Some records copy pixels one to one; the others state both sizes.
    final direct = type == 80 || type == 81;
    final x = _number(at + 24);
    final y = _number(at + 28);
    final Rect from;
    final double width;
    final double height;
    if (direct) {
      from = Rect.fromLTWH(
        _number(at + 32),
        _number(at + 36),
        _number(at + 40),
        _number(at + 44),
      );
      width = type == 81 ? _number(at + 72) : from.width;
      height = type == 81 ? _number(at + 76) : from.height;
    } else {
      width = _number(at + 32);
      height = _number(at + 36);
      final sized = type == 77 || type == 114;
      from = Rect.fromLTWH(
        _number(at + 44),
        _number(at + 48),
        sized ? _number(at + 100) : width,
        sized ? _number(at + 104) : height,
      );
    }
    final area = surface.rect(x, y, x + width, y + height);
    final place = at + (direct ? 48 : 84);
    final headSize = _uint(place + 4);
    final operation = switch (type) {
      81 => _uint(at + 68),
      80 || 114 => metafileCopy,
      _ => _uint(at + 40),
    };
    if (headSize == 0) {
      surface.blank(area, operation);
      return;
    }
    final head = at + _uint(place);
    final pixels = at + _uint(place + 8);
    final data = BytesBuilder(copy: false)
      ..add(Uint8List.sublistView(bytes, head, math.min(head + headSize, end)))
      ..add(
        Uint8List.sublistView(
          bytes,
          pixels,
          math.min(pixels + _uint(place + 12), end),
        ),
      );
    surface.bitmap(data.takeBytes(), from, area, operation, upwards: direct);
  }
}

enum _Lines { area, line, curve, lineOn, curveOn, lines, areas }

const Map<int, _Lines> _longKinds = {
  2: _Lines.curve,
  3: _Lines.area,
  4: _Lines.line,
  5: _Lines.curveOn,
  6: _Lines.lineOn,
  7: _Lines.lines,
  8: _Lines.areas,
};

const List<_Lines> _shortKinds = [
  _Lines.curve,
  _Lines.area,
  _Lines.line,
  _Lines.curveOn,
  _Lines.lineOn,
  _Lines.lines,
  _Lines.areas,
];

const int _firstShort = 85;
const int _lastShort = 91;
const int _frameAt = 24;
const int _deviceAt = 72;
const int _end = 14;
const int _opaque = 2;
const int _winding = 2;
const int _noOperation = 11;
const int _isotropic = 7;
const int _stock = 0x80000000;
const int _realPen = 0x10000;
const int _regionHead = 32;
const int _mostRects = 10000;
const int _fillBox = 2;
const int _clipBox = 4;
const int _glyphs = 0x10;
const int _pairs = 0x2000;
const int _fontNameAt = 28;
const int _fontNameLength = 32;
const int _boldWeight = 600;
