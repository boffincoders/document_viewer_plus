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

/// One drawn object on a slide.
class PptxShape {
  /// Creates a shape. [text] occupies [start, end) in the slide text.
  const PptxShape({
    required this.rect,
    required this.text,
    required this.start,
    required this.end,
    this.fill,
    this.fontSize = 24,
    this.bold = false,
    this.color = const Color(0xFF222222),
    this.imageBytes,
    this.link,
    this.slideLink,
  });

  /// The shape bounds in slide pixels, before the view scales it.
  final Rect rect;

  /// The shape's text.
  final String text;

  /// The start of [text] in [PptxSlide.text].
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
  });

  /// The shapes in painting order.
  final List<PptxShape> shapes;

  /// The slide text, with a newline between shapes.
  final String text;

  /// The slide background.
  final Color background;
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
  /// ordinary shapes, solid fills, pictures and links are.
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
    final slides = [
      for (final part in slideParts) _slide(parts, part, size, slideParts),
    ];
    return PptxDeck(size: size, slides: slides);
  }
}

PptxSlide _slide(
  Map<String, Uint8List> parts,
  String part,
  Size size,
  List<String> slideParts,
) {
  final xml = _text(parts, part);
  if (xml == null) {
    throw _invalid;
  }
  final rels = relationshipTargets(_text(parts, _relsPart(part)));
  final shapes = <_RawShape>[];
  // Open elements, innermost last. Empty elements are never pushed.
  final path = <String>[];
  final groups = <_Group>[_Group.root()];
  _RawShape? shape;
  var background = const Color(0xFFFFFFFF);

  String parent([int depth = 1]) =>
      path.length >= depth ? path[path.length - depth] : '';

  for (final event in parseXml(xml)) {
    switch (event) {
      case XmlStart(:final name, :final attributes, :final closed):
        switch (name) {
          case 'grpSp':
            groups.add(_Group(groups.last));
          case 'sp' || 'pic':
            shape = _RawShape();
          case 'off' || 'ext' || 'chOff' || 'chExt' when parent() == 'xfrm':
            final x = _emu(attributes[name.endsWith('ff') ? 'x' : 'cx']);
            final y = _emu(attributes[name.endsWith('ff') ? 'y' : 'cy']);
            final owner = parent(2);
            if (owner == 'grpSpPr' && shape == null) {
              groups.last.set(name, x, y);
            } else if (owner == 'spPr' && shape != null) {
              shape.set(name, x, y);
            }
          case 'srgbClr' when parent() == 'solidFill':
            final color = _color(attributes['val']);
            if (color == null) {
              break;
            }
            switch (parent(2)) {
              case 'rPr' || 'defRPr' || 'endParaRPr' when shape != null:
                shape.color = color;
              case 'spPr' when shape != null:
                shape.fill = color;
              case 'bgPr':
                background = color;
            }
          case 'rPr' || 'defRPr' when shape != null:
            final sizeValue = double.tryParse(attributes['sz'] ?? '');
            if (sizeValue != null && sizeValue > 0) {
              shape.fontSize = sizeValue / 75;
            }
            final bold = attributes['b'];
            if (bold == '1' || bold == 'true') {
              shape.bold = true;
            }
          case 'hlinkClick' when shape != null:
            shape.linkId = attributes['id'];
          case 'blip' when shape != null:
            shape.embedId = attributes['embed'];
          case 'p' when closed && shape != null:
            _break(shape.text);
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
              finished.place(groups.last);
              shapes.add(finished);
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
  final built = <PptxShape>[];
  final slideText = StringBuffer();
  for (final raw in shapes) {
    final value = raw.text.toString().trimRight();
    final image = raw.embedId == null
        ? null
        : _image(parts, part, rels[raw.embedId!]);
    if (value.isEmpty && raw.fill == null && image == null) {
      continue;
    }
    final rect = raw.placed && raw.width > 0 && raw.height > 0
        ? Rect.fromLTWH(raw.x, raw.y, raw.width, raw.height)
        : Rect.fromLTWH(0, 0, size.width, size.height);
    final start = slideText.length;
    slideText.write(value);
    final end = slideText.length;
    if (built.isNotEmpty || value.isNotEmpty) {
      slideText.writeln();
    }
    final target = raw.linkId == null ? null : rels[raw.linkId!];
    built.add(
      PptxShape(
        rect: rect,
        text: value,
        start: start,
        end: end,
        fill: raw.fill,
        fontSize: raw.fontSize,
        bold: raw.bold,
        color: raw.color,
        imageBytes: image,
        link: _external(target),
        slideLink: _slideIndex(target, part, slideParts),
      ),
    );
  }
  return PptxSlide(
    shapes: built,
    text: slideText.toString(),
    background: background,
  );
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
  double fontSize = 24;
  bool bold = false;
  Color color = const Color(0xFF222222);
  String? linkId;
  String? embedId;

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
