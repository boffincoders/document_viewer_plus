import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../docx/docx_reader.dart';
import 'doc_binary.dart';

/// Reads a Word 97-2003 document into the parts a DOCX package of the same
/// document holds, by name. The DOCX reader then does the rest, so both
/// formats look the same.
///
/// Text with its fonts, styles, lists, tables, pictures, sections, headers,
/// footers, page numbers, links, footnotes and endnotes is read. Floating
/// shapes, text boxes and the pictures of embedded objects are left out.
Map<String, Uint8List> docParts(Uint8List bytes) {
  try {
    return _DocWriter(DocBinary(bytes)).write();
  } on ArgumentError {
    // A place outside the file, or a size below zero.
    throw docInvalid;
  }
}

/// Reads the Word 97-2003 document [bytes] with its formatting.
///
/// ```dart
/// final file = parseDoc(bytes);
/// print(file.sections.length);
/// ```
DocxFile parseDoc(Uint8List bytes) => readDocxParts(docParts(bytes));

/// A style of the document.
final class _Style {
  _Style({
    required this.kind,
    required this.base,
    required this.name,
    required this.builtIn,
    required this.paragraph,
    required this.character,
  });

  /// 1 paragraph, 2 character, 3 table, 4 list.
  final int kind;
  final int base;
  final String name;

  /// The number of a built-in style; headings are 1 to 9.
  final int builtIn;
  final Uint8List paragraph;
  final Uint8List character;
}

/// A level of a list.
typedef _Level = ({
  int start,
  int format,
  int align,
  int follow,
  String text,
  Uint8List paragraph,
  Uint8List character,
  bool symbolic,
});

/// The XML of one part, with what it refers to.
final class _Part {
  _Part(this.name);

  final String name;
  final StringBuffer relations = StringBuffer();
  int _next = 0;

  String relate(
    String type,
    String target, {
    bool external = false,
    String? id,
  }) {
    id ??= 'r${_next++}';
    relations.write(
      '<Relationship Id="$id" Type="$_relationTypes/$type" '
      'Target="${_escape(target)}"'
      '${external ? ' TargetMode="External"' : ''}/>',
    );
    return id;
  }
}

final class _Paragraph {
  _Paragraph(this.from, this.mark, this.style, this.sprms);

  final int from;
  final int mark;
  final int style;
  final List<DocSprm> sprms;

  late final bool inTable = _flag(_inTable);
  late final int depth = _number(_tableDepth) ?? (inTable ? 1 : 0);
  late final bool rowEnd = _flag(_rowEnd) || (depth == 1 && _flag(_innerRow));
  late final bool innerRowEnd = depth > 1 && _flag(_innerRow);

  bool _flag(int code) =>
      sprms
          .lastWhere((sprm) => sprm.code == code, orElse: _none)
          .operand
          .firstOrNull ==
      1;

  int? _number(int code) {
    final found = sprms.where((sprm) => sprm.code == code).lastOrNull;
    return found == null ? null : docUint32(found.operand, 0);
  }

  static DocSprm _none() => (code: 0, operand: Uint8List(0));
}

final class _DocWriter {
  _DocWriter(this.binary);

  final DocBinary binary;
  final Map<String, Uint8List> parts = {};
  late final List<String> fonts = _fonts();
  late final List<_Style?> styles = _styles();
  late final Map<int, int> _footnotes = _noteReferences(
    docNoteReferences,
    docMainText,
  );
  late final Map<int, int> _endnotes = _noteReferences(
    docEndnoteReferences,
    docMainText,
  );
  int _pictures = 0;
  int _headers = 0;
  _Part _part = _Part(_document);

  // Fonts and styles ---------------------------------------------------------

  List<String> _fonts() {
    final table = binary.slice(docFonts);
    if (table.length < 4) {
      return const [];
    }
    final count = docUint16(table, 0);
    final found = <String>[];
    var at = 4;
    for (var i = 0; i < count && at < table.length; i++) {
      final size = table[at];
      final end = at + 1 + size;
      final name = StringBuffer();
      for (var c = at + 1 + _fontNameAt; c + 2 <= end; c += 2) {
        final code = docUint16(table, c);
        if (code == 0) {
          break;
        }
        name.writeCharCode(code);
      }
      found.add(name.toString());
      at = end;
    }
    return found;
  }

  late final int _defaultFont = docUint16(
    binary.slice(docStyles),
    _defaultFontAt,
  );

  List<_Style?> _styles() {
    final table = binary.slice(docStyles);
    if (table.length < 4) {
      return const [];
    }
    final header = docUint16(table, 0);
    final count = docUint16(table, 2);
    final baseSize = docUint16(table, 4);
    var at = 2 + header;
    final found = <_Style?>[];
    for (var i = 0; i < count && at + 2 <= table.length; i++) {
      final size = docUint16(table, at);
      final start = at + 2;
      at = start + size;
      if (size == 0 || at > table.length) {
        found.add(null);
        continue;
      }
      final first = docUint16(table, start);
      final second = docUint16(table, start + 2);
      final upxCount = docUint16(table, start + 4) & 0x0F;
      final kind = second & 0x0F;
      var cursor = start + baseSize;
      final length = docUint16(table, cursor);
      final name = docUtf16(table, cursor + 2, length);
      cursor += 2 + (length + 1) * 2;
      final groups = <Uint8List>[];
      for (var g = 0; g < upxCount && cursor + 2 <= at; g++) {
        final groupSize = docUint16(table, cursor);
        final end = (cursor + 2 + groupSize).clamp(cursor + 2, at);
        groups.add(Uint8List.sublistView(table, cursor + 2, end));
        cursor = end + (groupSize.isOdd ? 1 : 0);
      }
      Uint8List group(int index, {int skip = 0}) {
        final value = index < groups.length ? groups[index] : Uint8List(0);
        return value.length >= skip
            ? Uint8List.sublistView(value, skip)
            : Uint8List(0);
      }

      found.add(
        _Style(
          kind: kind,
          base: second >> 4,
          name: name,
          builtIn: first & 0x0FFF,
          // A paragraph style starts its paragraph formatting with its own
          // number.
          paragraph: switch (kind) {
            1 || 4 => group(0, skip: 2),
            3 => group(1, skip: 2),
            _ => Uint8List(0),
          },
          character: switch (kind) {
            1 => group(1),
            2 => group(0),
            3 => group(2),
            _ => Uint8List(0),
          },
        ),
      );
    }
    return found;
  }

  _Style? _style(int index) =>
      index >= 0 && index < styles.length ? styles[index] : null;

  final Map<(int, int), bool> _toggles = {};

  /// Whether style [index] turns on the property that [code] toggles.
  bool _toggle(int index, int code, {int depth = 0}) =>
      _toggles.putIfAbsent((index, code), () {
        final style = _style(index);
        if (style == null || depth > _deepestStyles) {
          return false;
        }
        final base = style.base == _noStyle
            ? false
            : _toggle(style.base, code, depth: depth + 1);
        return _applyToggle(base, style.character, code);
      });

