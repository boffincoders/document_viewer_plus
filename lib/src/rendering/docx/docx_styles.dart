import 'dart:math' as math;
import 'dart:ui';

import '../drawing/drawing_color.dart';
import '../ooxml/xml_tree.dart';
import '../pptx/pptx_model.dart';
import '../pptx/pptx_style.dart';
import 'docx_model.dart';

/// Twentieths of a point in a pixel.
const double _twipsPerPixel = 15;

/// Half points in a pixel.
const double _halfPointsPerPixel = 1.5;

/// Eighths of a point in a pixel, for the width of lines.
const double _eighthsPerPixel = 6;

/// A point in pixels.
const double _pixelsPerPoint = 4 / 3;

/// The line spacing that counts as single, in 240ths of a line.
const double _singleLine = 240;

/// The font size when nothing sets one: 10 points.
const double _defaultFontSize = 10 * _pixelsPerPoint;

/// The font when nothing sets one.
const String _defaultFont = 'Times New Roman';

/// The longest chain of styles that is followed.
const int _deepestStyle = 20;

/// Below this lightness, text of automatic color is white.
const double _darkFill = 0.2;

const Color _black = Color(0xFF000000);
const Color _white = Color(0xFFFFFFFF);

/// A length in twentieths of a point as pixels, or null when missing.
///
/// ```dart
/// docxTwips('1440'); // 96, an inch
/// ```
double? docxTwips(String? value) {
  final number = double.tryParse(value ?? '');
  return number == null ? null : number / _twipsPerPixel;
}

/// Whether [node], an element such as `w:b`, switches something on. Null
/// when it is missing.
bool? docxFlag(XmlNode? node) => node == null
    ? null
    : !const {'0', 'false', 'off', 'none'}.contains(node['val']);

/// The color [node] fills with, or null.
Color? docxShade(XmlNode? node) => node == null
    ? null
    : hexColor(node['fill']) ??
          (node['val'] == 'solid' ? hexColor(node['color']) : null);

/// The line [node] describes, or null for none.
PptxLine? docxLine(XmlNode? node) {
  if (node == null || const {null, 'nil', 'none'}.contains(node['val'])) {
    return null;
  }
  final width = (double.tryParse(node['sz'] ?? '') ?? 4) / _eighthsPerPixel;
  return PptxLine(
    color: hexColor(node['color']) ?? _black,
    width: width,
    dashes: switch (node['val']) {
      'dotted' => [width, width * 2],
      'dashed' || 'dashSmallGap' => [width * 4, width * 3],
      _ => const [],
    },
  );
}

/// Property elements of one kind, most specific first.
extension type DocxProperties(List<XmlNode> _sources) {
  /// The first element called [name].
  XmlNode? node(String name) {
    for (final source in _sources) {
      final found = source.child(name);
      if (found != null) {
        return found;
      }
    }
    return null;
  }

  /// The first attribute called one of [names] on an element called [node].
  String? attribute(String node, List<String> names) {
    for (final source in _sources) {
      final found = source.child(node);
      for (final name in names) {
        final value = found?[name];
        if (value != null) {
          return value;
        }
      }
    }
    return null;
  }

  /// Whether the element called [name] is on.
  bool flag(String name) => docxFlag(node(name)) ?? false;
}

/// A style with those it is based on, most specific first.
typedef DocxStyleChain = ({
  String id,
  List<XmlNode> paragraph,
  List<XmlNode> run,
  int heading,
});

/// The styles of a document.
final class DocxStyles {
  /// Reads the style part [root] with the theme [fonts].
  DocxStyles(XmlNode? root, this._fonts) {
    for (final style in root?.all('style') ?? const <XmlNode>[]) {
      final id = style['styleId'];
      if (id == null) {
        continue;
      }
      _styles[id] = style;
      if (pptxOn(style['default']) ?? false) {
        _defaults[style['type'] ?? ''] = id;
      }
    }
    final defaults = root?.child('docDefaults');
    _paragraph = defaults?.at(['pPrDefault', 'pPr']);
    _run = defaults?.at(['rPrDefault', 'rPr']);
  }

  final Map<String, String> _fonts;
  final Map<String, XmlNode> _styles = {};
  final Map<String, String> _defaults = {};
  final Map<String, DocxStyleChain> _chains = {};
  late final XmlNode? _paragraph;
  late final XmlNode? _run;

  /// The styles [id] is made of, from itself to the one it starts from.
  List<XmlNode> ancestry(String? id) {
    final found = <XmlNode>[];
    var next = id;
    while (next != null && found.length < _deepestStyle) {
      final style = _styles[next];
      if (style == null || found.contains(style)) {
        break;
      }
      found.add(style);
      next = style.value('basedOn');
    }
    return found;
  }

