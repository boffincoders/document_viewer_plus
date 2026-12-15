import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/painting.dart'
    show FontWeight, TextDirection, TextPainter, TextSpan, TextStyle;

import '../ooxml/xml_tree.dart';
import 'svg_path.dart';

/// How far into a picture's bytes to look for the `<svg` element.
const int _svgSearchWindow = 2048;

/// The size of an SVG picture that states none.
const Size _defaultSvgSize = Size(300, 150);

/// The deepest nesting of `use` elements followed.
const int _maxUseDepth = 8;

/// Whether [bytes] look like an SVG picture. Some programs store one under
/// a `.png` name, so the contents decide.
bool looksLikeSvg(Uint8List bytes) {
  final window = bytes.length < _svgSearchWindow
      ? bytes
      : Uint8List.sublistView(bytes, 0, _svgSearchWindow);
  return latin1.decode(window).contains('<svg');
}

/// A still SVG picture: basic shapes, paths, text, groups, transforms and
/// gradients. Filters, masks, style sheets and scripts are ignored, and
/// nothing is ever loaded from outside the picture.
final class SvgPicture {
  SvgPicture._(this._root, this._viewBox, this._ids);

  /// Reads [bytes], or returns null when they hold no SVG element.
  ///
  /// ```dart
  /// final picture = SvgPicture.parse(bytes);
  /// picture?.paint(canvas, const Rect.fromLTWH(0, 0, 200, 100));
  /// ```
  static SvgPicture? parse(Uint8List bytes) {
    final root = parseXmlTree(utf8.decode(bytes, allowMalformed: true));
    if (root == null || root.name != 'svg') {
      return null;
    }
    final box = svgNumbers(root['viewBox'] ?? '');
    final size = Size(
      _length(root['width'], _defaultSvgSize.width),
      _length(root['height'], _defaultSvgSize.height),
    );
    final ids = <String, XmlNode>{};
    void index(XmlNode node) {
      final id = node['id'];
      if (id != null) {
        ids.putIfAbsent(id, () => node);
      }
      node.children.forEach(index);
    }

    index(root);
    return SvgPicture._(
      root,
      box.length == 4 && box[2] > 0 && box[3] > 0
          ? Rect.fromLTWH(box[0], box[1], box[2], box[3])
          : Offset.zero & size,
      ids,
    );
  }

  final XmlNode _root;
  final Rect _viewBox;
  final Map<String, XmlNode> _ids;

  /// The picture's own size.
  Size get size => _viewBox.size;

  /// Draws the picture stretched over [rect].
  void paint(Canvas canvas, Rect rect) {
    if (rect.isEmpty || _viewBox.isEmpty) {
      return;
    }
    canvas
      ..save()
      ..clipRect(rect)
      ..translate(rect.left, rect.top)
      ..scale(rect.width / _viewBox.width, rect.height / _viewBox.height)
      ..translate(-_viewBox.left, -_viewBox.top);
    final style = const _SvgStyle().of(_root);
    for (final node in _root.children) {
      _draw(canvas, node, style, 0);
    }
    canvas.restore();
  }

  void _draw(Canvas canvas, XmlNode node, _SvgStyle inherited, int uses) {
    if (_hidden.contains(node.name)) {
      return;
    }
    final style = inherited.of(node);
    if (!style.visible) {
      return;
    }
    final transform = svgTransform(node['transform']);
    canvas.save();
    if (transform != null) {
      canvas.transform(transform);
    }
    switch (node.name) {
      case 'use' when uses < _maxUseDepth:
        final target = _ids[_reference(node['href'])];
        if (target != null) {
          canvas.translate(_length(node['x'], 0), _length(node['y'], 0));
          _draw(canvas, target, style, uses + 1);
        }
      case 'text':
        _text(canvas, node, style);
      default:
        final path = _path(node);
        if (path != null) {
          _shape(canvas, path, style);
        }
        for (final child in node.children) {
          _draw(canvas, child, style, uses);
        }
    }
    canvas.restore();
  }

  void _shape(Canvas canvas, Path path, _SvgStyle style) {
    final fill = _paint(style.fill, style.fillOpacity, path.getBounds());
    if (fill != null) {
      canvas.drawPath(
        path..fillType = style.evenOdd ? PathFillType.evenOdd : path.fillType,
        fill,
      );
    }
    final stroke = _paint(style.stroke, style.strokeOpacity, path.getBounds());
    if (stroke != null && style.strokeWidth > 0) {
      canvas.drawPath(
        style.dashes.isEmpty ? path : dashedPath(path, style.dashes),
        stroke
          ..style = PaintingStyle.stroke
          ..strokeWidth = style.strokeWidth
          ..strokeCap = style.cap
          ..strokeJoin = style.join,
      );
    }
  }