  bool _applyToggle(bool base, Uint8List sprms, int code) {
    var value = base;
    for (final sprm in docSprms(sprms)) {
      if (sprm.code == code && sprm.operand.isNotEmpty) {
        value = switch (sprm.operand.first) {
          0 => false,
          1 => true,
          _toggleOpposite => !base,
          _ => base,
        };
      }
    }
    return value;
  }

  String _stylesXml() {
    final xml = StringBuffer(
      '<w:styles><w:docDefaults><w:rPrDefault><w:rPr>'
      '${_fontXml(_defaultFont)}<w:sz w:val="$_defaultSize"/>'
      '</w:rPr></w:rPrDefault></w:docDefaults>',
    );
    for (var i = 0; i < styles.length; i++) {
      final style = styles[i];
      if (style == null || style.kind > 2) {
        continue;
      }
      final heading = style.builtIn >= 1 && style.builtIn <= _headingLevels;
      xml.write(
        '<w:style w:type="${style.kind == 1 ? 'paragraph' : 'character'}" '
        'w:styleId="s$i"${i == 0 ? ' w:default="1"' : ''}>'
        '<w:name w:val="${_escape(heading ? 'heading ${style.builtIn}' : style.name)}"/>'
        '${style.base == _noStyle ? '' : '<w:basedOn w:val="s${style.base}"/>'}'
        '<w:pPr>${_paragraphXml(docSprms(style.paragraph), heading: heading ? style.builtIn - 1 : null)}'
        '</w:pPr>'
        '<w:rPr>${_runXml(docSprms(style.character), (code) {
          final base = style.base == _noStyle ? false : _toggle(style.base, code);
          return base;
        })}</w:rPr></w:style>',
      );
    }
    xml.write('</w:styles>');
    return xml.toString();
  }

  // Lists ----------------------------------------------------------------------

  String? _numberingXml() {
    // The levels of each list follow the list table, past its length.
    final lists = binary.from(docLists);
    final uses = binary.slice(docListUses);
    if (lists.length < 2 || uses.length < 4) {
      return null;
    }
    final count = docUint16(lists, 0);
    final ids = <int>[];
    final simple = <bool>[];
    for (var i = 0; i < count; i++) {
      final at = 2 + i * _listBytes;
      if (at + _listBytes > lists.length) {
        break;
      }
      ids.add(docUint32(lists, at));
      simple.add(lists[at + _listFlagsAt] & 1 != 0);
    }
    var at = 2 + ids.length * _listBytes;
    final xml = StringBuffer('<w:numbering>');
    for (var i = 0; i < ids.length; i++) {
      xml.write('<w:abstractNum w:abstractNumId="${ids[i]}">');
      for (var level = 0; level < (simple[i] ? 1 : _levels); level++) {
        final (read, next) = _level(lists, at);
        at = next;
        xml.write(_levelXml(level, read));
      }
      xml.write('</w:abstractNum>');
    }
    final used = docUint32(uses, 0);
    // Each use may change some levels: where they start or all they are.
    var change = 4 + used * _useBytes;
    for (var i = 0; i < used && 4 + (i + 1) * _useBytes <= uses.length; i++) {
      final changes = uses[4 + i * _useBytes + _changeCountAt];
      xml.write(
        '<w:num w:numId="${i + 1}"><w:abstractNumId '
        'w:val="${docUint32(uses, 4 + i * _useBytes)}"/>',
      );
      // Each use has a place for its changes, with or without them.
      change += 4;
      for (var c = 0; c < changes && change + 8 <= uses.length; c++) {
        final start = docUint32(uses, change);
        final flags = uses[change + 4];
        final level = flags & 0x0F;
        change += 8;
        xml.write('<w:lvlOverride w:ilvl="$level">');
        if (flags & _restartsAt != 0) {
          xml.write('<w:startOverride w:val="$start"/>');
        }
        if (flags & _replacesLevel != 0) {
          final (read, next) = _level(uses, change);
          change = next;
          xml.write(_levelXml(level, read));
        }
        xml.write('</w:lvlOverride>');
      }
      xml.write('</w:num>');
    }
    xml.write('</w:numbering>');
    return xml.toString();
  }

  (_Level, int) _level(Uint8List lists, int at) {
    final start = docUint32(lists, at);
    final format = lists[at + 4];
    final align = lists[at + 5] & 0x03;
    final follow = lists[at + _levelFollowAt];
    final characterSize = lists[at + _levelCharacterSizeAt];
    final paragraphSize = lists[at + _levelCharacterSizeAt + 1];
    var cursor = at + _levelBytes;
    final paragraph = Uint8List.sublistView(
      lists,
      cursor,
      cursor + paragraphSize,
    );
    cursor += paragraphSize;
    final character = Uint8List.sublistView(
      lists,
      cursor,
      cursor + characterSize,
    );
    cursor += characterSize;
    final length = docUint16(lists, cursor);
    final symbolic = _symbolic(character);
    final text = StringBuffer();
    for (var c = 0; c < length; c++) {
      final code = docUint16(lists, cursor + 2 + c * 2);
      if (code < _levels) {
        text.write('%${code + 1}');
      } else {
        text.write(
          _symbol(symbolic && code < _symbolArea ? _symbolArea + code : code),
        );
      }
    }
    cursor += 2 + length * 2;
    return (
      (
        start: start,
        format: format,
        align: align,
        follow: follow,
        text: text.toString(),
        paragraph: paragraph,
        character: character,
        symbolic: symbolic,
      ),
      cursor,
    );
  }

  String _levelXml(int index, _Level level) {
    final format = _numberFormats[level.format] ?? 'decimal';
    // A bullet drawn from a symbol font is a character of its own here.
    final character = docSprms(level.character)
        .where((sprm) => !(level.symbolic && _fontCodes.contains(sprm.code)));
    return '<w:lvl w:ilvl="$index"><w:start w:val="${level.start}"/>'
        '<w:numFmt w:val="$format"/>'
        '${level.follow == 0 ? '' : '<w:suff w:val="${level.follow == 1 ? 'space' : 'nothing'}"/>'}'
        '<w:lvlText w:val="${_escape(level.text)}"/>'
        '<w:lvlJc w:val="${const ['left', 'center', 'right'][level.align.clamp(0, 2)]}"/>'
        '<w:pPr>${_paragraphXml(docSprms(level.paragraph))}</w:pPr>'
        '<w:rPr>${_runXml(character, (_) => false)}</w:rPr></w:lvl>';
  }

  /// Whether [sprms] set a symbol font, whose characters are pictures.
  bool _symbolic(Uint8List sprms) => docSprms(sprms).any(
    (sprm) =>
        _fontCodes.contains(sprm.code) &&
        _symbolFonts.contains(
          fonts.elementAtOrNull(docUint16(sprm.operand, 0)),
        ),
  );

  // Formatting -----------------------------------------------------------------

  String _paragraphXml(Iterable<DocSprm> sprms, {int? heading}) {
    final found = <String, String>{};
    String twips(Uint8List operand) => '${docInt16(operand, 0)}';
    var left = '', right = '', first = '';
    var before = '', after = '', line = '';
    for (final sprm in sprms) {
      final operand = sprm.operand;
      switch (sprm.code) {
        case _justify || _logicalJustify:
          found['jc'] =
              '<w:jc w:val="${const ['left', 'center', 'right', 'both', 'both'][operand.first.clamp(0, 4)]}"/>';
        case _left || _logicalLeft:
          left = twips(operand);
        case _right || _logicalRight:
          right = twips(operand);
        case _firstLine || _logicalFirstLine:
          first = twips(operand);
        case _before:
          before = '${docUint16(operand, 0)}';
        case _after:
          after = '${docUint16(operand, 0)}';
        case _lineSpacing:
          final height = docInt16(operand, 0);
          final multiple = docInt16(operand, 2) == 1;
          line =
              'w:line="${height.abs()}" w:lineRule="${multiple
                  ? 'auto'
                  : height < 0
                  ? 'exact'
                  : 'atLeast'}"';
        case _keepTogether:
          found['keepLines'] = '<w:keepLines w:val="${operand.first}"/>';
        case _keepWithNext:
          found['keepNext'] = '<w:keepNext w:val="${operand.first}"/>';
        case _pageBreakBefore:
          found['pageBreakBefore'] =
              '<w:pageBreakBefore w:val="${operand.first}"/>';
        case _listUse:
          final use = docInt16(operand, 0);
          found['numId'] = use <= 0 ? '0' : '$use';
        case _listLevel:
          found['ilvl'] = '${operand.first}';
        case _outline:
          if (operand.first < _headingLevels) {
            found['outlineLvl'] = '<w:outlineLvl w:val="${operand.first}"/>';
          }
        case _oldParagraphShade:
          found['shd'] = _oldShade(docUint16(operand, 0));
        case _paragraphShade:
          found['shd'] = _shade(operand);
      }
    }
    final xml = StringBuffer(found['keepNext'] ?? '')
      ..write(found['keepLines'] ?? '')
      ..write(found['pageBreakBefore'] ?? '');
    if (found.containsKey('numId') || found.containsKey('ilvl')) {
      xml.write(
        '<w:numPr><w:ilvl w:val="${found['ilvl'] ?? '0'}"/>'
        '<w:numId w:val="${found['numId'] ?? '0'}"/></w:numPr>',
      );
    }
    xml.write(found['shd'] ?? '');
    if (before.isNotEmpty || after.isNotEmpty || line.isNotEmpty) {
      xml.write(
        '<w:spacing${before.isEmpty ? '' : ' w:before="$before"'}'
        '${after.isEmpty ? '' : ' w:after="$after"'} $line/>',
      );
    }
    if (left.isNotEmpty || right.isNotEmpty || first.isNotEmpty) {
      final hanging = first.startsWith('-');
      xml.write(
        '<w:ind${left.isEmpty ? '' : ' w:left="$left"'}'
        '${right.isEmpty ? '' : ' w:right="$right"'}'
        '${first.isEmpty
            ? ''
            : hanging
            ? ' w:hanging="${first.substring(1)}"'
            : ' w:firstLine="$first"'}/>',
      );
    }
    xml
      ..write(found['jc'] ?? '')
      ..write(
        heading == null
            ? found['outlineLvl'] ?? ''
            : '<w:outlineLvl w:val="$heading"/>',
      );
    return xml.toString();
  }

  /// The run formatting of [sprms]. [base] says whether a toggled property
  /// is on before them.
  String _runXml(Iterable<DocSprm> sprms, bool Function(int code) base) {
    final found = <String, String>{};
    for (final sprm in sprms) {
      final operand = sprm.operand;
      if (operand.isEmpty) {
        continue;
      }
      final toggled = _toggled[sprm.code];
      if (toggled != null) {
        final on = switch (operand.first) {
          0 => false,
          1 => true,
          _toggleOpposite => !base(sprm.code),
          _ => base(sprm.code),
        };
        found[toggled] = '<w:$toggled w:val="${on ? 1 : 0}"/>';
        continue;
      }
      switch (sprm.code) {
        case _characterStyle:
          found['rStyle'] = '<w:rStyle w:val="s${docUint16(operand, 0)}"/>';
        case _underline:
          found['u'] =
              '<w:u w:val="${_underlines[operand.first] ?? 'single'}"/>';
        case _size:
          found['sz'] = '<w:sz w:val="${docUint16(operand, 0)}"/>';
        case _colorIndex:
          final color = _indexColor(operand.first);
          found['color'] = '<w:color w:val="${color ?? 'auto'}"/>';
        case _color:
          found['color'] = '<w:color w:val="${_rgb(operand) ?? 'auto'}"/>';
        case _font || _otherFont:
          if (sprm.code == _font || !found.containsKey('rFonts')) {
            found['rFonts'] = _fontXml(docUint16(operand, 0));
          }
        case _highlight:
          final name = _highlights[operand.first];
          if (name != null) {
            found['highlight'] = '<w:highlight w:val="$name"/>';
          }
        case _position:
          found['vertAlign'] =
              '<w:vertAlign w:val="${const ['baseline', 'superscript', 'subscript'][operand.first.clamp(0, 2)]}"/>';
        case _oldCharacterShade:
          found['shd'] = _oldShade(docUint16(operand, 0));
        case _characterShade:
          found['shd'] = _shade(operand);
      }
    }
    return [
      for (final name in _runOrder)
        if (found[name] case final String xml) xml,
    ].join();
  }

  String _fontXml(int index) {
    final name = index >= 0 && index < fonts.length ? fonts[index] : null;
    if (name == null || name.isEmpty) {
      return '';
    }
    final value = _escape(name);
    return '<w:rFonts w:ascii="$value" w:hAnsi="$value" w:cs="$value"/>';
  }

  // Text -------------------------------------------------------------------------

  Map<int, int> _noteReferences(int index, int part) {
    final start = binary.start(part);
    final references = binary.plc(index, _noteEntry);
    return {
      for (var i = 0; i < references.entries.length; i++)
        start + references.cps[i]: i,
    };
  }

  List<_Paragraph> _paragraphs(int from, int to, Set<int> sectionEnds) {
    final found = <_Paragraph>[];
    var start = from;
    final characters = binary.characters;
    for (var cp = from; cp < to && cp < characters.length; cp++) {
      final code = characters[cp];
      if (code == _paragraphMark ||
          code == _cellMark ||
          (code == _pageBreak && sectionEnds.contains(cp + 1))) {
        final run = binary.paragraphRun(cp);
        final piece = binary.pieceFormat(cp);
        found.add(
          _Paragraph(start, cp, run?.style ?? 0, [
            ...docSprms(run?.sprms ?? Uint8List(0)),
            ...docSprms(piece ?? Uint8List(0)),
          ]),
        );
        start = cp + 1;
      }
    }
    if (start < to) {
      found.add(_Paragraph(start, to, 0, const []));
    }
    return found;
  }

  /// The blocks of the text from [from] to [to].
  String _story(
    int from,
    int to, {
    Map<int, String> sections = const {},
    bool notes = false,
  }) {
    final xml = StringBuffer();
    // A damaged file may say that a story ends far past the text.
    final last = math.min(to, binary.characters.length);
    final paragraphs = _paragraphs(from, last, {
      for (final end in sections.keys) end,
    });
    final rows = <({List<String> cells, _Paragraph end})>[];
    final cell = StringBuffer();
    final cells = <String>[];

    void flushTable() {
      if (rows.isNotEmpty) {
        xml.write(_table(rows));
        rows.clear();
      }
    }

    for (final paragraph in paragraphs) {
      final section = sections[paragraph.mark + 1];
      if (paragraph.depth == 0) {
        flushTable();
        if (cell.isNotEmpty || cells.isNotEmpty) {
          // A table cut off without its row end.
          xml.write(cell);
          cell.clear();
          cells.clear();
        }
        xml.write(_paragraph(paragraph, section, notes: notes));
        continue;
      }
      if (paragraph.rowEnd) {
        rows.add((cells: [...cells], end: paragraph));
        cells.clear();
        cell.clear();
        if (section != null) {
          flushTable();
          xml.write('<w:p><w:pPr>$section</w:pPr></w:p>');
        }
        continue;
      }
      if (paragraph.innerRowEnd) {
        continue;
      }
      cell.write(_paragraph(paragraph, null, notes: notes));
      if (paragraph.depth == 1 &&
          binary.characters[paragraph.mark] == _cellMark) {
        cells.add(cell.toString());
        cell.clear();
      }
    }
    flushTable();
    xml.write(cell);
    return xml.toString();
  }

  String _paragraph(
    _Paragraph paragraph,
    String? section, {
    bool notes = false,
  }) {
    final style = _style(paragraph.style);
    final xml = StringBuffer(
      '<w:p><w:pPr>'
      '${style != null && style.kind == 1 ? '<w:pStyle w:val="s${paragraph.style}"/>' : ''}'
      '${_paragraphXml(paragraph.sprms)}${section ?? ''}</w:pPr>',
    );
    final characters = binary.characters;
    final fields = <_Field>[];
    var link = false;
    var cp = paragraph.from;
    while (cp < paragraph.mark) {
      final run = binary.characterRun(cp);
      final piece = binary.pieceFormat(cp);
      var end = cp + 1;
      while (end < paragraph.mark &&
          identical(binary.characterRun(end), run) &&
          identical(binary.pieceFormat(end), piece)) {
        end++;
      }
      final sprms = [
        ...docSprms(run?.sprms ?? Uint8List(0)),
        ...docSprms(piece ?? Uint8List(0)),
      ];
      final characterStyle = sprms
          .where((sprm) => sprm.code == _characterStyle)
          .map((sprm) => docUint16(sprm.operand, 0))
          .lastOrNull;
      bool base(int code) {
        final inherited = _toggle(paragraph.style, code);
        final own = characterStyle == null ? null : _style(characterStyle);
        return own == null
            ? inherited
            : _applyToggle(inherited, own.character, code);
      }

      final format = '<w:rPr>${_runXml(sprms, base)}</w:rPr>';
      final text = StringBuffer();
      void flush() {
        if (text.isNotEmpty) {
          xml.write(
            '<w:r>$format<w:t xml:space="preserve">'
            '${_escape(text.toString())}</w:t></w:r>',
          );
          text.clear();
        }
      }

      void write(String content) {
        flush();
        xml.write('<w:r>$format$content</w:r>');
      }

      for (var at = cp; at < end; at++) {
        final code = characters[at];
        final field = fields.lastOrNull;
        if (code == _fieldStart) {
          flush();
          fields.add(_Field());
          continue;
        }
        if (field != null && code == _fieldSeparator && field.code) {
          flush();
          field.code = false;
          final words = field.instruction.toString().trim();
          final kind = words.split(RegExp(r'\s+')).first.toUpperCase();
          if (kind == 'HYPERLINK' && !words.contains(r'\l')) {
            final target = RegExp(r'"([^"]*)"').firstMatch(words)?.group(1);
            if (target != null && target.isNotEmpty && !link) {
              final id = _part.relate('hyperlink', target, external: true);
              xml.write('<w:hyperlink r:id="$id">');
              link = field.link = true;
            }
          } else if (kind == 'PAGE' || kind == 'NUMPAGES') {
            xml.write('<w:fldSimple w:instr="$kind">');
            field.hidden = true;
            field.simple = true;
          }
          continue;
        }
        if (field != null && code == _fieldEnd) {
          flush();
          fields.removeLast();
          if (field.link && link) {
            xml.write('</w:hyperlink>');
            link = false;
          }
          if (field.simple) {
            xml.write('</w:fldSimple>');
          }
          continue;
        }
        if (field != null && field.code) {
          if (code >= _space) {
            field.instruction.writeCharCode(code);
          }
          continue;
        }
        if (fields.any((open) => open.hidden)) {
          continue;
        }
        switch (code) {
          case _tab:
            write('<w:tab/>');
          case _lineBreak:
            write('<w:br/>');
          case _pageBreak:
            write('<w:br w:type="page"/>');
          case _columnBreak:
            write('<w:br w:type="column"/>');
          case _noteMark:
            if (notes) {
              write('<w:footnoteRef/>');
            } else if (_footnotes[at] case final int note) {
              write('<w:footnoteReference w:id="${note + 1}"/>');
            } else if (_endnotes[at] case final int note) {
              write('<w:endnoteReference w:id="${note + 1}"/>');
            }
          case _pictureCharacter:
            final drawing = _picture(sprms);
            if (drawing != null) {
              write(drawing);
            }
          case _nonBreakingHyphen:
            text.write('\u2011');
          case _symbolCharacter when _symbolOf(sprms) != null:
            text.write(_symbolOf(sprms));
          default:
            if (code >= _symbolArea + _space && code <= _symbolAreaEnd) {
              text.write(_symbol(code));
            } else if (code >= _space) {
              text.writeCharCode(code);
            }
        }
      }
      flush();
      cp = end;
    }
    if (link) {
      xml.write('</w:hyperlink>');
    }
    for (final field in fields) {
      if (field.simple) {
        xml.write('</w:fldSimple>');
      }
    }
    xml.write('</w:p>');
    return xml.toString();
  }

  String? _symbolOf(List<DocSprm> sprms) {
    final symbol = sprms.where((sprm) => sprm.code == _symbolCode).lastOrNull;
    return symbol == null ? null : _symbol(docUint16(symbol.operand, 2));
  }

  // Tables -----------------------------------------------------------------------

  String _table(List<({List<String> cells, _Paragraph end})> rows) {
    final xml = StringBuffer('<w:tbl><w:tblPr><w:tblLayout w:type="fixed"/>');
    final first = _rowFormat(rows.first.end);
    if (first.borders.isNotEmpty) {
      xml.write('<w:tblBorders>${first.borders}</w:tblBorders>');
    }
    xml.write('</w:tblPr><w:tblGrid>');
    final edges = <int>{
      for (final row in rows) ..._rowFormat(row.end).edges,
    }.toList()..sort();
    for (var i = 0; i + 1 < edges.length; i++) {
      xml.write('<w:gridCol w:w="${edges[i + 1] - edges[i]}"/>');
    }
    xml.write('</w:tblGrid>');
    for (final row in rows) {
      final format = _rowFormat(row.end);
      xml.write(
        '<w:tr>${format.height == null ? '' : '<w:trPr><w:trHeight w:val="${format.height!.abs()}"'
                  ' w:hRule="${format.height! < 0 ? 'exact' : 'atLeast'}"/></w:trPr>'}',
      );
      for (var c = 0; c < row.cells.length; c++) {
        final cell = c < format.cells.length ? format.cells[c] : null;
        if (cell != null && cell.merged) {
          continue;
        }
        var span = 1;
        var width = cell?.width ?? 0;
        while (c + span < format.cells.length &&
            format.cells[c + span].merged) {
          width += format.cells[c + span].width;
          span++;
        }
        final columns = cell == null
            ? 1
            : edges.indexOf(cell.left + width) - edges.indexOf(cell.left);
        xml.write(
          '<w:tc><w:tcPr><w:tcW w:w="$width" w:type="dxa"/>'
          '${columns > 1 ? '<w:gridSpan w:val="$columns"/>' : ''}'
          '${cell?.vertical ?? ''}'
          '${cell == null || cell.borders.isEmpty ? '' : '<w:tcBorders>${cell.borders}</w:tcBorders>'}'
          '${cell?.shade ?? ''}</w:tcPr>'
          '${row.cells[c].isEmpty ? '<w:p/>' : row.cells[c]}</w:tc>',
        );
      }
      xml.write('</w:tr>');
    }
    xml.write('</w:tbl>');
    return xml.toString();
  }

  final Map<_Paragraph, _Row> _rows = Map.identity();

  _Row _rowFormat(_Paragraph end) => _rows.putIfAbsent(end, () {
    final cells = <_Cell>[];
    final edges = <int>[];
    var borders = '';
    int? height;
    final shades = <String>[];
    for (final sprm in end.sprms) {
      final operand = sprm.operand;
      switch (sprm.code) {
        case _tableDefinition:
          final count = operand.isEmpty ? 0 : operand.first;
          edges
            ..clear()
            ..addAll([
              for (var i = 0; i <= count; i++) docInt16(operand, 1 + i * 2),
            ]);
          cells.clear();
          final described = 1 + (count + 1) * 2;
          for (var i = 0; i < count; i++) {
            final at = described + i * _cellBytes;
            final flags = docUint16(operand, at);
            final sides = [
              for (final side in const ['top', 'left', 'bottom', 'right'])
                (
                  side,
                  Uint8List.sublistView(
                    operand,
                    (at +
                            _cellBordersAt +
                            const [
                                  'top',
                                  'left',
                                  'bottom',
                                  'right',
                                ].indexOf(side) *
                                4)
                        .clamp(0, operand.length),
                    (at +
                            _cellBordersAt +
                            const [
                                  'top',
                                  'left',
                                  'bottom',
                                  'right',
                                ].indexOf(side) *
                                4 +
                            4)
                        .clamp(0, operand.length),
                  ),
                ),
            ];
            cells.add(
              _Cell(
                left: edges[i],
                width: edges[i + 1] - edges[i],
                merged: flags & _mergedCell != 0,
                vertical: flags & _verticalMerge == 0
                    ? ''
                    : flags & _verticalRestart != 0
                    ? '<w:vMerge w:val="restart"/>'
                    : '<w:vMerge/>',
                borders: [
                  for (final (side, border) in sides) ?_oldBorder(side, border),
                ].join(),
              ),
            );
          }
        case _oldTableShades:
          for (var i = 0; i + 2 <= operand.length; i += 2) {
            shades.add(_oldShade(docUint16(operand, i)));
          }
        case _tableShades:
          shades.clear();
          for (var i = 0; i + _shadeBytes <= operand.length; i += _shadeBytes) {
            shades.add(
              _shade(Uint8List.sublistView(operand, i, i + _shadeBytes)),
            );
          }
        case _oldTableBorders:
          borders = [
            for (final (i, side) in _tableSides.indexed)
              ?_oldBorder(
                side,
                Uint8List.sublistView(
                  operand,
                  (i * 4).clamp(0, operand.length),
                  (i * 4 + 4).clamp(0, operand.length),
                ),
              ),
          ].join();
        case _tableBorders:
          borders = [
            for (final (i, side) in _tableSides.indexed)
              ?_border(
                side,
                Uint8List.sublistView(
                  operand,
                  (i * 8).clamp(0, operand.length),
                  (i * 8 + 8).clamp(0, operand.length),
                ),
              ),
          ].join();
        case _rowHeight:
          height = docInt16(operand, 0);
      }
    }
    for (var i = 0; i < cells.length && i < shades.length; i++) {
      cells[i].shade = shades[i];
    }
    return _Row(cells, edges, borders, height == 0 ? null : height);
  });

  // Pictures ---------------------------------------------------------------------

  String? _picture(List<DocSprm> sprms) {
    final location = sprms.where((sprm) => sprm.code == _pictureAt).lastOrNull;
    final pictures = binary.data;
    if (location == null || pictures == null) {
      return null;
    }
    final at = docUint32(location.operand, 0);
    final size = docUint32(pictures, at);
    final header = docUint16(pictures, at + 4);
    if (size < _pictureHeader || at + size > pictures.length) {
      return null;
    }
    final record = Uint8List.sublistView(pictures, at, at + size);
    final width =
        docUint16(record, _goalAt) *
        docUint16(record, _goalAt + 4) /
        _scaleUnit;
    final height =
        docUint16(record, _goalAt + 2) *
        docUint16(record, _goalAt + 6) /
        _scaleUnit;
    var start = header;
    if (docUint16(record, _mapModeAt) == _namedShape && start < record.length) {
      start += 1 + record[start];
    }
    final image = _blip(Uint8List.sublistView(record, start.clamp(0, size)));
    if (image == null || width <= 0 || height <= 0) {
      return null;
    }
    final name = 'media/image${_pictures++}.${image.extension}';
    parts['word/$name'] = image.bytes;
    final id = _part.relate('image', name);
    final cx = (width * _emuPerTwip).round();
    final cy = (height * _emuPerTwip).round();
    return '<w:drawing><wp:inline><wp:extent cx="$cx" cy="$cy"/>'
        '<wp:docPr id="${_pictures + 1}" name="Picture"/>'
        '<a:graphic><a:graphicData><pic:pic><pic:blipFill>'
        '<a:blip r:embed="$id"/><a:stretch><a:fillRect/></a:stretch>'
        '</pic:blipFill><pic:spPr><a:xfrm><a:off x="0" y="0"/>'
        '<a:ext cx="$cx" cy="$cy"/></a:xfrm><a:prstGeom prst="rect"/>'
        '</pic:spPr></pic:pic></a:graphicData></a:graphic></wp:inline>'
        '</w:drawing>';
  }

  /// The first PNG, JPEG or bitmap picture among the drawing records in
  /// [bytes].
  ({Uint8List bytes, String extension})? _blip(
    Uint8List bytes, {
    int depth = 0,
  }) {
    var at = 0;
    while (at + _recordHead <= bytes.length && depth < _deepestRecords) {
      final head = docUint16(bytes, at);
      final type = docUint16(bytes, at + 2);
      final length = docUint32(bytes, at + 4);
      final end = (at + _recordHead + length).clamp(
        at + _recordHead,
        bytes.length,
      );
      final body = Uint8List.sublistView(bytes, at + _recordHead, end);
      final instance = head >> 4;
      if (head & 0x0F == _container) {
        final found = _blip(body, depth: depth + 1);
        if (found != null) {
          return found;
        }
      } else if (type == _storeEntry && body.length > _storeEntryBytes) {
        final skip = _storeEntryBytes + body[_storeNameAt];
        final found = _blip(
          Uint8List.sublistView(body, skip.clamp(0, body.length)),
          depth: depth + 1,
        );
        if (found != null) {
          return found;
        }
      } else if (_bitmaps[type] case final String extension) {
        // One or two checksums, then a byte the picture does not need.
        final offset = _checksum * (instance.isOdd ? 2 : 1) + 1;
        if (body.length > offset) {
          final picture = Uint8List.sublistView(body, offset);
          return extension == 'bmp'
              ? (bytes: _bitmapFile(picture), extension: 'bmp')
              : (bytes: picture, extension: extension);
        }
      }
      at = end;
    }
    return null;
  }

  /// A bitmap file around [dib], which lacks the file header.
  Uint8List _bitmapFile(Uint8List dib) {
    final headerSize = docUint32(dib, 0);
    final bits = docUint16(dib, _bitCountAt);
    final compression = docUint32(dib, _bitCountAt + 2);
    var colors = docUint32(dib, _bitCountAt + 18);
    if (colors == 0 && bits <= _palettedBits) {
      colors = 1 << bits;
    }
    final masks = compression == _bitFields && headerSize == _infoHeader
        ? _maskBytes
        : 0;
    final file = BytesBuilder(copy: false);
    final head = ByteData(_fileHeader)
      ..setUint8(0, 0x42)
      ..setUint8(1, 0x4D)
      ..setUint32(2, _fileHeader + dib.length, Endian.little)
      ..setUint32(
        10,
        _fileHeader + headerSize + masks + colors * 4,
        Endian.little,
      );
    file
      ..add(head.buffer.asUint8List())
      ..add(dib);
    return file.takeBytes();
  }

  // Sections, headers and notes -----------------------------------------------

  Map<String, Uint8List> write() {
    final main = binary.lengths[docMainText];
    final sections = binary.plc(docSections, _sectionBytes);
    final sectionXml = <int, String>{};
    final headerStories = binary.positions(docHeaders);
    final headerStart = binary.start(docHeaderText);
    for (var i = 0; i < sections.entries.length; i++) {
      final end = sections.cps[i + 1].clamp(0, main);
      final at = docUint32(sections.entries[i], 2);
      Uint8List sprms = Uint8List(0);
      if (at != _none && at + 2 <= binary.word.length) {
        final size = docUint16(binary.word, at);
        sprms = Uint8List.sublistView(
          binary.word,
          at + 2,
          (at + 2 + size).clamp(at + 2, binary.word.length),
        );
      }
      sectionXml[end] = _sectionXml(
        docSprms(sprms),
        i,
        headerStories,
        headerStart,
      );
    }
    final last =
        sectionXml.remove(main) ?? _sectionXml(const [], 0, const [], 0);
    _part = _Part(_document);
    final body = _story(0, main, sections: sectionXml);
    final document = _part;
    final notes = _notesXml(
      docNoteTexts,
      docNotes,
      'footnote',
      _footnotes.length,
    );
    final endnotes = _notesXml(
      docEndnoteTexts,
      docEndnotes,
      'endnote',
      _endnotes.length,
    );
    document
      ..relate('styles', 'styles.xml')
      ..relate('numbering', 'numbering.xml');
    if (notes != null) {
      document.relate('footnotes', 'footnotes.xml');
      parts['word/footnotes.xml'] = utf8.encode(notes);
    }
    if (endnotes != null) {
      document.relate('endnotes', 'endnotes.xml');
      parts['word/endnotes.xml'] = utf8.encode(endnotes);
    }
    for (final header in _headerParts) {
      document.relate(
        header.kind,
        header.part.name.split('/').last,
        id: header.id,
      );
      parts[header.part.name] = utf8.encode(header.xml);
      _relations(header.part);
    }
    parts[_document] = utf8.encode(
      '<w:document><w:body>$body$last</w:body></w:document>',
    );
    _relations(document);
    parts['word/styles.xml'] = utf8.encode(_stylesXml());
    parts['word/numbering.xml'] = utf8.encode(
      _numberingXml() ?? '<w:numbering/>',
    );
    parts['_rels/.rels'] = utf8.encode(
      '<Relationships><Relationship Id="r0" Type="$_relationTypes/officeDocument" '
      'Target="word/document.xml"/></Relationships>',
    );
    return parts;
  }

  void _relations(_Part part) {
    final slash = part.name.lastIndexOf('/') + 1;
    parts['${part.name.substring(0, slash)}_rels/${part.name.substring(slash)}.rels'] =
        utf8.encode('<Relationships>${part.relations}</Relationships>');
  }

  final List<({_Part part, String kind, String xml, String id})> _headerParts =
      [];

  String _sectionXml(
    Iterable<DocSprm> sprms,
    int index,
    List<int> stories,
    int headerStart,
  ) {
    var width = _pageWidth, height = _pageHeight;
    var left = _sideMargin, right = _sideMargin;
    var top = _topMargin, bottom = _topMargin;
    var header = _headerDistance, footer = _headerDistance;
    var continuous = false, titlePage = false, restart = false;
    var firstNumber = 1;
    var numberFormat = 0;
    for (final sprm in sprms) {
      final operand = sprm.operand;
      switch (sprm.code) {
        case _pageWidthCode:
          width = docUint16(operand, 0);
        case _pageHeightCode:
          height = docUint16(operand, 0);
        case _leftMargin:
          left = docUint16(operand, 0);
        case _rightMargin:
          right = docUint16(operand, 0);
        case _topMarginCode:
          top = docInt16(operand, 0);
        case _bottomMargin:
          bottom = docInt16(operand, 0);
        case _headerAt:
          header = docUint16(operand, 0);
        case _footerAt:
          footer = docUint16(operand, 0);
        case _breakKind:
          continuous = operand.first == 0;
        case _titlePage:
          titlePage = operand.first == 1;
        case _restartNumbers:
          restart = operand.first == 1;
        case _firstNumberCode:
          firstNumber = docUint16(operand, 0);
        case _numberFormatCode:
          numberFormat = operand.first;
      }
    }
    final references = StringBuffer();
    // Six stories of notes come first, then six for each section: even and
    // odd headers, even and odd footers, then those of the first page.
    const kinds = [
      (1, 'header', 'default'),
      (3, 'footer', 'default'),
      (4, 'header', 'first'),
      (5, 'footer', 'first'),
    ];
    for (final (offset, kind, type) in kinds) {
      final story = _headerStories + index * _headerStories + offset;
      if (story + 1 >= stories.length) {
        continue;
      }
      final from = headerStart + stories[story];
      final to = headerStart + stories[story + 1];
      if (to <= from) {
        continue;
      }
      final part = _Part('word/$kind${_headers++}.xml');
      final saved = _part;
      _part = part;
      final content = _story(from, to);
      _part = saved;
      final tag = kind == 'header' ? 'hdr' : 'ftr';
      final id = 'h${_headerParts.length}';
      _headerParts.add((
        part: part,
        kind: kind,
        xml: '<w:$tag>$content</w:$tag>',
        id: id,
      ));
      references.write('<w:${kind}Reference w:type="$type" r:id="$id"/>');
    }
    return '<w:sectPr>$references'
        '${continuous ? '<w:type w:val="continuous"/>' : ''}'
        '<w:pgSz w:w="$width" w:h="$height"/>'
        '<w:pgMar w:top="$top" w:right="$right" w:bottom="$bottom" '
        'w:left="$left" w:header="$header" w:footer="$footer" w:gutter="0"/>'
        '<w:pgNumType w:fmt="${_numberFormats[numberFormat] ?? 'decimal'}"'
        '${restart ? ' w:start="$firstNumber"' : ''}/>'
        '${titlePage ? '<w:titlePg/>' : ''}</w:sectPr>';
  }

  String? _notesXml(int index, int part, String kind, int count) {
    if (count == 0) {
      return null;
    }
    final start = binary.start(part);
    final texts = binary.positions(index);
    final xml = StringBuffer('<w:${kind}s>');
    for (var i = 0; i < count && i + 1 < texts.length; i++) {
      xml.write(
        '<w:$kind w:id="${i + 1}">'
        '${_story(start + texts[i], start + texts[i + 1], notes: true)}'
        '</w:$kind>',
      );
    }
    xml.write('</w:${kind}s>');
    return xml.toString();
  }
}

