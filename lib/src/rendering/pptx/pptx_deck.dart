import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import '../../models/document_exception.dart';
import '../../models/link_policy.dart';
import '../drawing/chart_data.dart';
import '../drawing/drawing_color.dart';
import '../drawing/shape_geometry.dart';
import '../office/office_format.dart';
import '../ooxml/xml_events.dart';
import '../ooxml/xml_tree.dart';
import '../ooxml/zip_package.dart';
import '../ppt/ppt_package.dart';
import 'pptx_model.dart';
import 'pptx_style.dart';

export 'pptx_model.dart';

/// The most slides a presentation may contain.
const int pptxMaxSlides = 500;

/// The default slide size, 13.333 by 7.5 inches, in pixels.
const Size pptxDefaultSlideSize = Size(1280, 720);

/// The deepest nesting of groups that is drawn.
const int _maxGroupDepth = 32;

/// A presentation parsed from a PPTX package.
class PptxDeck {
  /// Creates a deck.
  const PptxDeck({required this.size, required this.slides});

  /// The slide size in pixels.
  final Size size;

  /// The slides, in presentation order.
  final List<PptxSlide> slides;

  /// Parses [bytes]. Text with its formatting, shapes, pictures, tables,
  /// charts, SmartArt saved with its drawing, and links are read.
  /// Animations, transitions, video and sound are not. Placeholders take
  /// their position and text style from the slide layout and master, and
  /// theme colors are resolved.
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
    return _read(readZipParts(bytes, 'PowerPoint presentation'));
  }

  /// Parses [bytes], a presentation of PowerPoint 97-2003. It is read into
  /// the parts of a PPTX package, which are then read like those of
  /// [parse].
  static PptxDeck parsePpt(Uint8List bytes) =>
      _read(pptParts(bytes, maxSlides: pptxMaxSlides));

  static PptxDeck _read(Map<String, Uint8List> parts) {
    final package = _Package(parts);
    final part = package.part('ppt/presentation.xml');
    if (part == null) {
      throw _invalid;
    }
    final slideParts = <String>[
      for (final id
          in part.root.child('sldIdLst')?.all('sldId') ?? const <XmlNode>[])
        ?part.target(id['id']),
    ];
    if (slideParts.isEmpty) {
      throw _invalid;
    }
    if (slideParts.length > pptxMaxSlides) {
      throw const DocumentException(
        DocumentErrorCode.tooLarge,
        'The presentation has too many slides.',
      );
    }
    final stated = part.root.child('sldSz');
    final size = Size(pptxPixels(stated?['cx']), pptxPixels(stated?['cy']));
    final reader = _DeckReader(
      package,
      slideParts,
      size.isEmpty ? pptxDefaultSlideSize : size,
      PptxTextStyles.read(part.root.child('defaultTextStyle'), const {}),
    );
    return PptxDeck(
      size: reader.size,
      slides: [for (final slide in slideParts) reader.slide(slide)],
    );
  }
}

/// The parts of the file, each parsed once.
final class _Package {
  _Package(this._files);

  final Map<String, Uint8List> _files;
  final Map<String, _Part?> _parts = {};

  Uint8List? bytes(String name) => zipPart(_files, name);

  _Part? part(String name) => _parts.putIfAbsent(name, () {
    final content = bytes(name);
    final root = content == null
        ? null
        : parseXmlTree(utf8.decode(content, allowMalformed: true));
    if (root == null) {
      return null;
    }
    final slash = name.lastIndexOf('/') + 1;
    final rels = bytes(
      '${name.substring(0, slash)}_rels/${name.substring(slash)}.rels',
    );
    return _Part(
      this,
      name,
      root,
      relationshipTargets(
        rels == null ? null : utf8.decode(rels, allowMalformed: true),
      ),
    );
  });
}

/// One XML part with the parts and addresses it refers to.
final class _Part {
  _Part(this.package, this.name, this.root, this.targets);

  final _Package package;
  final String name;
  final XmlNode root;
  final Map<String, String> targets;

