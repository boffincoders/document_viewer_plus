import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

final RegExp _number = RegExp(r'[-+]?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?');

/// The numbers in [text], whatever separates them.
List<double> svgNumbers(String text) => [
  for (final match in _number.allMatches(text))
    ?double.tryParse(match.group(0)!),
];

/// The outline described by the path data [data]. Drawing stops at the
/// first command that cannot be read.
///
/// ```dart
/// final path = svgPath('M0 0 L10 0 L10 10 Z');
/// ```
Path svgPath(String data) {
  final path = Path();
  final reader = _PathReader(data);
  var current = Offset.zero;
  var start = Offset.zero;
  // The last control point, for the smooth curve commands.
  Offset? cubic;
  Offset? quadratic;
  String? command;
  while (true) {
    final next = reader.command();
    if (next != null) {
      command = next;
    } else if (command == null || !reader.hasNumber) {
      return path;
    }
    final letter = command;
    final upper = letter.toUpperCase();
    if (upper == 'Z') {
      path.close();
      current = start;
      cubic = quadratic = null;
      command = null;
      continue;
    }
    final count = _argumentCounts[upper];
    if (count == null) {
      return path;
    }
    final n = reader.arguments(count, arc: upper == 'A');
    if (n == null) {
      return path;
    }
    final origin = letter == upper ? Offset.zero : current;
    Offset at(int i) => origin + Offset(n[i], n[i + 1]);
    Offset? nextCubic;
    Offset? nextQuadratic;
    switch (upper) {
      case 'M':
        current = start = at(0);
        path.moveTo(current.dx, current.dy);
        // Further pairs after a move are lines.
        command = letter == 'M' ? 'L' : 'l';
      case 'L' || 'H' || 'V':
        current = switch (upper) {
          'H' => Offset(origin.dx + n[0], current.dy),
          'V' => Offset(current.dx, origin.dy + n[0]),
          _ => at(0),
        };
        path.lineTo(current.dx, current.dy);
      case 'C' || 'S':
        final smooth = upper == 'S';
        final a = smooth
            ? (cubic == null ? current : current * 2 - cubic)
            : at(0);
        final b = at(smooth ? 0 : 2);
        current = at(smooth ? 2 : 4);
        nextCubic = b;
        path.cubicTo(a.dx, a.dy, b.dx, b.dy, current.dx, current.dy);
      case 'Q' || 'T':
        final smooth = upper == 'T';
        final a = smooth
            ? (quadratic == null ? current : current * 2 - quadratic)
            : at(0);
        current = at(smooth ? 0 : 2);
        nextQuadratic = a;
        path.quadraticBezierTo(a.dx, a.dy, current.dx, current.dy);
      case 'A':
        current = at(5);
        path.arcToPoint(
          current,
          radius: Radius.elliptical(n[0].abs(), n[1].abs()),
          rotation: n[2],
          largeArc: n[3] != 0,
          clockwise: n[4] != 0,
        );
    }
    cubic = nextCubic;
    quadratic = nextQuadratic;
  }
}

const Map<String, int> _argumentCounts = {
  'M': 2,
  'L': 2,
  'H': 1,
  'V': 1,
  'C': 6,
  'S': 4,
  'Q': 4,
  'T': 2,
  'A': 7,
};

final class _PathReader {
  _PathReader(this.data);

  final String data;
  int _at = 0;

  void _skip() {
    while (_at < data.length && ' ,\t\r\n'.contains(data[_at])) {
      _at++;
    }
  }

  /// The command letter here, or null.
  String? command() {
    _skip();
    if (_at < data.length && RegExp('[A-Za-z]').hasMatch(data[_at])) {
      return data[_at++];
    }
    return null;
  }

  bool get hasNumber {
    _skip();
    return _number.matchAsPrefix(data, _at) != null;
  }

  /// The next [count] numbers, or null when there are fewer. The two flags
  /// of an [arc] are single digits that may have nothing between them.
  List<double>? arguments(int count, {required bool arc}) {
    final values = <double>[];
    while (values.length < count) {
      _skip();
      if (arc && (values.length == 3 || values.length == 4)) {
        if (_at >= data.length || !'01'.contains(data[_at])) {
          return null;
        }
        values.add(data[_at++] == '1' ? 1 : 0);
        continue;
      }
      final match = _number.matchAsPrefix(data, _at);
      final value = double.tryParse(match?.group(0) ?? '');
      if (value == null) {
        return null;
      }
      values.add(value);
      _at = match!.end;
    }
    return values;
  }
}