  /// The paragraph style [id], or the default one.
  DocxStyleChain paragraphStyle(String? id) {
    final own = _styles.containsKey(id) ? id : _defaults['paragraph'];
    return _chains.putIfAbsent(own ?? '', () {
      final styles = ancestry(own);
      var heading = 0;
      for (final style in styles) {
        final level = int.tryParse(
          style.at(['pPr'])?.value('outlineLvl') ?? '',
        );
        final name = _headingName.firstMatch(style.value('name') ?? '');
        if (level != null || name != null) {
          heading = level == null ? int.parse(name![1]!) : docxHeading(level);
          break;
        }
      }
      return (
        id: own ?? '',
        paragraph: [for (final style in styles) ?style.child('pPr')],
        run: [for (final style in styles) ?style.child('rPr')],
        heading: heading,
      );
    });
  }

  static final RegExp _headingName = RegExp(
    r'^heading ([1-9])$',
    caseSensitive: false,
  );

  /// The run properties of the character style [id].
  List<XmlNode> characterStyle(String? id) => [
    for (final style in ancestry(id)) ?style.child('rPr'),
  ];

  /// The default table style's name.
  String? get defaultTable => _defaults['table'];

  /// The paragraph properties in [sources], then the document's own.
  DocxProperties paragraph(Iterable<XmlNode> sources) =>
      DocxProperties([...sources, ?_paragraph]);

  /// The run properties in [sources], then the document's own.
  DocxProperties run(Iterable<XmlNode> sources) =>
      DocxProperties([...sources, ?_run]);

  /// An empty run formatted as [properties] say, on [background].
  PptxRun format(DocxProperties properties, Color? background) {
    final size = double.tryParse(properties.attribute('sz', ['val']) ?? '');
    final underline = properties.attribute('u', ['val']);
    final raised = properties.attribute('vertAlign', ['val']);
    final highlight = properties.attribute('highlight', ['val']);
    final automatic =
        background != null && background.computeLuminance() < _darkFill
        ? _white
        : _black;
    return PptxRun(
      text: '',
      fontSize: size == null || size <= 0
          ? _defaultFontSize
          : size / _halfPointsPerPixel,
      bold: properties.flag('b'),
      italic: properties.flag('i'),
      underline: underline != null && underline != 'none',
      strike: properties.flag('strike') || properties.flag('dstrike'),
      color: hexColor(properties.attribute('color', ['val'])) ?? automatic,
      highlight:
          _highlights[highlight] ??
          (highlight == null ? docxShade(properties.node('shd')) : null),
      letterSpacing: docxTwips(properties.attribute('spacing', ['val'])) ?? 0,
      font: _font(properties),
      raised: switch (raised) {
        'superscript' => 1,
        'subscript' => -1,
        _ => 0,
      },
      capitals: properties.flag('caps') || properties.flag('smallCaps'),
    );
  }

  String _font(DocxProperties properties) {
    for (final source in properties._sources) {
      final fonts = source.child('rFonts');
      if (fonts == null) {
        continue;
      }
      final theme = fonts['asciiTheme'] ?? fonts['hAnsiTheme'];
      final found = theme == null
          ? fonts['ascii'] ?? fonts['hAnsi']
          : _fonts[theme.startsWith('major') ? 'major' : 'minor'];
      if (found != null) {
        return found;
      }
    }
    return _defaultFont;
  }

