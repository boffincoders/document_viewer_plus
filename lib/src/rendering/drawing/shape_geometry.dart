import 'dart:math' as math;
import 'dart:ui';

import '../ooxml/xml_tree.dart';

/// Adjustments and guides are in 100,000ths of a shape's size.
const double _unit = 100000;

/// The outline of the preset shape [name] filling [size].
///
/// [adjust] holds the file's adjustment values by name (`adj`, `adj1`, ...).
/// A shape without its own outline here is drawn as a rectangle.
///
/// ```dart
/// final path = presetShapePath('roundRect', const Size(120, 40));
/// ```
Path presetShapePath(
  String name,
  Size size, {
  Map<String, double> adjust = const {},
}) {
  final w = size.width;
  final h = size.height;
  final rect = Offset.zero & size;
  final short = math.min(w, h);
  double adj(String key, double fallback) =>
      (adjust[key] ?? (key == 'adj1' ? adjust['adj'] : null) ?? fallback) /
      _unit;
  Path polygon(List<(double, double)> points) =>
      Path()
        ..addPolygon([for (final (x, y) in points) Offset(x * w, y * h)], true);
  Path rounded(double tl, double tr, double br, double bl) => Path()
    ..addRRect(
      RRect.fromRectAndCorners(
        rect,
        topLeft: Radius.circular(tl),
        topRight: Radius.circular(tr),
        bottomRight: Radius.circular(br),
        bottomLeft: Radius.circular(bl),
      ),
    );
  Path snipped(double tl, double tr, double br, double bl) => Path()
    ..moveTo(tl, 0)
    ..lineTo(w - tr, 0)
    ..lineTo(w, tr)
    ..lineTo(w, h - br)
    ..lineTo(w - br, h)
    ..lineTo(bl, h)
    ..lineTo(0, h - bl)
    ..lineTo(0, tl)
    ..close();

  switch (name) {
    case 'ellipse' || 'flowChartConnector':
      return Path()..addOval(rect);
    case 'roundRect' || 'flowChartAlternateProcess':
      final r = adj('adj1', 16667).clamp(0, 0.5) * short;
      return rounded(r, r, r, r);
    case 'flowChartTerminator':
      return rounded(h / 2, h / 2, h / 2, h / 2);
    case 'round1Rect':
      return rounded(0, adj('adj1', 16667) * short, 0, 0);
    case 'round2SameRect':
      final top = adj('adj1', 16667) * short;
      final bottom = adj('adj2', 0) * short;
      return rounded(top, top, bottom, bottom);
    case 'round2DiagRect':
      final a = adj('adj1', 16667) * short;
      final b = adj('adj2', 0) * short;
      return rounded(a, b, a, b);
    case 'snip1Rect' || 'flowChartPunchedCard':
      final cut = adj('adj1', 16667) * short;
      return name == 'snip1Rect'
          ? snipped(0, cut, 0, 0)
          : snipped(short / 5, 0, 0, 0);
    case 'snip2SameRect':
      final top = adj('adj1', 16667) * short;
      final bottom = adj('adj2', 0) * short;
      return snipped(top, top, bottom, bottom);
    case 'snip2DiagRect':
      final a = adj('adj1', 0) * short;
      final b = adj('adj2', 16667) * short;
      return snipped(a, b, a, b);
    case 'triangle' || 'flowChartExtract':
      return polygon([(adj('adj1', 50000), 0), (1, 1), (0, 1)]);
    case 'flowChartMerge':
      return polygon([(0, 0), (1, 0), (0.5, 1)]);
    case 'rtTriangle':
      return polygon([(0, 0), (1, 1), (0, 1)]);
    case 'diamond' || 'flowChartDecision':
      return polygon([(0.5, 0), (1, 0.5), (0.5, 1), (0, 0.5)]);
    case 'parallelogram' || 'flowChartInputOutput':
      final x = name == 'parallelogram' && w > 0
          ? adj('adj1', 25000) * short / w
          : 0.2;
      return polygon([(x, 0), (1, 0), (1 - x, 1), (0, 1)]);
    case 'trapezoid':
      final x = w > 0 ? adj('adj1', 25000) * short / w : 0.0;
      return polygon([(x, 0), (1 - x, 0), (1, 1), (0, 1)]);
    case 'flowChartManualOperation':
      return polygon([(0, 0), (1, 0), (0.8, 1), (0.2, 1)]);
    case 'flowChartManualInput':
      return polygon([(0, 0.2), (1, 0), (1, 1), (0, 1)]);
    case 'pentagon':
      return polygon([
        (0.5, 0),
        (1, 0.382),
        (0.809, 1),
        (0.191, 1),
        (0, 0.382),
      ]);
    case 'hexagon' || 'flowChartPreparation':
      final x = name == 'hexagon' && w > 0
          ? adj('adj1', 25000) * short / w
          : 0.2;
      return polygon([
        (x, 0), (1 - x, 0), (1, 0.5), (1 - x, 1), (x, 1), (0, 0.5), //
      ]);
    case 'heptagon':
      return _regular(rect, 7);
    case 'octagon':
      final cut = adj('adj1', 29289) * short;
      return snipped(cut, cut, cut, cut);
    case 'decagon':
      return _regular(rect, 10);
    case 'dodecagon':
      return _regular(rect, 12);
    case 'star4':
      return _star(rect, 4, adj('adj1', 12500) * 2);
    case 'star5':
      return _star(rect, 5, adj('adj1', 19098) * 2);
    case 'star6':
      return _star(rect, 6, adj('adj1', 28868) * 2);
    case 'star7':
      return _star(rect, 7, adj('adj1', 34601) * 2);
    case 'star8' || 'star10' || 'star12' || 'star16' || 'star24' || 'star32':
      final points = int.parse(name.substring(4));
      return _star(rect, points, adj('adj1', 37500) * 2);
    case 'sun':
      return _sun(rect, adj('adj1', 25000));
    case 'chevron':
      final x = w > 0 ? adj('adj1', 50000) * short / w : 0.0;
      return polygon([
        (0, 0), (1 - x, 0), (1, 0.5), (1 - x, 1), (0, 1), (x, 0.5), //
      ]);
    case 'homePlate' || 'flowChartOffpageConnector':
      if (name == 'flowChartOffpageConnector') {
        return polygon([(0, 0), (1, 0), (1, 0.8), (0.5, 1), (0, 0.8)]);
      }
      final x = w > 0 ? adj('adj1', 50000) * short / w : 0.0;
      return polygon([(0, 0), (1 - x, 0), (1, 0.5), (1 - x, 1), (0, 1)]);
    case 'rightArrow' || 'leftArrow' || 'upArrow' || 'downArrow':
      return _arrow(size, name, adj('adj1', 50000), adj('adj2', 50000));
    case 'leftRightArrow' || 'upDownArrow':
      return _doubleArrow(
        size,
        adj('adj1', 50000),
        adj('adj2', 50000),
        upright: name == 'upDownArrow',
      );
    case 'plus' || 'flowChartSummingJunction' || 'mathPlus':
      if (name == 'flowChartSummingJunction') {
        return Path()..addOval(rect);
      }
      final inset = name == 'plus'
          ? adj('adj1', 25000) * short
          : (0.5 - adj('adj1', 23520) / 2) * short;
      final (x, y) = (inset, inset);
      return Path()..addPolygon([
        Offset(x, 0), Offset(w - x, 0), Offset(w - x, y), Offset(w, y), //
        Offset(w, h - y), Offset(w - x, h - y), Offset(w - x, h), //
        Offset(x, h), Offset(x, h - y), Offset(0, h - y), Offset(0, y), //
        Offset(x, y),
      ], true);
    case 'mathMinus':
      final half = adj('adj1', 23520) * h / 2;
      return Path()..addRect(
        Rect.fromLTRB(w * 0.13, h / 2 - half, w * 0.87, h / 2 + half),
      );
    case 'mathEqual':
      final bar = adj('adj1', 23520) * h;
      final gap = adj('adj2', 11760) * h / 2;
      return Path()
        ..addRect(
          Rect.fromLTRB(w * 0.13, h / 2 - gap - bar, w * 0.87, h / 2 - gap),
        )
        ..addRect(
          Rect.fromLTRB(w * 0.13, h / 2 + gap, w * 0.87, h / 2 + gap + bar),
        );
    case 'heart':
      return Path()
        ..moveTo(w / 2, h * 0.25)
        ..cubicTo(w * 0.71, -h * 0.33, w * 1.53, h * 0.25, w / 2, h)
        ..cubicTo(-w * 0.53, h * 0.25, w * 0.29, -h * 0.33, w / 2, h * 0.25)
        ..close();
    case 'cloud' || 'cloudCallout':
      return _cloud(size);
    case 'donut' || 'frame':
      final band = adj('adj1', name == 'donut' ? 25000 : 12500) * short;
      final path = Path()..fillType = PathFillType.evenOdd;
      return name == 'donut'
          ? (path
              ..addOval(rect)
              ..addOval(rect.deflate(math.min(band, short / 2))))
          : (path
              ..addRect(rect)
              ..addRect(rect.deflate(math.min(band, short / 2))));
    case 'halfFrame':
      final x = adj('adj2', 33333) * short;
      final y = adj('adj1', 33333) * short;
      return Path()..addPolygon([
        Offset.zero, Offset(w, 0), Offset(w - (h > 0 ? y * w / h : 0), y), //
        Offset(x, y), Offset(x, h - (w > 0 ? x * h / w : 0)), Offset(0, h),
      ], true);
    case 'corner':
      final x = adj('adj2', 50000) * short;
      final y = adj('adj1', 50000) * short;
      return Path()..addPolygon([
        Offset.zero, Offset(x, 0), Offset(x, h - y), Offset(w, h - y), //
        Offset(w, h), Offset(0, h),
      ], true);
    case 'pie' || 'chord' || 'arc' || 'blockArc':
      return _arcShape(rect, name, adjust);
    case 'teardrop':
      return Path()
        ..moveTo(0, h / 2)
        ..arcTo(rect, math.pi, math.pi / 2, false)
        ..lineTo(w, 0)
        ..lineTo(w, h / 2)
        ..arcTo(rect, 0, math.pi, false)
        ..close();
    case 'can' || 'flowChartMagneticDisk':
      final lid = name == 'can' ? adj('adj1', 25000) * short / 2 : h / 6;
      return Path()
        ..moveTo(0, lid)
        ..arcTo(Rect.fromLTWH(0, 0, w, lid * 2), math.pi, math.pi, false)
        ..lineTo(w, h - lid)
        ..arcTo(Rect.fromLTWH(0, h - lid * 2, w, lid * 2), 0, math.pi, false)
        ..close();
    case 'cube':
      final depth = adj('adj1', 25000) * short;
      return Path()..addPolygon([
        Offset(0, depth), Offset(depth, 0), Offset(w, 0), //
        Offset(w, h - depth), Offset(w - depth, h), Offset(0, h),
      ], true);
    case 'plaque':
      final r = adj('adj1', 16667) * short;
      return Path()
        ..moveTo(r, 0)
        ..lineTo(w - r, 0)
        ..arcToPoint(Offset(w, r), radius: Radius.circular(r), clockwise: false)
        ..lineTo(w, h - r)
        ..arcToPoint(
          Offset(w - r, h),
          radius: Radius.circular(r),
          clockwise: false,
        )
        ..lineTo(r, h)
        ..arcToPoint(
          Offset(0, h - r),
          radius: Radius.circular(r),
          clockwise: false,
        )
        ..lineTo(0, r)
        ..arcToPoint(Offset(r, 0), radius: Radius.circular(r), clockwise: false)
        ..close();
    case 'moon':
      return Path()
        ..moveTo(w, 0)
        ..arcToPoint(
          Offset(w, h),
          radius: Radius.elliptical(w, h / 2),
          clockwise: false,
        )
        ..arcToPoint(Offset(w, 0), radius: Radius.elliptical(w * 0.65, h / 1.6))
        ..close();
    case 'smileyFace':
      final bend = adj('adj1', 4653).clamp(-0.05, 0.05);
      Rect eye(double x) => Rect.fromCenter(
        center: Offset(x * w, 0.35 * h),
        width: 0.104 * w,
        height: 0.104 * h,
      );
      return Path()
        ..addOval(rect)
        ..addOval(eye(0.34))
        ..addOval(eye(0.66))
        // The mouth, the same way round as the face, so that it is no hole.
        ..moveTo(0.77 * w, (0.765 - bend) * h)
        ..quadraticBezierTo(
          w / 2,
          (0.765 + 4 * bend) * h,
          0.23 * w,
          (0.765 - bend) * h,
        );
    case 'lightningBolt':
      return polygon([
        (0.39, 0), (0.59, 0.28), (0.51, 0.31), (0.76, 0.56), (0.69, 0.59), //
        (1, 1), (0.46, 0.69), (0.54, 0.65), (0.23, 0.45), (0.35, 0.39), //
        (0, 0.18),
      ]);
    case 'flowChartDocument':
      return Path()
        ..lineTo(w, 0)
        ..lineTo(w, h * 0.8)
        ..cubicTo(w / 2, h * 0.8, w / 2, h * 1.12, 0, h * 0.93)
        ..close();
    case 'flowChartDelay':
      return Path()
        ..lineTo(w / 2, 0)
        ..arcTo(rect, -math.pi / 2, math.pi, false)
        ..lineTo(0, h)
        ..close();
    case 'wedgeRectCallout' || 'wedgeRoundRectCallout' || 'wedgeEllipseCallout':
      return _callout(rect, name, adjust);
    case 'line' || 'straightConnector1':
      return Path()..lineTo(w, h);
    case 'bentConnector2':
      return Path()
        ..lineTo(w, 0)
        ..lineTo(w, h);
    case 'bentConnector3' || 'bentConnector4' || 'bentConnector5':
      final x = adj('adj1', 50000) * w;
      return Path()
        ..lineTo(x, 0)
        ..lineTo(x, h)
        ..lineTo(w, h);
    case 'curvedConnector2':
      return Path()..quadraticBezierTo(w, 0, w, h);
    case 'curvedConnector3' || 'curvedConnector4' || 'curvedConnector5':
      final x = adj('adj1', 50000) * w;
      return Path()..cubicTo(x, 0, x, h, w, h);
    case 'leftBracket' || 'rightBracket':
      final r = math.min(adj('adj1', 8333) * short, h / 2);
      final left = name == 'leftBracket';
      final (inner, outer) = left ? (w, 0.0) : (0.0, w);
      return Path()
        ..moveTo(inner, 0)
        ..quadraticBezierTo(outer, 0, outer, r)
        ..lineTo(outer, h - r)
        ..quadraticBezierTo(outer, h, inner, h);
    case 'leftBrace' || 'rightBrace':
      final r = math.min(adj('adj1', 8333) * short, h / 4);
      final (inner, outer) = name == 'leftBrace' ? (w, 0.0) : (0.0, w);
      return Path()
        ..moveTo(inner, 0)
        ..quadraticBezierTo(w / 2, 0, w / 2, r)
        ..lineTo(w / 2, h / 2 - r)
        ..quadraticBezierTo(w / 2, h / 2, outer, h / 2)
        ..quadraticBezierTo(w / 2, h / 2, w / 2, h / 2 + r)
        ..lineTo(w / 2, h - r)
        ..quadraticBezierTo(w / 2, h, inner, h);
    default:
      return Path()..addRect(rect);
  }
}