  Paint? _paint(String value, double opacity, Rect bounds) {
    if (value.startsWith('url(')) {
      final gradient = _ids[_reference(value.substring(4))];
      return gradient == null ? null : _gradient(gradient, opacity, bounds);
    }
    final color = svgColor(value);
    return color == null
        ? null
        : (Paint()..color = color.withValues(alpha: color.a * opacity));
  }

  Paint? _gradient(XmlNode node, double opacity, Rect bounds) {
    final stopsFrom = node.children.any((child) => child.name == 'stop')
        ? node
        : _ids[_reference(node['href'])] ?? node;
    final colors = <Color>[];
    final stops = <double>[];
    for (final stop in stopsFrom.all('stop')) {
      final style = _declarations(stop['style']);
      final color = svgColor(
        style['stop-color'] ?? stop['stop-color'] ?? 'black',
      );
      final alpha = double.tryParse(
        style['stop-opacity'] ?? stop['stop-opacity'] ?? '1',
      );
      if (color != null) {
        colors.add(color.withValues(alpha: color.a * (alpha ?? 1) * opacity));
        stops.add(_share(stop['offset'], 0).clamp(0, 1));
      }
    }
    if (colors.isEmpty) {
      return null;
    }
    if (colors.length == 1) {
      return Paint()..color = colors.single;
    }
    final absolute = node['gradientUnits'] == 'userSpaceOnUse';
    Offset point(String? x, String? y, double fallbackX, double fallbackY) {
      final dx = _share(x, fallbackX);
      final dy = _share(y, fallbackY);
      return absolute
          ? Offset(dx, dy)
          : bounds.topLeft + Offset(dx * bounds.width, dy * bounds.height);
    }

    final matrix = svgTransform(node['gradientTransform']);
    if (node.name == 'radialGradient') {
      final radius = _share(node['r'], 0.5);
      return Paint()
        ..shader = Gradient.radial(
          point(node['cx'], node['cy'], 0.5, 0.5),
          absolute
              ? radius
              : radius * math.max(bounds.width, bounds.height).toDouble(),
          colors,
          stops,
          TileMode.clamp,
          matrix,
        );
    }
    return Paint()
      ..shader = Gradient.linear(
        point(node['x1'], node['y1'], 0, 0),
        point(node['x2'], node['y2'], 1, 0),
        colors,
        stops,
        TileMode.clamp,
        matrix,
      );
  }

  void _text(Canvas canvas, XmlNode node, _SvgStyle style) {
    var x = _length(node['x'], 0);
    final y = _length(node['y'], 0);
    void draw(String raw, _SvgStyle style, double x, double y) {
      final text = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
      final color = svgColor(style.fill);
      if (text.isEmpty || color == null) {
        return;
      }
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            fontSize: style.fontSize,
            fontWeight: style.bold ? FontWeight.w700 : FontWeight.w400,
            color: color.withValues(alpha: color.a * style.fillOpacity),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final left = switch (style.anchor) {
        'middle' => x - painter.width / 2,
        'end' => x - painter.width,
        _ => x,
      };
      final baseline = painter.computeDistanceToActualBaseline(
        TextBaseline.alphabetic,
      );
      painter
        ..paint(canvas, Offset(left, y - baseline))
        ..dispose();
    }

    draw(node.text, style, x, y);
    var line = y;
    for (final span in node.all('tspan')) {
      x = _length(span['x'], x);
      line = _length(span['y'], line) + _length(span['dy'], 0);
      draw(span.text, style.of(span), x, line);
    }
  }
}

/// Elements that are never drawn where they stand.
const Set<String> _hidden = {
  'defs',
  'symbol',
  'clipPath',
  'mask',
  'marker',
  'pattern',
  'linearGradient',
  'radialGradient',
  'style',
  'script',
  'title',
  'desc',
  'metadata',
  'foreignObject',
};

