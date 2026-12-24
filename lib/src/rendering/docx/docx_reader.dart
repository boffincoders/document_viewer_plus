import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import '../../models/document_exception.dart';
import '../../models/link_policy.dart';
import '../drawing/drawing_color.dart';
import '../office/office_format.dart';
import '../office/symbol_font.dart';
import '../ooxml/xml_tree.dart';
import '../ooxml/zip_package.dart';
import '../pptx/pptx_deck.dart';
import '../pptx/pptx_style.dart';
import 'docx_archive.dart';
import 'docx_model.dart';
import 'docx_styles.dart';

export 'docx_model.dart';

/// A4, the page size of a document that states none, in pixels.
const Size _defaultPage = Size(793.7, 1122.5);

/// An inch, the margin of a document that states none.
const double _defaultMargin = 96;

/// Half an inch, the space above a header that states none.
const double _defaultHeaderDistance = 48;

/// The space between the edge of a cell and its text, 108 twentieths of a
/// point, and the space between two columns when nothing sets it.
const double _defaultCellMargin = 7.2;

/// The first version of Word that lines tables up with their border instead
/// of their text.
const int _modernWord = 15;

/// Table widths in percent are in fiftieths of a percent.
const double _fullWidth = 5000;

/// The deepest nesting of tables and text boxes that is read.
const int _deepestNesting = 16;

/// The width of a character of a watermark, as a share of its height.
const double _watermarkLetter = 0.62;

/// The smallest page side that is believed.
const double _smallestPage = 20;

/// Reads the Word document [bytes].
///
/// Text with its styles, lists, tables, pictures, charts, shapes, headers,
/// footers, fields, notes, sections and links are read. Comments are left
/// out, and tracked changes are read as if they were accepted.
///
/// ```dart
/// final file = parseDocx(bytes);
/// print(file.sections.length);
/// ```
DocxFile parseDocx(Uint8List bytes) {
  requireOfficeZip(bytes, 'Word document');
  checkDocxArchive(bytes);
  return readDocxParts(readZipParts(bytes, 'Word document'));
}

/// Reads the Word document whose parts [files] holds by name, as a DOCX
/// package holds them.
///
/// ```dart
/// final file = readDocxParts(docParts(bytes));
/// ```
DocxFile readDocxParts(Map<String, Uint8List> files) {
  final package = _Package(files);
  final name = package.mainPart;
  final body = package.root(name)?.child('body');
  if (body == null) {
    throw const DocumentException(
      DocumentErrorCode.invalidFile,
      'The file is not a valid DOCX document or is damaged.',
    );
  }
  return _DocumentReader(package, name, body).read();
}

typedef _Relation = ({String type, String target, bool external});

/// The parts of the file, each read once.
final class _Package {
  _Package(this.files);

  final Map<String, Uint8List> files;
  final Map<String, XmlNode?> _roots = {};
  final Map<String, Map<String, _Relation>> _relations = {};

  late final String mainPart =
      relations('').values
          .where((relation) => relation.type == 'officeDocument')
          .map((relation) => relation.target)
          .where((name) => zipHas(files, name))
          .firstOrNull ??
      docxMainPart;

  XmlNode? root(String? name) => name == null
      ? null
      : _roots.putIfAbsent(name, () {
          final bytes = zipPart(files, name);
          return bytes == null
              ? null
              : parseXmlTree(utf8.decode(bytes, allowMalformed: true));
        });

  /// What the part [name] refers to, by id.
  Map<String, _Relation> relations(String name) => _relations.putIfAbsent(
    name,
    () {
      final slash = name.lastIndexOf('/') + 1;
      final part =
          '${name.substring(0, slash)}_rels/${name.substring(slash)}.rels';
      return {
        for (final node in root(part)?.all('Relationship') ?? const <XmlNode>[])
          if (node['Target'] case final String target)
            node['Id'] ?? '': (
              type: (node['Type'] ?? '').split('/').last,
              target: node['TargetMode'] == 'External'
                  ? target
                  : resolveZipTarget(name, target),
              external: node['TargetMode'] == 'External',
            ),
      };
    },
  );

  /// The part of [type] that [name] refers to, or null.
  String? related(String name, String type) =>
      relations(name).values
          .where((relation) => relation.type == type && !relation.external)
          .firstOrNull
          ?.target;
}

/// What text takes from its surroundings.
final class _Around {
  const _Around({
    this.paragraph = const [],
    this.run = const [],
    this.fill,
    this.depth = 0,
    this.note,
  });

  /// Paragraph and run properties of the table the text is in.
  final List<XmlNode> paragraph;
  final List<XmlNode> run;

  /// The color behind the text.
  final Color? fill;

  final int depth;

  /// The number of the note the text belongs to.
  final String? note;
}

/// A field that is being read.
final class _Field {
  final StringBuffer code = StringBuffer();

  /// Whether the instructions ended and the result began.
  bool showing = false;

  /// Whether the saved result is replaced.
  bool replaced = false;

  ({Uri? uri, int? bookmark})? link;
}

/// What all parts of one document share.
final class _DocumentReader {
  _DocumentReader(this.package, this.name, this.body);

  final _Package package;
  final String name;
  final XmlNode body;