/// The picture drawn inside an action button of the kind [name], or null
/// when the button is plain.
Path? actionButtonIcon(String name, Size size) {
  final side = math.min(size.width, size.height) / 2;
  final box = Rect.fromCenter(
    center: size.center(Offset.zero),
    width: side,
    height: side,
  );
  Offset at(double x, double y) =>
      box.topLeft + Offset(x * box.width, y * box.height);
  Path polygon(List<(double, double)> points) =>
      Path()..addPolygon([for (final (x, y) in points) at(x, y)], true);
  return switch (name) {
    'actionButtonForwardNext' => polygon([(0.1, 0), (1, 0.5), (0.1, 1)]),
    'actionButtonBackPrevious' => polygon([(0.9, 0), (0, 0.5), (0.9, 1)]),
    'actionButtonEnd' => polygon([
      (0, 0),
      (0.75, 0.5),
      (0, 1),
    ])..addRect(Rect.fromPoints(at(0.85, 0), at(1, 1))),
    'actionButtonBeginning' => polygon([
      (1, 0),
      (0.25, 0.5),
      (1, 1),
    ])..addRect(Rect.fromPoints(at(0, 0), at(0.15, 1))),
    'actionButtonHome' => polygon([
      (0.5, 0), (1, 0.5), (0.87, 0.5), (0.87, 1), (0.13, 1), (0.13, 0.5), //
      (0, 0.5),
    ]),
    _ => null,
  };
}

