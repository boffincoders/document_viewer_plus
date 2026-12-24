import 'dart:math' as math;
import 'dart:typed_data';

import '../office/office_art.dart';
import '../office/office_bytes.dart';
import 'ppt_binary.dart';

/// Settings of a paragraph or of characters, by the bit that states them.
typedef PptSettings = Map<int, int>;

/// Where a link goes: the action that shapes and text state.
typedef PptAction = ({int kind, int jump, int link});

/// The text of a shape as the file stores it.
final class PptText {
  PptText._(this.type);

  /// What the text is, such as a title, which decides its style.
  final int type;

  /// The characters. Paragraphs end with `\r`.
  String characters = '';

  Uint8List? _style;
  Uint8List? _ruler;

  /// The settings PowerPoint 2000 added, such as numbered lists.
  Uint8List? numbering;

  /// The characters that stand for something else, such as the slide number.
  final Map<int, int> _fields = {};

  final List<(int, int, PptAction)> _links = [];

  /// The texts in [records]. Each starts with its type.
  static List<PptText> read(Iterable<ArtRecord> records) {
    final found = <PptText>[];
    PptAction? action;
    for (final record in records) {
      final body = record.body;
      if (record.type == _header) {
        found.add(PptText._(leUint32(body, 0)));
      }
      final text = found.lastOrNull;
      if (text == null) {
        continue;
      }
      switch (record.type) {
        case _characters:
          text.characters = leUtf16(body, 0, body.length ~/ 2);
        case _bytes:
          text.characters = String.fromCharCodes(body);
        case _styles:
          text._style = body;
        case _rulerRecord:
          text._ruler = body;
        case _action when record.instance == 0:
          action = pptAction(record);
        case _actionRange when record.instance == 0:
          if (action != null) {
            text._links.add((leUint32(body, 0), leUint32(body, 4), action));
          }
          action = null;
        case _numberField ||
            _dateField ||
            _plainDateField ||
            _headerField ||
            _footerField ||
            _formattedDateField:
          text._fields[leUint32(body, 0)] = record.type;
      }
    }
    for (final text in found) {
      text._links.sort((a, b) => a.$1.compareTo(b.$1));
    }
    return found;
  }
}

/// The action in [record], or null.
PptAction? pptAction(ArtRecord record) {
  final body = pptRecord(record.body, _actionAtom)?.body;
  return body == null || body.length < _actionBytes
      ? null
      : (kind: body[8], jump: body[10], link: leUint32(body, 4));
}

/// What the text of a slide takes from around it.
final class PptTextContext {
  /// Creates the surroundings of the text on one slide.
  const PptTextContext({
    required this.styles,
    required this.fonts,
    required this.scheme,
    required this.number,
    required this.date,
    required this.footer,
    required this.link,
  });

  /// The styles of the master.
  final PptStyles styles;

  /// The font names, by number.
  final Map<int, String> fonts;

  /// The colors that colors named by number stand for, as six digits.
  final List<String> scheme;

  /// The number of the slide.
  final int number;

  /// The date and the footer that the author wrote.
  final String date;

  /// The footer.
  final String footer;

  /// Returns the id of the relation an action follows, or null.
  final String? Function(PptAction action) link;
}

/// The text styles of a master.
final class PptStyles {
  final Map<int, List<(PptSettings, PptSettings)?>> _levels = {};
  PptSettings _paragraph = const {};
  PptSettings _characterStyle = const {};

  /// Adds the styles among [records]; later ones win.
  void add(Iterable<ArtRecord> records) {
    for (final record in records) {
      final reader = _SettingsReader(record.body);
      switch (record.type) {
        case _defaultParagraph:
          _paragraph = reader.paragraph();
        case _defaultCharacters:
          _characterStyle = reader.characters();
        case _masterStyle:
          final levels = List<(PptSettings, PptSettings)?>.filled(
            _mostLevels,
            null,
          );
          final count = math.min(reader.uint16(), _mostLevels);
          for (var i = 0; i < count; i++) {
            // Styles that are based on another one say which level is meant.
            final level = record.instance >= _firstDerived
                ? reader.uint16()
                : i;
            final style = (reader.paragraph(), reader.characters());
            if (level < _mostLevels) {
              levels[level] = style;
            }
          }
          _levels[record.instance] = levels;
      }
    }
  }

