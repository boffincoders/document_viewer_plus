import 'package:flutter/painting.dart';

import '../pptx/pptx_model.dart';
import 'docx_lines.dart';
import 'docx_model.dart';

/// What a paragraph needs to know about the page it is measured for.
abstract interface class DocxScope {
  /// The page number as it is shown.
  String get number;

  /// The number of pages.
  int get total;

  /// Whether the number of pages was used.
  abstract bool usesTotal;

  /// The tallest picture that fits, which larger ones are scaled to.
  double get tallest;

  /// The space between default tab stops.
  double get defaultTab;

  /// Measures [blocks] one below the other in [width].
  DocxLaid stack(List<DocxBlock> blocks, double width);
}

/// A piece of the document that has been measured.
abstract base class DocxLaid {
  /// The height.
  double get height;

  /// The paragraphs in it, in reading order.
  Iterable<DocxLaidParagraph> get paragraphs;

  /// Adds it to [page] with its top left corner at [at].
  void draw(DocxCanvas page, Offset at);

  /// Divides it into a part at most [room] high and the rest, or returns
  /// null when no part fits.
  (DocxLaid, DocxLaid)? split(double room);
}

/// Collects the shapes and the text of a page.
final class DocxCanvas {
  /// Creates an empty page of [size] whose text lies within [margins].
  ///
  /// With [text], the text is added to that of other canvases.
  DocxCanvas(this.size, this.margins, this._pageOf, {StringBuffer? text})
    : _text = text ?? StringBuffer();

  /// The size of the page.
  final Size size;

  /// The area of the text.
  final Rect margins;

  final int? Function(int bookmark) _pageOf;
  final List<PptxShape> _behind = [];
  final List<PptxShape> _shapes = [];
  final List<PptxShape> _front = [];
  final StringBuffer _text;

  /// How far down the page the paragraph with each bookmark starts.
  final Map<int, double> marks = {};

  /// What separates the next text from the last one.
  String gap = '\n';

  /// The turn around [_center] that applies to what is added.
  double _angle = 0;
  Offset _center = Offset.zero;

  /// The shapes in painting order.
  List<PptxShape> get shapes => [..._behind, ..._shapes, ..._front];

  /// The text so far.
  String get text => _text.toString();

  /// Adds [text] and returns the place of its first character.
  int write(String text) {
    if (_text.isNotEmpty && text.isNotEmpty) {
      _text.write(gap);
    }
    if (text.isNotEmpty) {
      gap = '\n';
    }
    final start = _text.length;
    _text.write(text);
    return start;
  }

  /// Notes that the paragraph with [bookmarks] starts at [y].
  void mark(List<int> bookmarks, double y) {
    for (final bookmark in bookmarks) {
      marks.putIfAbsent(bookmark, () => y);
    }
  }

  /// The page a bookmark is on, or null.
  int? pageOf(int bookmark) => _pageOf(bookmark);

  /// Adds [shape]. Shapes that are [behind] come below all text, and those in
  /// [front] above it.
  void add(PptxShape shape, {bool behind = false, bool front = false}) {
    final placed = _angle == 0
        ? shape
        : shape.placed(
            Rect.fromCenter(
              center:
                  _center +
                  Offset.fromDirection(
                    (shape.rect.center - _center).direction + _angle,
                    (shape.rect.center - _center).distance,
                  ),
              width: shape.rect.width,
              height: shape.rect.height,
            ),
            rotation: _angle,
          );
    (behind
            ? _behind
            : front
            ? _front
            : _shapes)
        .add(placed);
  }

  /// Runs [draw] with everything it adds turned by [angle] around [center].
  void turned(Offset center, double angle, void Function() draw) {
    // A turn inside another one is rare enough to keep only the outer one.
    if (_angle != 0) {
      draw();
      return;
    }
    _angle = angle;
    _center = center;
    draw();
    _angle = 0;
  }

  /// Moves everything added by [draw] below or above the other contents.
  void layered({
    required bool behind,
    required bool front,
    required void Function() draw,
  }) {
    final before = _shapes.length;
    draw();
    if (behind || front) {
      final moved = _shapes.sublist(before);
      _shapes.removeRange(before, _shapes.length);
      (behind ? _behind : _front).addAll(moved);
    }
  }
}
