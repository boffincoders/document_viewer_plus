import 'dart:typed_data';
import 'dart:ui';

import 'package:document_viewer_plus/src/rendering/drawing/metafile_picture.dart';
import 'package:document_viewer_plus/src/rendering/drawing/metafile_surface.dart';
import 'package:document_viewer_plus/src/rendering/office/bitmap_file.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers.dart';

const int _red = 0x0000FF; // Blue, green, red from the highest byte.
const int _green = 0x00FF00;
const int _blue = 0xFF0000;

const Color _isRed = Color(0xFFFF0000);
const Color _isGreen = Color(0xFF00FF00);
const Color _isBlue = Color(0xFF0000FF);
const Color _isBlack = Color(0xFF000000);
const Color _isWhite = Color(0xFFFFFFFF);
const Color _isEmpty = Color(0x00000000);

/// Little-endian numbers: 16 bits each, or 32 for those in [long].
Uint8List _shorts(List<int> values) {
  final data = ByteData(values.length * 2);
  for (final (i, value) in values.indexed) {
    data.setInt16(i * 2, value.toSigned(16), Endian.little);
  }
  return data.buffer.asUint8List();
}

Uint8List _ints(List<int> values) {
  final data = ByteData(values.length * 4);
  for (final (i, value) in values.indexed) {
    data.setInt32(i * 4, value.toSigned(32), Endian.little);
  }
  return data.buffer.asUint8List();
}

Uint8List _floats(List<double> values) {
  final data = ByteData(values.length * 4);
  for (final (i, value) in values.indexed) {
    data.setFloat32(i * 4, value, Endian.little);
  }
  return data.buffer.asUint8List();
}

Uint8List _join(List<List<int>> parts) =>
    Uint8List.fromList([for (final part in parts) ...part]);

/// A bitmap of 24-bit [pixels] in rows from the top, as blue, green, red.
Uint8List _dib(int width, int height, List<int> pixels) {
  final stride = (width * 3 + 3) ~/ 4 * 4;
  final rows = Uint8List(stride * height);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final value = pixels[y * width + x];
      final at = (height - 1 - y) * stride + x * 3;
      rows[at] = value >> 16 & 0xFF;
      rows[at + 1] = value >> 8 & 0xFF;
      rows[at + 2] = value & 0xFF;
    }
  }
  return _join([
    _ints([40, width, height]),
    _shorts([1, 24]),
    _ints([0, rows.length, 0, 0, 0, 0]),
    rows,
  ]);
}

// WMF -------------------------------------------------------------------------

Uint8List _w(int type, List<int> values, [List<int> more = const []]) => _join([
  _ints([3 + values.length + more.length ~/ 2]),
  _shorts([type, ...values]),
  more,
]);

List<int> _color(int value) => [value & 0xFFFF, value >> 16];

/// A picture of 100 by 100 units.
Uint8List _wmf(List<Uint8List> records) => _join([
  _shorts([1, 9, 0x300, 0, 0, 9, 0, 0, 0]),
  _w(0x020B, [0, 0]),
  _w(0x020C, [100, 100]),
  ...records,
  _w(0, []),
]);

Uint8List _wBrush(int color, {int style = 0}) =>
    _w(0x02FC, [style, ..._color(color), 0]);
Uint8List _wPen(int color, {int width = 1, int style = 0}) =>
    _w(0x02FA, [style, width, 0, ..._color(color)]);
Uint8List _wSelect(int index) => _w(0x012D, [index]);

/// A pen that draws nothing, then a brush, both chosen.
List<Uint8List> _wFill(int color) => [
  _wPen(0, style: 5),
  _wBrush(color),
  _wSelect(0),
  _wSelect(1),
];

// EMF -------------------------------------------------------------------------

Uint8List _e(int type, List<int> values, [List<int> more = const []]) => _join([
  _ints([type, 8 + values.length * 4 + more.length, ...values]),
  more,
]);

/// A picture of 100 by 100 pixels.
Uint8List _emf(List<Uint8List> records) => _join([
  _ints([1, 88, 0, 0, 99, 99, 0, 0, 2500, 2500, 0x464D4520, 0x10000]),
  _ints([0, 0, 0, 0, 0, 0, 1280, 1024, 320, 256]),
  ...records,
  _e(14, [0, 16, 20]),
]);

Uint8List _eSelect(int handle) => _e(37, [handle]);
const int _noPen = 0x80000008;

List<Uint8List> _eFill(int color) => [
  _eSelect(_noPen),
  _e(39, [1, 0, color, 0]),
  _eSelect(1),
];