  /// The settings of text of [type] at [level].
  (PptSettings, PptSettings) at(int type, int level) {
    final base = _bases[type] ?? type;
    final own = [
      // A level leaves out what it shares with the ones above it.
      ...?_levels[base]?.take(level + 1),
      if (base != type) _levels[type]?.elementAtOrNull(level),
    ].nonNulls;
    return (
      {..._paragraph, for (final style in own) ...style.$1},
      {..._characterStyle, for (final style in own) ...style.$2},
    );
  }
}

/// The paragraphs of [text] as XML.
String pptParagraphs(PptText text, PptTextContext context) {
  final characters = text.characters;
  final paragraphs = <(int, int, (int, PptSettings))>[];
  final runs = <(int, int, (int, PptSettings))>[];
  final style = text._style;
  if (style != null) {
    final reader = _SettingsReader(style);
    // The text ends with a character that is not stored.
    final length = characters.length + 1;
    var at = 0;
    while (at < length && !reader.done) {
      final end = at + reader.length();
      final level = reader.uint16();
      paragraphs.add((at, end, (level, reader.paragraph())));
      at = end;
    }
    at = 0;
    var group = 0;
    while (at < length && !reader.done) {
      final end = at + reader.length();
      final settings = reader.characters();
      // Groups count to sixteen and start again.
      final next = settings[_group] ?? 0;
      group += (next - group) % _groups;
      runs.add((at, end, (group, settings)));
      at = end;
    }
  }
  final numbering = _numbering(text.numbering);
  final ruler = _rulerLevels(text._ruler);
  final paragraphSpans = _Spans(paragraphs);
  final runSpans = _Spans(runs);
  final links = _Spans(text._links);
  final cuts = <int>{
    for (final run in runs) run.$1,
    for (final link in text._links) ...[link.$1, link.$2],
    for (final at in text._fields.keys) ...[at, at + 1],
  };

  final xml = StringBuffer();
  var start = 0;
  while (start <= characters.length) {
    final mark = characters.indexOf('\r', start);
    final end = mark < 0 ? characters.length : mark;
    final (level, own) = paragraphSpans.at(start) ?? (0, const <int, int>{});
    final shown = math.min(level, _mostLevels - 1);
    final (paragraphStyle, characterStyle) = context.styles.at(
      text.type,
      shown,
    );
    final settings = {...paragraphStyle, ...?ruler[shown], ...own};
    xml.write('<a:p>');
    var from = start;
    final firstRun = runSpans.at(start);
    xml.write(
      _paragraphXml(
        settings,
        shown,
        numbering.elementAtOrNull(firstRun?.$1 ?? 0),
        context,
      ),
    );
    final content = StringBuffer();
    while (from < end) {
      var to = from + 1;
      while (to < end && !cuts.contains(to)) {
        to++;
      }
      final link = links.at(from);
      final id = link == null ? null : context.link(link);
      final properties = _charactersXml(
        {...characterStyle, ...?runSpans.at(from)?.$2},
        context,
        link: id,
      );
      final written = switch (text._fields[from]) {
        null => characters.substring(from, to),
        _numberField => '${context.number}',
        _footerField => context.footer,
        _headerField => '',
        _ => context.date,
      };
      for (final (i, line) in written.split(_lineBreaks).indexed) {
        if (i > 0) {
          content.write('<a:br><a:rPr$properties</a:rPr></a:br>');
        }
        if (line.isNotEmpty) {
          content.write(
            '<a:r><a:rPr$properties</a:rPr><a:t>${pptEscape(line)}</a:t></a:r>',
          );
        }
      }
      from = to;
    }
    if (content.isEmpty) {
      final properties = _charactersXml({
        ...characterStyle,
        ...?runSpans.at(start)?.$2,
      }, context);
      content.write('<a:endParaRPr$properties</a:endParaRPr>');
    }
    xml.write('$content</a:p>');
    start = end + 1;
  }
  return xml.toString();
}

/// [text] safe to write as XML.
String pptEscape(String text) => text
    .replaceAll(_controls, '')
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

final RegExp _controls = RegExp(r'[\x00-\x08\x0B-\x1F\uFFFE\uFFFF]');
final RegExp _lineBreaks = RegExp('[\x0B\n]');