  /// The name of the part that relationship [id] points at, or null.
  String? target(String? id) {
    final target = targets[id];
    return target == null || target.contains('://')
        ? null
        : resolveZipTarget(name, target);
  }

  /// The first related part whose target mentions [kind].
  String? related(String kind) {
    for (final target in targets.values) {
      if (!target.contains('://') && target.contains(kind)) {
        return resolveZipTarget(name, target);
      }
    }
    return null;
  }

  Uint8List? image(String? id) {
    final part = target(id);
    return part == null ? null : package.bytes(part);
  }
}

/// Where the children of a group land on the slide.
final class _Frame {
  const _Frame({
    this.scaleX = 1,
    this.scaleY = 1,
    this.offset = Offset.zero,
    this.center = Offset.zero,
    this.rotation = 0,
    this.flipX = false,
    this.flipY = false,
    this.parent,
  });

  final double scaleX;
  final double scaleY;
  final Offset offset;

  /// The middle of the group, which it is turned and mirrored around.
  final Offset center;
  final double rotation;
  final bool flipX;
  final bool flipY;
  final _Frame? parent;

  /// Moves [box] from the group's coordinates to the slide's.
  _Box place(_Box box) {
    var middle = Offset(
      offset.dx + box.rect.center.dx * scaleX,
      offset.dy + box.rect.center.dy * scaleY,
    );
    var turn = box.rotation;
    if (flipX) {
      middle = Offset(2 * center.dx - middle.dx, middle.dy);
      turn = -turn;
    }
    if (flipY) {
      middle = Offset(middle.dx, 2 * center.dy - middle.dy);
      turn = -turn;
    }
    if (rotation != 0) {
      final from = middle - center;
      final (sin, cos) = (math.sin(rotation), math.cos(rotation));
      middle =
          center +
          Offset(from.dx * cos - from.dy * sin, from.dx * sin + from.dy * cos);
    }
    final placed = _Box(
      Rect.fromCenter(
        center: middle,
        width: box.rect.width * scaleX,
        height: box.rect.height * scaleY,
      ),
      rotation: turn + rotation,
      flipX: box.flipX != flipX,
      flipY: box.flipY != flipY,
    );
    return parent?.place(placed) ?? placed;
  }
}

final class _Box {
  const _Box(
    this.rect, {
    this.rotation = 0,
    this.flipX = false,
    this.flipY = false,
  });

  /// Reads an `xfrm` element, or returns null when it states no size.
  static _Box? read(XmlNode? node) {
    final off = node?.child('off');
    final ext = node?.child('ext');
    if (node == null || off == null || ext == null) {
      return null;
    }
    return _Box(
      Rect.fromLTWH(
        pptxPixels(off['x']),
        pptxPixels(off['y']),
        pptxPixels(ext['cx']),
        pptxPixels(ext['cy']),
      ),
      rotation:
          (double.tryParse(node['rot'] ?? '') ?? 0) /
          drawingDegree *
          math.pi /
          180,
      flipX: pptxOn(node['flipH']) ?? false,
      flipY: pptxOn(node['flipV']) ?? false,
    );
  }

  final Rect rect;
  final double rotation;
  final bool flipX;
  final bool flipY;
}

/// A shape as it stands in a slide, layout or master.
final class _RawShape {
  _RawShape(this.node, this.frame);

  final XmlNode node;
  final _Frame frame;

  /// The `ph` element, when the shape is a placeholder.
  late final XmlNode? placeholder = node.children
      .where((child) => child.name.startsWith('nv'))
      .map((child) => child.at(['nvPr', 'ph']))
      .nonNulls
      .firstOrNull;

  /// The `cNvPr` element with the shape's name and link.
  late final XmlNode? properties = node.children
      .where((child) => child.name.startsWith('nv'))
      .map((child) => child.child('cNvPr'))
      .nonNulls
      .firstOrNull;

  XmlNode? get shape => node.child('spPr');
}

