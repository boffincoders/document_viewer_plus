import 'dart:ui';

import '../drawing/drawing_color.dart';
import '../ooxml/xml_tree.dart';
import 'xlsx_model.dart';
import 'xlsx_number_format.dart';

/// The styles part of a workbook.
final class XlsxStyles {
  XlsxStyles._(this._theme, this._indexed);

  /// Reads the styles part [root] with the theme colors of [palette].
  factory XlsxStyles.read(XmlNode? root, Map<String, Color> palette) {
    final styles = XlsxStyles._(palette, [
      for (final color
          in root?.at(['colors', 'indexedColors'])?.children ??
              const <XmlNode>[])
        hexColor(color['rgb']),
    ]);
    if (root != null) {
      styles._read(root);
    }
    return styles;
  }

  final Map<String, Color> _theme;
  final List<Color?> _indexed;

  /// The style of each cell format, by index.
  final List<XlsxCellStyle> cells = [];

  /// The number format code of each cell format, by index.
  final List<String?> formats = [];

  /// The formats conditional formatting applies, by index.
  final List<XlsxCellStyle> differences = [];

  /// The cell formats that use the workbook's default font, whose text a
  /// table style may recolor.
  final Set<int> defaultFont = {};

  /// The style of cell format [index].
  XlsxCellStyle style(int index) =>
      index >= 0 && index < cells.length ? cells[index] : XlsxCellStyle.plain;

  /// The number format code of cell format [index], or null.
  String? format(int index) =>
      index >= 0 && index < formats.length ? formats[index] : null;

  void _read(XmlNode root) {
    final custom = <int, String>{
      for (final node
          in root.child('numFmts')?.all('numFmt') ?? const <XmlNode>[])
        if ((int.tryParse(node['numFmtId'] ?? ''), node['formatCode']) case (
          final int id,
          final String code,
        ))
          id: code,
    };
    List<XmlNode> list(String name, String item) =>
        root.child(name)?.all(item).toList() ?? const [];
    final fonts = [for (final node in list('fonts', 'font')) _font(node)];
    final fills = [for (final node in list('fills', 'fill')) _fill(node)];
    final borders = [
      for (final node in list('borders', 'border')) _borders(node),
    ];
    for (final xf in list('cellXfs', 'xf')) {
      final font = int.tryParse(xf['fontId'] ?? '') ?? 0;
      final fill = int.tryParse(xf['fillId'] ?? '') ?? 0;
      final border = int.tryParse(xf['borderId'] ?? '') ?? 0;
      final alignment = xf.child('alignment');
      if (font == 0) {
        defaultFont.add(cells.length);
      }
      cells.add(
        (font < fonts.length ? fonts[font] : XlsxCellStyle.plain).over(
          XlsxCellStyle(
            fill: fill < fills.length ? fills[fill] : null,
            borders: border < borders.length
                ? borders[border]
                : XlsxBorders.none,
            align: _horizontal(alignment?['horizontal']),
            wrap: _on(alignment?['wrapText']),
            verticalAlign: _vertical(alignment?['vertical']),
            rotation: int.tryParse(alignment?['textRotation'] ?? '') ?? 0,
            indent: int.tryParse(alignment?['indent'] ?? '') ?? 0,
          ),
        ),
      );
      final id = int.tryParse(xf['numFmtId'] ?? '') ?? 0;
      formats.add(custom[id] ?? xlsxBuiltInFormat(id));
    }
    for (final node in list('dxfs', 'dxf')) {
      final font = node.child('font');
      final fill = node.child('fill');
      final border = node.child('border');
      differences.add(
        (font == null ? XlsxCellStyle.plain : _font(font)).over(
          XlsxCellStyle(
            fill: fill == null ? null : _fill(fill, difference: true),
            borders: border == null ? XlsxBorders.none : _borders(border),
          ),
        ),
      );
    }
  }

  XlsxCellStyle _font(XmlNode node) {
    bool flag(String name) {
      final found = node.child(name);
      return found != null && !_off(found['val']);
    }

    final underline = node.child('u');
    return XlsxCellStyle(
      bold: flag('b'),
      italic: flag('i'),
      strike: flag('strike'),
      underline: underline != null && underline['val'] != 'none',
      color: color(node.child('color')),
      fontSize: double.tryParse(node.value('sz') ?? ''),
    );
  }

  /// The color of a fill. In a conditional format, a [difference], the
  /// background color is the one that shows.
  Color? _fill(XmlNode node, {bool difference = false}) {
    final gradient = node.child('gradientFill');
    if (gradient != null) {
      // A gradient is drawn as the color in its middle.
      final stops = [
        for (final stop in gradient.all('stop')) ?color(stop.child('color')),
      ];
      return stops.isEmpty ? null : Color.lerp(stops.first, stops.last, 0.5);
    }
    final pattern = node.child('patternFill');
    final type = pattern?['patternType'];
    final front = color(pattern?.child('fgColor'));
    final back = color(pattern?.child('bgColor'));
    if (difference) {
      return type == 'none' ? null : back ?? front;
    }
    if (type == null || type == 'none') {
      return null;
    }
    if (type == 'solid') {
      return front;
    }
    // A pattern is drawn as the color it looks like from a distance.
    return front == null && back == null
        ? null
        : Color.lerp(
            back ?? const Color(0xFFFFFFFF),
            front ?? const Color(0xFF000000),
            _patternInk[type] ?? 0.5,
          );
  }