/// Whether the preset shape [name] is an open line, which has no fill.
bool isOpenShape(String name) =>
    name == 'line' ||
    name == 'arc' ||
    name.contains('Connector') && !name.startsWith('flowChart') ||
    name.endsWith('Bracket') ||
    name.endsWith('Brace');

Path _regular(Rect rect, int sides) => Path()
  ..addPolygon([
    for (var i = 0; i < sides; i++)
      _onEllipse(rect, -math.pi / 2 + i * 2 * math.pi / sides, 1),
  ], true);

/// A star whose inner points sit at [inner] of the way to the outer ones.
Path _star(Rect rect, int points, double inner) => Path()
  ..addPolygon([
    for (var i = 0; i < points * 2; i++)
      _onEllipse(
        rect,
        -math.pi / 2 + i * math.pi / points,
        i.isEven ? 1 : inner.clamp(0, 1),
      ),
  ], true);

/// A disc with eight rays around it. [inset] is the space between the disc
/// and the edge.
Path _sun(Rect rect, double inset) {
  const rays = 8;
  final disc = 1 - 2 * inset.clamp(0.125, 0.46875);
  final base = disc + (1 - disc) * 0.25;
  const half = math.pi / rays * 0.6;
  final path = Path()
    ..addOval(
      Rect.fromCenter(
        center: rect.center,
        width: rect.width * disc,
        height: rect.height * disc,
      ),
    );
  for (var i = 0; i < rays; i++) {
    final angle = i * 2 * math.pi / rays;
    path.addPolygon([
      _onEllipse(rect, angle - half, base),
      _onEllipse(rect, angle, 1),
      _onEllipse(rect, angle + half, base),
    ], true);
  }
  return path;
}