/// A slide, layout or master with its shapes listed.
final class _Template {
  _Template(this.part, this.shapes, this.palette, this.styles);

  final _Part part;
  final List<_RawShape> shapes;
  final Map<String, Color> palette;

  /// The text styles of the master.
  final Map<String, PptxTextStyles> styles;

  bool get showsMaster => part.root['showMasterSp'] != '0';

  XmlNode? get background => part.root.at(['cSld', 'bg']);

  /// The placeholder one of [type] and [index] inherits from: the same
  /// index first, then the same type, then the same kind.
  _RawShape? placeholder(String? type, String? index) {
    final all = shapes.where((shape) => shape.placeholder != null).toList();
    _RawShape? find(bool Function(XmlNode ph) test) =>
        all.where((shape) => test(shape.placeholder!)).firstOrNull;
    final wanted = type ?? 'obj';
    return (index == null ? null : find((ph) => ph['idx'] == index)) ??
        find((ph) => (ph['type'] ?? 'obj') == wanted) ??
        find((ph) => pptxStyleOf(ph['type']) == pptxStyleOf(type));
  }
}

/// Reads the drawings of other Office formats, such as the shapes, pictures
/// and charts of a worksheet.
final class OfficeDrawingReader {
  /// Creates a reader of the package [files]. [resolve] gives charts the
  /// cells they refer to when the file stores no values with them.
  OfficeDrawingReader(
    Map<String, Uint8List> files,
    this._palette, {
    this.resolve,
  }) : _package = _Package(files);

  final _Package _package;
  final Map<String, Color> _palette;

  /// Reads the cells a chart refers to.
  final List<ChartCell> Function(String reference)? resolve;

  /// The root of the part [name], or null.
  XmlNode? root(String name) => _package.part(name)?.root;

  /// The shapes of [node], an element of the drawing part [name], filling
  /// [size]. Their text is added to [text].
  List<PptxShape> read(
    String name,
    XmlNode node,
    Size size,
    StringBuffer text,
  ) => [for (final (shape, _) in readAll(name, node, size, text)) shape];

  /// Like [read], with the element each shape was made from. Shapes that
  /// hold the text of a Word document are kept even when nothing else of
  /// them is drawn.
  List<(PptxShape, XmlNode)> readAll(
    String name,
    XmlNode node,
    Size size,
    StringBuffer text,
  ) {
    final part = _package.part(name);
    if (part == null) {
      return const [];
    }
    final reader = _DeckReader(_package, const [], size, _drawingDefaults);
    final builder = _SlideBuilder(
      reader,
      null,
      null,
      _palette,
      text: text,
      resolve: resolve,
    );
    if (_groups.contains(node.name)) {
      final found = <_RawShape>[];
      final box = _Box.read(node.at(['grpSpPr', 'xfrm']));
      final own = box?.rect ?? Offset.zero & size;
      final frame = _Frame(
        scaleX: own.width == 0 ? 1 : size.width / own.width,
        scaleY: own.height == 0 ? 1 : size.height / own.height,
        offset: Offset(
          own.width == 0 ? 0 : -own.left * size.width / own.width,
          own.height == 0 ? 0 : -own.top * size.height / own.height,
        ),
      );
      reader._collect(node, reader._group(node, frame), found, 0);
      for (final raw in found) {
        builder.add(raw, part, searchable: true);
      }
    } else {
      builder.add(
        _RawShape(node, const _Frame()),
        part,
        searchable: true,
        bounds: Offset.zero & size,
      );
    }
    return [
      for (var i = 0; i < builder.shapes.length; i++)
        (builder.shapes[i], builder._sources[i]),
    ];
  }
}

/// A group of shapes, and Word's names for a group and a canvas.
const Set<String> _groups = {'grpSp', 'wgp', 'wpc'};

/// Text in a worksheet's shapes is 11 points unless it says otherwise.
final PptxTextStyles _drawingDefaults = PptxTextStyles.sized(1100);

final class _DeckReader {
  _DeckReader(this.package, this.slideParts, this.size, this.defaults);