String _paragraphXml(
  PptSettings settings,
  int level,
  ({int scheme, int start})? number,
  PptTextContext context,
) {
  final margin = settings[_leftMargin] ?? 0;
  final first = settings[_indent] ?? margin;
  final align = _alignments[settings[_align]];
  final xml = StringBuffer(
    '<a:pPr lvl="$level" marL="${(margin * pptEmus).round()}" '
    'indent="${((first - margin) * pptEmus).round()}"'
    '${align == null ? '' : ' algn="$align"'}'
    '${settings[_direction] == 1 ? ' rtl="1"' : ''}>'
    '${_spacing('lnSpc', settings[_lineSpacing])}'
    '${_spacing('spcBef', settings[_spaceBefore])}'
    '${_spacing('spcAft', settings[_spaceAfter])}',
  );
  if (settings[_hasBullet] != 1) {
    xml.write('<a:buNone/>');
  } else {
    final color = settings[_bulletHasColor] == 1
        ? _color(settings[_bulletColor], context.scheme)
        : null;
    if (color != null) {
      xml.write('<a:buClr><a:srgbClr val="$color"/></a:buClr>');
    }
    final size = settings[_bulletSize] ?? 0;
    if (settings[_bulletHasSize] == 1 && size > 0) {
      xml.write('<a:buSzPct val="${size * _thousandths}"/>');
    }
    if (number != null) {
      final type =
          _numberSchemes.elementAtOrNull(number.scheme) ?? 'arabicPeriod';
      xml.write('<a:buAutoNum type="$type" startAt="${number.start}"/>');
    } else {
      final font = settings[_bulletHasFont] == 1
          ? context.fonts[settings[_bulletFont]]
          : null;
      if (font != null) {
        xml.write('<a:buFont typeface="${pptEscape(font)}"/>');
      }
      var symbol = settings[_bulletCharacter] ?? _bullet;
      // Symbol fonts keep their characters in a private area.
      if (symbol & 0xFF00 == _symbols) {
        symbol &= 0xFF;
      }
      xml.write('<a:buChar char="${pptEscape(String.fromCharCode(symbol))}"/>');
    }
  }
  xml.write('</a:pPr>');
  return xml.toString();
}

String _spacing(String name, int? value) => value == null
    ? ''
    : value < 0
    ? '<a:$name><a:spcPts val="${(-value * _pointHundredths).round()}"/>'
          '</a:$name>'
    : '<a:$name><a:spcPct val="${value * _thousandths}"/></a:$name>';

/// The attributes and contents of `rPr`, from the end of its name on.
String _charactersXml(
  PptSettings settings,
  PptTextContext context, {
  String? link,
}) {
  final size = settings[_fontSize];
  final raised = settings[_position] ?? 0;
  // Links have a color of their own in every color scheme.
  final color = link == null
      ? _color(settings[_textColor], context.scheme)
      : context.scheme.elementAtOrNull(_linkColor);
  final font = context.fonts[settings[_font]];
  final underlined = settings[_underline] == 1 || link != null;
  return ' b="${settings[_bold] ?? 0}" i="${settings[_italic] ?? 0}"'
      '${underlined ? ' u="sng"' : ''}'
      '${size == null ? '' : ' sz="${size * 100}"'}'
      '${raised == 0 ? '' : ' baseline="${raised * _thousandths}"'}>'
      '${color == null ? '' : '<a:solidFill><a:srgbClr val="$color"/>'
                '</a:solidFill>'}'
      '${font == null ? '' : '<a:latin typeface="${pptEscape(font)}"/>'}'
      '${link == null ? '' : '<a:hlinkClick r:id="$link"/>'}';
}

/// The color [value] as six digits, or null when it states none.
String? _color(int? value, List<String> scheme) {
  if (value == null) {
    return null;
  }
  final index = value >> 24;
  return index == _ownColor
      ? pptDigits(value)
      : index < _schemeColors
      ? scheme.elementAtOrNull(index)
      : null;
}

/// The red, green and blue in [value], lowest first, as six digits.
String pptDigits(int value) => [
  value & 0xFF,
  value >> 8 & 0xFF,
  value >> 16 & 0xFF,
].map((part) => part.toRadixString(16).padLeft(2, '0')).join();