final class _Field {
  final StringBuffer instruction = StringBuffer();
  bool code = true;
  bool hidden = false;
  bool simple = false;
  bool link = false;
}

final class _Cell {
  _Cell({
    required this.left,
    required this.width,
    required this.merged,
    required this.vertical,
    required this.borders,
  });

  final int left;
  final int width;
  final bool merged;
  final String vertical;
  final String borders;
  String shade = '';
}

final class _Row {
  const _Row(this.cells, this.edges, this.borders, this.height);

  final List<_Cell> cells;
  final List<int> edges;
  final String borders;
  final int? height;
}

/// A border in the old four-byte form, or null when there is none.
String? _oldBorder(String side, Uint8List border) {
  if (border.length < 4 || docUint32(border, 0) == _none) {
    return null;
  }
  final style = _borderStyles[border[1]];
  final color = _indexColor(border[2]);
  return style == null
      ? null
      : '<w:$side w:val="$style" w:sz="${border[0]}" '
            'w:color="${color ?? 'auto'}"/>';
}

/// A border in the eight-byte form, or null when there is none.
String? _border(String side, Uint8List border) {
  if (border.length < 8 || docUint32(border, 4) == _none) {
    return null;
  }
  final style = _borderStyles[border[5]];
  return style == null
      ? null
      : '<w:$side w:val="$style" w:sz="${border[4]}" '
            'w:color="${_rgb(border) ?? 'auto'}"/>';
}