  final _Package package;
  final List<String> slideParts;
  final Size size;
  final PptxTextStyles defaults;
  final Map<String, _Template?> _templates = {};
  final Map<String, Map<String, Color>> _palettes = {};
  final Map<String, Map<String, String>> _fonts = {};

  PptxSlide slide(String name) {
    final part = package.part(name);
    if (part == null) {
      throw _invalid;
    }
    final layoutPart = part.related('slideLayout');
    final layout = layoutPart == null ? null : _template(layoutPart);
    final masterPart = layout?.part.related('slideMaster');
    final master = masterPart == null ? null : _template(masterPart);
    final palette = master?.palette ?? const <String, Color>{};
    final slide = _Template(part, _shapes(part), palette, const {});
    final builder = _SlideBuilder(this, layout, master, palette);

    final showLayout = slide.showsMaster;
    final showMaster = showLayout && (layout?.showsMaster ?? true);
    for (final tree in [if (showMaster) ?master, if (showLayout) ?layout]) {
      for (final raw in tree.shapes) {
        if (raw.placeholder == null) {
          builder.add(raw, tree.part, searchable: false);
        }
      }
    }
    for (final raw in slide.shapes) {
      builder.add(raw, part, searchable: true);
    }

    final backdrop = [
      slide,
      ?layout,
      ?master,
    ].where((tree) => tree.background != null).firstOrNull;
    final properties = backdrop?.background?.child('bgPr');
    final fill = properties != null
        ? pptxFill(properties, palette)
        : pptxPlain(
            drawingColor(backdrop?.background?.child('bgRef'), palette),
          );
    final base = palette['bg1'] ?? const Color(0xFFFFFFFF);
    return PptxSlide(
      shapes: builder.shapes,
      text: builder.text.toString(),
      title: builder.title,
      background: fill?.colors.length == 1 ? fill!.colors.single : base,
      backgroundFill: (fill?.colors.length ?? 0) > 1 ? fill : null,
      backgroundImage: backdrop?.part.image(
        properties?.at(['blipFill', 'blip'])?['embed'],
      ),
    );
  }

  _Template? _template(String name) => _templates.putIfAbsent(name, () {
    final part = package.part(name);
    if (part == null) {
      return null;
    }
    // A layout's colors come from its master's theme.
    final master = name.contains('slideMaster')
        ? name
        : part.related('slideMaster');
    final palette = master == null ? const <String, Color>{} : _palette(master);
    final styles = part.root.child('txStyles');
    return _Template(part, _shapes(part), palette, {
      for (final MapEntry(:key, :value) in _masterStyles.entries)
        value: PptxTextStyles.read(styles?.child(key), palette),
    });
  });

  /// The theme colors of [master], under both their theme names and the
  /// names the master maps them to (`bg1`, `tx1`, `bg2`, `tx2`).
  Map<String, Color> _palette(String master) =>
      _palettes.putIfAbsent(master, () {
        final part = package.part(master);
        final theme = part?.related('theme');
        return themeColors(theme == null ? null : package.part(theme)?.root, {
          ...?part?.root.child('clrMap')?.attributes,
        });
      });

  /// The theme fonts of [master], by the names text refers to them with.
  Map<String, String> fonts(_Part? master) =>
      _fonts.putIfAbsent(master?.name ?? '', () {
        final theme = master?.related('theme');
        final scheme = theme == null
            ? null
            : package.part(theme)?.root.at(['themeElements', 'fontScheme']);
        final major = scheme?.at(['majorFont', 'latin'])?['typeface'] ?? '';
        final minor = scheme?.at(['minorFont', 'latin'])?['typeface'] ?? '';
        return {
          if (major.isNotEmpty) '+mj-lt': major,
          if (minor.isNotEmpty) '+mn-lt': minor,
        };
      });

  List<_RawShape> _shapes(_Part part) {
    final found = <_RawShape>[];
    final tree = part.root.at(['cSld', 'spTree']);
    if (tree != null) {
      _collect(tree, const _Frame(), found, 0);
    }
    return found;
  }

