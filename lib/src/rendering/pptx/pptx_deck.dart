import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui';

import '../../models/document_exception.dart';
import '../../widgets/document_links.dart';
import '../office/office_format.dart';
import '../ooxml/xml_events.dart';
import '../ooxml/zip_package.dart';

/// English Metric Units in one CSS pixel at 96 dots per inch.
const double pptxEmusPerPixel = 9525;

/// The most slides a presentation may contain.
const int pptxMaxSlides = 500;

/// The default slide size, 13.333 by 7.5 inches, in pixels.
const Size pptxDefaultSlideSize = Size(1280, 720);

/// The default space between a shape's edge and its text, 0.1 by 0.05
/// inches, in pixels.
const Size pptxTextInset = Size(9.6, 4.8);

/// The font size, in pixels, of text that sets none (18 points).
const double pptxDefaultFontSize = 24;

/// The text color of a presentation that defines no theme.
const Color pptxDefaultTextColor = Color(0xFF222222);

/// One drawn object on a slide.
class PptxShape {
  /// Creates a shape. [text] occupies [start, end) in the slide text.
  const PptxShape({
    required this.rect,
    required this.text,
    required this.start,
    required this.end,
    this.fill,
    this.fontSize = pptxDefaultFontSize,
    this.bold = false,
    this.color = pptxDefaultTextColor,
    this.textAlign = TextAlign.left,
    this.verticalAlign = -1,
    this.imageBytes,
    this.link,
    this.slideLink,
  });

  /// The shape bounds in slide pixels, before the view scales it.
  final Rect rect;

  /// The shape's text.
  final String text;

  /// The start of [text] in [PptxSlide.text]. Equal to [end] for shapes
  /// from the slide's layout or master, which are drawn but not searched.
  final int start;

  /// The end of [text] in [PptxSlide.text], exclusive.
  final int end;

  /// A solid fill, or null for none.
  final Color? fill;

  /// The font size in pixels.
  final double fontSize;

  /// Whether the text is bold.
  final bool bold;

  /// The text color.
  final Color color;

  /// How the text lines up across the shape.
  final TextAlign textAlign;

  /// Where the text sits down the shape: -1 at the top, 0 in the middle
  /// and 1 at the bottom.
  final double verticalAlign;

  /// A picture's bytes, when the shape is a picture.
  final Uint8List? imageBytes;

  /// An external link.
  final Uri? link;

  /// The zero-based slide a link inside the presentation points at.
  final int? slideLink;
}

/// One slide, which the viewer treats as a page.
class PptxSlide {
  /// Creates a slide.
  const PptxSlide({
    required this.shapes,
    required this.text,
    this.background = const Color(0xFFFFFFFF),
    this.backgroundImage,
  });

  /// The shapes in painting order, those of the master and layout first.
  final List<PptxShape> shapes;

  /// The slide text, with a newline between shapes.
  final String text;

  /// The slide background color.
  final Color background;

  /// A picture stretched over the whole slide, drawn over [background].
  final Uint8List? backgroundImage;
}

/// A presentation parsed from a PPTX package.
class PptxDeck {
  /// Creates a deck.
  const PptxDeck({required this.size, required this.slides});

  /// The slide size in pixels.
  final Size size;

  /// The slides, in presentation order.
  final List<PptxSlide> slides;

  /// Parses [bytes]. Charts, SmartArt and animations are not drawn. Text in
  /// ordinary shapes, solid fills, pictures and links are. Placeholders
  /// take their position and text style from the slide layout and master,
  /// and theme colors are resolved.
  static PptxDeck parse(Uint8List bytes) {
    requireOfficeZip(bytes, 'PowerPoint presentation');
    final listing = listZip(bytes);
    if (listing == null ||
        !listing.names.any(
          (name) => name.toLowerCase() == 'ppt/presentation.xml',
        )) {
      throw _invalid;
    }
    if (listing.tooLarge) {
      throw _tooLarge;
    }
    final parts = readZipParts(bytes, 'PowerPoint presentation');
    final presentation = _text(parts, 'ppt/presentation.xml');
    if (presentation == null) {
      throw _invalid;
    }
    final rels = relationshipTargets(
      _text(parts, 'ppt/_rels/presentation.xml.rels'),
    );
    final size = _slideSize(presentation);
    final slideParts = <String>[];
    for (final event in parseXml(presentation)) {
      if (event is XmlStart && event.name == 'sldId') {
        final target = rels[event.attributes['id']];
        if (target == null || target.contains('://')) {
          continue;
        }
        slideParts.add(resolveZipTarget('ppt/presentation.xml', target));
      }
    }
    if (slideParts.isEmpty) {
      throw _invalid;
    }
    if (slideParts.length > pptxMaxSlides) {
      throw const DocumentException(
        DocumentErrorCode.tooLarge,
        'The presentation has too many slides.',
      );
    }
    final templates = _Templates(parts);
    final slides = [
      for (final part in slideParts)
        _slide(parts, part, size, slideParts, templates),
    ];
    return PptxDeck(size: size, slides: slides);
  }
}