String _oldShade(int value) {
  final front = _indexColor(value & 0x1F);
  final back = _indexColor(value >> 5 & 0x1F);
  final pattern = value >> 10 & 0x3F;
  final fill = pattern == 1 ? front : back;
  return fill == null
      ? ''
      : '<w:shd w:val="clear" w:color="auto" w:fill="$fill"/>';
}

String _shade(Uint8List operand) {
  if (operand.length < _shadeBytes) {
    return '';
  }
  final pattern = docUint16(operand, 8);
  final fill = pattern == 1
      ? _rgb(operand)
      : _rgb(Uint8List.sublistView(operand, 4));
  return fill == null
      ? ''
      : '<w:shd w:val="clear" w:color="auto" w:fill="$fill"/>';
}

/// The color [bytes] gives as red, green and blue, or null when it is
/// automatic.
String? _rgb(Uint8List bytes) {
  if (bytes.length < 4 || bytes[3] == _automaticColor) {
    return null;
  }
  return [
    for (final part in bytes.sublist(0, 3))
      part.toRadixString(16).padLeft(2, '0'),
  ].join().toUpperCase();
}

String? _indexColor(int index) =>
    index > 0 && index < _colors.length ? _colors[index] : null;

/// The character [code] of a symbol font, as one the text font has.
String _symbol(int code) {
  final known = _symbols[code];
  if (known != null) {
    return known;
  }
  // Characters of symbol fonts are often stored above 0xF000.
  final plain = code >= _symbolArea ? code - _symbolArea : code;
  return plain < _space ? '' : String.fromCharCode(plain);
}