/// The margins by level that a text states for itself.
Map<int, PptSettings> _rulerLevels(Uint8List? bytes) {
  if (bytes == null) {
    return const {};
  }
  final reader = _SettingsReader(bytes);
  final stated = reader.uint32();
  bool has(int bit) => stated >> bit & 1 != 0;
  if (has(_rulerLevelCount)) {
    reader.uint16();
  }
  if (has(_rulerTabSize)) {
    reader.uint16();
  }
  if (has(_rulerTabs)) {
    reader.tabs();
  }
  return {
    for (var level = 0; level < _mostLevels; level++)
      level: {
        if (has(_rulerMargins + level)) _leftMargin: reader.int16(),
        if (has(_rulerIndents + level)) _indent: reader.int16(),
      },
  };
}

/// The numbering of each group of runs in [bytes]; null for none.
List<({int scheme, int start})?> _numbering(Uint8List? bytes) {
  final found = <({int scheme, int start})?>[];
  if (bytes == null) {
    return found;
  }
  final reader = _SettingsReader(bytes);
  while (!reader.done) {
    var stated = reader.uint32();
    bool has(int bit) => stated >> bit & 1 != 0;
    if (has(_bulletPicture)) {
      reader.uint16();
    }
    final numbered = has(_bulletNumbered) && reader.uint16() != 0;
    final scheme = has(_bulletScheme)
        ? (scheme: reader.uint16(), start: reader.uint16())
        : _firstScheme;
    found.add(numbered ? scheme : null);
    stated = reader.uint32();
    if (has(_newerRun)) {
      reader.uint32();
    }
    stated = reader.uint32();
    for (final bit in const [0, 1, 2]) {
      if (has(bit)) {
        reader.uint16();
      }
    }
    if (has(_bidirectional)) {
      reader.uint16();
    }
    if (has(_newerText)) {
      reader.uint32();
    }
    if (has(_smartTags)) {
      final count = reader.uint32();
      reader.skip(count * 4);
    }
  }
  return found;
}

/// Finds which of a list of ranges in order a rising position is in.
final class _Spans<T> {
  _Spans(this._spans);

  final List<(int, int, T)> _spans;
  int _next = 0;

  T? at(int position) {
    while (_next < _spans.length && _spans[_next].$2 <= position) {
      _next++;
    }
    return _next < _spans.length && _spans[_next].$1 <= position
        ? _spans[_next].$3
        : null;
  }
}

/// Reads settings, which are stored one after the other when a bit says so.
final class _SettingsReader {
  _SettingsReader(this._data);

  final Uint8List _data;
  int _at = 0;

  bool get done => _at >= _data.length;

  void skip(int bytes) => _at += bytes;

  int uint16() {
    final value = leUint16(_data, _at);
    _at += 2;
    return value;
  }

  int int16() => uint16().toSigned(16);

  int uint32() {
    final value = leUint32(_data, _at);
    _at += 4;
    return value;
  }

  /// A number of characters; at least one, to get on in damaged files.
  int length() => math.max(1, uint32());

  void tabs() => skip(uint16() * 4);

  PptSettings paragraph() {
    final stated = uint32();
    final found = <int, int>{};
    bool has(int bit) => stated >> bit & 1 != 0;
    if (stated & _bulletFlags != 0) {
      final flags = uint16();
      for (var bit = _hasBullet; bit <= _bulletHasSize; bit++) {
        if (has(bit)) {
          found[bit] = flags >> bit & 1;
        }
      }
    }
    void read(int bit, int Function() value) {
      if (has(bit)) {
        found[bit] = value();
      }
    }

    read(_bulletCharacter, uint16);
    read(_bulletFont, uint16);
    read(_bulletSize, int16);
    read(_bulletColor, uint32);
    read(_align, uint16);
    read(_lineSpacing, int16);
    read(_spaceBefore, int16);
    read(_spaceAfter, int16);
    read(_leftMargin, int16);
    read(_indent, int16);
    if (has(_tabSize)) {
      uint16();
    }
    if (has(_tabStops)) {
      tabs();
    }
    if (has(_fontAlign)) {
      uint16();
    }
    if (stated & _wrapFlags != 0) {
      uint16();
    }
    read(_direction, uint16);
    return found;
  }