  /// Adds the shapes in [tree] to [found], in painting order.
  void _collect(XmlNode tree, _Frame frame, List<_RawShape> found, int depth) {
    for (final node in tree.children) {
      switch (node.name) {
        case 'sp' || 'wsp' || 'pic' || 'cxnSp' || 'graphicFrame':
          found.add(_RawShape(node, frame));
        case 'grpSp' || 'wgp' when depth < _maxGroupDepth:
          _collect(node, _group(node, frame), found, depth + 1);
        case 'AlternateContent':
          // Newer content comes with an older form every program can draw.
          final fallback = node.child('Fallback');
          final choice = fallback == null || fallback.children.isEmpty
              ? node.child('Choice')
              : fallback;
          if (choice != null && depth < _maxGroupDepth) {
            _collect(choice, frame, found, depth + 1);
          }
      }
    }
  }

  _Frame _group(XmlNode node, _Frame parent) {
    final transform = node.at(['grpSpPr', 'xfrm']);
    final box = _Box.read(transform);
    if (box == null) {
      return parent;
    }
    final childOff = transform!.child('chOff');
    final childExt = transform.child('chExt');
    final width = pptxPixels(childExt?['cx']);
    final height = pptxPixels(childExt?['cy']);
    final sx = width == 0 ? 1.0 : box.rect.width / width;
    final sy = height == 0 ? 1.0 : box.rect.height / height;
    final from = childOff == null
        ? box.rect.topLeft
        : Offset(pptxPixels(childOff['x']), pptxPixels(childOff['y']));
    return _Frame(
      scaleX: sx,
      scaleY: sy,
      offset: box.rect.topLeft - Offset(from.dx * sx, from.dy * sy),
      center: box.rect.center,
      rotation: box.rotation,
      flipX: box.flipX,
      flipY: box.flipY,
      parent: parent,
    );
  }
}

/// Builds the shapes and the text of one slide.
final class _SlideBuilder {
  _SlideBuilder(
    this.deck,
    this.layout,
    this.master,
    this.palette, {
    StringBuffer? text,
    this.resolve,
  }) : text = text ?? StringBuffer();

  final _DeckReader deck;
  final _Template? layout;
  final _Template? master;
  final Map<String, Color> palette;
  final List<PptxShape> shapes = [];

  /// The element each of [shapes] was made from.
  final List<XmlNode> _sources = [];
  final StringBuffer text;
  final List<ChartCell> Function(String reference)? resolve;
  String title = '';