const HtmlEscape _xml = HtmlEscape(HtmlEscapeMode.attribute);

String _escape(String text) => _xml.convert(
  text.replaceAll(RegExp(r'[\u0000-\u0008\u000B\u000C\u000E-\u001F]'), ''),
);

const String _document = 'word/document.xml';
const String _relationTypes =
    'http://schemas.openxmlformats.org/officeDocument/2006/relationships';

const int _fontNameAt = 39;
const int _defaultFontAt = 14;
const int _defaultSize = 20;
const int _noStyle = 0x0FFF;
const int _deepestStyles = 16;
const int _headingLevels = 9;
const int _toggleOpposite = 0x81;
const int _levels = 9;
const int _listBytes = 28;
const int _listFlagsAt = 26;
const int _useBytes = 16;
const int _changeCountAt = 12;
const int _restartsAt = 0x10;
const int _replacesLevel = 0x20;
const int _levelBytes = 28;
const int _levelFollowAt = 15;
const int _levelCharacterSizeAt = 24;

// Characters with a meaning of their own.
const int _paragraphMark = 0x0D;
const int _cellMark = 0x07;
const int _pageBreak = 0x0C;
const int _columnBreak = 0x0E;
const int _lineBreak = 0x0B;
const int _tab = 0x09;
const int _noteMark = 0x02;
const int _pictureCharacter = 0x01;
const int _fieldStart = 0x13;
const int _fieldSeparator = 0x14;
const int _fieldEnd = 0x15;
const int _nonBreakingHyphen = 0x1E;
const int _symbolCharacter = 0x28;
const int _space = 0x20;
const int _symbolAreaEnd = 0xF0FF;
const int _noteEntry = 2;
const int _symbolArea = 0xF000;

