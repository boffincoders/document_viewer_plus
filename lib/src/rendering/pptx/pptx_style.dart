import 'dart:math' as math;
import 'dart:ui';

import '../drawing/drawing_color.dart';
import '../office/symbol_font.dart';
import '../ooxml/xml_tree.dart';
import 'pptx_model.dart';

/// English Metric Units in one CSS pixel at 96 dots per inch.
const double pptxEmusPerPixel = 9525;

/// Font sizes are in hundredths of a point; a point is 4/3 pixels.
const double pptxHundredthsPerPixel = 75;

/// List levels a text style can define.
const int _levels = 9;

/// Corners of 100%, as `spcPct` counts it.
const double _fullSpacing = 100000;

/// The width of a theme line whose width the file does not repeat.
const double _styleLineWidth = 1;

/// A length in EMUs as slide pixels; 0 when it is missing.
double pptxPixels(String? value) =>
    (double.tryParse(value ?? '') ?? 0) / pptxEmusPerPixel;

/// An on or off attribute, or null when it is missing.
bool? pptxOn(String? value) => switch (value) {
  '1' || 'true' || 'on' => true,
  '0' || 'false' || 'off' => false,
  _ => null,
};

/// Which master text style a placeholder of [type] uses.
String pptxStyleOf(String? type) => switch (type) {
  'title' || 'ctrTitle' => 'title',
  'dt' || 'ftr' || 'sldNum' || 'hdr' => 'other',
  _ => 'body',
};

/// A fill of one [color], or null for none.
PptxFill? pptxPlain(Color? color) => color == null ? null : PptxFill([color]);

const Set<String> _fillNames = {
  'solidFill',
  'gradFill',
  'noFill',
  'pattFill',
  'blipFill',
  'grpFill',
};

/// Whether [holder] says how it is filled, even with nothing.
bool pptxHasFill(XmlNode holder) =>
    holder.children.any((node) => _fillNames.contains(node.name));