PptxSlide _slide(
  Map<String, Uint8List> parts,
  String part,
  Size size,
  List<String> slideParts,
  _Templates templates,
) {
  final xml = _text(parts, part);
  if (xml == null) {
    throw _invalid;
  }
  final rels = relationshipTargets(_text(parts, _relsPart(part)));
  final layoutPart = _related(part, rels, 'slideLayout');
  final layout = layoutPart == null ? null : templates.tree(layoutPart);
  final masterPart = layout?.masterPart;
  final master = masterPart == null ? null : templates.tree(masterPart);
  final palette = masterPart == null
      ? const <String, Color>{}
      : templates.palette(masterPart);
  final slide = _parseTree(parts, part, xml, rels, palette);
  final defaultColor = palette['tx1'] ?? pptxDefaultTextColor;

  final built = <PptxShape>[];
  final slideText = StringBuffer();

  void add(_RawShape raw, {required bool searchable}) {
    final value = raw.text.toString().trimRight();
    final layoutMatch = raw.placeholder && layout != null
        ? layout.placeholder(raw.phType, raw.phIdx)
        : null;
    final type = raw.phType ?? layoutMatch?.phType;
    final masterMatch = raw.placeholder && master != null
        ? master.placeholder(type, null)
        : null;
    final style = raw.placeholder ? master?.styles[_category(type)] : null;
    final inherited = [?layoutMatch, ?masterMatch];
    final fill = raw.fill ?? _first(inherited, (shape) => shape.fill);
    if (value.isEmpty && fill == null && raw.imageBytes == null) {
      return;
    }
    final placed = [
      raw,
      ...inherited,
    ].where((shape) => shape.placed && shape.width > 0 && shape.height > 0);
    final rect = placed.isEmpty
        ? Offset.zero & size
        : Rect.fromLTWH(
            placed.first.x,
            placed.first.y,
            placed.first.width,
            placed.first.height,
          );
    final text = [
      raw.runs,
      raw.list,
      for (final shape in inherited) shape.list,
      ?style,
    ];
    final start = slideText.length;
    if (searchable) {
      slideText.write(value);
    }
    final end = slideText.length;
    if (searchable && slideText.isNotEmpty) {
      slideText.writeln();
    }
    final target = searchable ? raw.linkTarget : null;
    built.add(
      PptxShape(
        rect: rect,
        text: value,
        start: start,
        end: end,
        fill: fill,
        fontSize: _first(text, (props) => props.size) ?? pptxDefaultFontSize,
        bold: _first(text, (props) => props.bold) ?? false,
        color: _first(text, (props) => props.color) ?? defaultColor,
        textAlign: _first(text, (props) => props.align) ?? TextAlign.left,
        verticalAlign:
            raw.anchor ?? _first(inherited, (shape) => shape.anchor) ?? -1,
        imageBytes: raw.imageBytes,
        link: _external(target),
        slideLink: _slideIndex(target, part, slideParts),
      ),
    );
  }

  final showLayout = slide.showMasterShapes;
  final showMaster = showLayout && (layout?.showMasterShapes ?? true);
  for (final (tree, shown) in [(master, showMaster), (layout, showLayout)]) {
    if (tree == null || !shown) {
      continue;
    }
    for (final raw in tree.shapes) {
      if (!raw.placeholder) {
        add(raw, searchable: false);
      }
    }
  }
  for (final raw in slide.shapes) {
    add(raw, searchable: true);
  }

  final backdrop = [slide, ?layout, ?master].firstWhere(
    (tree) => tree.background != null || tree.backgroundImage != null,
    orElse: () => slide,
  );
  return PptxSlide(
    shapes: built,
    text: slideText.toString(),
    background:
        backdrop.background ?? palette['bg1'] ?? const Color(0xFFFFFFFF),
    backgroundImage: backdrop.backgroundImage,
  );
}