// Paragraph changes.
const int _justify = 0x2403;
const int _logicalJustify = 0x2461;
const int _left = 0x840F;
const int _logicalLeft = 0x845E;
const int _right = 0x840E;
const int _logicalRight = 0x845D;
const int _firstLine = 0x8411;
const int _logicalFirstLine = 0x8460;
const int _before = 0xA413;
const int _after = 0xA414;
const int _lineSpacing = 0x6412;
const int _keepTogether = 0x2405;
const int _keepWithNext = 0x2406;
const int _pageBreakBefore = 0x2407;
const int _listUse = 0x460B;
const int _listLevel = 0x260A;
const int _outline = 0x2640;
const int _oldParagraphShade = 0x442D;
const int _paragraphShade = 0xC64D;
const int _inTable = 0x2416;
const int _rowEnd = 0x2417;
const int _innerRow = 0x244C;
const int _tableDepth = 0x6649;

// Character changes.
const int _characterStyle = 0x4A30;
const int _underline = 0x2A3E;
const int _size = 0x4A43;
const int _colorIndex = 0x2A42;
const int _color = 0x6870;
const int _font = 0x4A4F;
const int _otherFont = 0x4A51;
const int _highlight = 0x2A0C;
const int _position = 0x2A48;
const int _oldCharacterShade = 0x4866;
const int _characterShade = 0xCA71;
const int _pictureAt = 0x6A03;
const int _symbolCode = 0x6A09;
const Set<int> _fontCodes = {_font, _otherFont, 0x4A50, 0x4A5E};
const Set<String> _symbolFonts = {
  'Symbol',
  'Wingdings',
  'Wingdings 2',
  'Wingdings 3',
  'Webdings',
};