  late final XmlNode? _settings = package.root(
    package.related(name, 'settings'),
  );
  late final XmlNode? _theme = package.root(package.related(name, 'theme'));
  late final DocxStyles styles = DocxStyles(
    package.root(package.related(name, 'styles')),
    {
      for (final kind in ['major', 'minor'])
        if (_theme?.at([
              'themeElements',
              'fontScheme',
              '${kind}Font',
              'latin',
            ])?['typeface']
            case final String font when font.isNotEmpty)
          kind: font,
    },
  );
  late final DocxNumbering numbering = DocxNumbering(
    package.root(package.related(name, 'numbering')),
    styles,
  );
  late final OfficeDrawingReader drawings = OfficeDrawingReader(
    package.files,
    themeColors(_theme),
  );
  late final bool modern =
      (int.tryParse(
            _settings
                    ?.child('compat')
                    ?.all('compatSetting')
                    .where((node) => node['name'] == 'compatibilityMode')
                    .firstOrNull?['val'] ??
                '',
          ) ??
          0) >=
      _modernWord;

  final Map<String, int> _bookmarks = {};
  final List<List<DocxBlock>> footnotes = [];
  final List<List<DocxBlock>> endnotes = [];
  bool savedBreaks = false;

  int bookmark(String name) =>
      _bookmarks.putIfAbsent(name, () => _bookmarks.length);

  DocxFile read() {
    final background = docxFlag(_settings?.child('displayBackgroundShape'));
    final sections = _sections();
    return DocxFile(
      sections: sections,
      footnotes: footnotes,
      endnotes: endnotes,
      background: background ?? false
          ? hexColor(package.root(name)?.child('background')?['color']) ??
                const Color(0xFFFFFFFF)
          : const Color(0xFFFFFFFF),
      defaultTab: math.max(
        1,
        docxTwips(_settings?.value('defaultTabStop')) ?? docxDefaultTab,
      ),
      hasSavedBreaks: savedBreaks,
      oddAndEven: docxFlag(_settings?.child('evenAndOddHeaders')) ?? false,
    );
  }

  List<DocxSection> _sections() {
    final story = _StoryReader(this, name);
    final sections = <DocxSection>[];
    var blocks = <DocxBlock>[];
    void close(XmlNode? properties) {
      sections.add(_section(properties, blocks, sections.lastOrNull));
      blocks = [];
    }

    for (final node in _flatten(body)) {
      story.block(node, blocks, const _Around());
      final section = node.at(['pPr', 'sectPr']);
      if (section != null) {
        close(section);
      }
    }
    if (blocks.isNotEmpty || sections.isEmpty) {
      close(body.child('sectPr'));
    }
    return sections;
  }

  DocxSection _section(
    XmlNode? node,
    List<DocxBlock> blocks,
    DocxSection? before,
  ) {
    final page = node?.child('pgSz');
    final margins = node?.child('pgMar');
    final numbers = node?.child('pgNumType');
    final size = Size(
      docxTwips(page?['w']) ?? _defaultPage.width,
      docxTwips(page?['h']) ?? _defaultPage.height,
    );
    double side(String name, double fallback) =>
        docxTwips(margins?[name]) ?? fallback;
    Map<DocxPageKind, List<DocxBlock>> parts(
      String element,
      Map<DocxPageKind, List<DocxBlock>>? earlier,
    ) {
      final found = {...?earlier};
      for (final reference in node?.all(element) ?? const <XmlNode>[]) {
        final part = package.relations(name)[reference['id']];
        final root = part == null ? null : package.root(part.target);
        if (root == null) {
          continue;
        }
        final kind = switch (reference['type']) {
          'first' => DocxPageKind.first,
          'even' => DocxPageKind.even,
          _ => DocxPageKind.ordinary,
        };
        found[kind] = _StoryReader(
          this,
          part!.target,
        ).blocks(root, const _Around());
      }
      return found;
    }

    return DocxSection(
      blocks: blocks,
      size: size.shortestSide < _smallestPage ? _defaultPage : size,
      margins: PptxInsets(
        side('left', _defaultMargin) + side('gutter', 0),
        // A negative margin only says that a tall header may overlap.
        side('top', _defaultMargin).abs(),
        side('right', _defaultMargin),
        side('bottom', _defaultMargin).abs(),
      ),
      headerDistance: side('header', _defaultHeaderDistance),
      footerDistance: side('footer', _defaultHeaderDistance),
      headers: parts('headerReference', before?.headers),
      footers: parts('footerReference', before?.footers),
      titlePage: docxFlag(node?.child('titlePg')) ?? false,
      continuous: node?.value('type') == 'continuous',
      firstNumber: int.tryParse(numbers?['start'] ?? ''),
      numberFormat: numbers?['fmt'] ?? 'decimal',
    );
  }