  /// Adds [raw]. [bounds] is where it goes when its place comes from
  /// elsewhere, such as the cells of a worksheet.
  void add(
    _RawShape raw,
    _Part part, {
    required bool searchable,
    Rect? bounds,
  }) {
    if (raw.properties?['hidden'] == '1') {
      return;
    }
    if (raw.node.name == 'graphicFrame') {
      _graphic(raw, part, searchable: searchable, bounds: bounds);
      return;
    }
    final ph = raw.placeholder;
    final fromLayout = ph == null
        ? null
        : layout?.placeholder(ph['type'], ph['idx']);
    final type = ph?['type'] ?? fromLayout?.placeholder?['type'];
    final fromMaster = ph == null ? null : master?.placeholder(type, null);
    final inherited = [?fromLayout, ?fromMaster];
    final box = [raw, ...inherited]
        .map((shape) {
          final own = _Box.read(shape.shape?.child('xfrm'));
          return own == null ? null : shape.frame.place(own);
        })
        .nonNulls
        .firstOrNull;
    final placed = bounds == null
        ? box ?? _Box(Offset.zero & deck.size)
        : _Box(
            bounds,
            rotation: box?.rotation ?? 0,
            flipX: box?.flipX ?? false,
            flipY: box?.flipY ?? false,
          );
    final look = _look(raw, inherited, part);
    final styles = [
      for (final shape in inherited)
        PptxTextStyles.read(shape.node.at(['txBody', 'lstStyle']), palette),
      if (ph != null)
        ?master?.styles[pptxStyleOf(type)]
      else ...[
        ?master?.styles['other'],
        deck.defaults,
      ],
    ];
    final start = text.length;
    final body = _text(
      raw.node.child('txBody'),
      part,
      styles: styles,
      outer: [
        for (final shape in inherited) ?shape.node.at(['txBody', 'bodyPr']),
      ],
      color: drawingColor(raw.node.at(['style', 'fontRef']), palette),
      searchable: searchable,
    );
    final value = body.value;
    if (body.text.isEmpty && look.isEmpty && raw.node.child('txbx') == null) {
      return;
    }
    if (searchable) {
      text.write(value);
    }
    final end = text.length;
    if (searchable && text.isNotEmpty) {
      text.writeln();
    }
    if (searchable &&
        title.isEmpty &&
        (type == 'title' || type == 'ctrTitle')) {
      title = value.replaceAll(RegExp(r'\s+'), ' ').trim();
    }
    final link = searchable
        ? _link(raw.properties?.child('hlinkClick'), part) ?? body.link
        : null;
    _sources.add(raw.node);
    shapes.add(
      PptxShape(
        rect: placed.rect,
        rotation: placed.rotation,
        flipX: placed.flipX,
        flipY: placed.flipY,
        text: value,
        start: start,
        end: end,
        geometry: look.geometry,
        adjust: look.adjust,
        outline: look.outline,
        fillStyle: look.fill,
        line: look.line,
        shadow: look.shadow,
        body: body.text.isEmpty ? null : body.text,
        imageBytes: look.image,
        crop: look.crop,
        link: link?.uri,
        slideLink: link?.slide,
      ),
    );
  }

  _Look _look(_RawShape raw, List<_RawShape> inherited, _Part part) {
    final shape = raw.shape;
    final style = raw.node.child('style');
    final all = [shape, for (final other in inherited) other.shape].nonNulls;
    XmlNode? geometry;
    for (final node in all) {
      geometry ??= node.child('prstGeom') ?? node.child('custGeom');
    }
    final name = raw.node.name == 'cxnSp' && geometry == null
        ? 'line'
        : geometry?['prst'] ?? 'rect';
    final connector = raw.node.name == 'cxnSp';
    // A picture is the shape's own; a picture fill belongs to the shape.
    final blip =
        raw.node.child('blipFill') ??
        all.map((node) => node.child('blipFill')).nonNulls.firstOrNull;
    final source = blip?.child('blip');
    final vector = source?.descendants('svgBlip').firstOrNull;
    final crop = blip?.child('srcRect');
    double cut(String side) =>
        (double.tryParse(crop?[side] ?? '') ?? 0) / drawingPercent;
    final lineNode = all.map((node) => node.child('ln')).nonNulls.firstOrNull;
    return _Look(
      geometry: name,
      adjust: {
        for (final guide
            in geometry?.child('avLst')?.all('gd') ?? const <XmlNode>[])
          if (double.tryParse((guide['fmla'] ?? '').replaceFirst('val ', ''))
              case final double value)
            guide['name'] ?? '': value,
      },
      outline: geometry?.name == 'custGeom'
          ? (size) => customShapePath(geometry!, size)
          : null,
      fill: connector || isOpenShape(name) || blip != null
          ? null
          : pptxShapeFill(all, style?.child('fillRef'), palette),
      line: pptxLine(lineNode, style?.child('lnRef'), palette),
      shadow: pptxShadow(
        all.map((node) => node.child('effectLst')).nonNulls.firstOrNull,
        palette,
      ),
      image: part.image(source?['embed']) ?? part.image(vector?['embed']),
      crop: Rect.fromLTRB(cut('l'), cut('t'), cut('r'), cut('b')),
    );
  }