/// Where a square of 40 stands, for the bounds of shapes.
const List<int> _square = [10, 10, 50, 50];

Uint8List _ePoints(int type, List<int> values) =>
    _e(type, [0, 0, 0, 0, values.length ~/ 2], _shorts(values));

Uint8List _eText(
  String text,
  int x,
  int y, {
  int options = 0,
  int advance = 0,
  List<int> box = const [0, 0, 0, 0],
}) {
  final letters = _shorts([...text.codeUnits, if (text.length.isOdd) 0]);
  return _e(
    84,
    [
      ...[0, 0, 0, 0, 1, 0, 0, x, y, text.length, 76, options, ...box],
      if (advance == 0) 0 else 76 + letters.length,
    ],
    _join([
      letters,
      if (advance != 0) _ints(List.filled(text.length, advance)),
    ]),
  );
}

// -----------------------------------------------------------------------------

/// Draws [bytes] at 100 by 100 pixels and gives the color of any of them.
Future<Color Function(int x, int y)> _drawn(Uint8List bytes) async {
  final picture = MetafilePicture.parse(bytes)!;
  await picture.decode();
  final image = await picture.toImage(100, 100);
  final data = (await image.toByteData())!;
  image.dispose();
  picture.dispose();
  return (int x, int y) {
    final at = (y * 100 + x) * 4;
    return Color.fromARGB(
      data.getUint8(at + 3),
      data.getUint8(at),
      data.getUint8(at + 1),
      data.getUint8(at + 2),
    );
  };
}