  /// Adds the note [id] and returns its number as shown, with its place.
  ({String label, int index}) note(
    String id, {
    required bool atEnd,
    required String? custom,
  }) {
    final kind = atEnd ? 'endnote' : 'footnote';
    final notes = atEnd ? endnotes : footnotes;
    final label =
        custom ??
        docxNumber(
          notes.length + 1,
          _settings?.child('${kind}Pr')?.value('numFmt') ??
              (atEnd ? 'lowerRoman' : 'decimal'),
        );
    final part = package.related(name, '${kind}s');
    final node = package
        .root(part)
        ?.all(kind)
        .where((node) => node['id'] == id)
        .firstOrNull;
    // Kept in order, as a note may refer to another one.
    final index = notes.length;
    final content = <DocxBlock>[];
    notes.add(content);
    if (node != null && part != null) {
      content.addAll(
        _StoryReader(this, part).blocks(node, _Around(note: label)),
      );
    }
    return (label: label, index: index);
  }
}

/// The contents of [node] without the elements that only wrap others.
Iterable<XmlNode> _flatten(XmlNode node) sync* {
  for (final child in node.children) {
    switch (child.name) {
      case 'sdt':
        if (child.child('sdtContent') case final XmlNode content) {
          yield* _flatten(content);
        }
      case 'ins' || 'moveTo' || 'customXml' || 'smartTag' || 'dir' || 'bdo':
        yield* _flatten(child);
      case 'del' || 'moveFrom':
        break;
      case 'AlternateContent':
        if ((child.child('Choice') ?? child.child('Fallback'))
            case final XmlNode content) {
          yield* _flatten(content);
        }
      default:
        yield child;
    }
  }
}

/// Reads the text of one part, such as the document itself or a header.
final class _StoryReader {
  _StoryReader(this.document, this.part);

  final _DocumentReader document;
  final String part;

  /// Fields can reach over several paragraphs.
  final List<_Field> _fields = [];

  /// Bookmarks that stand between paragraphs, for the next one.
  final List<int> _waiting = [];

  DocxStyles get _styles => document.styles;

  /// Whether what is read now is shown.
  bool get _hidden => _fields.any((field) => !field.showing || field.replaced);

  List<DocxBlock> blocks(XmlNode node, _Around around) {
    final found = <DocxBlock>[];
    for (final child in _flatten(node)) {
      block(child, found, around);
    }
    return found;
  }

  void block(XmlNode node, List<DocxBlock> found, _Around around) {
    switch (node.name) {
      case 'p':
        found.add(_paragraph(node, around));
      case 'tbl' when around.depth < _deepestNesting:
        final table = _table(node, around);
        if (table != null) {
          found.add(table);
        }
      case 'bookmarkStart':
        _waiting.add(document.bookmark(node['name'] ?? ''));
      case 'oMathPara':
        found.add(_paragraph(XmlNode('p')..children.add(node), around));
    }
  }

  DocxParagraph _paragraph(XmlNode node, _Around around) {
    final own = node.child('pPr');
    final style = _styles.paragraphStyle(own?.value('pStyle'));
    final (listed, label) = _numbering(own, style, around);
    final format = _styles.layout(
      _styles.paragraph([...listed, ...around.paragraph]),
      style.id,
    );
    final fill = format.box.fill ?? around.fill;
    final runs = [...style.run, ...around.run];
    final mark = _styles.format(
      _styles.run([?own?.child('rPr'), ...runs]),
      fill,
    );
    final level = int.tryParse(own?.value('outlineLvl') ?? '');
    final bookmarks = [..._waiting];
    _waiting.clear();
    final inlines = <DocxInline>[];
    _inlines(node, inlines, bookmarks, (
      runs: runs,
      fill: fill,
      link: null,
      around: around,
    ));
    return DocxParagraph(
      inlines: inlines,
      mark: mark,
      format: format,
      label: label?.call(runs, own?.child('rPr'), fill),
      heading: level == null ? style.heading : docxHeading(level),
      bookmarks: bookmarks,
    );
  }

  /// The paragraph properties that apply, with those of the list, and the
  /// list item's label.
  (
    List<XmlNode>,
    DocxLabel? Function(List<XmlNode> runs, XmlNode? mark, Color? fill)?,
  )
  _numbering(XmlNode? own, DocxStyleChain style, _Around around) {
    final plain = [?own, ...style.paragraph];
    final at = plain.indexWhere((node) => node.child('numPr') != null);
    if (at < 0) {
      return (plain, null);
    }
    final id = plain
        .map((node) => node.child('numPr')?.value('numId'))
        .nonNulls
        .firstOrNull;
    if (id == null || id == '0') {
      return (plain, null);
    }
    final level =
        int.tryParse(
          plain
                  .map((node) => node.child('numPr')?.value('ilvl'))
                  .nonNulls
                  .firstOrNull ??
              '',
        ) ??
        document.numbering.levelOf(id, style.id);
    final list = document.numbering.level(id, level);
    if (list == null) {
      return (plain, null);
    }
    final properties = [...plain];
    if (list.child('pPr') case final XmlNode found) {
      properties.insert(at + 1, found);
    }
    return (
      properties,
      (runs, mark, fill) {
        final text = document.numbering.next(id, level);
        if (text == null || text.isEmpty) {
          return null;
        }
        final run = _styles.format(
          _styles.run([?list.child('rPr'), ?mark, ...runs]),
          fill,
        );
        final symbols = isSymbolFont(run.font);
        final shown = plainSymbols(text, symbolFont: symbols);
        return (
          run: _plain(run, symbols || shown != text).withText(shown),
          align: switch (list.value('lvlJc')) {
            'right' || 'end' => TextAlign.right,
            'center' => TextAlign.center,
            _ => TextAlign.left,
          },
          end: switch (list.value('suff')) {
            'space' => DocxLabelEnd.space,
            'nothing' => DocxLabelEnd.nothing,
            _ => DocxLabelEnd.tab,
          },
        );
      },
    );
  }