  /// The layout [properties] describe, for a paragraph of the style [id].
  DocxFormat layout(DocxProperties properties, String id) {
    double twips(String node, List<String> names) =>
        docxTwips(properties.attribute(node, names)) ?? 0;
    // Spacing that Word works out itself, as web pages do.
    double space(String side) =>
        pptxOn(properties.attribute('spacing', ['${side}Autospacing'])) ?? false
        ? _automaticSpace
        : twips('spacing', [side]);
    final line = double.tryParse(
      properties.attribute('spacing', ['line']) ?? '',
    );
    final rule = properties.attribute('spacing', ['lineRule']);
    // The most specific indent of the first line counts, hanging or not.
    final first = properties._sources
        .map((source) => source.child('ind'))
        .where((ind) => ind?['hanging'] != null || ind?['firstLine'] != null)
        .firstOrNull;
    final hanging = docxTwips(first?['hanging']);
    final rightToLeft = properties.flag('bidi');
    final borders = properties.node('pBdr');
    final tabs = <double, DocxTabStop>{};
    for (final source in properties._sources.reversed) {
      for (final tab in source.child('tabs')?.all('tab') ?? const <XmlNode>[]) {
        final at = docxTwips(tab['pos']);
        if (at == null || tab['val'] == 'bar') {
          continue;
        }
        if (tab['val'] == 'clear') {
          tabs.remove(at);
          continue;
        }
        tabs[at] = (
          at: at,
          align: switch (tab['val']) {
            'center' => DocxTabAlign.center,
            'right' || 'end' || 'decimal' => DocxTabAlign.right,
            _ => DocxTabAlign.left,
          },
          leader: !const {null, 'none'}.contains(tab['leader']),
        );
      }
    }
    return DocxFormat(
      align: switch (properties.attribute('jc', ['val'])) {
        'center' => TextAlign.center,
        'right' || 'end' => rightToLeft ? TextAlign.left : TextAlign.right,
        'both' || 'distribute' => TextAlign.justify,
        _ => rightToLeft ? TextAlign.right : TextAlign.left,
      },
      left: twips('ind', ['left', 'start']),
      right: twips('ind', ['right', 'end']),
      firstLine: hanging == null
          ? docxTwips(first?['firstLine']) ?? 0
          : -hanging,
      before: space('before'),
      after: space('after'),
      lineHeight: line == null || (rule != null && rule != 'auto')
          ? 1
          : math.max(_smallestLine, line / _singleLine),
      exactLine: rule == 'exact' && line != null ? line / _twipsPerPixel : null,
      leastLine: rule == 'atLeast' && line != null
          ? line / _twipsPerPixel
          : null,
      style: id,
      contextual: properties.flag('contextualSpacing'),
      keepNext: properties.flag('keepNext'),
      keepLines: properties.flag('keepLines'),
      pageBreakBefore: properties.flag('pageBreakBefore'),
      widowControl: docxFlag(properties.node('widowControl')) ?? true,
      tabs: tabs.values.toList()..sort((a, b) => a.at.compareTo(b.at)),
      box: DocxBox(
        fill: docxShade(properties.node('shd')),
        borders: [
          for (final side in ['left', 'top', 'right', 'bottom'])
            switch (docxLine(borders?.child(side))) {
              final PptxLine line => (
                line: line,
                space:
                    (double.tryParse(borders?.child(side)?['space'] ?? '') ??
                        0) *
                    _pixelsPerPoint,
              ),
              null => null,
            },
        ],
      ),
      rightToLeft: rightToLeft,
    );
  }

  static const double _smallestLine = 0.5;
  static const double _automaticSpace = 14 * _pixelsPerPoint;
}

/// The heading level of the outline [level], which counts from 0 and uses 9
/// for ordinary text.
int docxHeading(int level) => level < 0 || level > 8 ? 0 : level + 1;

const Map<String, Color> _highlights = {
  'black': Color(0xFF000000),
  'blue': Color(0xFF0000FF),
  'cyan': Color(0xFF00FFFF),
  'darkBlue': Color(0xFF000080),
  'darkCyan': Color(0xFF008080),
  'darkGray': Color(0xFF808080),
  'darkGreen': Color(0xFF008000),
  'darkMagenta': Color(0xFF800080),
  'darkRed': Color(0xFF800000),
  'darkYellow': Color(0xFF808000),
  'green': Color(0xFF00FF00),
  'lightGray': Color(0xFFC0C0C0),
  'magenta': Color(0xFFFF00FF),
  'red': Color(0xFFFF0000),
  'white': Color(0xFFFFFFFF),
  'yellow': Color(0xFFFFFF00),
};

/// Characters of the Symbol and Wingdings fonts, by their code in the font,
/// as the Unicode characters they look like.
const Map<int, String> _symbols = {
  0x2D: '–', 0x6C: '●', 0x6E: '■', 0x6F: '□', 0x71: '❑', 0x72: '❒', //
  0x75: '◆', 0x76: '❖', 0x77: '⬥', 0xA3: '≤', 0xA7: '▪', 0xA8: '□', //
  0xAE: '→', 0xB0: '°', 0xB3: '≥', 0xB4: '×', 0xB7: '•', 0xD8: '➢', //
  0xE0: '→', 0xE8: '➔', 0xFB: '✗', 0xFC: '✓', 0xFD: '☒', 0xFE: '☑',
};

/// Whether [font] has pictures in place of letters.
bool docxIsSymbolFont(String? font) =>
    font != null && (font == 'Symbol' || font.startsWith('Wingdings'));

