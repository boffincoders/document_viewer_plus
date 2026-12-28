import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart'
    show DefaultMaterialLocalizations, MaterialLocalizations, SelectionArea;

/// The share of a piece of text that must be level with another for both to
/// be on one line.
const double _sameLine = 0.5;

/// Lets the user select the text of the pages in [child], and reports it to
/// [onChanged].
///
/// Without an `Overlay` and `Localizations` above, which selection needs, [child] is
/// shown without selection.
class OfficeSelectionArea extends StatelessWidget {
  /// Creates the area.
  const OfficeSelectionArea({
    super.key,
    required this.enabled,
    required this.onChanged,
    required this.child,
  });

  /// Whether text can be selected.
  final bool enabled;

  /// Called with the selected text, empty when there is none.
  final void Function(String text)? onChanged;

  /// The pages.
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.maybeLocaleOf(context);
    if (!enabled || locale == null || Overlay.maybeOf(context) == null) {
      return child;
    }
    final area = SelectionArea(
      onSelectionChanged: (content) =>
          onChanged?.call(content?.plainText ?? ''),
      child: child,
    );
    if (Localizations.of<MaterialLocalizations>(
          context,
          MaterialLocalizations,
        ) !=
        null) {
      return area;
    }
    // An app without Material widgets gets the copy menu in English.
    const delegate = DefaultMaterialLocalizations.delegate;
    return Localizations.override(
      context: context,
      locale: delegate.isSupported(locale) ? null : const Locale('en'),
      delegates: const [delegate],
      // The pages keep the direction of the app.
      child: Directionality(
        textDirection: Directionality.of(context),
        child: area,
      ),
    );
  }
}

/// One page inside an [OfficeSelectionArea]. Text copied from several
/// paragraphs or cells keeps a line break or a tab between them.
class OfficeSelectionPage extends StatefulWidget {
  /// Creates a page.
  const OfficeSelectionPage({super.key, required this.child});

  /// The page.
  final Widget child;

  @override
  State<OfficeSelectionPage> createState() => _OfficeSelectionPageState();
}

class _OfficeSelectionPageState extends State<OfficeSelectionPage> {
  final _PageSelection _delegate = _PageSelection();

  @override
  void dispose() {
    _delegate.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      SelectionContainer.maybeOf(context) == null
      ? widget.child
      : SelectionContainer(delegate: _delegate, child: widget.child);
}

/// How far apart, in pixels, the edges of pieces of text that are level with
/// each other may be, as in Flutter's own order.
const double _levelRoom = 3;

class _PageSelection extends StaticSelectionContainerDelegate {
  /// Where each piece of text is on the screen, while sorting. A large sheet
  /// adds hundreds at once, and finding the place of one is slow.
  final Map<Selectable, Rect> _places = Map.identity();

  Rect _placeOf(Selectable selectable) {
    if (_places.isEmpty) {
      // Text moves between frames, so the places are only good for now.
      scheduleMicrotask(_places.clear);
    }
    return _places[selectable] ??= _boundsOf(selectable);
  }

  @override
  void didChangeSelectables() {
    _places.clear();
    super.didChangeSelectables();
  }

  @override
  Comparator<Selectable> get compareOrder => _compareOnScreen;

  /// Reading order: from top to bottom, and from left to right for text that
  /// is level.
  int _compareOnScreen(Selectable first, Selectable second) {
    final a = _placeOf(first);
    final b = _placeOf(second);
    final level =
        (a.top - b.top < _levelRoom && a.bottom - b.bottom > -_levelRoom) ||
        (b.top - a.top < _levelRoom && b.bottom - a.bottom > -_levelRoom);
    if (!level) {
      return (a.top - b.top).abs() > _levelRoom
          ? a.top.compareTo(b.top)
          : a.bottom.compareTo(b.bottom);
    }
    if (a.left - b.left < precisionErrorTolerance &&
        a.right - b.right > -precisionErrorTolerance) {
      return -1;
    }
    if (b.left - a.left < precisionErrorTolerance &&
        b.right - a.right > -precisionErrorTolerance) {
      return 1;
    }
    return (a.left - b.left).abs() > precisionErrorTolerance
        ? a.left.compareTo(b.left)
        : a.right.compareTo(b.right);
  }

  static Rect _boundsOf(Selectable selectable) => MatrixUtils.transformRect(
    selectable.getTransformTo(null),
    selectable.boundingBoxes.reduce((a, b) => a.expandToInclude(b)),
  );

  @override
  SelectedContent? getSelectedContent() {
    final buffer = StringBuffer();
    Rect? before;
    for (final selectable in selectables) {
      final text = selectable.getSelectedContent()?.plainText ?? '';
      if (text.isEmpty) {
        continue;
      }
      final bounds = _boundsOf(selectable);
      if (before != null) {
        final shared =
            (before.bottom < bounds.bottom ? before.bottom : bounds.bottom) -
            (before.top > bounds.top ? before.top : bounds.top);
        final least = before.height < bounds.height
            ? before.height
            : bounds.height;
        buffer.write(shared > least * _sameLine ? '\t' : '\n');
      }
      buffer.write(text);
      before = bounds;
    }
    return buffer.isEmpty
        ? null
        : SelectedContent(plainText: buffer.toString());
  }
}