  void _graphic(
    _RawShape raw,
    _Part part, {
    required bool searchable,
    Rect? bounds,
  }) {
    final own = bounds == null
        ? _Box.read(raw.node.child('xfrm'))
        : _Box(bounds);
    final data = raw.node.at(['graphic', 'graphicData']);
    if (own == null || data == null) {
      return;
    }
    final box = raw.frame.place(own);
    final table = data.child('tbl');
    final chartPart = part.target(data.child('chart')?['id']);
    if (table != null) {
      _table(table, box.rect, part, searchable: searchable);
    } else if (chartPart != null) {
      final chart = ChartData.parse(
        deck.package.part(chartPart)?.root,
        palette: palette,
        resolve: resolve,
      );
      if (chart != null) {
        final start = text.length;
        if (searchable) {
          text.writeln(chart.text);
        }
        _sources.add(raw.node);
        shapes.add(
          PptxShape(
            rect: box.rect,
            text: chart.text,
            start: start,
            end: searchable ? start + chart.text.length : start,
            chart: chart,
          ),
        );
      }
    } else if (data.child('relIds') case final XmlNode ids) {
      _diagram(ids, box.rect, part, searchable: searchable);
    } else if (data.descendants('pic').firstOrNull case final XmlNode pic) {
      // An embedded object comes with a picture of itself.
      add(_RawShape(pic, raw.frame), part, searchable: searchable);
    }
  }

  /// Adds the shapes of a SmartArt graphic, which PowerPoint saves as an
  /// ordinary drawing next to its data.
  void _diagram(
    XmlNode ids,
    Rect rect,
    _Part part, {
    required bool searchable,
  }) {
    final data = part.target(ids['dm']);
    final model = data == null ? null : deck.package.part(data)?.root;
    final drawingId = model?.descendants('dataModelExt').firstOrNull?['relId'];
    final name = part.target(drawingId);
    final drawing = name == null ? null : deck.package.part(name);
    final tree = drawing?.root.child('spTree');
    if (drawing == null || tree == null) {
      return;
    }
    final found = <_RawShape>[];
    deck._collect(tree, _Frame(offset: rect.topLeft), found, 0);
    for (final shape in found) {
      add(shape, drawing, searchable: searchable);
    }
  }

  void _table(
    XmlNode table,
    Rect rect,
    _Part part, {
    required bool searchable,
  }) {
    final properties = table.child('tblPr');
    final look = PptxTableLook(
      properties?.child('tableStyleId')?.text.trim(),
      palette,
      header: pptxOn(properties?['firstRow']) ?? false,
      banded: pptxOn(properties?['bandRow']) ?? false,
      firstColumn: pptxOn(properties?['firstCol']) ?? false,
    );
    final start = text.length;
    final rows = <List<PptxCell>>[];
    final rowNodes = table.all('tr').toList();
    for (var r = 0; r < rowNodes.length; r++) {
      final cells = <PptxCell>[];
      final nodes = rowNodes[r].all('tc').toList();
      for (var c = 0; c < nodes.length; c++) {
        final node = nodes[c];
        final own = node.child('tcPr');
        final covered =
            (pptxOn(node['hMerge']) ?? false) ||
            (pptxOn(node['vMerge']) ?? false);
        final strong = look.strong(r, c);
        final from = text.length;
        final body = _text(
          node.child('txBody'),
          part,
          styles: [
            if (strong != null) PptxTextStyles.plain(bold: true, color: strong),
            ?master?.styles['other'],
            deck.defaults,
          ],
          outer: [?own],
          searchable: searchable,
        );
        if (searchable) {
          text.write(body.value);
        }
        cells.add(
          PptxCell(
            text: body.text,
            start: from,
            end: text.length,
            fill: own == null || !pptxHasFill(own)
                ? pptxPlain(look.fill(r, c))
                : pptxFill(own, palette),
            borders: [
              for (final side in ['lnL', 'lnT', 'lnR', 'lnB'])
                own?.child(side) == null
                    ? look.border
                    : pptxLine(own!.child(side), null, palette),
            ],
            columnSpan: int.tryParse(node['gridSpan'] ?? '') ?? 1,
            rowSpan: int.tryParse(node['rowSpan'] ?? '') ?? 1,
            covered: covered,
          ),
        );
        if (searchable && c + 1 < nodes.length) {
          text.write('\t');
        }
      }
      if (searchable) {
        text.writeln();
      }
      rows.add(cells);
    }
    final all = text.toString();
    _sources.add(table);
    shapes.add(
      PptxShape(
        rect: rect,
        text: searchable ? all.substring(start).trimRight() : '',
        start: start,
        end: text.length,
        table: PptxTable(
          columnWidths: [
            for (final column
                in table.child('tblGrid')?.all('gridCol') ?? const <XmlNode>[])
              pptxPixels(column['w']),
          ],
          rowHeights: [for (final row in rowNodes) pptxPixels(row['h'])],
          rows: rows,
        ),
      ),
    );
  }