/// Reads the shapes, background and text styles of a slide, layout or
/// master part.
_Tree _parseTree(
  Map<String, Uint8List> parts,
  String part,
  String xml,
  Map<String, String> rels,
  Map<String, Color> palette,
) {
  final tree = _Tree();
  // Open elements, innermost last. Empty elements are never pushed.
  final path = <String>[];
  final groups = <_Group>[_Group.root()];
  _RawShape? shape;
  String? embedId;
  String? linkId;
  String? backgroundId;

  String parent([int depth = 1]) =>
      path.length >= depth ? path[path.length - depth] : '';

  /// The master text style being read, if any.
  _TextProps? style() {
    for (final MapEntry(:key, :value) in _styleNames.entries) {
      if (path.contains(key)) {
        return tree.styles.putIfAbsent(value, _TextProps.new);
      }
    }
    return null;
  }

  void color(Color value) {
    final owner = parent(2);
    final current = shape;
    if (current != null) {
      switch (owner) {
        case 'rPr' || 'endParaRPr':
          current.runs.color = value;
        case 'defRPr' when parent(3) == 'lvl1pPr':
          current.list.color = value;
        case 'spPr':
          current.fill = value;
      }
      return;
    }
    if (owner == 'bgPr' || parent() == 'bgRef') {
      tree.background = value;
    } else if (owner == 'defRPr' && parent(3) == 'lvl1pPr') {
      style()?.color = value;
    }
  }

  for (final event in parseXml(xml)) {
    switch (event) {
      case XmlStart(:final name, :final attributes, :final closed):
        final current = shape;
        switch (name) {
          case 'sld' || 'sldLayout':
            tree.showMasterShapes = attributes['showMasterSp'] != '0';
          case 'grpSp':
            groups.add(_Group(groups.last));
          case 'sp' || 'pic':
            shape = _RawShape();
            embedId = null;
            linkId = null;
          case 'ph' when current != null:
            current
              ..placeholder = true
              ..phType = attributes['type']
              ..phIdx = attributes['idx'];
          case 'off' || 'ext' || 'chOff' || 'chExt' when parent() == 'xfrm':
            final x = _emu(attributes[name.endsWith('ff') ? 'x' : 'cx']);
            final y = _emu(attributes[name.endsWith('ff') ? 'y' : 'cy']);
            final owner = parent(2);
            if (owner == 'grpSpPr' && current == null) {
              groups.last.set(name, x, y);
            } else if (owner == 'spPr' && current != null) {
              current.set(name, x, y);
            }
          case 'srgbClr' || 'schemeClr' || 'sysClr'
              when parent() == 'solidFill' || parent() == 'bgRef':
            final value = switch (name) {
              'srgbClr' => _color(attributes['val']),
              'sysClr' => _color(attributes['lastClr']),
              _ => palette[attributes['val']],
            };
            if (value != null) {
              color(value);
            }
          case 'bodyPr' when current != null:
            current.anchor = _anchor(attributes['anchor']);
          case 'pPr' when current != null:
            current.runs.align ??= _align(attributes['algn']);
          case 'lvl1pPr':
            final align = _align(attributes['algn']);
            final target = current?.list ?? style();
            if (align != null && target != null) {
              target.align = align;
            }
          case 'rPr' || 'endParaRPr' when current != null:
            current.runs.read(attributes);
          case 'defRPr' when parent() == 'lvl1pPr':
            (current?.list ?? style())?.read(attributes);
          case 'br' when current != null:
            current.text.writeln();
          case 'hlinkClick' when current != null:
            linkId = attributes['id'];
          case 'blip' when current != null:
            embedId = attributes['embed'];
          case 'blip' when path.contains('bgPr'):
            backgroundId = attributes['embed'];
          case 'p' when closed && current != null:
            _break(current.text);
        }
        if (!closed) {
          path.add(name);
        }
      case XmlEnd(:final name):
        final open = path.lastIndexOf(name);
        if (open >= 0) {
          path.removeRange(open, path.length);
        }
        switch (name) {
          case 'grpSp':
            if (groups.length > 1) {
              groups.removeLast();
            }
          case 'grpSpPr' when shape == null:
            groups.last.resolve();
          case 'sp' || 'pic':
            final finished = shape;
            shape = null;
            if (finished != null) {
              finished
                ..place(groups.last)
                ..imageBytes = embedId == null
                    ? null
                    : _image(parts, part, rels[embedId])
                ..linkTarget = linkId == null ? null : rels[linkId];
              tree.shapes.add(finished);
            }
          case 'p' when shape != null:
            _break(shape.text);
        }
      case XmlText(:final text):
        if (shape != null && parent() == 't') {
          shape.text.write(text);
        }
    }
  }
  if (backgroundId != null) {
    tree.backgroundImage = _image(parts, part, rels[backgroundId]);
  }
  tree.masterPart = _related(part, rels, 'slideMaster');
  return tree;
}

