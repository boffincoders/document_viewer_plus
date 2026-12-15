import 'dart:ui';

import '../../widgets/document_links.dart';
import '../ooxml/xml_events.dart';
import '../pptx/pptx_model.dart';
import 'flow_document.dart';

const Color _linkColor = Color(0xFF0969DA);
const Color _quoteColor = Color(0xFF59636E);
const Color _codeHighlight = Color(0xFFEFF1F3);

/// The size of each heading level next to ordinary text.
const List<double> _headingSizes = [2, 1.5, 1.25, 1.1, 1, 0.9];

/// The size of code next to the text around it.
const double _codeSize = 0.875;

/// The deepest nesting of quotes, lists and inline styles that is read.
const int _maxDepth = 16;

const List<String> _bullets = ['•', '◦', '▪'];

final RegExp _heading = RegExp(
  r'^ {0,3}(#{1,6})(?:[ \t]+(.*?))?(?:[ \t]+#+)?[ \t]*$',
);
final RegExp _rule = RegExp(r'^ {0,3}([-*_])(?:[ \t]*\1){2,}[ \t]*$');
final RegExp _fence = RegExp(r'^( {0,3})(`{3,}|~{3,})[^`]*$');
final RegExp _quote = RegExp(r'^ {0,3}> ?');
final RegExp _item = RegExp(r'^( {0,3})([-*+]|\d{1,9}[.)])(?:( +)(.*)|)$');
final RegExp _task = RegExp(r'^\[([ xX])\][ \t]+');
final RegExp _tableRule = RegExp(
  r'^ {0,3}\|?[ \t]*:?-+:?[ \t]*(?:\|[ \t]*:?-+:?[ \t]*)*\|?[ \t]*$',
);
final RegExp _underline = RegExp(r'^ {0,3}(=+|-+)[ \t]*$');
final RegExp _definition = RegExp(
  r'^ {0,3}\[([^\]]+)\]:[ \t]*<?([^\s>]+)>?.*$',
);

/// Reads the Markdown document [source]: headings, paragraphs, emphasis,
/// lists, task lists, quotes, code, tables, links and lines. HTML tags are
/// left out but their text is kept, and a picture is shown as its
/// description, so nothing is loaded from the network.
///
/// ```dart
/// final document = parseMarkdown('# Title\n\nSome *text*.');
/// ```
FlowDocument parseMarkdown(String source) {
  // Links to headings need the page of every heading, which the first pass
  // finds.
  final first = _Markdown(source, const {});
  first.read();
  final second = _Markdown(source, first.anchors);
  return second.read();
}

/// Where a block sits: inside how many quotes and list levels.
final class _Place {
  const _Place({
    this.indent = 0,
    this.quote = 0,
    this.level = 0,
    this.depth = 0,
  });

  final double indent;
  final int quote;
  final int level;
  final int depth;
}

final class _Style {
  const _Style({
    this.size = flowFontSize,
    this.color = flowTextColor,
    this.bold = false,
    this.italic = false,
    this.strike = false,
    this.link,
    this.page,
    this.depth = 0,
  });

  final double size;
  final Color color;
  final bool bold;
  final bool italic;
  final bool strike;
  final Uri? link;
  final int? page;
  final int depth;

  _Style copyWith({
    bool? bold,
    bool? italic,
    bool? strike,
    Color? color,
    Uri? link,
    int? page,
  }) => _Style(
    size: size,
    color: color ?? this.color,
    bold: bold ?? this.bold,
    italic: italic ?? this.italic,
    strike: strike ?? this.strike,
    link: link ?? this.link,
    page: page ?? this.page,
    depth: depth + 1,
  );

  PptxRun run(String text, {bool code = false}) => PptxRun(
    text: text,
    fontSize: code ? size * _codeSize : size,
    bold: bold,
    italic: italic,
    strike: strike,
    color: color,
    link: link,
    slideLink: page,
    underline: page != null || link != null,
    font: code ? flowCodeFont : null,
    highlight: code ? _codeHighlight : null,
  );
}

final class _Markdown {
  _Markdown(String source, this._pages) {
    final lines = source.replaceAll('\t', '    ').split('\n');
    var from = 0;
    // Settings between lines of dashes at the very start are not text.
    if (lines.first.trimRight() == '---') {
      final end = lines.indexWhere((line) => line.trimRight() == '---', 1);
      if (end > 0) {
        from = end + 1;
      }
    }
    var fenced = false;
    for (final line in lines.skip(from)) {
      if (_fence.hasMatch(line)) {
        fenced = !fenced;
      }
      final match = fenced ? null : _definition.firstMatch(line);
      if (match == null || match.group(1)!.startsWith('^')) {
        _lines.add(line);
      } else {
        _targets[match.group(1)!.toLowerCase()] = match.group(2)!;
      }
    }
  }