  XlsxBorders _borders(XmlNode node) => XlsxBorders(
    left: _edge(node.child('left') ?? node.child('start')),
    top: _edge(node.child('top')),
    right: _edge(node.child('right') ?? node.child('end')),
    bottom: _edge(node.child('bottom')),
    diagonal: _edge(node.child('diagonal')),
    diagonalUp: _on(node['diagonalUp']),
    diagonalDown: _on(node['diagonalDown']),
  );

  XlsxEdge? _edge(XmlNode? node) {
    final style = node?['style'];
    if (style == null || style == 'none') {
      return null;
    }
    return XlsxEdge(
      color: color(node!.child('color')) ?? const Color(0xFF000000),
      width: switch (style) {
        'thick' || 'double' => 3,
        _ when style.toLowerCase().contains('medium') => 2,
        _ => 1,
      },
      dashes: style.toLowerCase().contains('dash')
          ? const [4, 2]
          : style == 'dotted' || style == 'hair'
          ? const [1, 2]
          : const [],
      twice: style == 'double',
    );
  }

  /// The color [node] gives as `rgb`, a `theme` slot or an `indexed` one,
  /// with its tint.
  Color? color(XmlNode? node) {
    if (node == null) {
      return null;
    }
    final slot = int.tryParse(node['theme'] ?? '');
    final index = int.tryParse(node['indexed'] ?? '');
    final base = node['rgb'] != null
        ? hexColor(node['rgb'])
        : slot != null
        ? (slot >= 0 && slot < _themeOrder.length
              ? _theme[_themeOrder[slot]]
              : null)
        : index == null
        ? null
        : index >= 0 && index < _indexed.length
        ? _indexed[index]
        : _standardColor(index);
    final tint = double.tryParse(node['tint'] ?? '') ?? 0;
    return base == null || tint == 0 ? base : tintedColor(base, tint);
  }
}

/// How much of a fill pattern its front color covers.
const Map<String, double> _patternInk = {
  'gray0625': 0.0625,
  'gray125': 0.125,
  'lightGray': 0.25,
  'mediumGray': 0.5,
  'darkGray': 0.75,
};

bool _on(String? value) => value == '1' || value == 'true';

bool _off(String? value) => value == '0' || value == 'false';

XlsxVerticalAlign _vertical(String? value) => switch (value) {
  'top' => XlsxVerticalAlign.top,
  'center' || 'justify' || 'distributed' => XlsxVerticalAlign.center,
  _ => XlsxVerticalAlign.bottom,
};

TextAlign? _horizontal(String? value) => switch (value) {
  'left' => TextAlign.left,
  'center' || 'centerContinuous' => TextAlign.center,
  'right' => TextAlign.right,
  'justify' || 'distributed' => TextAlign.justify,
  _ => null,
};

/// Excel numbers theme colors light first: `lt1`, `dk1`, `lt2`, `dk2`,
/// then the accents and links.
const List<String> _themeOrder = [
  'lt1',
  'dk1',
  'lt2',
  'dk2',
  'accent1',
  'accent2',
  'accent3',
  'accent4',
  'accent5',
  'accent6',
  'hlink',
  'folHlink',
];

/// The first color of the standard palette that is not a repeat.
const int _firstStandard = 8;

Color? _standardColor(int index) {
  // The first eight repeat the next eight.
  final at = index < _firstStandard ? index : index - _firstStandard;
  return at >= 0 && at < _standardColors.length
      ? Color(0xFF000000 | _standardColors[at])
      : null;
}

/// Excel's standard palette, for files from before theme colors.
const List<int> _standardColors = [
  0x000000, 0xFFFFFF, 0xFF0000, 0x00FF00, 0x0000FF, 0xFFFF00, 0xFF00FF, //
  0x00FFFF, 0x800000, 0x008000, 0x000080, 0x808000, 0x800080, 0x008080, //
  0xC0C0C0, 0x808080, 0x9999FF, 0x993366, 0xFFFFCC, 0xCCFFFF, 0x660066, //
  0xFF8080, 0x0066CC, 0xCCCCFF, 0x000080, 0xFF00FF, 0xFFFF00, 0x00FFFF, //
  0x800080, 0x800000, 0x008080, 0x0000FF, 0x00CCFF, 0xCCFFFF, 0xCCFFCC, //
  0xFFFF99, 0x99CCFF, 0xFF99CC, 0xCC99FF, 0xFFCC99, 0x3366FF, 0x33CCCC, //
  0x99CC00, 0xFFCC00, 0xFF9900, 0xFF6600, 0x666699, 0x969696, 0x003366, //
  0x339966, 0x003300, 0x333300, 0x993300, 0x993366, 0x333399, 0x333333, //
];
