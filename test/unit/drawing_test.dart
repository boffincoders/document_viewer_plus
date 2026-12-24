import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui';

import 'package:document_viewer_plus/src/rendering/drawing/drawing_color.dart';
import 'package:document_viewer_plus/src/rendering/drawing/shape_geometry.dart';
import 'package:document_viewer_plus/src/rendering/drawing/svg_path.dart';
import 'package:document_viewer_plus/src/rendering/drawing/svg_picture.dart';
import 'package:document_viewer_plus/src/rendering/ooxml/xml_tree.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers.dart';

Color? _color(String inner) => drawingColor(
  parseXmlTree('<a:solidFill>$inner</a:solidFill>'),
  const {'accent1': Color(0xFF808080)},
);

Uint8List _svg(String body, {String size = 'viewBox="0 0 100 50"'}) =>
    utf8.encode('<?xml version="1.0"?><svg $size>$body</svg>');

/// The box around [path] itself: `getBounds` counts control points too.
Rect _outline(Path path) {
  final points = [
    for (final metric in path.computeMetrics())
      for (var i = 0; i <= 64; i++)
        metric.getTangentForOffset(metric.length * i / 64)!.position,
  ];
  return points
      .map((point) => Rect.fromPoints(point, point))
      .reduce((a, b) => a.expandToInclude(b));
}