/// Parses each layout and master once, however many slides use it.
final class _Templates {
  _Templates(this.parts);

  final Map<String, Uint8List> parts;
  final Map<String, _Tree?> _trees = {};
  final Map<String, Map<String, Color>> _palettes = {};

  _Tree? tree(String part) {
    if (_trees.containsKey(part)) {
      return _trees[part];
    }
    final xml = _text(parts, part);
    final rels = relationshipTargets(_text(parts, _relsPart(part)));
    // A layout's colors come from its master's theme.
    final masterPart = part.contains('slideMaster')
        ? part
        : _related(part, rels, 'slideMaster');
    final result = xml == null
        ? null
        : _parseTree(
            parts,
            part,
            xml,
            rels,
            masterPart == null ? const {} : palette(masterPart),
          );
    _trees[part] = result;
    return result;
  }

  /// The theme colors of [masterPart], under both their theme names and
  /// the names the master maps them to (`bg1`, `tx1`, `bg2`, `tx2`).
  Map<String, Color> palette(String masterPart) =>
      _palettes.putIfAbsent(masterPart, () {
        final colors = <String, Color>{};
        final xml = _text(parts, masterPart);
        if (xml == null) {
          return colors;
        }
        final rels = relationshipTargets(_text(parts, _relsPart(masterPart)));
        final themePart = _related(masterPart, rels, 'theme');
        final theme = themePart == null ? null : _text(parts, themePart);
        if (theme != null) {
          _themeColors(theme, colors);
        }
        final aliases = Map.of(_defaultColorMap);
        for (final event in parseXml(xml)) {
          if (event is XmlStart && event.name == 'clrMap') {
            aliases.addAll(event.attributes);
            break;
          }
        }
        for (final MapEntry(:key, :value) in aliases.entries) {
          final mapped = colors[value];
          if (mapped != null && !_themeSlots.contains(key)) {
            colors[key] = mapped;
          }
        }
        return colors;
      });
}

/// Adds the first color scheme in [theme] to [colors].
void _themeColors(String theme, Map<String, Color> colors) {
  final path = <String>[];
  for (final event in parseXml(theme)) {
    switch (event) {
      case XmlStart(:final name, :final attributes, :final closed):
        final slot = path.isEmpty ? '' : path.last;
        if (_themeSlots.contains(slot) && path.contains('clrScheme')) {
          final value = _color(
            attributes[name == 'sysClr' ? 'lastClr' : 'val'],
          );
          if (value != null) {
            colors.putIfAbsent(slot, () => value);
          }
        }
        if (!closed) {
          path.add(name);
        }
      case XmlEnd(:final name):
        final open = path.lastIndexOf(name);
        if (open >= 0) {
          path.removeRange(open, path.length);
        }
      case XmlText():
        break;
    }
  }
}

/// The shapes and styles of one slide, layout or master.
final class _Tree {
  final List<_RawShape> shapes = [];
  Color? background;
  Uint8List? backgroundImage;
  bool showMasterShapes = true;
  String? masterPart;