  /// [run] without its line and, when [symbols], without its font.
  PptxRun _plain(PptxRun run, bool symbols) => PptxRun(
    text: '',
    fontSize: run.fontSize,
    bold: run.bold,
    italic: run.italic,
    color: run.color,
    font: symbols ? null : run.font,
  );

  void _inlines(
    XmlNode node,
    List<DocxInline> found,
    List<int> bookmarks,
    _RunContext context,
  ) {
    for (final child in _flatten(node)) {
      switch (child.name) {
        case 'r':
          _run(child, found, context);
        case 'hyperlink':
          _inlines(child, found, bookmarks, (
            runs: context.runs,
            fill: context.fill,
            link: _link(child['id'], child['anchor']) ?? context.link,
            around: context.around,
          ));
        case 'fldSimple':
          _simpleField(child, found, bookmarks, context);
        case 'bookmarkStart':
          bookmarks.add(document.bookmark(child['name'] ?? ''));
        case 'oMath' || 'oMathPara':
          final text = child.descendants('t').map((node) => node.text).join();
          if (text.isNotEmpty && !_hidden) {
            found.add(DocxText(_format(null, context).withText(text)));
          }
      }
    }
  }

  /// The address of relationship [id], or the bookmark [anchor].
  ({Uri? uri, int? bookmark})? _link(String? id, String? anchor) {
    final target = id == null
        ? null
        : document.package.relations(part)[id]?.target;
    if (target == null) {
      return anchor == null || anchor.isEmpty
          ? null
          : (uri: null, bookmark: document.bookmark(anchor));
    }
    final uri = Uri.tryParse(target.trim());
    return uri == null || !isOpenableLink(uri)
        ? null
        : (uri: uri, bookmark: null);
  }

  void _simpleField(
    XmlNode node,
    List<DocxInline> found,
    List<int> bookmarks,
    _RunContext context,
  ) {
    final field = _Field()..code.write(node['instr'] ?? '');
    final run = node.child('r');
    _start(field, found, _format(run?.child('rPr'), context));
    _fields.add(field);
    _inlines(node, found, bookmarks, context);
    _fields.removeLast();
  }

  /// Begins the result of [field]. A page number takes the place of the
  /// saved one.
  void _start(_Field field, List<DocxInline> found, PptxRun run) {
    final hidden = _fields.any(
      (other) => other != field && (!other.showing || other.replaced),
    );
    field.showing = true;
    final words = _words
        .allMatches(field.code.toString())
        .map((match) => match[1] ?? match[0]!)
        .toList();
    switch (words.firstOrNull?.toUpperCase()) {
      case 'PAGE' || 'NUMPAGES':
        field.replaced = true;
        if (!hidden) {
          found.add(
            DocxPageNumber(run, total: words.first.toUpperCase() != 'PAGE'),
          );
        }
      case 'HYPERLINK':
        final at = words.indexOf(r'\l');
        final anchor = at < 0 ? null : words.elementAtOrNull(at + 1);
        final address = at == 1 ? null : words.elementAtOrNull(1);
        final uri = address == null ? null : Uri.tryParse(address);
        field.link = uri != null && isOpenableLink(uri)
            ? (uri: uri, bookmark: null)
            : address == null && anchor != null
            ? (uri: null, bookmark: document.bookmark(anchor))
            : null;
    }
  }

  /// A quoted text or a word of a field's instructions.
  static final RegExp _words = RegExp(r'"([^"]*)"|\S+');

  void _fieldMark(String? kind, List<DocxInline> found, PptxRun run) {
    switch (kind) {
      case 'begin':
        _fields.add(_Field());
      case 'separate' when _fields.isNotEmpty:
        _start(_fields.last, found, run);
      case 'end' when _fields.isNotEmpty:
        if (!_fields.last.showing) {
          _start(_fields.last, found, run);
        }
        _fields.removeLast();
    }
  }

  PptxRun _format(XmlNode? own, _RunContext context) {
    final run = _styles.format(
      _styles.run([
        ?own,
        ..._styles.characterStyle(own?.value('rStyle')),
        ...context.runs,
      ]),
      docxShade(own?.child('shd')) ?? context.fill,
    );
    final link =
        _fields.reversed.map((field) => field.link).nonNulls.firstOrNull ??
        context.link;
    return link == null
        ? run
        : PptxRun(
            text: '',
            fontSize: run.fontSize,
            bold: run.bold,
            italic: run.italic,
            underline: run.underline,
            strike: run.strike,
            color: run.color,
            highlight: run.highlight,
            letterSpacing: run.letterSpacing,
            font: run.font,
            raised: run.raised,
            capitals: run.capitals,
            link: link.uri,
            slideLink: link.bookmark,
          );
  }