  final List<String> _lines = [];
  final Map<String, String> _targets = {};

  /// The page of each heading from an earlier pass, by its anchor.
  final Map<String, int> _pages;

  /// The page of each heading found by this pass.
  final Map<String, int> anchors = {};

  final FlowBuilder _out = FlowBuilder();

  /// The bullet that the next block shows, and the gap it leaves above.
  PptxRun? _bullet;
  double? _gap;

  FlowDocument read() {
    _blocks(_lines, const _Place());
    return _out.finish();
  }

  void _blocks(List<String> lines, _Place place) {
    var i = 0;
    while (i < lines.length) {
      final line = lines[i];
      if (line.trim().isEmpty) {
        i++;
        continue;
      }
      final fence = _fence.firstMatch(line);
      if (fence != null) {
        final mark = fence.group(2)!;
        final indent = fence.group(1)!.length;
        final code = <String>[];
        i++;
        while (i < lines.length &&
            !(lines[i].trim().startsWith(mark) &&
                lines[i].trim().replaceAll(mark[0], '').isEmpty)) {
          code.add(_unindented(lines[i], indent));
          i++;
        }
        i++;
        _code(code, place);
        continue;
      }
      if (line.startsWith('    ')) {
        final code = <String>[];
        while (i < lines.length &&
            (lines[i].startsWith('    ') || lines[i].trim().isEmpty)) {
          code.add(_unindented(lines[i], 4));
          i++;
        }
        while (code.last.trim().isEmpty) {
          code.removeLast();
        }
        _code(code, place);
        continue;
      }
      final heading = _heading.firstMatch(line);
      if (heading != null) {
        _headingBlock(
          heading.group(1)!.length,
          heading.group(2)?.trim() ?? '',
          place,
        );
        i++;
        continue;
      }
      if (_rule.hasMatch(line)) {
        _out
          ..prepare()
          ..add(FlowRule(indent: place.indent, quote: place.quote), '');
        i++;
        continue;
      }
      if (_quote.hasMatch(line) && place.depth < _maxDepth) {
        final inner = <String>[];
        while (i < lines.length &&
            (_quote.hasMatch(lines[i]) ||
                (lines[i].trim().isNotEmpty &&
                    inner.last.trim().isNotEmpty &&
                    !_starts(lines[i])))) {
          inner.add(lines[i].replaceFirst(_quote, ''));
          i++;
        }
        _blocks(
          inner,
          _Place(
            indent: place.indent,
            quote: place.quote + 1,
            level: place.level,
            depth: place.depth + 1,
          ),
        );
        continue;
      }
      if (_item.hasMatch(line) && place.depth < _maxDepth) {
        i = _list(lines, i, place);
        continue;
      }
      if (line.trimLeft().startsWith('<!--')) {
        while (i < lines.length && !lines[i].contains('-->')) {
          i++;
        }
        i++;
        continue;
      }
      if (line.contains('|') &&
          i + 1 < lines.length &&
          lines[i + 1].contains('-') &&
          _tableRule.hasMatch(lines[i + 1]) &&
          _cells(line).length == _cells(lines[i + 1]).length) {
        i = _table(lines, i, place);
        continue;
      }
      final text = <String>[line];
      i++;
      var underlined = 0;
      while (i < lines.length && lines[i].trim().isNotEmpty) {
        final under = _underline.firstMatch(lines[i]);
        if (under != null) {
          underlined = under.group(1)!.startsWith('=') ? 1 : 2;
          i++;
          break;
        }
        if (_starts(lines[i])) {
          break;
        }
        text.add(lines[i]);
        i++;
      }
      if (underlined > 0) {
        _headingBlock(
          underlined,
          text.map((line) => line.trim()).join(' '),
          place,
        );
      } else {
        _paragraph(text, place);
      }
    }
  }

  /// Whether [line] starts a block that ends the paragraph before it.
  bool _starts(String line) {
    final item = _item.firstMatch(line);
    return _heading.hasMatch(line) ||
        _rule.hasMatch(line) ||
        _fence.hasMatch(line) ||
        _quote.hasMatch(line) ||
        // Only a list that starts at 1 may follow text directly.
        (item != null &&
            (item.group(4) ?? '').isNotEmpty &&
            !RegExp(r'^\d').hasMatch(item.group(2)!)) ||
        (item != null && item.group(2)!.startsWith(RegExp(r'1[.)]')));
  }