  /// The master's default text styles, keyed by [_category].
  final Map<String, _TextProps> styles = {};

  /// The placeholder a slide placeholder of [type] and [idx] inherits
  /// from: the same index first, then the same type, then the same kind.
  _RawShape? placeholder(String? type, String? idx) {
    final candidates = shapes.where((shape) => shape.placeholder).toList();
    if (idx != null) {
      for (final shape in candidates) {
        if (shape.phIdx == idx) {
          return shape;
        }
      }
    }
    final wanted = type ?? 'obj';
    for (final shape in candidates) {
      if ((shape.phType ?? 'obj') == wanted) {
        return shape;
      }
    }
    final kind = _category(type);
    for (final shape in candidates) {
      if (_category(shape.phType) == kind) {
        return shape;
      }
    }
    return null;
  }
}

/// Text properties that may each be unset, so that a later source can
/// supply them.
final class _TextProps {
  double? size;
  bool? bold;
  Color? color;
  TextAlign? align;

  void read(Map<String, String> attributes) {
    final hundredths = double.tryParse(attributes['sz'] ?? '');
    if (hundredths != null && hundredths > 0) {
      size = hundredths / _hundredthsPerPixel;
    }
    switch (attributes['b']) {
      case '1' || 'true':
        bold = true;
      case '0' || 'false':
        bold ??= false;
    }
  }
}

/// Font sizes are in hundredths of a point; a point is 4/3 pixels.
const double _hundredthsPerPixel = 75;

/// The master's text style elements and the placeholders they apply to.
const Map<String, String> _styleNames = {
  'titleStyle': 'title',
  'bodyStyle': 'body',
  'otherStyle': 'other',
};

const Set<String> _themeSlots = {
  'dk1',
  'lt1',
  'dk2',
  'lt2',
  'accent1',
  'accent2',
  'accent3',
  'accent4',
  'accent5',
  'accent6',
  'hlink',
  'folHlink',
};

const Map<String, String> _defaultColorMap = {
  'bg1': 'lt1',
  'tx1': 'dk1',
  'bg2': 'lt2',
  'tx2': 'dk2',
};

/// Which master text style a placeholder of [type] uses.
String _category(String? type) => switch (type) {
  'title' || 'ctrTitle' => 'title',
  'dt' || 'ftr' || 'sldNum' || 'hdr' => 'other',
  _ => 'body',
};

T? _first<S, T>(Iterable<S> sources, T? Function(S source) read) {
  for (final source in sources) {
    final value = read(source);
    if (value != null) {
      return value;
    }
  }
  return null;
}

TextAlign? _align(String? value) => switch (value) {
  'l' => TextAlign.left,
  'ctr' => TextAlign.center,
  'r' => TextAlign.right,
  'just' || 'dist' => TextAlign.justify,
  _ => null,
};

double? _anchor(String? value) => switch (value) {
  't' => -1,
  'ctr' => 0,
  'b' => 1,
  _ => null,
};

/// The part a relationship of [part] points at whose target mentions
/// [kind], such as `slideLayout`, `slideMaster` or `theme`.
String? _related(String part, Map<String, String> rels, String kind) {
  for (final target in rels.values) {
    if (!target.contains('://') && target.contains(kind)) {
      return resolveZipTarget(part, target);
    }
  }
  return null;
}

void _break(StringBuffer buffer) {
  if (buffer.isNotEmpty && !buffer.toString().endsWith('\n')) {
    buffer.writeln();
  }
}

Uri? _external(String? target) {
  if (target == null || !target.contains('://')) {
    return null;
  }
  final uri = Uri.tryParse(target);
  if (uri == null || !isOpenableLink(uri)) {
    return null;
  }
  return uri;
}

int? _slideIndex(String? target, String part, List<String> slides) {
  if (target == null || target.contains('://')) {
    return null;
  }
  final resolved = resolveZipTarget(part, target).toLowerCase();
  final index = slides.indexWhere((slide) => slide.toLowerCase() == resolved);
  return index < 0 ? null : index;
}

Uint8List? _image(Map<String, Uint8List> parts, String part, String? target) {
  if (target == null || target.contains('://')) {
    return null;
  }
  return zipPart(parts, resolveZipTarget(part, target));
}