  void _run(XmlNode node, List<DocxInline> found, _RunContext context) {
    final own = node.child('rPr');
    final properties = _styles.run([
      ?own,
      ..._styles.characterStyle(own?.value('rStyle')),
      ...context.runs,
    ]);
    final vanished = properties.flag('vanish');
    var run = _format(own, context);
    final symbols = isSymbolFont(run.font);
    void add(String text) {
      if (text.isEmpty || _hidden || vanished) {
        return;
      }
      final shown = plainSymbols(text, symbolFont: symbols);
      final plain = shown == text && !symbols ? run : _withoutFont(run);
      found.add(DocxText(plain.withText(shown)));
    }

    for (final child in _flatten(node)) {
      switch (child.name) {
        case 't':
          add(_text(child));
        case 'tab':
          if (!_hidden && !vanished) {
            found.add(DocxTab(run));
          }
        case 'ptab':
          if (!_hidden && !vanished) {
            found.add(
              DocxTab(
                run,
                align: switch (child['alignment']) {
                  'center' => DocxTabAlign.center,
                  'right' => DocxTabAlign.right,
                  _ => DocxTabAlign.left,
                },
              ),
            );
          }
        case 'br' when child['type'] == 'page':
          if (!_hidden) {
            found.add(const DocxPageBreak(saved: false));
          }
        case 'br' when child['type'] == 'column':
          break;
        case 'br' || 'cr':
          add('\n');
        case 'noBreakHyphen':
          add('\u2011');
        case 'sym':
          final code = int.tryParse(child['char'] ?? '', radix: 16);
          if (code != null) {
            final symbol = isSymbolFont(child['font']);
            add(plainSymbols(String.fromCharCode(code), symbolFont: symbol));
          }
        case 'lastRenderedPageBreak':
          document.savedBreaks = true;
          found.add(const DocxPageBreak(saved: true));
        case 'fldChar':
          _fieldMark(child['fldCharType'], found, run);
          run = _format(own, context);
        case 'instrText' when _fields.isNotEmpty && !_fields.last.showing:
          _fields.last.code.write(child.text);
        case 'footnoteReference' || 'endnoteReference' when !_hidden:
          final atEnd = child.name == 'endnoteReference';
          final custom = pptxOn(child['customMarkFollows']);
          final note = document.note(
            child['id'] ?? '',
            atEnd: atEnd,
            custom: custom ?? false ? '' : null,
          );
          final mark = run.withText(note.label);
          found.add(atEnd ? DocxText(mark) : DocxNoteMark(mark, note.index));
        case 'footnoteRef' || 'endnoteRef':
          add(context.around.note ?? '');
        case 'pgNum' when !_hidden:
          found.add(DocxPageNumber(run, total: false));
        case 'ruby':
          for (final base
              in child.child('rubyBase')?.all('r') ?? const <XmlNode>[]) {
            _run(base, found, context);
          }
        case 'drawing' when !_hidden && !vanished:
          for (final holder in child.children) {
            final drawing = _drawing(holder, run, context.around);
            if (drawing != null) {
              found.add(drawing);
            }
          }
        case 'pict' || 'object' when !_hidden && !vanished:
          found.addAll(_DocxVml(this, run, context.around).read(child));
      }
    }
  }

  PptxRun _withoutFont(PptxRun run) => PptxRun(
    text: '',
    fontSize: run.fontSize,
    bold: run.bold,
    italic: run.italic,
    underline: run.underline,
    strike: run.strike,
    color: run.color,
    highlight: run.highlight,
    letterSpacing: run.letterSpacing,
    raised: run.raised,
    capitals: run.capitals,
    link: run.link,
    slideLink: run.slideLink,
  );

  static final RegExp _breaks = RegExp(r'[\r\n\t]');

  /// The text of [node]. Spaces around it count only when it says so.
  String _text(XmlNode node) {
    final text = node['space'] == 'preserve' ? node.text : node.text.trim();
    return text.replaceAll(_breaks, ' ');
  }

  DocxDrawing? _drawing(XmlNode holder, PptxRun run, _Around around) {
    final graphic = holder.child('graphic');
    final data = graphic?.child('graphicData');
    final content = data?.children.firstOrNull;
    final extent = holder.child('extent');
    final size = Size(pptxPixels(extent?['cx']), pptxPixels(extent?['cy']));
    if (graphic == null || content == null || size.longestSide <= 0) {
      return null;
    }
    final node = _graphicParts.contains(content.name)
        ? content
        : (XmlNode('graphicFrame')..children.add(graphic));
    final text = StringBuffer();
    final link = _link(holder.child('docPr')?.child('hlinkClick')?['id'], null);
    final shapes = [
      for (final (shape, source) in document.drawings.readAll(
        part,
        node,
        size,
        text,
      ))
        _shape(shape, source, around, link?.uri),
    ];
    return DocxDrawing(
      size: size,
      shapes: shapes,
      text: text.toString().trimRight(),
      run: run,
      float: holder.name == 'anchor' ? _float(holder) : null,
    );
  }

  static const Set<String> _graphicParts = {'pic', 'wsp', 'wgp', 'wpc'};

  DocxShape _shape(PptxShape shape, XmlNode source, _Around around, Uri? link) {
    final content = source.at(['txbx', 'txbxContent']);
    final box = source.child('bodyPr');
    final layout = pptxTextBox([?box], const []);
    return DocxShape(
      shape.placed(shape.rect, link: link),
      blocks: content == null ? const [] : boxed(content, around),
      insets: layout.insets,
      verticalAlign: layout.verticalAlign,
      quarterTurns: layout.quarterTurns,
    );
  }