  String _unindented(String line, int by) {
    var at = 0;
    while (at < by && at < line.length && line[at] == ' ') {
      at++;
    }
    return line.substring(at);
  }

  /// Reads the list that starts at line [i] and returns the line after it.
  int _list(List<String> lines, int i, _Place place) {
    final ordered = RegExp(r'\d')
        .hasMatch(_item.firstMatch(lines[i])!.group(2)!);
    var number = 0;
    var first = true;
    while (i < lines.length) {
      final match = _item.firstMatch(lines[i]);
      if (match == null || _rule.hasMatch(lines[i])) {
        break;
      }
      final mark = match.group(2)!;
      if (RegExp(r'\d').hasMatch(mark) != ordered) {
        break;
      }
      final spaces = match.group(3)?.length ?? 1;
      final inside =
          match.group(1)!.length + mark.length + (spaces > 4 ? 1 : spaces);
      final inner = [match.group(4) ?? ''];
      i++;
      while (i < lines.length) {
        final next = lines[i];
        final blank = next.trim().isEmpty;
        if (blank) {
          final after = lines.indexWhere((line) => line.trim().isNotEmpty, i);
          if (after < 0 || !lines[after].startsWith(' ' * inside)) {
            break;
          }
          inner.add('');
        } else if (next.startsWith(' ' * inside)) {
          inner.add(next.substring(inside));
        } else if (inner.last.trim().isNotEmpty &&
            !_item.hasMatch(next) &&
            !_starts(next)) {
          inner.add(next.trimLeft());
        } else {
          break;
        }
        i++;
      }
      number = number == 0 && ordered
          ? int.parse(mark.substring(0, mark.length - 1))
          : number + 1;
      final task = _task.firstMatch(inner.first);
      if (task != null) {
        inner[0] = inner.first.substring(task.end);
      }
      final symbol = task != null
          ? (task.group(1) == ' ' ? '☐' : '☑')
          : ordered
          ? '$number.'
          : _bullets[place.level % _bullets.length];
      _bullet = PptxRun(
        text: symbol,
        fontSize: flowFontSize,
        color: flowTextColor,
      );
      _gap = first && place.level == 0 ? null : flowBlockGap / 3;
      first = false;
      final inList = _Place(
        indent: place.indent + flowIndent,
        quote: place.quote,
        level: place.level + 1,
        depth: place.depth + 1,
      );
      _blocks(inner, inList);
      if (_bullet != null) {
        // An item with no text still shows its bullet.
        _add(const [], inList);
      }
      // Blank lines between items.
      final after = lines.indexWhere((line) => line.trim().isNotEmpty, i);
      if (after > i && _item.hasMatch(lines[after])) {
        i = after;
      }
    }
    return i;
  }

  static List<String> _cells(String line) {
    var text = line.trim();
    if (text.startsWith('|')) {
      text = text.substring(1);
    }
    if (text.endsWith('|') && !text.endsWith(r'\|')) {
      text = text.substring(0, text.length - 1);
    }
    return [
      for (final cell in text.split(RegExp(r'(?<!\\)\|')))
        cell.trim().replaceAll(r'\|', '|'),
    ];
  }

  int _table(List<String> lines, int i, _Place place) {
    final header = _cells(lines[i]);
    final aligns = [
      for (final cell in _cells(lines[i + 1]))
        cell.startsWith(':') && cell.endsWith(':') && cell.length > 1
            ? TextAlign.center
            : cell.endsWith(':')
            ? TextAlign.right
            : TextAlign.left,
    ];
    i += 2;
    final rows = [header];
    while (i < lines.length &&
        lines[i].trim().isNotEmpty &&
        (lines[i].contains('|') || !_starts(lines[i]))) {
      final cells = _cells(lines[i]);
      rows.add([
        for (var c = 0; c < header.length; c++)
          c < cells.length ? cells[c] : '',
      ]);
      i++;
    }
    _out.prepare();
    final text = StringBuffer();
    final table = <List<PptxParagraph>>[];
    for (final (r, row) in rows.indexed) {
      final cells = <PptxParagraph>[];
      for (final (c, cell) in row.indexed) {
        final paragraph = PptxParagraph(
          runs: _runs(cell, _Style(bold: r == 0)),
          start: _out.offset + text.length,
          align: aligns[c],
        );
        cells.add(paragraph);
        text.write(paragraph.text);
        if (c + 1 < row.length) {
          text.write('\t');
        }
      }
      if (r + 1 < rows.length) {
        text.write('\n');
      }
      table.add(cells);
    }
    _out.add(
      FlowTable(table, indent: place.indent, quote: place.quote),
      text.toString(),
    );
    return i;
  }