Path? _path(XmlNode node) {
  double at(String name) => _length(node[name], 0);
  switch (node.name) {
    case 'rect':
      final rect = Rect.fromLTWH(at('x'), at('y'), at('width'), at('height'));
      final rx = _length(node['rx'] ?? node['ry'], 0);
      final ry = _length(node['ry'] ?? node['rx'], 0);
      return Path()..addRRect(RRect.fromRectXY(rect, rx, ry));
    case 'circle':
      return Path()..addOval(
        Rect.fromCircle(center: Offset(at('cx'), at('cy')), radius: at('r')),
      );
    case 'ellipse':
      return Path()..addOval(
        Rect.fromCenter(
          center: Offset(at('cx'), at('cy')),
          width: at('rx') * 2,
          height: at('ry') * 2,
        ),
      );
    case 'line':
      return Path()
        ..moveTo(at('x1'), at('y1'))
        ..lineTo(at('x2'), at('y2'));
    case 'polyline' || 'polygon':
      final numbers = svgNumbers(node['points'] ?? '');
      return Path()..addPolygon([
        for (var i = 0; i + 1 < numbers.length; i += 2)
          Offset(numbers[i], numbers[i + 1]),
      ], node.name == 'polygon');
    case 'path':
      return svgPath(node['d'] ?? '');
    default:
      return null;
  }
}

/// The presentation properties an element passes to its children.
final class _SvgStyle {
  const _SvgStyle({
    this.fill = 'black',
    this.stroke = 'none',
    this.strokeWidth = 1,
    this.fillOpacity = 1,
    this.strokeOpacity = 1,
    this.evenOdd = false,
    this.cap = StrokeCap.butt,
    this.join = StrokeJoin.miter,
    this.dashes = const [],
    this.fontSize = 16,
    this.bold = false,
    this.anchor = 'start',
    this.visible = true,
  });

  final String fill;
  final String stroke;
  final double strokeWidth;
  final double fillOpacity;
  final double strokeOpacity;
  final bool evenOdd;
  final StrokeCap cap;
  final StrokeJoin join;
  final List<double> dashes;
  final double fontSize;
  final bool bold;
  final String anchor;
  final bool visible;

  /// These properties with those [node] sets.
  _SvgStyle of(XmlNode node) {
    final css = _declarations(node['style']);
    String? read(String name) => css[name] ?? node[name];
    double number(String name, double fallback) =>
        _length(read(name), fallback);
    final opacity = number('opacity', 1);
    final weight = read('font-weight');
    final dashes = read('stroke-dasharray');
    return _SvgStyle(
      fill: read('fill') ?? fill,
      stroke: read('stroke') ?? stroke,
      strokeWidth: number('stroke-width', strokeWidth),
      fillOpacity: number('fill-opacity', fillOpacity) * opacity,
      strokeOpacity: number('stroke-opacity', strokeOpacity) * opacity,
      evenOdd: switch (read('fill-rule')) {
        'evenodd' => true,
        null => evenOdd,
        _ => false,
      },
      cap: switch (read('stroke-linecap')) {
        'round' => StrokeCap.round,
        'square' => StrokeCap.square,
        null => cap,
        _ => StrokeCap.butt,
      },
      join: switch (read('stroke-linejoin')) {
        'round' => StrokeJoin.round,
        'bevel' => StrokeJoin.bevel,
        null => join,
        _ => StrokeJoin.miter,
      },
      dashes: dashes == null ? this.dashes : svgNumbers(dashes),
      fontSize: number('font-size', fontSize),
      bold: weight == null
          ? bold
          : weight == 'bold' || (int.tryParse(weight) ?? 0) >= 600,
      anchor: read('text-anchor') ?? anchor,
      visible:
          visible &&
          read('display') != 'none' &&
          read('visibility') != 'hidden',
    );
  }
}

Map<String, String> _declarations(String? style) => {
  for (final rule in (style ?? '').split(';'))
    if (rule.contains(':'))
      rule.substring(0, rule.indexOf(':')).trim(): rule
          .substring(rule.indexOf(':') + 1)
          .trim(),
};

/// The id in `#id`, `#id)` or `'#id')`, or null.
String? _reference(String? value) =>
    RegExp('#([^)\'"]+)').firstMatch(value ?? '')?.group(1);

/// The number at the start of [value], ignoring its unit.
double _length(String? value, double fallback) =>
    svgNumbers(value ?? '').firstOrNull ?? fallback;

/// A number, or a percentage as a share of 1.
double _share(String? value, double fallback) {
  final number = svgNumbers(value ?? '').firstOrNull;
  if (number == null) {
    return fallback;
  }
  return value!.trim().endsWith('%') ? number / 100 : number;
}