  PptSettings characters() {
    final stated = uint32();
    final found = <int, int>{};
    bool has(int bit) => stated >> bit & 1 != 0;
    if (stated & _styleFlags != 0) {
      final flags = uint16();
      for (final bit in const [_bold, _italic, _underline]) {
        if (has(bit)) {
          found[bit] = flags >> bit & 1;
        }
      }
      found[_group] = flags >> _group & (_groups - 1);
    }
    if (has(_font)) {
      found[_font] = uint16();
    }
    for (final bit in const [_oldAsianFont, _ansiFont, _symbolFont]) {
      if (has(bit)) {
        uint16();
      }
    }
    if (has(_fontSize)) {
      found[_fontSize] = uint16();
    }
    if (has(_textColor)) {
      found[_textColor] = uint32();
    }
    if (has(_position)) {
      found[_position] = int16();
    }
    return found;
  }
}

/// One master unit, 1/576 inch, in the units of drawings.
const double pptEmus = 1587.5;

/// One master unit in hundredths of a point.
const double _pointHundredths = 12.5;

/// A percentage in the thousandths that drawings count in.
const int _thousandths = 1000;

// Records.
const int _header = 0x0F9F;
const int _characters = 0x0FA0;
const int _styles = 0x0FA1;
const int _masterStyle = 0x0FA3;
const int _defaultCharacters = 0x0FA4;
const int _defaultParagraph = 0x0FA5;
const int _rulerRecord = 0x0FA6;
const int _bytes = 0x0FA8;
const int _numberField = 0x0FD8;
const int _actionRange = 0x0FDF;
const int _action = 0x0FF2;
const int _actionAtom = 0x0FF3;
const int _dateField = 0x0FF7;
const int _plainDateField = 0x0FF8;
const int _headerField = 0x0FF9;
const int _footerField = 0x0FFA;
const int _formattedDateField = 0x1015;
const int _actionBytes = 16;

/// The levels a list can have.
const int _mostLevels = 5;

/// Text types from this one on are based on another one.
const int _firstDerived = 5;
const Map<int, int> _bases = {5: 1, 6: 0, 7: 1, 8: 1};

// Bits of paragraph settings.
const int _hasBullet = 0;
const int _bulletHasFont = 1;
const int _bulletHasColor = 2;
const int _bulletHasSize = 3;
const int _bulletFont = 4;
const int _bulletColor = 5;
const int _bulletSize = 6;
const int _bulletCharacter = 7;
const int _leftMargin = 8;
const int _indent = 10;
const int _align = 11;
const int _lineSpacing = 12;
const int _spaceBefore = 13;
const int _spaceAfter = 14;
const int _tabSize = 15;
const int _fontAlign = 16;
const int _tabStops = 20;
const int _direction = 21;
const int _bulletPicture = 23;
const int _bulletScheme = 24;
const int _bulletNumbered = 25;
const int _bulletFlags = 0x0F;
const int _wrapFlags = 0x0E0000;

// Bits of character settings.
const int _bold = 0;
const int _italic = 1;
const int _underline = 2;
const int _group = 10;
const int _font = 16;
const int _fontSize = 17;
const int _textColor = 18;
const int _position = 19;
const int _newerRun = 20;
const int _oldAsianFont = 21;
const int _ansiFont = 22;
const int _symbolFont = 23;
const int _styleFlags = 0x3EB7;
const int _groups = 16;

// Bits of the language settings that follow numbering.
const int _newerText = 5;
const int _bidirectional = 6;
const int _smartTags = 9;

// Bits of a ruler.
const int _rulerTabSize = 0;
const int _rulerLevelCount = 1;
const int _rulerTabs = 2;
const int _rulerMargins = 3;
const int _rulerIndents = 8;

// Colors.
const int _ownColor = 0xFE;
const int _schemeColors = 8;
const int _linkColor = 6;

const int _bullet = 0x2022;
const int _symbols = 0xF000;

const Map<int, String> _alignments = {
  0: 'l',
  1: 'ctr',
  2: 'r',
  3: 'just',
  4: 'dist',
  5: 'dist',
  6: 'just',
};

/// Numbering that states no scheme counts 1., 2., 3.
const ({int scheme, int start}) _firstScheme = (scheme: 3, start: 1);

const List<String> _numberSchemes = [
  'alphaLcPeriod', 'alphaUcPeriod', 'arabicParenR', 'arabicPeriod', //
  'romanLcParenBoth', 'romanLcParenR', 'romanLcPeriod', 'romanUcPeriod', //
  'alphaLcParenBoth', 'alphaLcParenR', 'alphaUcParenBoth', 'alphaUcParenR', //
  'arabicParenBoth', 'arabicPlain', 'romanUcParenBoth', 'romanUcParenR',
];