  ({Uri? uri, int? slide})? _link(XmlNode? node, _Part part) {
    final target = part.targets[node?['id']];
    if (target == null) {
      return null;
    }
    if (target.contains('://') || target.startsWith('mailto:')) {
      final uri = Uri.tryParse(target);
      return uri == null || !isOpenableLink(uri)
          ? null
          : (uri: uri, slide: null);
    }
    final name = resolveZipTarget(part.name, target).toLowerCase();
    final index = deck.slideParts.indexWhere(
      (slide) => slide.toLowerCase() == name,
    );
    return index < 0 ? null : (uri: null, slide: index);
  }

  /// Reads the text of [node]. [styles] supply what its paragraphs and runs
  /// leave out, most specific first, and [outer] the same for the box.
  ({PptxText text, String value, ({Uri? uri, int? slide})? link}) _text(
    XmlNode? node,
    _Part part, {
    required List<PptxTextStyles> styles,
    required bool searchable,
    List<XmlNode> outer = const [],
    Color? color,
  }) {
    final boxes = [?node?.child('bodyPr'), ...outer];
    final autofit = boxes.firstOrNull?.child('normAutofit');
    double share(String name, double fallback) =>
        (double.tryParse(autofit?[name] ?? '') ?? fallback) / drawingPercent;
    final reader = PptxTextReader(
      palette,
      [PptxTextStyles.read(node?.child('lstStyle'), palette), ...styles],
      color ?? palette['tx1'] ?? pptxDefaultTextColor,
      fontScale: share('fontScale', drawingPercent),
      lineCut: share('lnSpcReduction', 0),
      link: (node) => searchable ? _link(node, part) : null,
      fonts: deck.fonts(master?.part),
    );
    final read = reader.paragraphs(
      node?.all('p').toList() ?? const [],
      searchable ? text.length : -1,
    );
    return (
      text: pptxTextBox(boxes, read.paragraphs),
      value: read.text,
      link: read.paragraphs
          .expand((paragraph) => paragraph.runs)
          .where((run) => run.link != null || run.slideLink != null)
          .map((run) => (uri: run.link, slide: run.slideLink))
          .firstOrNull,
    );
  }
}

final class _Look {
  const _Look({
    required this.geometry,
    required this.adjust,
    required this.outline,
    required this.fill,
    required this.line,
    required this.shadow,
    required this.image,
    required this.crop,
  });

  final String geometry;
  final Map<String, double> adjust;
  final Path? Function(Size size)? outline;
  final PptxFill? fill;
  final PptxLine? line;
  final ({Color color, Offset offset, double blur})? shadow;
  final Uint8List? image;
  final Rect crop;

  bool get isEmpty => fill == null && line == null && image == null;
}

/// The master's text style elements and the placeholders they apply to.
const Map<String, String> _masterStyles = {
  'titleStyle': 'title',
  'bodyStyle': 'body',
  'otherStyle': 'other',
};

const DocumentException _invalid = DocumentException(
  DocumentErrorCode.invalidFile,
  'The file is not a valid PowerPoint presentation or is damaged.',
);

const DocumentException _tooLarge = DocumentException(
  DocumentErrorCode.tooLarge,
  'The presentation expands beyond the size limit.',
);