Offset _onEllipse(Rect rect, double angle, double scale) =>
    rect.center +
    Offset(
      math.cos(angle) * rect.width / 2 * scale,
      math.sin(angle) * rect.height / 2 * scale,
    );

Path _arrow(Size size, String name, double shaft, double head) {
  final upright = name == 'upArrow' || name == 'downArrow';
  final length = upright ? size.height : size.width;
  final across = upright ? size.width : size.height;
  final tip = math.min(head * math.min(length, across), length);
  final top = across * (1 - shaft.clamp(0, 1)) / 2;
  final points = [
    Offset(0, top),
    Offset(length - tip, top),
    Offset(length - tip, 0),
    Offset(length, across / 2),
    Offset(length - tip, across),
    Offset(length - tip, across - top),
    Offset(0, across - top),
  ];
  Offset turn(Offset p) => switch (name) {
    'leftArrow' => Offset(length - p.dx, p.dy),
    'downArrow' => Offset(p.dy, p.dx),
    'upArrow' => Offset(p.dy, length - p.dx),
    _ => p,
  };
  return Path()..addPolygon([for (final p in points) turn(p)], true);
}

Path _doubleArrow(
  Size size,
  double shaft,
  double head, {
  required bool upright,
}) {
  final length = upright ? size.height : size.width;
  final across = upright ? size.width : size.height;
  final tip = math.min(head * math.min(length, across), length / 2);
  final top = across * (1 - shaft.clamp(0, 1)) / 2;
  final points = [
    Offset(0, across / 2),
    Offset(tip, 0),
    Offset(tip, top),
    Offset(length - tip, top),
    Offset(length - tip, 0),
    Offset(length, across / 2),
    Offset(length - tip, across),
    Offset(length - tip, across - top),
    Offset(tip, across - top),
    Offset(tip, across),
  ];
  return Path()..addPolygon([
    for (final p in points) upright ? Offset(p.dy, p.dx) : p,
  ], true);
}