const Map<int, String> _toggled = {
  0x0835: 'b',
  0x0836: 'i',
  0x0837: 'strike',
  0x083A: 'smallCaps',
  0x083B: 'caps',
  0x083C: 'vanish',
};

const List<String> _runOrder = [
  'rStyle',
  'rFonts',
  'b',
  'i',
  'caps',
  'smallCaps',
  'strike',
  'vanish',
  'color',
  'sz',
  'highlight',
  'u',
  'shd',
  'vertAlign',
];

// Table changes.
const int _tableDefinition = 0xD608;
const int _oldTableShades = 0xD609;
const int _tableShades = 0xD612;
const int _oldTableBorders = 0xD605;
const int _tableBorders = 0xD613;
const int _rowHeight = 0x9407;
const int _cellBytes = 20;
const int _cellBordersAt = 4;
const int _mergedCell = 0x02;
const int _verticalMerge = 0x20;
const int _verticalRestart = 0x40;
const int _shadeBytes = 10;
const List<String> _tableSides = [
  'top',
  'left',
  'bottom',
  'right',
  'insideH',
  'insideV',
];

// Section changes.
const int _sectionBytes = 12;
const int _pageWidthCode = 0xB01F;
const int _pageHeightCode = 0xB020;
const int _leftMargin = 0xB021;
const int _rightMargin = 0xB022;
const int _topMarginCode = 0x9023;
const int _bottomMargin = 0x9024;
const int _headerAt = 0xB017;
const int _footerAt = 0xB018;
const int _breakKind = 0x3009;
const int _titlePage = 0x300A;
const int _restartNumbers = 0x3011;
const int _firstNumberCode = 0x501C;
const int _numberFormatCode = 0x300E;
const int _headerStories = 6;

