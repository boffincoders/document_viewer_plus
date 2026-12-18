import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../drawing/font_fallback.dart';
import 'pptx_model.dart';

/// Single line spacing, as a multiple of the font size.
const double _singleSpacing = 1.2;

/// The size of raised and lowered text next to ordinary text.
const double _raisedSize = 0.66;

/// A part of a slide's text to draw with a background color.
typedef PptxMark = ({int start, int end, Color color});

const Map<String, String> _superscripts = {
  '0': '⁰', '1': '¹', '2': '²', '3': '³', '4': '⁴', '5': '⁵', '6': '⁶', //
  '7': '⁷', '8': '⁸', '9': '⁹', '+': '⁺', '-': '⁻', '=': '⁼', '(': '⁽', //
  ')': '⁾', 'n': 'ⁿ', 'i': 'ⁱ',
};

const Map<String, String> _subscripts = {
  '0': '₀', '1': '₁', '2': '₂', '3': '₃', '4': '₄', '5': '₅', '6': '₆', //
  '7': '₇', '8': '₈', '9': '₉', '+': '₊', '-': '₋', '=': '₌', '(': '₍', //
  ')': '₎',
};

/// The text of [run] as it is drawn, and how much smaller. It has as many
/// characters as the run's own text.
(String, double) _shown(PptxRun run) {
  if (run.raised != 0) {
    final table = run.raised > 0 ? _superscripts : _subscripts;
    final letters = run.text.split('');
    return letters.every(table.containsKey)
        ? (letters.map((letter) => table[letter]!).join(), 1)
        : (run.text, _raisedSize);
  }
  if (run.capitals) {
    final upper = run.text.toUpperCase();
    return (upper.length == run.text.length ? upper : run.text, 1);
  }
  return (run.text, 1);
}

TextStyle _style(PptxRun run, PptxParagraph paragraph, double scale) {
  final exact = paragraph.exactLineHeight;
  final (_, size) = _shown(run);
  return TextStyle(
    fontFamily: run.font,
    fontFamilyFallback: fontFallback(run.font),
    fontSize: run.fontSize * scale * size,
    height: exact == null || run.fontSize <= 0
        ? _singleSpacing * paragraph.lineHeight
        : exact / run.fontSize,
    leadingDistribution: TextLeadingDistribution.even,
    fontWeight: run.bold ? FontWeight.w700 : FontWeight.w400,
    fontStyle: run.italic ? FontStyle.italic : FontStyle.normal,
    letterSpacing: run.letterSpacing * scale,
    color: run.color,
    backgroundColor: run.highlight,
    decoration: TextDecoration.combine([
      if (run.underline || run.link != null) TextDecoration.underline,
      if (run.strike) TextDecoration.lineThrough,
    ]),
    decorationColor: run.color,
  );
}

/// The styled text of [paragraph] at [scale], with [marks] drawn behind the
/// parts of it they cover.
///
/// ```dart
/// final span = pptxSpan(paragraph, 0.5);
/// ```
TextSpan pptxSpan(
  PptxParagraph paragraph,
  double scale, {
  List<PptxMark> marks = const [],
  GestureRecognizer? Function(PptxRun run)? recognizer,
}) {
  final spans = <InlineSpan>[];
  var offset = paragraph.start;
  for (final run in paragraph.runs) {
    final style = _style(run, paragraph, scale);
    if (run.box case final Size box) {
      spans.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.aboveBaseline,
          baseline: TextBaseline.alphabetic,
          style: style,
          child: SizedBox.fromSize(size: box * scale),
        ),
      );
      offset += run.text.length;
      continue;
    }
    final (text, _) = _shown(run);
    final tap = recognizer?.call(run);
    final cuts = <int>{0, text.length};
    if (paragraph.start >= 0) {
      for (final mark in marks) {
        cuts
          ..add((mark.start - offset).clamp(0, text.length))
          ..add((mark.end - offset).clamp(0, text.length));
      }
    }
    final sorted = cuts.toList()..sort();
    for (var i = 0; i + 1 < sorted.length; i++) {
      final mark = marks
          .where(
            (mark) =>
                paragraph.start >= 0 &&
                mark.start - offset <= sorted[i] &&
                mark.end - offset >= sorted[i + 1],
          )
          .lastOrNull;
      spans.add(
        TextSpan(
          text: text.substring(sorted[i], sorted[i + 1]),
          style: mark == null
              ? style
              : style.copyWith(backgroundColor: mark.color),
          recognizer: tap,
        ),
      );
    }
    offset += run.text.length;
  }
  // An empty paragraph still takes up a line of its own size.
  return TextSpan(
    style: _style(paragraph.runs.first, paragraph, scale),
    children: spans,
  );
}