/// Lobes of the cloud as centre and radius, in shares of the shape's size.
const List<(double, double, double, double)> _cloudLobes = [
  (0.22, 0.40, 0.19, 0.24),
  (0.40, 0.24, 0.17, 0.21),
  (0.60, 0.20, 0.15, 0.20),
  (0.79, 0.28, 0.16, 0.21),
  (0.84, 0.54, 0.16, 0.22),
  (0.68, 0.74, 0.18, 0.21),
  (0.45, 0.79, 0.17, 0.21),
  (0.20, 0.68, 0.18, 0.21),
  (0.50, 0.50, 0.34, 0.32),
];

Path _cloud(Size size) {
  var path = Path();
  for (final (x, y, rx, ry) in _cloudLobes) {
    path = Path.combine(
      PathOperation.union,
      path,
      Path()..addOval(
        Rect.fromCenter(
          center: Offset(x * size.width, y * size.height),
          width: rx * 2 * size.width,
          height: ry * 2 * size.height,
        ),
      ),
    );
  }
  return path;
}

Path _arcShape(Rect rect, String name, Map<String, double> adjust) {
  // Angles are in 60,000ths of a degree, clockwise from the right.
  double angle(String key, double degrees) =>
      (adjust[key] == null ? degrees : adjust[key]! / 60000) * math.pi / 180;
  final (defaultStart, defaultEnd) = switch (name) {
    'pie' => (0.0, 270.0),
    'chord' => (45.0, 270.0),
    'blockArc' => (180.0, 0.0),
    _ => (270.0, 0.0),
  };
  final start = angle('adj1', defaultStart);
  var sweep = angle('adj2', defaultEnd) - start;
  while (sweep <= 0) {
    sweep += 2 * math.pi;
  }
  switch (name) {
    case 'arc':
      return Path()..addArc(rect, start, sweep);
    case 'chord':
      return Path()
        ..addArc(rect, start, sweep)
        ..close();
    case 'blockArc':
      final band =
          (adjust['adj3'] ?? 25000) / _unit * math.min(rect.width, rect.height);
      final inner = rect.deflate(math.min(band, rect.shortestSide / 2));
      return Path()
        ..arcTo(rect, start, sweep, true)
        ..arcTo(inner, start + sweep, -sweep, false)
        ..close();
    default:
      return Path()
        ..moveTo(rect.center.dx, rect.center.dy)
        ..arcTo(rect, start, sweep, false)
        ..close();
  }
}