const int _privateFirst = 0xF000;
const int _privateLast = 0xF0FF;

/// [text] with the characters of symbol fonts replaced by ordinary ones. It
/// keeps its length.
String docxSymbols(String text, {required bool symbolFont}) {
  final result = StringBuffer();
  for (final code in text.codeUnits) {
    final private = code >= _privateFirst && code <= _privateLast;
    result.write(
      private || (symbolFont && code > 0x20)
          ? _symbols[private ? code - _privateFirst : code] ?? '•'
          : String.fromCharCode(code),
    );
  }
  return result.toString();
}

/// [number] written in the Word format [format], such as `upperRoman`.
String docxNumber(int number, String? format) => switch (format) {
  'lowerLetter' => _letters(number).toLowerCase(),
  'upperLetter' => _letters(number),
  'lowerRoman' => pptxNumber(number, 'romanLcPlain'),
  'upperRoman' => pptxNumber(number, 'romanUcPlain'),
  'decimalZero' => '$number'.padLeft(2, '0'),
  'ordinal' => '$number${_ordinal(number)}',
  'none' => '',
  _ => '$number',
};

/// Word writes the letters after Z as AA, BB and so on.
String _letters(int number) => number < 1
    ? ''
    : String.fromCharCode(0x41 + (number - 1) % 26) *
          math.min((number - 1) ~/ 26 + 1, 10);

String _ordinal(int number) => number % 100 ~/ 10 == 1
    ? 'th'
    : switch (number % 10) {
        1 => 'st',
        2 => 'nd',
        3 => 'rd',
        _ => 'th',
      };

/// The lists of a document, and the numbers they have reached.
final class DocxNumbering {
  /// Reads the numbering part [root].
  DocxNumbering(XmlNode? root, DocxStyles styles) {
    for (final list in root?.all('abstractNum') ?? const <XmlNode>[]) {
      _lists[list['abstractNumId'] ?? ''] = list;
    }
    for (final item in root?.all('num') ?? const <XmlNode>[]) {
      _items[item['numId'] ?? ''] = item;
    }
    // A list may only name the style that holds the real one.
    for (final MapEntry(:key, :value) in _lists.entries.toList()) {
      final link = value.value('numStyleLink');
      if (link == null) {
        continue;
      }
      final target = styles
          .ancestry(link)
          .map((style) => style.at(['pPr', 'numPr'])?.value('numId'))
          .nonNulls
          .firstOrNull;
      final real = _lists[_items[target]?.value('abstractNumId')];
      if (real != null) {
        _lists[key] = real;
      }
    }
  }

  final Map<String, XmlNode> _lists = {};
  final Map<String, XmlNode> _items = {};
  final Map<String, Map<int, int>> _counters = {};
  final Set<(String, int)> _restarted = {};

  /// The properties of [level] of the list [id], or null.
  XmlNode? level(String? id, int level) {
    final item = _items[id];
    final own = _override(item, level)?.child('lvl');
    return own ?? _level(_lists[item?.value('abstractNumId')], level);
  }

  XmlNode? _level(XmlNode? list, int level) =>
      list?.all('lvl').where((node) => node['ilvl'] == '$level').firstOrNull;

  XmlNode? _override(XmlNode? item, int level) => item
      ?.all('lvlOverride')
      .where((node) => node['ilvl'] == '$level')
      .firstOrNull;

  /// The level of the list [id] that belongs to the paragraph style [style].
  int levelOf(String id, String style) {
    final list = _lists[_items[id]?.value('abstractNumId')];
    final found = list
        ?.all('lvl')
        .where((node) => node.value('pStyle') == style)
        .firstOrNull;
    return int.tryParse(found?['ilvl'] ?? '') ?? 0;
  }

  int _start(String id, int at) =>
      int.tryParse(level(id, at)?.value('start') ?? '') ?? 1;

  /// Counts one more item at [at] in the list [id] and returns its label, or
  /// null when the list has none.
  String? next(String id, int at) {
    final item = _items[id];
    final own = level(id, at);
    if (item == null || own == null) {
      return null;
    }
    final counters = _counters.putIfAbsent(
      item.value('abstractNumId') ?? id,
      () => {},
    );
    final restart = _override(item, at)?.value('startOverride');
    if (restart != null && _restarted.add((id, at))) {
      counters[at] = (int.tryParse(restart) ?? 1) - 1;
    }
    counters[at] = (counters[at] ?? _start(id, at) - 1) + 1;
    counters.removeWhere((level, _) => level > at);
    final format = own.value('numFmt');
    final text = own.value('lvlText') ?? '';
    if (format == 'bullet') {
      return text;
    }
    final legal = docxFlag(own.child('isLgl')) ?? false;
    return text.replaceAllMapped(_place, (match) {
      final level = int.parse(match[1]!) - 1;
      final number = counters[level] ??= _start(id, level);
      return docxNumber(
        number,
        legal ? 'decimal' : this.level(id, level)?.value('numFmt'),
      );
    });
  }