/// [paragraph] laid out in [width], which the caller disposes. It is at least
/// [minWidth] wide, which matters for text that is not on the left.
///
/// ```dart
/// final painter = pptxPainter(paragraph, 1, 400);
/// ```
TextPainter pptxPainter(
  PptxParagraph paragraph,
  double scale,
  double width, {
  double minWidth = 0,
}) {
  final boxes = paragraph.runs.map((run) => run.box).nonNulls;
  final painter = TextPainter(
    text: pptxSpan(paragraph, scale),
    textDirection: _direction(paragraph),
    textAlign: paragraph.align,
  );
  if (boxes.isNotEmpty) {
    painter.setPlaceholderDimensions([
      for (final box in boxes)
        PlaceholderDimensions(
          size: box * scale,
          alignment: PlaceholderAlignment.aboveBaseline,
          baseline: TextBaseline.alphabetic,
        ),
    ]);
  }
  return painter..layout(minWidth: minWidth, maxWidth: width);
}

TextDirection _direction(PptxParagraph paragraph) =>
    paragraph.rightToLeft ? TextDirection.rtl : TextDirection.ltr;

double _above(PptxText text, int index, double scale) =>
    index == 0 ? 0 : text.paragraphs[index].spaceBefore * scale;

double _below(PptxText text, int index, double scale) =>
    index + 1 == text.paragraphs.length
    ? 0
    : text.paragraphs[index].spaceAfter * scale;

/// A text body laid out for painting on a canvas, for thumbnails and for
/// measuring table rows. [PptxTextView] draws the same layout as widgets.
final class PptxTextLayout {
  /// Lays out [text] in [width] slide pixels times [scale].
  PptxTextLayout(this.text, double width, this.scale) {
    final room = text.wrap
        ? math.max(1.0, width - (text.insets.left + text.insets.right) * scale)
        : double.infinity;
    for (var i = 0; i < text.paragraphs.length; i++) {
      final paragraph = text.paragraphs[i];
      final indent = paragraph.indent * scale;
      final painter = pptxPainter(paragraph, scale, math.max(1, room - indent));
      _painters.add(painter);
      final bullet = paragraph.bullet;
      _bullets.add(
        bullet == null
            ? null
            : (TextPainter(
                text: TextSpan(
                  text: bullet.text,
                  style: _style(bullet, paragraph, scale),
                ),
                textDirection: _direction(paragraph),
              )..layout()),
      );
      height +=
          _above(text, i, scale) + painter.height + _below(text, i, scale);
    }
    _room = room;
  }

  /// The text.
  final PptxText text;

  /// The size of a slide pixel.
  final double scale;

  /// The height of the paragraphs, without the insets.
  double height = 0;

  /// The width of the widest line, with its indent and the insets.
  double get width {
    var widest = 0.0;
    for (var i = 0; i < _painters.length; i++) {
      widest = math.max(
        widest,
        _painters[i].width + text.paragraphs[i].indent * scale,
      );
    }
    // Round up, so that the text fits when it is laid out in this width.
    return (widest + (text.insets.left + text.insets.right) * scale)
            .ceilToDouble() +
        1;
  }

  late final double _room;
  final List<TextPainter> _painters = [];
  final List<TextPainter?> _bullets = [];