Size _slideSize(String presentation) {
  for (final event in parseXml(presentation)) {
    if (event is XmlStart && event.name == 'sldSz') {
      final width = _emu(event.attributes['cx']);
      final height = _emu(event.attributes['cy']);
      if (width > 0 && height > 0) {
        return Size(width, height);
      }
    }
  }
  return pptxDefaultSlideSize;
}

double _emu(String? value) {
  final emus = double.tryParse(value ?? '');
  if (emus == null) {
    return 0;
  }
  return emus / pptxEmusPerPixel;
}

Color? _color(String? hex) {
  if (hex == null) {
    return null;
  }
  final value = int.tryParse(hex, radix: 16);
  if (value == null || hex.length != 6) {
    return null;
  }
  return Color(0xFF000000 | value);
}

String? _text(Map<String, Uint8List> parts, String name) {
  final bytes = zipPart(parts, name);
  if (bytes == null) {
    return null;
  }
  return utf8.decode(bytes, allowMalformed: true);
}

String _relsPart(String part) {
  final slash = part.lastIndexOf('/');
  final directory = slash < 0 ? '' : part.substring(0, slash + 1);
  final file = slash < 0 ? part : part.substring(slash + 1);
  return '${directory}_rels/$file.rels';
}

/// Maps a group's child coordinates to slide pixels:
/// `slide = offset + scale * child`.
final class _Group {
  _Group(this.parent);

  _Group.root() : parent = null, resolved = true;

  final _Group? parent;
  double scaleX = 1;
  double scaleY = 1;
  double offsetX = 0;
  double offsetY = 0;
  bool resolved = false;
  final Map<String, Offset> _xfrm = {};

  void set(String name, double x, double y) => _xfrm[name] = Offset(x, y);

  /// Combines this group's own transform with its parent's.
  void resolve() {
    final outer = parent;
    if (resolved || outer == null) {
      return;
    }
    resolved = true;
    final off = _xfrm['off'] ?? Offset.zero;
    final ext = _xfrm['ext'];
    final childOff = _xfrm['chOff'] ?? off;
    final childExt = _xfrm['chExt'] ?? ext;
    final sx = ext == null || childExt == null || childExt.dx == 0
        ? 1.0
        : ext.dx / childExt.dx;
    final sy = ext == null || childExt == null || childExt.dy == 0
        ? 1.0
        : ext.dy / childExt.dy;
    // child -> parent: off + (child - childOff) * s
    // parent -> slide: outer.offset + outer.scale * parent
    scaleX = outer.scaleX * sx;
    scaleY = outer.scaleY * sy;
    offsetX = outer.offsetX + outer.scaleX * (off.dx - childOff.dx * sx);
    offsetY = outer.offsetY + outer.scaleY * (off.dy - childOff.dy * sy);
  }
}

final class _RawShape {
  double x = 0;
  double y = 0;
  double width = 0;
  double height = 0;
  bool placed = false;
  Color? fill;
  final StringBuffer text = StringBuffer();

  /// Properties set on the text's own paragraphs and runs.
  final _TextProps runs = _TextProps();

  /// Properties from the shape's first list level, which slide
  /// placeholders inherit.
  final _TextProps list = _TextProps();
  double? anchor;
  bool placeholder = false;
  String? phType;
  String? phIdx;
  String? linkTarget;
  Uint8List? imageBytes;

  void set(String name, double first, double second) {
    switch (name) {
      case 'off':
        x = first;
        y = second;
        placed = true;
      case 'ext':
        width = first;
        height = second;
    }
  }

  /// Moves the shape from [group] coordinates to slide pixels.
  void place(_Group group) {
    group.resolve();
    x = group.offsetX + group.scaleX * x;
    y = group.offsetY + group.scaleY * y;
    width *= group.scaleX;
    height *= group.scaleY;
  }
}

const DocumentException _invalid = DocumentException(
  DocumentErrorCode.invalidFile,
  'The file is not a valid PowerPoint presentation or is damaged.',
);

const DocumentException _tooLarge = DocumentException(
  DocumentErrorCode.tooLarge,
  'The presentation expands beyond the size limit.',
);