void main() {
  group('colors', () {
    test('come from every kind of color element', () {
      expect(_color('<a:srgbClr val="102030"/>'), const Color(0xFF102030));
      expect(
        _color('<a:sysClr val="window" lastClr="FFFFFF"/>'),
        const Color(0xFFFFFFFF),
      );
      expect(_color('<a:schemeClr val="accent1"/>'), const Color(0xFF808080));
      expect(_color('<a:prstClr val="red"/>'), const Color(0xFFFF0000));
      expect(_color('<a:schemeClr val="missing"/>'), isNull);
      expect(drawingColor(null, const {}), isNull);
      expect(hexColor('12345'), isNull);
      expect(hexColor('80102030'), const Color(0xFF102030));
    });

    test('take the changes the file makes to them', () {
      String gray(String change) =>
          '<a:schemeClr val="accent1">$change</a:schemeClr>';
      double light(String change) => _color(gray(change))!.computeLuminance();
      final base = light('');
      expect(light('<a:lumMod val="50000"/>'), lessThan(base));
      expect(light('<a:lumOff val="20000"/>'), greaterThan(base));
      expect(light('<a:tint val="40000"/>'), greaterThan(base));
      expect(light('<a:shade val="40000"/>'), lessThan(base));
      expect(_color(gray('<a:alpha val="50000"/>'))!.a, closeTo(0.5, 0.01));
      expect(
        _color('<a:srgbClr val="C04040"><a:satMod val="0"/></a:srgbClr>'),
        isNot(const Color(0xFFC04040)),
      );
      const color = Color(0xFF336699);
      expect(tintedColor(color, 0), color);
      expect(
        tintedColor(color, 0.5).computeLuminance(),
        greaterThan(color.computeLuminance()),
      );
      expect(
        tintedColor(color, -0.5).computeLuminance(),
        lessThan(color.computeLuminance()),
      );
      expect(softColor(color, 0), const Color(0xFFFFFFFF));
    });

    test('theme slots also answer to the names slides use', () {
      final colors = themeColors(
        parseXmlTree(
          '<a:theme><a:themeElements><a:clrScheme>'
          '<a:dk1><a:srgbClr val="000001"/></a:dk1>'
          '<a:lt1><a:srgbClr val="FFFFFE"/></a:lt1></a:clrScheme>'
          '</a:themeElements></a:theme>',
        ),
        {'tx1': 'lt1'},
      );
      expect(colors['dk1'], const Color(0xFF000001));
      expect(colors['bg1'], const Color(0xFFFFFFFE));
      expect(colors['tx1'], const Color(0xFFFFFFFE));
    });
  });

  group('preset shapes', () {
    const names = [
      'ellipse', 'roundRect', 'flowChartTerminator', 'round1Rect', //
      'round2SameRect', 'round2DiagRect', 'snip1Rect', 'snip2SameRect',
      'snip2DiagRect', 'triangle', 'flowChartMerge', 'rtTriangle', 'diamond',
      'parallelogram', 'trapezoid', 'flowChartManualOperation',
      'flowChartManualInput', 'pentagon', 'hexagon', 'heptagon', 'octagon',
      'decagon',
      'dodecagon',
      'star4',
      'star5',
      'star6',
      'star7',
      'star12',
      'sun',
      'chevron', 'homePlate', 'rightArrow', 'leftArrow', 'upArrow',
      'downArrow', 'leftRightArrow', 'upDownArrow', 'plus', 'mathMinus',
      'mathEqual', 'heart', 'cloud', 'donut', 'frame', 'halfFrame', 'corner',
      'pie', 'chord', 'blockArc', 'teardrop', 'can', 'cube', 'plaque', 'moon',
      'lightningBolt', 'flowChartDocument', 'flowChartDelay', 'rect',
      'smileyFace',
    ];
    const size = Size(120, 80);

    for (final name in names) {
      test('$name fills its box', () {
        final bounds = _outline(presetShapePath(name, size));
        expect(bounds.isFinite, isTrue);
        expect(bounds.width, greaterThan(size.width * 0.4));
        expect(bounds.height, greaterThan(size.height * 0.1));
        expect(bounds.left, greaterThan(-size.width * 0.15));
        expect(bounds.right, lessThan(size.width * 1.15));
        expect(isOpenShape(name), isFalse);
      });
    }

    for (final name in [
      'line', 'bentConnector2', 'bentConnector3', 'curvedConnector2', //
      'curvedConnector3', 'arc', 'leftBracket', 'rightBracket', 'leftBrace',
      'rightBrace',
    ]) {
      test('$name is an open line', () {
        expect(isOpenShape(name), isTrue);
        expect(
          presetShapePath(name, size).computeMetrics().first.length,
          greaterThan(10),
        );
      });
    }

    test('callouts reach out to their pointer', () {
      for (final name in [
        'wedgeRectCallout',
        'wedgeRoundRectCallout',
        'wedgeEllipseCallout',
      ]) {
        final path = presetShapePath(
          name,
          size,
          adjust: {'adj1': 0, 'adj2': 100000},
        );
        expect(path.getBounds().bottom, greaterThan(size.height), reason: name);
      }
    });

    test('adjustments change the outline', () {
      bool corner(double adjust) => presetShapePath(
        'roundRect',
        size,
        adjust: {'adj': adjust},
      ).contains(const Offset(3, 3));
      expect(corner(0), isTrue);
      expect(corner(50000), isFalse);
    });

    test('a smiley is round, with two eyes and a mouth', () {
      final path = presetShapePath('smileyFace', size);
      expect(path.contains(const Offset(3, 3)), isFalse);
      expect(path.contains(size.center(Offset.zero)), isTrue);
      expect(path.computeMetrics(), hasLength(4));
      // The mouth is a line, not a hole.
      expect(path.contains(Offset(size.width / 2, size.height * 0.78)), isTrue);
    });

    test('action buttons have an icon', () {
      for (final name in [
        'ForwardNext',
        'BackPrevious',
        'End',
        'Beginning',
        'Home',
      ]) {
        final icon = actionButtonIcon('actionButton$name', size)!;
        expect(icon.getBounds().width, greaterThan(10), reason: name);
      }
      expect(actionButtonIcon('actionButtonBlank', size), isNull);
    });
  });

  group('custom shapes', () {
    Path? custom(String commands) => customShapePath(
      parseXmlTree(
        '<a:custGeom><a:pathLst><a:path w="100" h="100">$commands</a:path>'
        '</a:pathLst></a:custGeom>',
      )!,
      const Size(200, 100),
    );
    String pt(Object x, Object y) => '<a:pt x="$x" y="$y"/>';

    test('follow lines, curves and arcs', () {
      final path = custom(
        '<a:moveTo>${pt(0, 50)}</a:moveTo><a:lnTo>${pt(50, 0)}</a:lnTo>'
        '<a:quadBezTo>${pt(100, 0)}${pt(100, 50)}</a:quadBezTo>'
        '<a:arcTo wR="50" hR="50" stAng="0" swAng="5400000"/>'
        '<a:cubicBezTo>${pt(30, 100)}${pt(10, 90)}${pt(0, 50)}</a:cubicBezTo>'
        '<a:close/>',
      )!;
      final bounds = path.getBounds();
      expect(bounds.left, closeTo(0, 1));
      expect(bounds.right, closeTo(200, 1));
      expect(bounds.bottom, closeTo(100, 1));
    });

    test('give up on formulas and unknown commands', () {
      expect(custom('<a:moveTo>${pt('wd2', 0)}</a:moveTo>'), isNull);
      expect(custom('<a:arcTo wR="wd2"/>'), isNull);
      expect(custom('<a:spline/>'), isNull);
      expect(customShapePath(XmlNode('custGeom'), const Size(10, 10)), isNull);
    });
  });

  group('SVG', () {
    test('paths read every command, absolute and relative', () {
      expect(
        svgPath('M10 10H90V40L50 45Z').getBounds(),
        const Rect.fromLTRB(10, 10, 90, 45),
      );
      expect(
        svgPath('m10 10h80v30l-40 5z').getBounds(),
        const Rect.fromLTRB(10, 10, 90, 45),
      );
      for (final data in [
        'M0 0C10 0 20 10 30 30S50 60 60 30',
        'M0 0c10 0 20 10 30 30s20 30 30 0',
        'M0 0Q15 40 30 30T60 30',
        'M0 0q15 40 30 30t30 0',
        'M0 0A30 20 0 0 1 60 30',
        'M0 0a30 20 45 1 0 60 30',
        'M0 0A0 0 0 0 1 60 30',
      ]) {
        final end = svgPath(data).getBounds();
        expect(end.right, greaterThanOrEqualTo(59), reason: data);
      }
      expect(svgPath('nonsense').getBounds(), Rect.zero);
    });

    test('transforms combine from left to right', () {
      Offset at(String transform, Offset point) {
        final m = svgTransform(transform)!;
        return Offset(
          m[0] * point.dx + m[4] * point.dy + m[12],
          m[1] * point.dx + m[5] * point.dy + m[13],
        );
      }

      expect(
        at('translate(10 5) scale(2)', const Offset(3, 4)),
        const Offset(16, 13),
      );
      expect(at('matrix(1 0 0 1 7 8)', Offset.zero), const Offset(7, 8));
      final turned = at('rotate(90 10 10)', const Offset(20, 10));
      expect(turned.dx, closeTo(10, 0.001));
      expect(turned.dy, closeTo(20, 0.001));
      expect(at('skewX(45)', const Offset(0, 10)).dx, closeTo(10, 0.001));
      expect(at('skewY(45)', const Offset(10, 0)).dy, closeTo(10, 0.001));
      expect(svgTransform(null), isNull);
    });

    test('colors are read in every notation', () {
      expect(svgColor('#123'), const Color(0xFF112233));
      expect(svgColor('#102030'), const Color(0xFF102030));
      expect(svgColor('rgb(16, 32, 48)'), const Color(0xFF102030));
      expect(svgColor('red'), const Color(0xFFFF0000));
      expect(svgColor('none'), isNull);
    });

    test('dashes split a line', () {
      final line = Path()..lineTo(100, 0);
      expect(dashedPath(line, [10, 10]).computeMetrics().length, 5);
    });

    test('pictures draw shapes, groups, gradients, uses and text', () async {
      final picture = SvgPicture.parse(
        _svg(
          '<title>Hidden</title><defs>'
          '<linearGradient id="g"><stop offset="0" stop-color="#0000FF"/>'
          '<stop offset="100%" style="stop-color:#0000FF;stop-opacity:1"/></linearGradient>'
          '<radialGradient id="r" gradientUnits="userSpaceOnUse" cx="70" cy="10" r="5">'
          '<stop offset="0" stop-color="#FF00FF"/><stop offset="1" stop-color="#FF00FF"/></radialGradient>'
          '<linearGradient id="one"><stop stop-color="#00FFFF"/></linearGradient>'
          '<rect id="box" width="8" height="8" fill="#123456"/></defs>'
          '<rect width="20" height="20" fill="#FF0000"/>'
          '<g transform="translate(22 0)" style="fill:#00FF00"><circle cx="8" cy="8" r="8"/></g>'
          '<ellipse cx="50" cy="10" rx="8" ry="6" fill="url(#g)"/>'
          '<rect x="64" y="4" width="12" height="12" rx="2" fill="url(#r)"/>'
          '<path d="M80 0h10v10h-10z" fill="url(#one)"/>'
          '<use href="#box" x="2" y="30"/>'
          '<polygon points="20,30 30,30 30,40 20,40" fill="#654321" fill-rule="evenodd"/>'
          '<polyline points="35,35 50,35" fill="none" stroke="#ABCDEF" stroke-width="6"/>'
          '<line x1="55" y1="35" x2="95" y2="35" stroke="#FEDCBA" stroke-width="6" stroke-dasharray="4 2" stroke-linecap="round" stroke-linejoin="bevel"/>'
          '<rect x="0" y="45" width="5" height="5" fill="#777777" display="none"/>'
          '<text x="50" y="48" font-size="6" text-anchor="middle" fill="#010203">Hi<tspan dy="2" font-weight="bold">there</tspan></text>'
          '<text x="99" y="48" font-size="6" text-anchor="end">End</text>',
        ),
      )!;
      expect(picture.size, const Size(100, 50));
      final painted = await paintedColors(
        const Size(400, 200),
        (canvas) => picture.paint(canvas, const Rect.fromLTWH(0, 0, 400, 200)),
      );
      expect(
        painted,
        containsAll([
          0xFFFF0000, 0xFF00FF00, 0xFF0000FF, 0xFFFF00FF, 0xFF00FFFF, //
          0xFF123456, 0xFF654321, 0xFFABCDEF, 0xFFFEDCBA,
        ]),
      );
      expect(painted, isNot(contains(0xFF777777)));
    });

    test('a picture without a view box uses its size', () {
      expect(
        SvgPicture.parse(_svg('', size: 'width="40px" height="30"'))!.size,
        const Size(40, 30),
      );
      expect(SvgPicture.parse(_svg('', size: ''))!.size, const Size(300, 150));
      expect(SvgPicture.parse(utf8.encode('<html/>')), isNull);
      expect(looksLikeSvg(_svg('')), isTrue);
      expect(looksLikeSvg(utf8.encode('PNG')), isFalse);
    });

    test('a picture that uses itself stops', () async {
      final picture = SvgPicture.parse(
        _svg('<g id="a"><use href="#a"/><rect width="9" height="9"/></g>'),
      )!;
      await paintedColors(
        const Size(10, 10),
        (canvas) => picture.paint(canvas, const Rect.fromLTWH(0, 0, 10, 10)),
      );
    });
  });
}