  /// Draws the text in [rect], the bounds of its shape.
  void paint(Canvas canvas, Rect rect) {
    final insets = text.insets;
    final left = rect.left + insets.left * scale;
    final top = rect.top + insets.top * scale;
    final bottom = rect.bottom - insets.bottom * scale;
    var y = top + (bottom - top - height) * (text.verticalAlign + 1) / 2;
    if (y < top && text.verticalAlign < 0) {
      y = top;
    }
    for (var i = 0; i < _painters.length; i++) {
      final paragraph = text.paragraphs[i];
      final painter = _painters[i];
      final indent = paragraph.indent * scale;
      y += _above(text, i, scale);
      final room = _room.isFinite
          ? _room - indent
          : rect.right - insets.right * scale - left - indent;
      final spare = room - painter.width;
      final x =
          left +
          indent +
          switch (paragraph.align) {
            TextAlign.center => spare / 2,
            TextAlign.right => spare,
            _ => 0,
          };
      painter.paint(canvas, Offset(x, y));
      final bullet = _bullets[i];
      if (bullet != null) {
        bullet.paint(
          canvas,
          Offset(x - math.max(paragraph.hanging * scale, bullet.width), y),
        );
      }
      y += painter.height + _below(text, i, scale);
    }
  }

  /// Releases the laid-out text.
  void dispose() {
    for (final painter in [..._painters, ..._bullets.nonNulls]) {
      painter.dispose();
    }
  }
}

/// The text of a shape or table cell as widgets, so that it can be selected
/// and read by screen readers.
class PptxTextView extends StatefulWidget {
  /// Creates the view of [text], with slide pixels [scale] wide.
  const PptxTextView({
    super.key,
    required this.text,
    required this.scale,
    this.marks = const [],
    this.onLink,
  });

  /// The text.
  final PptxText text;

  /// The size of a slide pixel.
  final double scale;

  /// Search matches to mark.
  final List<PptxMark> marks;

  /// Opens the link of a run, or null when links are off.
  final void Function(PptxRun run)? onLink;

  @override
  State<PptxTextView> createState() => _PptxTextViewState();
}

class _PptxTextViewState extends State<PptxTextView> {
  final List<GestureRecognizer> _recognizers = [];

  @override
  void dispose() {
    _release();
    super.dispose();
  }

  void _release() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();
  }

  GestureRecognizer? _recognizer(PptxRun run) {
    final open = widget.onLink;
    if (open == null || (run.link == null && run.slideLink == null)) {
      return null;
    }
    final recognizer = TapGestureRecognizer()..onTap = () => open(run);
    _recognizers.add(recognizer);
    return recognizer;
  }

  @override
  Widget build(BuildContext context) {
    _release();
    final text = widget.text;
    final scale = widget.scale;
    final insets = text.insets;
    final column = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < text.paragraphs.length; i++)
          Padding(
            padding: EdgeInsets.only(
              left: text.paragraphs[i].indent * scale,
              top: _above(text, i, scale),
              bottom: _below(text, i, scale),
            ),
            child: _paragraph(text.paragraphs[i]),
          ),
      ],
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(
        insets.left * scale,
        insets.top * scale,
        insets.right * scale,
        insets.bottom * scale,
      ),
      // Text taller than its shape runs over the edge, as it does on a
      // slide.
      child: OverflowBox(
        maxHeight: double.infinity,
        maxWidth: text.wrap ? null : double.infinity,
        minWidth: text.wrap ? null : 0,
        minHeight: 0,
        alignment: Alignment(
          text.wrap
              ? 0
              : switch (text.paragraphs.first.align) {
                  TextAlign.center => 0,
                  TextAlign.right => 1,
                  _ => -1,
                },
          text.verticalAlign,
        ),
        // The document's own look: nothing comes from the app's theme, so
        // widgets and measurements agree.
        child: DefaultTextStyle(
          style: const TextStyle(inherit: false),
          child: text.wrap ? column : IntrinsicWidth(child: column),
        ),
      ),
    );
  }

  Widget _paragraph(PptxParagraph paragraph) {
    final scale = widget.scale;
    final body = Text.rich(
      pptxSpan(paragraph, scale, marks: widget.marks, recognizer: _recognizer),
      textAlign: paragraph.align,
      textDirection: _direction(paragraph),
      textScaler: TextScaler.noScaling,
    );
    final bullet = paragraph.bullet;
    if (bullet == null) {
      return body;
    }
    return Stack(
      clipBehavior: Clip.none,
      children: [
        body,
        Positioned(
          left: -math.max(paragraph.hanging, bullet.fontSize) * scale,
          top: 0,
          child: ExcludeSemantics(
            child: SelectionContainer.disabled(
              child: Text(
                bullet.text,
                textScaler: TextScaler.noScaling,
                style: _style(bullet, paragraph, scale),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
