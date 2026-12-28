import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'xlsx_paint.dart';
import 'xlsx_workbook.dart';

/// The text of a cell. A sheet shows hundreds of them and builds new ones
/// while it scrolls, so this one leaves out what a [Text] does for text of
/// several styles.
class XlsxCellText extends Text {
  /// Creates the text. [style] must not inherit another.
  const XlsxCellText(
    super.data, {
    super.key,
    required TextStyle super.style,
    super.maxLines,
    super.softWrap,
    super.overflow,
    super.textAlign,
  }) : super(textScaler: TextScaler.noScaling);

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.boldTextOf(context) ||
        MediaQuery.maybeLineHeightScaleFactorOverrideOf(context) != null ||
        MediaQuery.maybeLetterSpacingOverrideOf(context) != null ||
        MediaQuery.maybeWordSpacingOverrideOf(context) != null) {
      // The reader changed how text looks in every app.
      return super.build(context);
    }
    return RichText(
      text: TextSpan(text: data, style: style),
      textAlign: textAlign ?? TextAlign.start,
      softWrap: softWrap ?? true,
      overflow: overflow ?? TextOverflow.clip,
      maxLines: maxLines,
      selectionRegistrar: SelectionContainer.maybeOf(context),
      selectionColor:
          DefaultSelectionStyle.of(context).selectionColor ??
          DefaultSelectionStyle.defaultColor,
    );
  }
}

/// A cell: its fill, lines and marks, with its text placed on top. One box
/// does what would take five widgets.
class XlsxCellBox extends SingleChildRenderObjectWidget {
  /// Creates a cell box that shows [cell] at [zoom].
  const XlsxCellBox({
    super.key,
    required this.cell,
    required this.zoom,
    required this.borders,
    required this.gridlines,
    required this.highlight,
    required this.padding,
    required this.alignment,
    required this.clip,
    required this.cursor,
    super.child,
  });

  /// The cell drawn.
  final XlsxCell cell;

  /// The zoom level. 1 is 100%.
  final double zoom;

  /// The lines around the cell.
  final XlsxBorders borders;

  /// Whether the sheet shows gridlines.
  final bool gridlines;

  /// The color of a search match in the cell, or null for none.
  final Color? highlight;

  /// The space between the cell's edges and its text.
  final EdgeInsets padding;

  /// Where the text goes in the room it has.
  final Alignment alignment;

  /// Whether the text may reach past the cell and has to be cut off.
  final bool clip;

  /// The mouse cursor over the cell.
  final MouseCursor cursor;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderCell(this);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderCell).cell = this;
}

class _RenderCell extends RenderBox
    with RenderObjectWithChildMixin<RenderBox>
    implements MouseTrackerAnnotation {
  _RenderCell(this._cell);

  XlsxCellBox _cell;
  set cell(XlsxCellBox value) {
    final before = _cell;
    _cell = value;
    if (before.padding != value.padding ||
        before.alignment != value.alignment) {
      markNeedsLayout();
    }
    markNeedsPaint();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! BoxParentData) {
      child.parentData = BoxParentData();
    }
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  void performLayout() {
    size = constraints.biggest;
    final child = this.child;
    if (child == null) {
      return;
    }
    final room = _cell.padding.deflateSize(size);
    final inner = Size(
      room.width.clamp(0, double.infinity),
      room.height.clamp(0, double.infinity),
    );
    child.layout(BoxConstraints.loose(inner), parentUsesSize: true);
    (child.parentData! as BoxParentData).offset =
        _cell.padding.topLeft +
        _cell.alignment.alongOffset(inner - child.size as Offset);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final child = this.child;
    xlsxPaintCell(
      context.canvas,
      offset & size,
      _cell.cell,
      zoom: _cell.zoom,
      borders: _cell.borders,
      gridlines: _cell.gridlines,
      highlight: _cell.highlight,
    );
    if (child == null) {
      return;
    }
    final at = (child.parentData! as BoxParentData).offset;
    if (_cell.clip) {
      layer = context.pushClipRect(
        needsCompositing,
        offset,
        Offset.zero & size,
        (context, offset) => context.paintChild(child, offset + at),
        oldLayer: layer as ClipRectLayer?,
      );
    } else {
      layer = null;
      context.paintChild(child, offset + at);
    }
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    final at = (child.parentData! as BoxParentData).offset;
    transform.translateByDouble(at.dx, at.dy, 0, 1);
  }

  @override
  bool hitTestSelf(Offset position) => true;

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final child = this.child;
    return child != null &&
        result.addWithPaintOffset(
          offset: (child.parentData! as BoxParentData).offset,
          position: position,
          hitTest: (result, position) =>
              child.hitTest(result, position: position),
        );
  }

  @override
  MouseCursor get cursor => _cell.cursor;

  @override
  PointerEnterEventListener? get onEnter => null;

  @override
  PointerExitEventListener? get onExit => null;

  @override
  bool get validForMouseTracker => attached;
}