  /// The contents of a text box.
  List<DocxBlock> boxed(XmlNode content, _Around around) =>
      around.depth >= _deepestNesting
      ? const []
      : _StoryReader(
          document,
          part,
        ).blocks(content, _Around(depth: around.depth + 1, note: around.note));

  DocxFloat _float(XmlNode holder) {
    DocxPlace place(String name, Map<String, DocxOrigin> origins) {
      final node = holder.child(name);
      final align = node?.child('align')?.text.trim();
      return (
        origin: origins[node?['relativeFrom']] ?? DocxOrigin.margin,
        offset: pptxPixels(node?.descendants('posOffset').firstOrNull?.text),
        align: switch (align) {
          null => null,
          'center' => 0,
          'right' || 'bottom' || 'outside' => 1,
          _ => -1,
        },
      );
    }

    return DocxFloat(
      x: place('positionH', const {
        'page': DocxOrigin.page,
        'leftMargin': DocxOrigin.page,
        'column': DocxOrigin.paragraph,
        'character': DocxOrigin.paragraph,
      }),
      y: place('positionV', const {
        'page': DocxOrigin.page,
        'topMargin': DocxOrigin.page,
        'paragraph': DocxOrigin.paragraph,
        'line': DocxOrigin.paragraph,
      }),
      behind: pptxOn(holder['behindDoc']) ?? false,
      clears: _wraps.any((name) => holder.child(name) != null),
      gap: pptxPixels(holder['distB']),
    );
  }

  /// Text does not flow around drawings yet, so it goes on below them.
  static const Set<String> _wraps = {
    'wrapTopAndBottom',
    'wrapSquare',
    'wrapTight',
    'wrapThrough',
  };

  DocxTable? _table(XmlNode node, _Around around) {
    final own = node.child('tblPr');
    final rows = [
      for (final row in _flatten(node))
        if (row.name == 'tr' && row.at(['trPr', 'del']) == null) row,
    ];
    if (rows.isEmpty) {
      return null;
    }
    final look = DocxTableLook(_styles, own, rows.length);
    final properties = DocxProperties(look.properties);
    final grid = [
      for (final column
          in node.child('tblGrid')?.all('gridCol') ?? const <XmlNode>[])
        docxTwips(column['w']) ?? 0.0,
    ];
    final placed = _place(rows, grid);
    final columns = placed.columns;
    final mirrored = properties.flag('bidiVisual');
    final cells = [
      for (var r = 0; r < rows.length; r++)
        _row(
          rows[r],
          r,
          rows.length,
          placed.cells[r],
          columns.length,
          look,
          properties,
          around,
          mirrored: mirrored,
        ),
    ];
    final width = properties.node('tblW');
    final share =
        (double.tryParse((width?['w'] ?? '').replaceFirst('%', '')) ?? 0);
    final indent = docxTwips(properties.attribute('tblInd', ['w'])) ?? 0;
    final margin = document.modern || around.depth > 0
        ? 0.0
        : _margins(properties, null).left;
    final position = own?.child('tblpPr')?['tblpXSpec'];
    return DocxTable(
      columns: mirrored ? columns.reversed.toList() : columns,
      rows: cells,
      indent: indent - margin,
      share: width?['type'] != 'pct' || share <= 0
          ? null
          : (width?['w'] ?? '').endsWith('%')
          ? share / 100
          : share / _fullWidth,
      align: switch (position ?? properties.attribute('jc', ['val'])) {
        'center' => TextAlign.center,
        'right' || 'end' => TextAlign.right,
        _ => TextAlign.left,
      },
    );
  }

  /// Where the cells of [rows] go, and the widths of the columns: those of
  /// the cells where the file states them, which Word prefers, or [grid].
  ({
    List<List<({XmlNode node, int column, int span})>> cells,
    List<double> columns,
  })
  _place(List<XmlNode> rows, List<double> grid) {
    final cells = <List<({XmlNode node, int column, int span})>>[];
    final widths = <int, double>{};
    var count = grid.length;
    for (final row in rows) {
      var column =
          int.tryParse(row.child('trPr')?.value('gridBefore') ?? '') ?? 0;
      final placed = <({XmlNode node, int column, int span})>[];
      for (final cell in _flatten(row)) {
        if (cell.name != 'tc') {
          continue;
        }
        final own = cell.child('tcPr');
        final span = math.max(
          1,
          int.tryParse(own?.value('gridSpan') ?? '') ?? 1,
        );
        final width = own?.child('tcW');
        final stated = docxTwips(width?['w']) ?? 0;
        if (span == 1 &&
            stated > 0 &&
            const {null, 'dxa'}.contains(width?['type'])) {
          widths.putIfAbsent(column, () => stated);
        }
        placed.add((node: cell, column: column, span: span));
        column += span;
      }
      count = math.max(count, column);
      cells.add(placed);
    }
    return (
      cells: cells,
      columns: [
        for (var i = 0; i < count; i++)
          widths[i] ?? (i < grid.length ? grid[i] : 0),
      ],
    );
  }