/// The matrix of a `transform` attribute, or null for none.
Float64List? svgTransform(String? text) {
  if (text == null || text.trim().isEmpty) {
    return null;
  }
  // Column vectors (a, b, c, d, e, f), combined left to right.
  var m = const [1.0, 0.0, 0.0, 1.0, 0.0, 0.0];
  void apply(List<double> n) {
    m = [
      m[0] * n[0] + m[2] * n[1],
      m[1] * n[0] + m[3] * n[1],
      m[0] * n[2] + m[2] * n[3],
      m[1] * n[2] + m[3] * n[3],
      m[0] * n[4] + m[2] * n[5] + m[4],
      m[1] * n[4] + m[3] * n[5] + m[5],
    ];
  }

  for (final match in RegExp(r'(\w+)\s*\(([^)]*)\)').allMatches(text)) {
    final n = svgNumbers(match.group(2)!);
    double at(int i, [double fallback = 0]) => i < n.length ? n[i] : fallback;
    switch (match.group(1)) {
      case 'matrix' when n.length == 6:
        apply(n);
      case 'translate':
        apply([1, 0, 0, 1, at(0), at(1)]);
      case 'scale':
        apply([at(0, 1), 0, 0, at(1, at(0, 1)), 0, 0]);
      case 'rotate':
        final angle = at(0) * math.pi / 180;
        final (sin, cos) = (math.sin(angle), math.cos(angle));
        apply([1, 0, 0, 1, at(1), at(2)]);
        apply([cos, sin, -sin, cos, 0, 0]);
        apply([1, 0, 0, 1, -at(1), -at(2)]);
      case 'skewX':
        apply([1, 0, math.tan(at(0) * math.pi / 180), 1, 0, 0]);
      case 'skewY':
        apply([1, math.tan(at(0) * math.pi / 180), 0, 1, 0, 0]);
    }
  }
  return Float64List.fromList([
    m[0], m[1], 0, 0, //
    m[2], m[3], 0, 0, //
    0, 0, 1, 0, //
    m[4], m[5], 0, 1,
  ]);
}

/// [path] broken into dashes: [pattern] gives the lengths of the dashes and
/// of the gaps between them, in turn.
Path dashedPath(Path path, List<double> pattern) {
  if (pattern.isEmpty ||
      pattern.any((length) => length < 0) ||
      pattern.every((length) => length == 0)) {
    return path;
  }
  // Very short dashes on a long line would cost far more than they show.
  final total = pattern.fold<double>(0, (sum, length) => sum + length);
  final result = Path();
  for (final metric in path.computeMetrics()) {
    if (metric.length / total > _maxDashes) {
      result.addPath(metric.extractPath(0, metric.length), Offset.zero);
      continue;
    }
    var distance = 0.0;
    var index = 0;
    while (distance < metric.length) {
      final length = pattern[index % pattern.length];
      if (index.isEven) {
        result.addPath(
          metric.extractPath(distance, distance + length),
          Offset.zero,
        );
      }
      distance += length;
      index++;
    }
  }
  return result;
}

const int _maxDashes = 2000;

/// The color [value] names: `#rgb`, `#rrggbb`, `rgb()`, `rgba()` or a basic
/// color name. Null for `none` and anything else.
Color? svgColor(String value) {
  final text = value.trim().toLowerCase();
  if (text.startsWith('#')) {
    var hex = text.substring(1);
    if (hex.length == 3) {
      hex = [for (final digit in hex.split('')) '$digit$digit'].join();
    }
    final number = hex.length == 6 ? int.tryParse(hex, radix: 16) : null;
    return number == null ? null : Color(0xFF000000 | number);
  }
  if (text.startsWith('rgb')) {
    final n = svgNumbers(text);
    return n.length < 3
        ? null
        : Color.fromRGBO(
            n[0].round(),
            n[1].round(),
            n[2].round(),
            n.length > 3 ? n[3].clamp(0, 1) : 1,
          );
  }
  return _names[text];
}

const Map<String, Color> _names = {
  'black': Color(0xFF000000),
  'white': Color(0xFFFFFFFF),
  'red': Color(0xFFFF0000),
  'green': Color(0xFF008000),
  'lime': Color(0xFF00FF00),
  'blue': Color(0xFF0000FF),
  'navy': Color(0xFF000080),
  'yellow': Color(0xFFFFFF00),
  'orange': Color(0xFFFFA500),
  'purple': Color(0xFF800080),
  'teal': Color(0xFF008080),
  'gray': Color(0xFF808080),
  'grey': Color(0xFF808080),
  'silver': Color(0xFFC0C0C0),
  'maroon': Color(0xFF800000),
  'olive': Color(0xFF808000),
  'aqua': Color(0xFF00FFFF),
  'cyan': Color(0xFF00FFFF),
  'magenta': Color(0xFFFF00FF),
  'fuchsia': Color(0xFFFF00FF),
  'pink': Color(0xFFFFC0CB),
  'brown': Color(0xFFA52A2A),
};