  void _headingBlock(int level, String text, _Place place) {
    final runs = _runs(
      text,
      _Style(size: flowFontSize * _headingSizes[level - 1], bold: true),
    );
    final title = runs.map((run) => run.text).join();
    _out.prepare(heading: level <= 2 && place.depth == 0);
    if (title.isNotEmpty) {
      _out.headings.add((level: level, title: title, page: _out.page));
      anchors.putIfAbsent(_anchor(title), () => _out.page);
    }
    _add(runs, place, heading: level);
  }

  static String _anchor(String title) => title
      .toLowerCase()
      .replaceAll(RegExp(r'[^\p{L}\p{N}\s_-]', unicode: true), '')
      .trim()
      .replaceAll(RegExp(r'\s'), '-');

  void _code(List<String> lines, _Place place) {
    _out.prepare();
    final text = lines.join('\n');
    _add(
      [
        PptxRun(
          text: text,
          fontSize: flowFontSize * _codeSize,
          color: flowTextColor,
          font: flowCodeFont,
        ),
      ],
      place,
      code: true,
    );
  }

  void _paragraph(List<String> lines, _Place place) {
    _out.prepare();
    final text = StringBuffer();
    for (final (i, line) in lines.indexed) {
      final last = i + 1 == lines.length;
      final broken =
          !last && (line.endsWith('  ') || line.trimRight().endsWith(r'\'));
      var shown = line.trim();
      if (broken && shown.endsWith(r'\')) {
        shown = shown.substring(0, shown.length - 1);
      }
      text
        ..write(shown)
        ..write(last ? '' : (broken ? '\n' : ' '));
    }
    final runs = _runs(
      text.toString(),
      _Style(color: place.quote > 0 ? _quoteColor : flowTextColor),
    );
    if (_bullet != null || runs.any((run) => run.text.trim().isNotEmpty)) {
      _add(runs, place);
    }
  }

  void _add(
    List<PptxRun> runs,
    _Place place, {
    bool code = false,
    int heading = 0,
  }) {
    final paragraph = PptxParagraph(
      runs: runs.isEmpty ? [const _Style().run('')] : runs,
      start: _out.offset,
      bullet: _bullet,
      hanging: _bullet == null ? 0 : flowIndent * 0.8,
      lineHeight: code ? 1.1 : 1.15,
    );
    _out.add(
      FlowText(
        paragraph,
        code: code,
        heading: heading,
        indent: place.indent,
        quote: place.quote,
        gap: _gap ?? (heading > 0 ? flowBlockGap * 1.6 : flowBlockGap),
      ),
      paragraph.text,
    );
    _bullet = null;
    _gap = null;
  }

  static final RegExp _special = RegExp(
    r'(\\[!-/:-@\[-`{-~])|' // 1: an escaped character
    r'(`+)|' // 2: code
    r'(!?\[)|' // 3: a link or picture
    r'<((?:https?://|mailto:)[^\s>]+|[^\s@<>]+@[^\s@<>]+\.[^\s@<>]+)>|' // 4
    r'(<br\s*/?>)|' // 5
    r'(</?[A-Za-z][^>]*>|<!--.*?-->)|' // 6: other HTML
    r'(\*{1,3}|_{1,3}|~~)|' // 7: emphasis
    r'((?<![\w/])https?://[^\s<>()]*[^\s<>().,;:!?*_~"'
    "'"
    r'])', // 8
    caseSensitive: false,
  );

  /// The runs of [text], with the styles its marks give them.
  List<PptxRun> _runs(String text, _Style style) {
    final runs = <PptxRun>[];
    final plain = StringBuffer();
    void flush() {
      if (plain.isNotEmpty) {
        runs.add(style.run(decodeXml(plain.toString())));
        plain.clear();
      }
    }

    var at = 0;
    while (at < text.length) {
      final match = _special.matchAsPrefix(text, at) ?? _next(text, at);
      if (match == null) {
        plain.write(text.substring(at));
        break;
      }
      plain.write(text.substring(at, match.start));
      at = match.end;
      if (match.group(1) case final String escaped) {
        plain.write(escaped.substring(1) == '&' ? '&amp;' : escaped[1]);
      } else if (match.group(2) case final String ticks) {
        final end = _closing(text, at, ticks);
        if (end < 0) {
          plain.write(ticks);
          continue;
        }
        flush();
        var code = text.substring(at, end).replaceAll('\n', ' ');
        if (code.length > 2 && code.startsWith(' ') && code.endsWith(' ')) {
          code = code.substring(1, code.length - 1);
        }
        runs.add(style.run(code, code: true));
        at = end + ticks.length;
      } else if (match.group(3) case final String open) {
        final link = _link(text, at, style);
        if (link == null) {
          plain.write(open);
          continue;
        }
        flush();
        final (label, target, end) = link;
        runs.addAll(
          open == '!['
              ? _runs(label, style.copyWith(italic: true))
              : _runs(label, _linked(style, target)),
        );
        at = end;
      } else if (match.group(4) ?? match.group(8) case final String address) {
        flush();
        final target = address.contains('://') || address.startsWith('mailto:')
            ? address
            : 'mailto:$address';
        runs.add(_linked(style, target).run(address));
      } else if (match.group(5) != null) {
        plain.write('\n');
      } else if (match.group(7) case final String mark) {
        final end = style.depth >= _maxDepth
            ? -1
            : _emphasisEnd(text, match.start, mark);
        if (end < 0) {
          plain.write(mark);
          continue;
        }
        flush();
        runs.addAll(
          _runs(
            text.substring(at, end),
            mark == '~~'
                ? style.copyWith(strike: true)
                : style.copyWith(
                    italic: mark.length.isOdd ? true : null,
                    bold: mark.length > 1 ? true : null,
                  ),
          ),
        );
        at = end + mark.length;
      }
    }
    flush();
    return runs;
  }

  static Match? _next(String text, int at) {
    final found = _special.allMatches(text, at).iterator;
    return found.moveNext() ? found.current : null;
  }

  static int _closing(String text, int from, String ticks) {
    var at = text.indexOf(ticks, from);
    while (at >= 0) {
      var end = at + ticks.length;
      while (end < text.length && text[end] == '`') {
        end++;
      }
      if (end == at + ticks.length) {
        return at;
      }
      at = text.indexOf(ticks, end);
    }
    return -1;
  }

  static final RegExp _space = RegExp(r'\s');
  static final RegExp _word = RegExp(r'[\p{L}\p{N}]', unicode: true);

  /// Where the emphasis that [mark] opens at [start] ends, or -1.
  static int _emphasisEnd(String text, int start, String mark) {
    final from = start + mark.length;
    if (from >= text.length || _space.hasMatch(text[from])) {
      return -1;
    }
    final underscore = mark.startsWith('_');
    if (underscore && start > 0 && _word.hasMatch(text[start - 1])) {
      return -1;
    }
    var at = text.indexOf(mark, from + 1);
    while (at >= 0) {
      final end = at + mark.length;
      final before = text[at - 1];
      final longer =
          (end < text.length && text[end] == mark[0]) || before == mark[0];
      final inWord =
          underscore && end < text.length && _word.hasMatch(text[end]);
      if (!_space.hasMatch(before) && before != r'\' && !longer && !inWord) {
        return at;
      }
      at = text.indexOf(mark, longer ? _past(text, at, mark[0]) : at + 1);
    }
    return -1;
  }

  static int _past(String text, int at, String character) {
    var end = at;
    while (end < text.length && text[end] == character) {
      end++;
    }
    return end;
  }

  static final RegExp _target = RegExp(
    r'''\(\s*<?([^\s>()]*(?:\([^\s)]*\)[^\s>()]*)*)>?(?:\s+(?:"[^"]*"|'[^']*'|\([^)]*\)))?\s*\)''',
  );

  /// The label, target and end of the link whose label starts at [from].
  (String, String, int)? _link(String text, int from, _Style style) {
    if (style.depth >= _maxDepth) {
      return null;
    }
    var open = 1;
    var at = from;
    while (at < text.length) {
      final character = text[at];
      if (character == r'\') {
        at++;
      } else if (character == '[') {
        open++;
      } else if (character == ']' && --open == 0) {
        break;
      }
      at++;
    }
    if (at >= text.length) {
      return null;
    }
    final label = text.substring(from, at);
    final target = _target.matchAsPrefix(text, at + 1);
    if (target != null) {
      return (label, target.group(1)!, target.end);
    }
    final named = RegExp(r'\[([^\]]*)\]').matchAsPrefix(text, at + 1);
    final name = named == null || named.group(1)!.isEmpty
        ? label
        : named.group(1)!;
    final known = _targets[name.toLowerCase()];
    return known == null ? null : (label, known, named?.end ?? at + 1);
  }

  _Style _linked(_Style style, String target) {
    if (target.startsWith('#')) {
      final page = _pages[target.substring(1).toLowerCase()];
      return page == null
          ? style
          : style.copyWith(color: _linkColor, page: page);
    }
    final uri = Uri.tryParse(target);
    return uri == null || !isOpenableLink(uri)
        ? style
        : style.copyWith(color: _linkColor, link: uri);
  }
}