  PptxInsets _margins(DocxProperties table, XmlNode? cell) {
    final defaults = table.node('tblCellMar');
    double side(List<String> names, double fallback) {
      for (final source in [cell?.child('tcMar'), defaults]) {
        for (final name in names) {
          final value = docxTwips(source?.child(name)?['w']);
          if (value != null) {
            return value;
          }
        }
      }
      return fallback;
    }

    return PptxInsets(
      side(const ['left', 'start'], _defaultCellMargin),
      side(const ['top'], 0),
      side(const ['right', 'end'], _defaultCellMargin),
      side(const ['bottom'], 0),
    );
  }

  DocxRow _row(
    XmlNode node,
    int index,
    int rowCount,
    List<({XmlNode node, int column, int span})> placed,
    int columnCount,
    DocxTableLook look,
    DocxProperties table,
    _Around around, {
    required bool mirrored,
  }) {
    final own = node.child('trPr');
    final height = own?.child('trHeight');
    final cells = <DocxCell>[];
    for (final (node: cell, :column, :span) in placed) {
      final properties = cell.child('tcPr');
      final last = column + span >= columnCount;
      final parts = look.parts(index, column, last: last);
      final fill = DocxProperties([
        ?properties,
        for (final part in parts) ?part.child('tcPr'),
      ]);
      // An empty shading says that the cell has no color.
      final color = docxShade(fill.node('shd'));
      final merge = properties?.child('vMerge');
      PptxLine? line(String side, {required bool edge}) =>
          look.line(side, properties, parts, edge: edge);
      final start = line('left', edge: column == 0);
      final end = line('right', edge: last);
      cells.add(
        DocxCell(
          blocks: merge != null && merge['val'] != 'restart'
              ? const []
              : blocks(
                  cell,
                  _Around(
                    paragraph: [for (final part in parts) ?part.child('pPr')],
                    run: [for (final part in parts) ?part.child('rPr')],
                    fill: color ?? around.fill,
                    depth: around.depth + 1,
                    note: around.note,
                  ),
                ),
          column: mirrored ? columnCount - column - span : column,
          span: span,
          merge: merge == null
              ? DocxMerge.none
              : merge['val'] == 'restart'
              ? DocxMerge.start
              : DocxMerge.covered,
          fill: color,
          borders: [
            mirrored ? end : start,
            line('top', edge: index == 0),
            mirrored ? start : end,
            line('bottom', edge: index == rowCount - 1),
          ],
          margins: _margins(table, properties),
          verticalAlign: switch (fill.attribute('vAlign', ['val'])) {
            'center' => 0,
            'bottom' => 1,
            _ => -1,
          },
          quarterTurns: switch (properties?.value('textDirection')) {
            'btLr' => 3,
            'tbRl' || 'tbRlV' => 1,
            _ => 0,
          },
        ),
      );
    }
    return DocxRow(
      cells: cells,
      height: docxTwips(height?['val']) ?? 0,
      exact: height?['hRule'] == 'exact',
      header: docxFlag(own?.child('tblHeader')) ?? false,
      whole: docxFlag(own?.child('cantSplit')) ?? false,
    );
  }
}

/// What the runs of a paragraph take from around them.
typedef _RunContext = ({
  List<XmlNode> runs,
  Color? fill,
  ({Uri? uri, int? bookmark})? link,
  _Around around,
});

/// Reads the older drawings of Word: pictures, lines, text boxes and
/// watermarks.
final class _DocxVml {
  _DocxVml(this.story, this.run, this.around);

  final _StoryReader story;
  final PptxRun run;
  final _Around around;

  static const Set<String> _shapes = {
    'shape',
    'rect',
    'roundrect',
    'oval',
    'line',
  };

  Iterable<DocxDrawing> read(XmlNode node) sync* {
    for (final child in node.children) {
      if (_shapes.contains(child.name)) {
        final drawing = _shape(child);
        if (drawing != null) {
          yield drawing;
        }
      } else if (child.name == 'group') {
        yield* read(child);
      }
    }
  }

  DocxDrawing? _shape(XmlNode node) {
    final style = {
      for (final part in (node['style'] ?? '').split(';'))
        if (part.indexOf(':') case final int at when at > 0)
          part.substring(0, at).trim().toLowerCase(): part
              .substring(at + 1)
              .trim(),
    };
    final rule = pptxOn(node['hr'] == 't' ? '1' : node['hr']) ?? false;
    final size = Size(
      _length(style['width']) ?? 0,
      _length(style['height']) ?? 0,
    );
    final float = style['position'] == 'absolute' ? _float(style) : null;
    if (rule) {
      return _drawing(
        Size(_ruleWidth, math.max(1, size.height)),
        PptxFill([_color(node['fillcolor']) ?? const Color(0xFFA0A0A0)]),
        null,
      );
    }
    if (size.isEmpty) {
      return null;
    }
    final picture = node.child('imagedata');
    final words = node.child('textpath')?['string'];
    final box = node.child('textbox')?.child('txbxContent');
    if (words != null && words.isNotEmpty) {
      return _watermark(node, words, size, style, float);
    }
    final target = picture == null
        ? null
        : story.document.package.relations(story.part)[picture['id']];
    final image = target == null || target.external
        ? null
        : zipPart(story.document.package.files, target.target);
    if (picture != null && image == null) {
      return null;
    }
    final filled = node['filled'] != 'f' && picture == null;
    final stroked = node['stroked'] != 'f' && picture == null;
    return _drawing(
      size,
      filled
          ? PptxFill([_color(node['fillcolor']) ?? const Color(0xFFFFFFFF)])
          : null,
      stroked
          ? PptxLine(
              color: _color(node['strokecolor']) ?? const Color(0xFF000000),
              width: _length(node['strokeweight']) ?? 1,
            )
          : null,
      image: image,
      geometry: switch (node.name) {
        'roundrect' => 'roundRect',
        'oval' => 'ellipse',
        _ => 'rect',
      },
      blocks: box == null ? const [] : story.boxed(box, around),
      float: float,
    );
  }