/// How many pixels in a part of the picture are drawn.
int _inked(
  Color Function(int x, int y) color, {
  int left = 0,
  int top = 0,
  int right = 100,
  int bottom = 100,
}) {
  var count = 0;
  for (var y = top; y < bottom; y++) {
    for (var x = left; x < right; x++) {
      if (color(x, y).a > 0) {
        count++;
      }
    }
  }
  return count;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('WMF and EMF pictures are told from others', () {
    expect(looksLikeMetafile(fixtureBytes('table.wmf')), isTrue);
    expect(looksLikeMetafile(fixtureBytes('chart.emf')), isTrue);
    expect(looksLikeMetafile(fixtureBytes('sample.pdf')), isFalse);
    expect(looksLikeMetafile(Uint8List(200)), isFalse);
    expect(looksLikeMetafile(Uint8List(4)), isFalse);
    expect(MetafilePicture.parse(fixtureBytes('sample.pdf')), isNull);
    expect(MetafilePicture.parse(_wmf([])), isNull);
  });

  test('a WMF header gives the size when the drawing has none', () async {
    final color = await _drawn(
      _join([
        _ints([0x9AC6CDD7]),
        _shorts([0, 0, 0, 50, 50, 96, 0, 0, 0]),
        _shorts([1, 9, 0x300, 0, 0, 9, 0, 0, 0]),
        ..._wFill(_red),
        _w(0x041B, [25, 25, 0, 0]),
      ]),
    );
    expect(color(20, 20), _isRed);
    expect(color(80, 80), _isEmpty);
    // Without either, there is nothing to go by.
    expect(
      MetafilePicture.parse(
        _join([
          _shorts([1, 9, 0x300, 0, 0, 9, 0, 0, 0]),
          _w(0x041B, [25, 25, 0, 0]),
        ]),
      ),
      isNull,
    );
  });

  group('WMF', () {
    test('shapes are filled and outlined', () async {
      final color = await _drawn(
        _wmf([
          _wPen(_blue, width: 4),
          _wBrush(_red),
          _wSelect(0),
          _wSelect(1),
          _w(0x041B, [40, 40, 10, 10]), // rectangle
          _w(0x0418, [40, 90, 10, 60]), // ellipse
          _w(0x061C, [20, 20, 90, 40, 60, 10]), // rounded rectangle
          _w(0x0324, [3, 60, 90, 90, 90, 75, 60]), // polygon
        ]),
      );
      expect(color(25, 25), _isRed);
      expect(color(10, 25), _isBlue);
      expect(color(75, 25), _isRed);
      expect(color(61, 11), _isEmpty);
      expect(color(25, 75), _isRed);
      expect(color(10, 60), _isEmpty);
      expect(color(75, 80), _isRed);
    });

    test('lines, parts of ellipses and groups of areas are drawn', () async {
      final color = await _drawn(
        _wmf([
          ..._wFill(_green),
          _w(0x081A, [0, 20, 20, 40, 40, 40, 0, 0]), // pie: the top right
          _w(0x0830, [0, 80, 40, 80, 40, 100, 0, 60]), // chord: right half
          _w(0x0538, [2, 3, 3, 0, 60, 20, 60, 0, 80, 40, 60, 60, 60, 40, 80]),
          _wPen(_red, width: 3),
          _wSelect(2),
          _w(0x0325, [2, 0, 90, 99, 90]), // line
          _w(0x0214, [95, 0]),
          _w(0x0213, [95, 99]),
          _w(0x0817, [60, 75, 90, 75, 95, 95, 55, 55]), // arc
        ]),
      );
      expect(color(27, 12), _isGreen);
      expect(color(12, 27), _isEmpty);
      expect(color(2, 62), _isGreen);
      expect(color(42, 62), _isGreen);
      expect(color(50, 90), _isRed);
      expect(color(50, 95), _isRed);
    });

    test('settings are saved, restored and chosen again', () async {
      final color = await _drawn(
        _wmf([
          ..._wFill(_red),
          _w(0x001E, []), // save
          _wBrush(_green),
          _wSelect(2),
          _w(0x041B, [20, 20, 0, 0]),
          _w(0x0127, [-1]), // restore
          _w(0x041B, [40, 20, 20, 0]),
          _w(0x01F0, [2]), // delete, so the next object takes its place
          _wBrush(_blue),
          _wSelect(2),
          _w(0x041B, [60, 20, 40, 0]),
          _w(0x0104, [11]), // no drawing at all
          _w(0x041B, [80, 20, 60, 0]),
          _w(0x0104, [13]),
          _w(0x012D, [99]), // no such object
          _w(0x020F, [-80, -80]), // the window moves
          _w(0x041B, [10, 10, 0, 0]),
        ]),
      );
      expect(color(10, 10), _isGreen);
      expect(color(10, 30), _isRed);
      expect(color(10, 50), _isBlue);
      expect(color(10, 70), _isEmpty);
      expect(color(85, 85), _isBlue);
    });

    test('the window can be scaled', () async {
      final color = await _drawn(
        _wmf([
          ..._wFill(_red),
          _w(0x0410, [2, 1, 2, 1]),
          _w(0x041B, [20, 20, 0, 0]),
        ]),
      );
      expect(color(35, 35), _isRed);
      expect(color(45, 45), _isEmpty);
    });

    test('drawing is cut to its clip', () async {
      final color = await _drawn(
        _wmf([
          ..._wFill(_red),
          _w(0x0416, [50, 50, 0, 0]), // only here
          _w(0x0415, [20, 20, 0, 0]), // but not here
          _w(0x041B, [100, 100, 0, 0]),
          _w(0x012C, [0]), // everywhere again
          _w(0x041B, [100, 100, 80, 80]),
        ]),
      );
      expect(color(10, 10), _isEmpty);
      expect(color(35, 35), _isRed);
      expect(color(60, 60), _isEmpty);
      expect(color(90, 90), _isRed);
    });

    test('areas are filled as their operation says', () async {
      final color = await _drawn(
        _wmf([
          ..._wFill(_red),
          _w(0x061D, [..._color(0x00F00021), 20, 20, 0, 0]),
          _w(0x061D, [..._color(0x00000042), 20, 20, 0, 20]),
          _w(0x061D, [..._color(0x00FF0062), 20, 20, 0, 40]),
          _w(0x061D, [..._color(0x005A0049), 20, 20, 0, 60]),
          // Copies without a picture do the same.
          _w(0x0940, [..._color(0x00000042), 0, 0, 0, 20, 20, 40, 0]),
          _w(0x0B41, [..._color(0x00FF0062), 0, 0, 0, 0, 0, 20, 20, 40, 20]),
        ]),
      );
      expect(color(10, 10), _isRed);
      expect(color(30, 10), _isBlack);
      expect(color(50, 10), _isWhite);
      expect(color(70, 10), _isEmpty);
      expect(color(10, 50), _isBlack);
      expect(color(30, 50), _isWhite);
    });

    test('hatched, empty and patterned brushes are told apart', () async {
      final pattern = _join([
        _ints([40, 8, 1]),
        _shorts([1, 1]),
        _ints([0, 4, 0, 0, 2, 0]),
        _ints([0xFFFFFF, 0xFF0000]), // white and red
        _ints([0]),
      ]);
      final color = await _drawn(
        _wmf([
          ..._wFill(_red),
          _wBrush(_red, style: 1),
          _wBrush(_red, style: 2),
          _w(0x0142, [5, 0], pattern),
          _w(0x01F9, [0]), // of an old kind: the brush stays
          _wSelect(2),
          _w(0x041B, [20, 20, 0, 0]),
          _wSelect(3),
          _w(0x041B, [20, 40, 0, 20]),
          _wSelect(4),
          _w(0x041B, [20, 60, 0, 40]),
          _wSelect(5),
          _w(0x041B, [20, 80, 0, 60]),
        ]),
      );
      expect(color(10, 10), _isEmpty);
      expect(color(30, 10).r, 1);
      expect(color(30, 10).g, closeTo(0.65, 0.02));
      expect(color(50, 10).g, closeTo(0.5, 0.02));
      expect(color(70, 10), color(50, 10));
    });

    test('text stands at its point, on its background', () async {
      Uint8List text(int x, int y, String letters) => _w(0x0521, [
        letters.length,
        for (var i = 0; i < letters.length; i += 2)
          letters.codeUnitAt(i) | letters.codeUnitAt(i + 1) << 8,
        y,
        x,
      ]);
      final color = await _drawn(
        _wmf([
          _w(0x02FB, [
            -10,
            0,
            0,
            0,
            700,
            0x0101,
            1,
            0,
            0,
          ], 'Arial\x00'.codeUnits),
          _wSelect(0),
          _w(0x0209, _color(_red)),
          _w(0x0201, _color(_green)),
          text(0, 0, 'AB'),
          _w(0x0102, [1]), // no background
          _w(0x012E, [2]), // ends at the point
          text(100, 0, 'AB'),
          _w(0x012E, [6 | 24]), // around the point, on the line
          text(50, 60, 'AB'),
          // Stated widths, a filled box, and text cut to it.
          _w(0x012E, [0]),
          _w(0x0A32, [70, 0, 2, 2 | 4, 0, 70, 30, 90, 0x4141, 15, 15]),
          // Numbers of letters instead of letters cannot be read.
          _w(0x0A32, [70, 60, 2, 0x10, 0x4141]),
        ]),
      );
      expect(_inked(color, right: 20, bottom: 10), greaterThan(150));
      expect(_inked(color, left: 25, right: 75, bottom: 20), 0);
      expect(_inked(color, left: 80, bottom: 12), greaterThan(50));
      expect(
        _inked(color, left: 40, right: 60, top: 50, bottom: 64),
        isPositive,
      );
      expect(color(29, 88), _isGreen);
      expect(_inked(color, left: 32, top: 70), 0);
    });

    test('pictures are drawn, masked and joined', () async {
      final picture = _dib(2, 1, [_red, _green]);
      Uint8List stretch(int operation, int x, Uint8List data) =>
          _w(0x0F43, [..._color(operation), 0, 1, 2, 0, 0, 20, 40, 0, x], data);
      final color = await _drawn(
        _wmf([
          ..._wFill(0xFFFFFF),
          _w(0x041B, [20, 100, 0, 40]),
          stretch(0x00CC0020, 0, picture),
          // A mask leaves black where the picture then goes.
          stretch(0x008800C6, 40, _dib(2, 1, [0, 0xFFFFFF])),
          stretch(0x00EE0086, 40, _dib(2, 1, [_blue, 0])),
          _w(0x0940, [
            ..._color(0x00CC0020), 0, 0, 1, 2, 40, 0, //
          ], picture),
          _w(0x0B41, [
            ..._color(0x00CC0020), 1, 1, 0, 1, 20, 20, 40, 40, //
          ], picture),
        ]),
      );
      expect(color(4, 10), _isRed);
      expect(color(35, 10), _isGreen);
      expect(color(44, 10), _isBlue);
      expect(color(75, 10), _isWhite);
      expect(color(0, 40), _isRed);
      expect(color(1, 40), _isGreen);
      expect(color(50, 50), _isGreen);
    });
  });

  group('EMF', () {
    test('shapes, lines and curves are drawn', () async {
      final color = await _drawn(
        _emf([
          ..._eFill(_red),
          _e(43, [0, 0, 20, 20]),
          _e(42, [20, 0, 40, 20]),
          _e(44, [40, 0, 60, 20, 10, 10]),
          _e(46, [60, 0, 80, 20, 70, 20, 70, 0]), // chord
          _e(47, [80, 0, 100, 20, 100, 10, 90, 0]), // pie
          _e(3, [0, 0, 0, 0, 3, 0, 20, 20, 20, 0, 40]), // polygon
          _ePoints(86, [20, 20, 40, 20, 20, 40]),
          _e(8, [0, 0, 0, 0, 1, 3, 3, 40, 20, 60, 20, 40, 40]),
          _e(38, [2, 0, 3, 0, _blue]),
          _eSelect(2),
          _e(4, [0, 0, 0, 0, 2, 0, 50, 99, 50]),
          _e(7, [0, 0, 0, 0, 1, 2, 2, 0, 60, 99, 60]),
          _e(27, [0, 70]),
          _e(54, [40, 70]),
          _e(6, [0, 0, 0, 0, 1, 70, 70]),
          _ePoints(89, [99, 70]),
          _e(27, [0, 80]),
          _ePoints(88, [20, 80, 40, 80, 50, 80]),
          _e(5, [0, 0, 0, 0, 3, 60, 80, 80, 80, 99, 80]),
          _e(2, [0, 0, 0, 0, 4, 0, 90, 30, 90, 60, 90, 99, 90]),
          _e(45, [60, 20, 100, 60, 100, 40, 60, 40]), // arc, above
          _e(15, [5, 95, _green]),
          _ePoints(85, []),
        ]),
      );
      expect(color(10, 10), _isRed);
      expect(color(30, 10), _isRed);
      expect(color(50, 10), _isRed);
      expect(color(41, 0), _isEmpty);
      expect(_inked(color, left: 60, right: 80, bottom: 19), greaterThan(100));
      expect(_inked(color, left: 80, bottom: 19), greaterThan(40));
      expect(color(4, 25), _isRed);
      expect(color(24, 25), _isRed);
      expect(color(44, 25), _isRed);
      for (final y in [50, 60, 70, 80, 90]) {
        expect(color(20, y), _isBlue, reason: 'left of $y');
        expect(color(90, y), _isBlue, reason: 'right of $y');
      }
      expect(color(80, 20), _isBlue);
      expect(color(5, 95), _isGreen);
    });

    test('outlines are made, then filled, drawn or used to clip', () async {
      final color = await _drawn(
        _emf([
          ..._eFill(_red),
          _e(59, []),
          _e(27, [0, 0]),
          _e(54, [40, 0]),
          _ePoints(89, [40, 40]),
          _ePoints(88, [30, 40, 10, 40, 0, 40]),
          _e(61, []),
          _e(60, []),
          _e(62, [0, 0, 0, 0]),
          _e(38, [2, 0, 4, 0, _blue]),
          _eSelect(2),
          _e(59, []),
          _e(43, [50, 10, 90, 40]),
          _e(60, []),
          _e(64, [0, 0, 0, 0]),
          _e(59, []),
          _e(68, []), // given up
          _e(63, [0, 0, 0, 0]),
          _e(59, []),
          _e(42, [0, 50, 40, 90]),
          _e(60, []),
          _e(67, [5]),
          _eSelect(_noPen),
          _e(43, [0, 50, 100, 100]),
        ]),
      );
      expect(color(20, 20), _isRed);
      expect(color(50, 25), _isBlue);
      expect(color(70, 25), _isEmpty);
      expect(color(20, 70), _isRed);
      expect(color(1, 51), _isEmpty);
      expect(color(60, 70), _isEmpty);
    });

    test('clips are cut, joined and dropped', () async {
      Uint8List region(int mode, List<int> box) =>
          _e(75, [48, mode, 32, 1, 1, 16, 0, 0, 0, 0, ...box]);
      final color = await _drawn(
        _emf([
          ..._eFill(_red),
          _e(30, [0, 0, 40, 40]),
          _e(29, [0, 0, 10, 10]),
          region(2, [60, 0, 80, 20]),
          region(4, [70, 0, 80, 20]),
          region(1, [0, 0, 100, 30]),
          _e(43, [0, 0, 100, 100]),
          _e(75, [0, 5]),
          _e(43, [90, 90, 100, 100]),
        ]),
      );
      expect(color(5, 5), _isEmpty);
      expect(color(20, 20), _isRed);
      expect(color(20, 35), _isEmpty);
      expect(color(65, 10), _isRed);
      expect(color(75, 10), _isEmpty);
      expect(color(95, 95), _isRed);
    });

    test('regions and shades are filled', () async {
      List<int> area(List<int> box) => [32, 1, 1, 16, 0, 0, 0, 0, ...box];
      List<int> corner(int x, int y, int red, int blue) => [
        ..._ints([x, y]),
        0, red, 0, 0, 0, blue, 0, 0, //
      ];
      Uint8List shade(int mode, int top) => _e(
        118,
        [0, 0, 0, 0, 2, 1, mode],
        _join([
          corner(0, top, 0xFF, 0),
          corner(100, top + 20, 0, 0xFF),
          _ints([0, 1]),
        ]),
      );
      final color = await _drawn(
        _emf([
          ..._eFill(_red),
          _e(39, [2, 0, _green, 0]),
          _e(71, [
            0,
            0,
            0,
            0,
            48,
            2,
            ...area([0, 0, 20, 20]),
          ]),
          _e(74, [
            0,
            0,
            0,
            0,
            48,
            ...area([20, 0, 40, 20]),
          ]),
          _e(71, [
            0,
            0,
            0,
            0,
            48,
            9,
            ...area([40, 0, 60, 20]),
          ]),
          shade(0, 40),
          shade(1, 70),
          shade(2, 20),
        ]),
      );
      expect(color(10, 10), _isGreen);
      expect(color(30, 10), _isRed);
      expect(color(50, 10), _isEmpty);
      expect(color(50, 30), _isEmpty);
      expect(color(2, 50).r, greaterThan(0.9));
      expect(color(97, 50).b, greaterThan(0.9));
      expect(color(50, 71).r, greaterThan(0.9));
      expect(color(50, 88).b, greaterThan(0.9));
    });

    test('coordinates follow the window, the unit and the world', () async {
      final color = await _drawn(
        _emf([
          ..._eFill(_red),
          _e(17, [8]),
          _e(9, [1000, 1000]),
          _e(11, [100, 100]),
          _e(10, [100, 0]),
          _e(12, [10, 0]),
          _e(43, [0, 0, 200, 200]), // 0 to 20
          _e(32, [1, 2, 1, 2]),
          _e(43, [100, 100, 200, 200]), // 10 to 30, 20 to 40
          _e(31, [1, 2, 1, 2]),
          _e(33, []),
          _e(17, [7]), // the same scale both ways
          _e(9, [100, 50]),
          _e(10, [0, 0]),
          _e(12, [50, 0]),
          _e(11, [50, 50]),
          _e(43, [0, 0, 20, 20]), // half size
          _e(34, [-1]),
          _e(17, [2]), // tenths of a millimeter, up
          _e(10, [0, 0]),
          _e(12, [0, 100]),
          _e(43, [0, 0, 50, 50]), // 20 pixels each
          _e(17, [1]),
          _e(12, [0, 0]),
          _e(35, [], _floats([1, 0, 0, 1, 80, 80])),
          _e(
            36,
            [],
            _join([
              _floats([2, 0, 0, 2, 0, 0]),
              _ints([2]),
            ]),
          ),
          _e(43, [0, 0, 5, 5]), // 80 to 90
          _e(
            36,
            [],
            _join([
              _floats([1, 0, 0, 1, -20, 0]),
              _ints([3]),
            ]),
          ),
          _e(43, [0, 0, 5, 5]), // 60 to 70
          _e(
            36,
            [],
            _join([
              _floats([1, 0, 0, 1, 0, 0]),
              _ints([1]),
            ]),
          ),
          _e(
            36,
            [],
            _join([
              _floats([1, 0, 0, 1, 40, 80]),
              _ints([4]),
            ]),
          ),
          _e(43, [0, 0, 5, 5]),
        ]),
      );
      expect(color(5, 5), _isRed);
      expect(color(25, 25), _isRed);
      expect(color(55, 5), _isRed);
      expect(color(63, 5), _isEmpty);
      expect(color(10, 90), _isRed);
      expect(color(25, 90), _isEmpty);
      expect(color(88, 88), _isRed);
      expect(color(68, 88), _isRed);
      expect(color(43, 83), _isRed);
      expect(color(47, 83), _isEmpty);
    });

    test('pens and brushes of every kind are made', () async {
      Uint8List line(int y) => _e(4, [0, 0, 0, 0, 2, 0, y, 99, y]);
      final color = await _drawn(
        _emf([
          _e(95, [1, 0, 0, 0, 0, 0x10000, 6, 0, _red, 0, 0]),
          _eSelect(1),
          line(10),
          _e(95, [1, 0, 0, 0, 0, 0, 6, 0, _blue, 0, 0]), // one pixel
          _eSelect(1),
          line(30),
          _e(38, [2, 1, 4, 0, _green]), // dashes
          _eSelect(2),
          line(50),
          _e(40, [2]),
          _eSelect(_noPen),
          for (final (i, stock) in [0, 1, 2, 3, 4, 5].indexed) ...[
            _eSelect(0x80000000 | stock),
            _e(43, [i * 10, 60, i * 10 + 10, 70]),
          ],
          _e(94, [3, 0, 32, 0, 0, 0], _dib(2, 1, [_red, _red])),
          _eSelect(3),
          _e(43, [0, 80, 20, 100]),
          _eSelect(0x80000000 | 6), // a white pen
          line(75),
          _eSelect(0x80000000 | 7), // a black one
          line(78),
          _eSelect(0x80000000 | 13), // a font
          _eSelect(0x80000000 | 99),
        ]),
      );
      expect(color(50, 8), _isRed);
      expect(_inked(color, top: 20, bottom: 40), lessThanOrEqualTo(200));
      final dashes = _inked(color, top: 50, bottom: 51);
      expect(dashes, inInclusiveRange(40, 95));
      expect(color(5, 65), _isWhite);
      expect(color(15, 65), const Color(0xFFC0C0C0));
      expect(color(25, 65), const Color(0xFF808080));
      expect(color(35, 65), const Color(0xFF404040));
      expect(color(45, 65), _isBlack);
      expect(color(55, 65), _isEmpty);
      expect(color(10, 90), const Color(0xFFC0C0C0));
    });

    test('text turns, is fitted to its width and moves on', () async {
      Uint8List font(int handle, int height, {int angle = 0}) => _e(82, [
        handle,
        height,
        0,
        angle,
        0,
        700,
        0x010101,
        0,
      ], _shorts([...'Arial'.codeUnits, ...List.filled(27, 0)]));
      final color = await _drawn(
        _emf([
          font(1, -10),
          font(2, -10, angle: 900),
          _e(18, [1]),
          _e(24, [_red]),
          _e(25, [_green]),
          _eSelect(1),
          _eText('AAAA', 0, 0, advance: 20), // twice as wide
          _eSelect(2),
          _eText('AAAA', 0, 90), // up
          _eSelect(1),
          _e(22, [1]), // from where the last ended
          _e(27, [30, 40]),
          _eText('AA', 0, 0, advance: 10),
          _eText('AA', 0, 0, advance: 10),
          _e(22, [8]), // above the point
          _eText('AA', 30, 90, options: 2, box: [30, 76, 90, 95]),
          _e(22, [0]),
          _eText('AA', 60, 60, options: 0x10),
          _e(83, [
            0, 0, 0, 0, 1, 0, 0, 60, 60, 4, 76, 0, 0, 0, 0, 0, 0, //
          ], 'AAAA'.codeUnits),
          _eText('', 0, 0),
        ]),
      );
      expect(_inked(color, left: 60, right: 80, bottom: 12), isPositive);
      expect(_inked(color, right: 12, top: 50, bottom: 90), isPositive);
      expect(
        _inked(color, left: 50, right: 70, top: 40, bottom: 52),
        isPositive,
      );
      expect(_inked(color, left: 60, top: 60, bottom: 72), isPositive);
      expect(color(88, 94), _isGreen);
    });

    test('pictures are drawn from each kind of record', () async {
      final data = _dib(2, 1, [_red, _green]);
      final size = data.length - 40;
      final color = await _drawn(
        _emf([
          _e(80, [
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            2,
            1,
            76,
            40,
            116,
            size,
            0,
            0,
            1,
          ], data),
          _e(81, [
            0, 0, 0, 0, 0, 10, 0, 0, 2, 1, 80, 40, 120, size, 0, //
            0x00CC0020, 40, 20,
          ], data),
          _e(77, [
            0, 0, 0, 0, 40, 10, 40, 20, 0x00CC0020, 0, 0, //
            0, 0, 0, 0, 0, 0, 0, 0, 108, 40, 148, size, 2, 1,
          ], data),
          _e(76, [
            0, 0, 0, 0, 0, 50, 2, 1, 0x00CC0020, 0, 0, //
            0, 0, 0, 0, 0, 0, 0, 0, 100, 40, 140, size,
          ], data),
          // Without a picture the area is filled.
          _e(76, [
            0, 0, 0, 0, 50, 50, 20, 20, 0x00000042, 0, 0, //
            0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
          ]),
        ]),
      );
      expect(color(0, 0), _isRed);
      expect(color(1, 0), _isGreen);
      expect(color(4, 20), _isRed);
      expect(color(36, 20), _isGreen);
      expect(color(44, 20), _isRed);
      expect(color(76, 20), _isGreen);
      expect(color(0, 50), _isRed);
      expect(color(60, 60), _isBlack);
    });

    test('the bounds give the size when the frame is empty', () async {
      final bytes = _emf([..._eFill(_red), _e(43, _square)]);
      ByteData.sublistView(bytes)
        ..setInt32(32, 0, Endian.little)
        ..setInt32(36, 0, Endian.little);
      final color = await _drawn(bytes);
      expect(color(30, 30), _isRed);
      expect(color(60, 60), _isEmpty);
      ByteData.sublistView(bytes)
        ..setInt32(16, -5, Endian.little)
        ..setInt32(20, -5, Endian.little);
      expect(MetafilePicture.parse(bytes), isNull);
    });
  });

  test('what comes before damage is kept', () async {
    for (final name in ['table.wmf', 'chart.emf']) {
      final whole = fixtureBytes(name);
      for (var length = 0; length < whole.length; length += 7) {
        final picture = MetafilePicture.parse(
          Uint8List.sublistView(whole, 0, length),
        );
        await picture?.decode();
        picture?.dispose();
      }
      final half = MetafilePicture.parse(
        Uint8List.sublistView(whole, 0, whole.length * 3 ~/ 4),
      );
      expect(half, isNotNull, reason: name);
      half!.dispose();
    }
  });

  test('any changed byte leaves a picture or none', () async {
    for (final name in ['table.wmf', 'chart.emf']) {
      final whole = fixtureBytes(name);
      for (var i = 0; i < whole.length; i += 3) {
        final copy = Uint8List.fromList(whole)..[i] = 0xFF;
        final picture = MetafilePicture.parse(copy);
        if (picture != null) {
          await picture.decode();
          (await picture.toImage(20, 20)).dispose();
          picture.dispose();
        }
      }
    }
  });

  test('a drawing stops growing at its limits', () {
    final surface = MetafileSurface();
    for (var i = 0; i < 6000; i++) {
      surface.clipTo(Path()..addRect(const Rect.fromLTWH(0, 0, 9, 9)));
      surface.clipOut(Path()..addRect(const Rect.fromLTWH(0, 0, 1, 1)));
    }
    final large = _dib(1, 1, [0]);
    ByteData.sublistView(large)
      ..setInt32(4, 5000, Endian.little)
      ..setInt32(8, 5000, Endian.little);
    for (var i = 0; i < 10; i++) {
      surface.bitmap(
        large,
        Rect.zero,
        const Rect.fromLTWH(0, 0, 9, 9),
        metafileCopy,
      );
    }
    expect(surface.bitmaps, hasLength(4));
    surface.dispose();
  });

  test('a picture draws nothing once it is disposed', () async {
    final picture = MetafilePicture.parse(fixtureBytes('chart.emf'))!;
    expect(picture.needsDecoding, isTrue);
    final decoding = picture.decode();
    picture
      ..dispose()
      ..dispose();
    await decoding;
    final image = await picture.toImage(4, 4);
    final data = await image.toByteData();
    expect(data!.buffer.asUint8List(), everyElement(0));
    image.dispose();
  });

  test('bitmaps get the header of a file', () {
    final file = bitmapFile(_dib(2, 1, [_red, _green]));
    expect(String.fromCharCodes(file.take(2)), 'BM');
    expect(ByteData.sublistView(file).getUint32(10, Endian.little), 54);

    // The oldest header has short sizes and three bytes a color.
    final old = _join([
      _ints([12]),
      _shorts([3, 2, 1, 8]),
      Uint8List(768 + 8),
    ]);
    expect(bitmapSize(old), (width: 3, height: 2));
    expect(bitmapPixelsAt(old), 12 + 768);
    expect(bitmapPicture(old).length, old.length + 14);

    // Masks stand between the header and the pixels.
    final masked = _dib(1, 1, [0]);
    ByteData.sublistView(masked)
      ..setUint16(14, 16, Endian.little)
      ..setUint32(16, 3, Endian.little);
    expect(bitmapPixelsAt(masked), 52);

    // A PNG picture may stand in place of the pixels.
    final holder = _join([
      _dib(1, 1, [0]).sublist(0, 40),
      fakePng,
    ]);
    ByteData.sublistView(holder)
      ..setUint16(14, 0, Endian.little)
      ..setUint32(16, 5, Endian.little)
      ..setUint32(32, 0, Endian.little);
    ByteData.sublistView(holder).setUint16(14, 24, Endian.little);
    expect(bitmapPicture(holder), fakePng);
  });
}