/// A Letter page with Word's margins, in twentieths of a point.
const int _pageWidth = 12240;
const int _pageHeight = 15840;
const int _sideMargin = 1800;
const int _topMargin = 1440;
const int _headerDistance = 720;

// Pictures.
const int _pictureHeader = 0x44;
const int _mapModeAt = 6;
const int _goalAt = 28;
const int _namedShape = 0x66;
const double _scaleUnit = 1000;
const double _emuPerTwip = 635;
const int _recordHead = 8;
const int _deepestRecords = 8;
const int _container = 0x0F;
const int _storeEntry = 0xF007;
const int _storeEntryBytes = 36;
const int _storeNameAt = 33;
const int _checksum = 16;
const Map<int, String> _bitmaps = {
  0xF01D: 'jpeg',
  0xF02A: 'jpeg',
  0xF01E: 'png',
  0xF01F: 'bmp',
};
const int _bitCountAt = 14;
const int _palettedBits = 8;
const int _bitFields = 3;
const int _infoHeader = 40;
const int _maskBytes = 12;
const int _fileHeader = 14;

const int _none = 0xFFFFFFFF;
const int _automaticColor = 0xFF;

const Map<int, String> _numberFormats = {
  0: 'decimal',
  1: 'upperRoman',
  2: 'lowerRoman',
  3: 'upperLetter',
  4: 'lowerLetter',
  5: 'ordinal',
  22: 'decimalZero',
  23: 'bullet',
  255: 'none',
};

const Map<int, String> _underlines = {
  0: 'none',
  1: 'single',
  2: 'words',
  3: 'double',
  4: 'dotted',
  6: 'thick',
  7: 'dash',
  9: 'dotDash',
  10: 'dotDotDash',
  11: 'wave',
};

const Map<int, String> _borderStyles = {
  1: 'single',
  2: 'thick',
  3: 'double',
  5: 'single',
  6: 'dotted',
  7: 'dashed',
  8: 'dotDash',
  9: 'dotDotDash',
  10: 'triple',
  22: 'dashSmallGap',
};

const List<String?> _colors = [
  null,
  '000000',
  '0000FF',
  '00FFFF',
  '00FF00',
  'FF00FF',
  'FF0000',
  'FFFF00',
  'FFFFFF',
  '000080',
  '008080',
  '008000',
  '800080',
  '800000',
  '808000',
  '808080',
  'C0C0C0',
];

const Map<int, String> _highlights = {
  1: 'black',
  2: 'blue',
  3: 'cyan',
  4: 'green',
  5: 'magenta',
  6: 'red',
  7: 'yellow',
  8: 'white',
  9: 'darkBlue',
  10: 'darkCyan',
  11: 'darkGreen',
  12: 'darkMagenta',
  13: 'darkRed',
  14: 'darkYellow',
  15: 'darkGray',
  16: 'lightGray',
};

/// Characters of the Symbol and Wingdings fonts that lists use.
const Map<int, String> _symbols = {
  0xF0B7: '•',
  0xF0A7: '▪',
  0xF06E: '■',
  0xF071: '❑',
  0xF075: '◆',
  0xF076: '❖',
  0xF0A8: '◆',
  0xF0D8: '➢',
  0xF0FC: '✓',
  0xF0E0: '→',
  0xF06C: '●',
  0xF0B0: '°',
};