  /// The width of a horizontal rule, which is cut to that of the text.
  static const double _ruleWidth = 10000;

  DocxDrawing _drawing(
    Size size,
    PptxFill? fill,
    PptxLine? line, {
    Uint8List? image,
    String geometry = 'rect',
    List<DocxBlock> blocks = const [],
    DocxFloat? float,
    double rotation = 0,
    PptxInsets insets = pptxTextInsets,
    double verticalAlign = -1,
  }) => DocxDrawing(
    size: size,
    run: run,
    float: float,
    shapes: [
      DocxShape(
        PptxShape(
          rect: Offset.zero & size,
          text: '',
          start: 0,
          end: 0,
          geometry: geometry,
          fillStyle: fill,
          line: line,
          imageBytes: image,
          rotation: rotation,
        ),
        blocks: blocks,
        insets: insets,
        verticalAlign: verticalAlign,
      ),
    ],
  );

  DocxDrawing _watermark(
    XmlNode node,
    String words,
    Size size,
    Map<String, String> style,
    DocxFloat? float,
  ) {
    final opacity = (node.child('fill')?['opacity'] ?? '1').replaceFirst(
      'f',
      '',
    );
    final share = double.tryParse(opacity) ?? 1;
    final color = _color(node['fillcolor']) ?? const Color(0xFFC0C0C0);
    final fontSize = math.min(
      size.height / 1.2,
      size.width / (words.length * _watermarkLetter),
    );
    return _drawing(
      size,
      null,
      null,
      float: float ?? _float(style),
      rotation: (double.tryParse(style['rotation'] ?? '') ?? 0) * math.pi / 180,
      insets: const PptxInsets(0, 0, 0, 0),
      verticalAlign: 0,
      blocks: [
        DocxParagraph(
          inlines: [
            DocxText(
              PptxRun(
                text: words,
                fontSize: fontSize,
                color: color.withValues(
                  alpha: (share > 1 ? share / 65536 : share).clamp(0, 1),
                ),
              ),
            ),
          ],
          mark: PptxRun(text: '', fontSize: fontSize),
          format: const DocxFormat(align: TextAlign.center),
        ),
      ],
    );
  }

  DocxFloat _float(Map<String, String> style) {
    DocxPlace place(String axis, String margin, String? origin) => (
      origin: switch (origin) {
        'page' => DocxOrigin.page,
        'margin' => DocxOrigin.margin,
        _ => DocxOrigin.paragraph,
      },
      offset: _length(style[margin]) ?? 0,
      align: switch (style['mso-position-$axis']) {
        'center' => 0,
        'right' || 'bottom' || 'outside' => 1,
        'left' || 'top' || 'inside' => -1,
        _ => null,
      },
    );
    return DocxFloat(
      x: place(
        'horizontal',
        'margin-left',
        style['mso-position-horizontal-relative'],
      ),
      y: place(
        'vertical',
        'margin-top',
        style['mso-position-vertical-relative'],
      ),
      behind: (style['z-index'] ?? '').startsWith('-'),
    );
  }

  static final RegExp _number = RegExp(r'^(-?[\d.]+)\s*([a-z]*)$');

  /// A length such as `12pt` or `1in` in pixels; a bare number is in points.
  static double? _length(String? value) {
    final match = _number.firstMatch(value ?? '');
    final number = double.tryParse(match?[1] ?? '');
    return number == null
        ? null
        : number *
              switch (match![2]) {
                'in' => 96,
                'cm' => 96 / 2.54,
                'mm' => 96 / 25.4,
                'px' => 1,
                _ => 4 / 3,
              };
  }

  /// A color such as `#c00000` or `silver`, which may be followed by the
  /// theme color it came from.
  static Color? _color(String? value) {
    final name = (value ?? '').split(' ').first.toLowerCase();
    if (!name.startsWith('#')) {
      return _names[name];
    }
    final digits = name.substring(1);
    return hexColor(
      digits.length == 3
          ? digits.split('').map((digit) => digit * 2).join()
          : digits,
    );
  }

  static const Map<String, Color> _names = {
    'black': Color(0xFF000000),
    'white': Color(0xFFFFFFFF),
    'silver': Color(0xFFC0C0C0),
    'gray': Color(0xFF808080),
    'red': Color(0xFFFF0000),
    'blue': Color(0xFF0000FF),
    'green': Color(0xFF008000),
    'yellow': Color(0xFFFFFF00),
  };
}