/// The fill stated in [holder], such as a shape's properties, or null.
PptxFill? pptxFill(XmlNode holder, Map<String, Color> palette) {
  final solid = holder.child('solidFill');
  if (solid != null) {
    return pptxPlain(drawingColor(solid, palette));
  }
  final pattern = holder.child('pattFill');
  if (pattern != null) {
    // A pattern is drawn as the color it looks like from a distance.
    final front = drawingColor(pattern.child('fgClr'), palette);
    final back = drawingColor(pattern.child('bgClr'), palette);
    return pptxPlain(Color.lerp(back, front, 0.5));
  }
  final gradient = holder.child('gradFill');
  if (gradient == null) {
    return null;
  }
  final stops = <(double, Color)>[
    for (final stop in gradient.child('gsLst')?.all('gs') ?? const <XmlNode>[])
      if (drawingColor(stop, palette) case final Color color)
        ((double.tryParse(stop['pos'] ?? '') ?? 0) / drawingPercent, color),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  if (stops.length < 2) {
    return pptxPlain(stops.firstOrNull?.$2);
  }
  final angle = double.tryParse(gradient.child('lin')?['ang'] ?? '') ?? 0;
  return PptxFill(
    [for (final stop in stops) stop.$2],
    stops: [for (final stop in stops) stop.$1.clamp(0, 1)],
    angle: angle / drawingDegree * math.pi / 180,
    radial: gradient.child('path') != null,
  );
}

/// The fill of a shape: the first of [properties] that states one, or the
/// theme color its [style] refers to.
PptxFill? pptxShapeFill(
  Iterable<XmlNode> properties,
  XmlNode? style,
  Map<String, Color> palette,
) {
  for (final node in properties) {
    if (pptxHasFill(node)) {
      return pptxFill(node, palette);
    }
  }
  return style == null || style['idx'] == '0'
      ? null
      : pptxPlain(drawingColor(style, palette));
}

/// The line [node] describes, with the color and width of [style] where it
/// leaves them out; null for none.
PptxLine? pptxLine(XmlNode? node, XmlNode? style, Map<String, Color> palette) {
  final index = int.tryParse(style?['idx'] ?? '') ?? 0;
  if (node?.child('noFill') != null || (node == null && index == 0)) {
    return null;
  }
  final gradient = node?.at(['gradFill', 'gsLst', 'gs']);
  final color =
      drawingColor(node?.child('solidFill'), palette) ??
      drawingColor(gradient, palette) ??
      (index == 0 ? null : drawingColor(style, palette));
  if (color == null) {
    return null;
  }
  final stated = double.tryParse(node?['w'] ?? '');
  final width = stated == null
      ? _styleLineWidth * math.max(1, index)
      : stated / pptxEmusPerPixel;
  bool arrow(String end) =>
      !const {null, 'none'}.contains(node?.child(end)?['type']);
  return PptxLine(
    color: color,
    width: width,
    dashes: [
      for (final length in _dashes[node?.value('prstDash')] ?? const <double>[])
        length * math.max(1, width),
    ],
    startArrow: arrow('headEnd'),
    endArrow: arrow('tailEnd'),
  );
}

/// The preset dash patterns, in line widths.
const Map<String, List<double>> _dashes = {
  'dot': [1, 3],
  'sysDot': [1, 1],
  'dash': [4, 3],
  'sysDash': [3, 1],
  'lgDash': [8, 3],
  'dashDot': [4, 3, 1, 3],
  'sysDashDot': [3, 1, 1, 1],
  'lgDashDot': [8, 3, 1, 3],
  'lgDashDotDot': [8, 3, 1, 3, 1, 3],
  'sysDashDotDot': [3, 1, 1, 1, 1, 1],
};

/// The outer shadow in an effect list, or null.
({Color color, Offset offset, double blur})? pptxShadow(
  XmlNode? effects,
  Map<String, Color> palette,
) {
  final node = effects?.child('outerShdw');
  final color = drawingColor(node, palette);
  if (node == null || color == null) {
    return null;
  }
  final angle =
      (double.tryParse(node['dir'] ?? '') ?? 0) / drawingDegree * math.pi / 180;
  return (
    color: color,
    offset: Offset.fromDirection(angle, pptxPixels(node['dist'])),
    blur: pptxPixels(node['blurRad']),
  );
}

/// The text box described by [boxes], most specific first, around
/// [paragraphs]. The elements are `bodyPr`, or `tcPr` for a table cell.
PptxText pptxTextBox(List<XmlNode> boxes, List<PptxParagraph> paragraphs) {
  String? read(String name, [String? cellName]) => boxes
      .map((box) => box[name] ?? (cellName == null ? null : box[cellName]))
      .nonNulls
      .firstOrNull;
  double inset(String? value, double fallback) =>
      value == null ? fallback : pptxPixels(value);
  return PptxText(
    paragraphs: paragraphs,
    insets: PptxInsets(
      inset(read('lIns', 'marL'), pptxTextInsets.left),
      inset(read('tIns', 'marT'), pptxTextInsets.top),
      inset(read('rIns', 'marR'), pptxTextInsets.right),
      inset(read('bIns', 'marB'), pptxTextInsets.bottom),
    ),
    verticalAlign: switch (read('anchor')) {
      'ctr' => 0,
      'b' => 1,
      _ => -1,
    },
    wrap: read('wrap') != 'none',
    quarterTurns: switch (read('vert')) {
      'vert' || 'eaVert' || 'wordArtVert' => 1,
      'vert270' => 3,
      _ => 0,
    },
  );
}

/// The text styles of a list, one `pPr` element per level.
final class PptxTextStyles {
  const PptxTextStyles._(this._properties, this._palette);

  /// Reads an element with `lvl1pPr` to `lvl9pPr`, such as `lstStyle`.
  factory PptxTextStyles.read(XmlNode? node, Map<String, Color> palette) =>
      PptxTextStyles._([
        for (var level = 1; level <= _levels; level++)
          node?.child('lvl${level}pPr'),
      ], palette);

  /// A style that only sets the weight and color of text.
  factory PptxTextStyles.plain({required bool bold, required Color color}) {
    final argb = color.toARGB32().toRadixString(16).padLeft(8, '0');
    final paragraph = XmlNode('pPr')
      ..children.add(
        XmlNode('defRPr', {'b': bold ? '1' : '0'})
          ..children.add(
            XmlNode('solidFill')
              ..children.add(XmlNode('srgbClr', {'val': argb.substring(2)})),
          ),
      );
    return PptxTextStyles._(List.filled(_levels, paragraph), const {});
  }

  /// A style that only sets the size of text, in hundredths of a point.
  factory PptxTextStyles.sized(int size) {
    final paragraph = XmlNode('pPr')
      ..children.add(XmlNode('defRPr', {'sz': '$size'}));
    return PptxTextStyles._(List.filled(_levels, paragraph), const {});
  }

  final List<XmlNode?> _properties;
  final Map<String, Color> _palette;

  /// The paragraph properties of [level], counted from 0.
  XmlNode? paragraph(int level) =>
      _properties.isEmpty ? null : _properties[level.clamp(0, _levels - 1)];
}

/// Turns the paragraphs of a text body into styled runs.
final class PptxTextReader {
  /// Creates a reader that looks styles up in [styles], most specific
  /// first, and falls back to [color].
  PptxTextReader(
    this._palette,
    this._styles,
    this._color, {
    required this.fontScale,
    required this.lineCut,
    required this.link,
    required this.fonts,
  });

  final Map<String, Color> _palette;
  final List<PptxTextStyles> _styles;
  final Color _color;

  /// How much the text was shrunk to fit its shape.
  final double fontScale;

  /// How much the line spacing was cut to fit the shape, as a share.
  final double lineCut;

  /// Reads a link element.
  final ({Uri? uri, int? slide})? Function(XmlNode? node) link;

  /// The theme's fonts, by the names text refers to them with.
  final Map<String, String> fonts;

  /// The numbers reached at each list level.
  final Map<int, int> _counters = {};

  /// The numbering style last used on each level. Another one starts again.
  final Map<int, String?> _numbering = {};

  /// Reads [nodes]. The first character is at [start] in the slide text, or
  /// -1 for text that is not searched.
  ({List<PptxParagraph> paragraphs, String text}) paragraphs(
    List<XmlNode> nodes,
    int start,
  ) {
    final found = <PptxParagraph>[];
    final text = StringBuffer();
    for (final node in nodes) {
      if (found.isNotEmpty) {
        text.write('\n');
      }
      final paragraph = _paragraph(node, start < 0 ? -1 : start + text.length);
      text.write(paragraph.text);
      found.add(paragraph);
    }
    return (paragraphs: found, text: text.toString().trimRight());
  }

  PptxParagraph _paragraph(XmlNode node, int start) {
    final own = node.child('pPr');
    final level = int.tryParse(own?['lvl'] ?? '') ?? 0;
    final sources = [
      ?own,
      for (final style in _styles)
        if (style.paragraph(level) case final XmlNode found) found,
    ];
    String? read(String name) =>
        sources.map((source) => source[name]).nonNulls.firstOrNull;
    XmlNode? child(String name) =>
        sources.map((source) => source.child(name)).nonNulls.firstOrNull;
    // Text properties that the runs may leave out, most specific first.
    final defaults = [
      for (final style in _styles)
        if (style.paragraph(level)?.child('defRPr') case final XmlNode found)
          (found, style._palette.isEmpty ? _palette : style._palette),
    ];
    final runs = <PptxRun>[
      for (final part in node.children)
        if (part.name == 'r' || part.name == 'fld')
          _run(part.child('t')?.text ?? '', part.child('rPr'), defaults)
        else if (part.name == 'br')
          _run('\n', part.child('rPr'), defaults),
    ];
    if (runs.isEmpty) {
      runs.add(_run('', node.child('endParaRPr'), defaults));
    }
    final size = runs.first.fontSize;
    final hasText = runs.any((run) => run.text.trim().isNotEmpty);
    final bullet = hasText ? _bullet(sources, level, runs.first) : null;
    final indent = pptxPixels(read('marL'));
    final hanging = -pptxPixels(read('indent'));
    final spacing = child('lnSpc');
    final percent = double.tryParse(spacing?.value('spcPct') ?? '');
    final exact = double.tryParse(spacing?.value('spcPts') ?? '');
    return PptxParagraph(
      runs: runs,
      start: start,
      align: switch (read('algn')) {
        'ctr' => TextAlign.center,
        'r' => TextAlign.right,
        'just' || 'dist' => TextAlign.justify,
        _ => pptxOn(read('rtl')) ?? false ? TextAlign.right : TextAlign.left,
      },
      bullet: bullet,
      indent: indent,
      hanging: bullet == null ? 0 : math.max(0, hanging),
      spaceBefore: _space(child('spcBef'), size),
      spaceAfter: _space(child('spcAft'), size),
      lineHeight: math.max(
        _smallestLine,
        (percent ?? _fullSpacing) / _fullSpacing - lineCut,
      ),
      exactLineHeight: exact == null ? null : exact / pptxHundredthsPerPixel,
      rightToLeft: pptxOn(read('rtl')) ?? false,
    );
  }

  static const double _smallestLine = 0.5;

  double _space(XmlNode? node, double fontSize) {
    final points = double.tryParse(node?.value('spcPts') ?? '');
    if (points != null) {
      return points / pptxHundredthsPerPixel;
    }
    final percent = double.tryParse(node?.value('spcPct') ?? '');
    return percent == null ? 0 : percent / _fullSpacing * fontSize;
  }

  PptxRun _run(
    String text,
    XmlNode? own,
    List<(XmlNode, Map<String, Color>)> defaults,
  ) {
    final sources = [if (own != null) (own, _palette), ...defaults];
    String? read(String name) =>
        sources.map((source) => source.$1[name]).nonNulls.firstOrNull;
    final size = double.tryParse(read('sz') ?? '');
    final target = link(own?.child('hlinkClick'));
    Color? color;
    for (final (node, palette) in sources) {
      color ??=
          drawingColor(node.child('solidFill'), palette) ??
          drawingColor(node.at(['gradFill', 'gsLst', 'gs']), palette);
    }
    final face = sources
        .map((source) => source.$1.child('latin')?['typeface'])
        .nonNulls
        .firstOrNull;
    // Text after a symbol often still names the font of the symbol, so only
    // a character on its own is taken for one.
    final symbolic =
        isSymbolFont(face) ||
        (text.trim().length == 1 &&
            isSymbolFont(own?.child('sym')?['typeface']));
    final underline = read('u');
    final strike = read('strike');
    return PptxRun(
      text: plainSymbols(text, symbolFont: symbolic),
      fontSize:
          (size == null || size <= 0
              ? pptxDefaultFontSize
              : size / pptxHundredthsPerPixel) *
          fontScale,
      bold: pptxOn(read('b')) ?? false,
      italic: pptxOn(read('i')) ?? false,
      underline: underline != null && underline != 'none',
      strike: strike != null && strike != 'noStrike',
      color: color ?? _color,
      highlight: drawingColor(own?.child('highlight'), _palette),
      letterSpacing:
          (double.tryParse(read('spc') ?? '') ?? 0) / pptxHundredthsPerPixel,
      font: face == null || face.startsWith('+') ? fonts[face] : face,
      raised: (int.tryParse(read('baseline') ?? '') ?? 0).sign,
      capitals: const {'all', 'small'}.contains(read('cap')),
      link: target?.uri,
      slideLink: target?.slide,
    );
  }

  /// The bullet or number before a paragraph, or null.
  PptxRun? _bullet(List<XmlNode> sources, int level, PptxRun first) {
    XmlNode? kind;
    for (final source in sources) {
      kind ??= source.children
          .where((node) => _bulletKinds.contains(node.name))
          .firstOrNull;
    }
    _counters.removeWhere((other, _) => other > level);
    if (kind == null || kind.name == 'buNone' || kind.name == 'buBlip') {
      _counters.remove(level);
      return null;
    }
    XmlNode? child(String name) =>
        sources.map((source) => source.child(name)).nonNulls.firstOrNull;
    final String text;
    if (kind.name == 'buAutoNum') {
      if (_numbering[level] != kind['type']) {
        _counters.remove(level);
        _numbering[level] = kind['type'];
      }
      final from = int.tryParse(kind['startAt'] ?? '') ?? 1;
      final number = _counters[level] = (_counters[level] ?? from - 1) + 1;
      text = pptxNumber(number, kind['type'] ?? '');
    } else {
      _counters.remove(level);
      final symbol = kind['char'] ?? '•';
      final font = child('buFont')?['typeface'] ?? '';
      text = isSymbolFont(font) ? _symbols[symbol] ?? '•' : symbol;
    }
    final size = double.tryParse(child('buSzPct')?['val'] ?? '');
    return PptxRun(
      text: text,
      fontSize:
          first.fontSize *
          (size == null ? 1 : size / drawingPercent).clamp(0.25, 4),
      bold: kind.name == 'buAutoNum' && first.bold,
      color: drawingColor(child('buClr'), _palette) ?? first.color,
      font: kind.name == 'buAutoNum' ? first.font : null,
    );
  }
}

const Set<String> _bulletKinds = {'buNone', 'buChar', 'buAutoNum', 'buBlip'};

/// Characters of the Wingdings and Symbol fonts that bullets use, as the
/// Unicode characters they look like.
const Map<String, String> _symbols = {
  'l': '●',
  'n': '■',
  'q': '❑',
  'v': '❖',
  'u': '◆',
  'w': '⬥',
  '§': '▪',
  'Ø': '➢',
  'ü': '✓',
  'û': '✗',
  'à': '→',
  '·': '•',
  'o': '○',
  '¨': '□',
  'þ': '☑',
};

/// [number] written as the numbering [type] says, such as `1.` or `iv)`.
///
/// ```dart
/// pptxNumber(4, 'romanLcParenR'); // 'iv)'
/// ```
String pptxNumber(int number, String type) {
  final value = type.startsWith('alpha')
      ? _letters(number)
      : type.startsWith('roman')
      ? _roman(number)
      : '$number';
  final cased = type.contains('Lc') ? value.toLowerCase() : value;
  return type.endsWith('ParenBoth')
      ? '($cased)'
      : type.endsWith('ParenR')
      ? '$cased)'
      : type.endsWith('Plain')
      ? cased
      : '$cased.';
}

String _letters(int number) {
  var rest = number;
  final codes = <int>[];
  while (rest > 0) {
    rest--;
    codes.add(0x41 + rest % 26);
    rest ~/= 26;
  }
  return String.fromCharCodes(codes.reversed);
}

String _roman(int number) {
  const values = [
    (1000, 'M'), (900, 'CM'), (500, 'D'), (400, 'CD'), (100, 'C'), //
    (90, 'XC'), (50, 'L'), (40, 'XL'), (10, 'X'), (9, 'IX'), (5, 'V'), //
    (4, 'IV'), (1, 'I'),
  ];
  var rest = number.clamp(0, 3999);
  final result = StringBuffer();
  for (final (value, letters) in values) {
    while (rest >= value) {
      result.write(letters);
      rest -= value;
    }
  }
  return result.toString();
}

/// The built-in table style a table uses. The file names the style but does
/// not describe it.
final class PptxTableLook {
  /// Finds the style [id].
  PptxTableLook(
    String? id,
    this._palette, {
    required this.header,
    required this.banded,
    required this.firstColumn,
  }) : _name = _tableStyles[id];

  final Map<String, Color> _palette;

  /// Whether the first row is a header.
  final bool header;

  /// Whether every other row is shaded.
  final bool banded;

  /// Whether the first column stands out.
  final bool firstColumn;

  /// The theme color of the style, `grid` for plain lines, or null when the
  /// style is not one of the built-in ones here.
  final String? _name;

  bool get _colored => _name != null && _name != 'grid';

  Color get _accent => _palette[_name] ?? const Color(0xFF4472C4);

  /// The background of a cell that sets none.
  Color? fill(int row, int column) {
    if (!_colored) {
      return null;
    }
    if ((header && row == 0) || (firstColumn && column == 0)) {
      return _accent;
    }
    final dark = banded && (row - (header ? 1 : 0)).isEven;
    return softColor(_accent, dark ? 0.4 : 0.2);
  }

  /// The text color of a cell that stands out, or null for ordinary cells.
  Color? strong(int row, int column) =>
      _colored && ((header && row == 0) || (firstColumn && column == 0))
      ? _palette['lt1'] ?? const Color(0xFFFFFFFF)
      : null;

  /// The line around cells that set none, or null.
  PptxLine? get border => _name == null
      ? null
      : PptxLine(
          color: _colored
              ? _palette['lt1'] ?? const Color(0xFFFFFFFF)
              : _palette['tx1'] ?? pptxDefaultTextColor,
          width: 4 / 3,
        );
}

/// PowerPoint's "Medium Style 2" in each theme color, its default table
/// style, and "Table Grid".
const Map<String, String> _tableStyles = {
  '{5C22544A-7EE6-4342-B048-85BDC9FD1C3A}': 'accent1',
  '{21E4AEA4-8DFA-4A89-87EB-49C32662AFE0}': 'accent2',
  '{F5AB1C69-6EDB-4FF4-983F-18BD219EF322}': 'accent3',
  '{00A15C55-8517-42AA-B614-E9B94910E393}': 'accent4',
  '{7DF18680-E054-41AD-8BC1-D1AEF772440D}': 'accent5',
  '{93296810-A885-4BE3-A3E7-6D5BEEA58F35}': 'accent6',
  '{073A0DAA-6AF3-43AB-8588-CEC1D06C72B9}': 'dk1',
  '{5940675A-B579-460E-94D1-54222C63F5DA}': 'grid',
};