Path _callout(Rect rect, String name, Map<String, double> adjust) {
  final tip = Offset(
    rect.center.dx + (adjust['adj1'] ?? -20833) / _unit * rect.width,
    rect.center.dy + (adjust['adj2'] ?? 62500) / _unit * rect.height,
  );
  final body = Path();
  switch (name) {
    case 'wedgeEllipseCallout':
      body.addOval(rect);
    case 'wedgeRoundRectCallout':
      final r = (adjust['adj3'] ?? 16667) / _unit * rect.shortestSide;
      body.addRRect(RRect.fromRectXY(rect, r, r));
    default:
      body.addRect(rect);
  }
  // The pointer is a triangle from the middle of the body to the tip.
  final direction = tip - rect.center;
  if (direction.distance == 0) {
    return body;
  }
  final across =
      Offset(-direction.dy, direction.dx) /
      direction.distance *
      (rect.shortestSide / 8);
  final pointer = Path()
    ..addPolygon([rect.center + across, tip, rect.center - across], true);
  return Path.combine(PathOperation.union, body, pointer);
}

/// The outline of a `custGeom` element scaled to [size], or null when it
/// uses formulas this reader does not evaluate.
Path? customShapePath(XmlNode geometry, Size size) {
  final result = Path();
  var drawn = false;
  for (final node in geometry.at(['pathLst'])?.all('path') ?? <XmlNode>[]) {
    final width = double.tryParse(node['w'] ?? '') ?? 0;
    final height = double.tryParse(node['h'] ?? '') ?? 0;
    // Without a size of its own, a path is measured in EMUs.
    final sx = width > 0 ? size.width / width : 1 / _emusPerPixel;
    final sy = height > 0 ? size.height / height : 1 / _emusPerPixel;
    double? value(String? text) => double.tryParse(text ?? '');
    var current = Offset.zero;
    final path = Path();
    for (final command in node.children) {
      final points = <Offset>[];
      for (final point in command.all('pt')) {
        final x = value(point['x']);
        final y = value(point['y']);
        if (x == null || y == null) {
          return null;
        }
        points.add(Offset(x * sx, y * sy));
      }
      switch (command.name) {
        case 'moveTo' when points.length == 1:
          path.moveTo(points[0].dx, points[0].dy);
        case 'lnTo' when points.length == 1:
          path.lineTo(points[0].dx, points[0].dy);
        case 'quadBezTo' when points.length == 2:
          path.quadraticBezierTo(
            points[0].dx,
            points[0].dy,
            points[1].dx,
            points[1].dy,
          );
        case 'cubicBezTo' when points.length == 3:
          path.cubicTo(
            points[0].dx,
            points[0].dy,
            points[1].dx,
            points[1].dy,
            points[2].dx,
            points[2].dy,
          );
        case 'arcTo':
          final radii = (value(command['wR']), value(command['hR']));
          final angles = (value(command['stAng']), value(command['swAng']));
          if ((radii, angles) case (
            (final double rx, final double ry),
            (final double start, final double sweep),
          )) {
            final from = start / 60000 * math.pi / 180;
            final oval = Rect.fromCenter(
              center:
                  current -
                  Offset(math.cos(from) * rx * sx, math.sin(from) * ry * sy),
              width: rx * 2 * sx,
              height: ry * 2 * sy,
            );
            final by = sweep / 60000 * math.pi / 180;
            path.arcTo(oval, from, by, false);
            current = _onEllipse(oval, from + by, 1);
          } else {
            return null;
          }
          continue;
        case 'close':
          path.close();
          continue;
        default:
          return null;
      }
      current = points.last;
    }
    result.addPath(path, Offset.zero);
    drawn = true;
  }
  return drawn ? result : null;
}

const double _emusPerPixel = 9525;