  static final RegExp _place = RegExp('%([1-9])');
}

/// How one table looks: its style, and what the table itself changes.
final class DocxTableLook {
  /// Creates the look of the table with the properties [own], which has
  /// [rows] rows.
  DocxTableLook(DocxStyles styles, XmlNode? own, this._rows)
    : _styles = styles.ancestry(own?.value('tblStyle') ?? styles.defaultTable),
      _own = own {
    final look = own?.child('tblLook');
    final bits = int.tryParse(look?['val'] ?? '', radix: 16) ?? 0;
    bool on(String name, int bit) => pptxOn(look?[name]) ?? bits & bit != 0;
    _firstRow = on('firstRow', 0x20);
    _lastRow = on('lastRow', 0x40);
    _firstColumn = on('firstColumn', 0x80);
    _lastColumn = on('lastColumn', 0x100);
    _rowBands = !on('noHBand', 0x200);
    _columnBands = !on('noVBand', 0x400);
  }

  final List<XmlNode> _styles;
  final XmlNode? _own;
  final int _rows;
  late final bool _firstRow;
  late final bool _lastRow;
  late final bool _firstColumn;
  late final bool _lastColumn;
  late final bool _rowBands;
  late final bool _columnBands;

  int _band(String name) => math.max(
    1,
    int.tryParse(
          _styles
                  .map((style) => style.child('tblPr')?.value(name))
                  .nonNulls
                  .firstOrNull ??
              '',
        ) ??
        1,
  );

  late final int _rowBand = _band('tblStyleRowBandSize');
  late final int _columnBand = _band('tblStyleColBandSize');

  /// The parts of the style that apply to a cell, most specific first.
  /// [last] is whether the cell is the last of its row.
  List<XmlNode> parts(int row, int column, {required bool last}) {
    final top = _firstRow && row == 0;
    final bottom = _lastRow && row == _rows - 1;
    final start = _firstColumn && column == 0;
    final end = _lastColumn && last;
    final names = [
      if (top && start) 'nwCell',
      if (top && end) 'neCell',
      if (bottom && start) 'swCell',
      if (bottom && end) 'seCell',
      if (top) 'firstRow',
      if (bottom) 'lastRow',
      if (start) 'firstCol',
      if (end) 'lastCol',
      if (_rowBands && !top && !bottom)
        (row - (_firstRow ? 1 : 0)) ~/ _rowBand % 2 == 0
            ? 'band1Horz'
            : 'band2Horz',
      if (_columnBands && !start && !end)
        (column - (_firstColumn ? 1 : 0)) ~/ _columnBand % 2 == 0
            ? 'band1Vert'
            : 'band2Vert',
    ];
    return [
      for (final name in names)
        for (final style in _styles)
          ...style.all('tblStylePr').where((part) => part['type'] == name),
      ..._styles,
    ];
  }

  /// The properties of the whole table, the table's own first.
  late final List<XmlNode> properties = [
    ?_own,
    for (final style in _styles) ?style.child('tblPr'),
  ];

  /// The line on [side] of a cell, where [edge] is whether the table ends
  /// there. [cell] holds the cell's properties and [parts] those of its part
  /// of the style.
  PptxLine? line(
    String side,
    XmlNode? cell,
    List<XmlNode> parts, {
    required bool edge,
  }) {
    final inner = side == 'left' || side == 'right' ? 'insideV' : 'insideH';
    XmlNode? find(XmlNode? borders, {required bool outer}) => outer
        ? borders?.child(side) ??
              borders?.child(side == 'left' ? 'start' : 'end')
        : borders?.child(inner);
    final stated = find(cell?.child('tcBorders'), outer: true);
    if (stated != null) {
      return docxLine(stated);
    }
    for (final part in parts) {
      final borders = part.at(['tcPr', 'tcBorders']);
      final found =
          (edge ? null : find(borders, outer: false)) ??
          find(borders, outer: true);
      if (found != null) {
        return docxLine(found);
      }
    }
    for (final table in properties) {
      final found = find(table.child('tblBorders'), outer: edge);
      if (found != null) {
        return docxLine(found);
      }
    }
    return null;
  }
}
