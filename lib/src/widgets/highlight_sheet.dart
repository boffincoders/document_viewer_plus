import 'package:material_ui/material_ui.dart';

import '../models/document_highlight.dart';
import 'material_scope.dart';

const double _swatchSize = 40;
const double _swatchGap = 12;
const double _sheetRadius = 16;
const Color _barrierColor = Color(0x33000000);
const Duration _transition = Duration(milliseconds: 200);

/// What the user chose in the highlight sheet: a color, or, when [color] is
/// null, to remove the highlight.
@immutable
class HighlightChoice {
  /// Chooses [color].
  const HighlightChoice(Color this.color);

  /// Chooses to remove the highlight.
  const HighlightChoice.remove() : color = null;

  /// The chosen color, or null to remove the highlight.
  final Color? color;
}

/// The key of the color at [index] in the highlight sheet.
Key highlightColorKey(int index) =>
    ValueKey('document_viewer_plus.highlight.$index');

/// The key of the remove button in the highlight sheet.
const Key highlightRemoveKey = ValueKey(
  'document_viewer_plus.highlight.remove',
);

/// Asks for one of [colors]. With [current], the highlight being changed,
/// it can also be removed. Completes with null when the user closes the
/// sheet.
Future<HighlightChoice?> showHighlightSheet(
  BuildContext context, {
  required List<Color> colors,
  DocumentHighlight? current,
}) => showGeneralDialog<HighlightChoice>(
  context: context,
  barrierDismissible: true,
  barrierLabel: 'Close highlight colors',
  barrierColor: _barrierColor,
  transitionDuration: _transition,
  pageBuilder: (dialogContext, _, _) => materialScope(
    dialogContext,
    Align(
      alignment: Alignment.bottomCenter,
      child: _HighlightSheet(colors: colors, current: current),
    ),
  ),
  transitionBuilder: (context, animation, _, child) => SlideTransition(
    position: Tween(
      begin: const Offset(0, 1),
      end: Offset.zero,
    ).chain(CurveTween(curve: Curves.easeOutCubic)).animate(animation),
    child: child,
  ),
);

class _HighlightSheet extends StatelessWidget {
  const _HighlightSheet({required this.colors, required this.current});

  final List<Color> colors;
  final DocumentHighlight? current;

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surfaceContainerLow,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(_sheetRadius)),
    ),
    clipBehavior: Clip.antiAlias,
    child: SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.all(_sheetRadius),
        child: Wrap(
          spacing: _swatchGap,
          runSpacing: _swatchGap,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final (index, color) in colors.indexed)
              _Swatch(
                key: highlightColorKey(index),
                label: 'Color ${index + 1}',
                color: color,
                selected: color == current?.color,
              ),
            if (current != null)
              IconButton(
                key: highlightRemoveKey,
                tooltip: 'Remove highlight',
                icon: const Icon(Icons.delete_outline),
                onPressed: () =>
                    Navigator.pop(context, const HighlightChoice.remove()),
              ),
          ],
        ),
      ),
    ),
  );
}

class _Swatch extends StatelessWidget {
  const _Swatch({
    super.key,
    required this.label,
    required this.color,
    required this.selected,
  });

  final String label;
  final Color color;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // On white, as it looks on a page.
    final shown = Color.alphaBlend(color, const Color(0xFFFFFFFF));
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: () => Navigator.pop(context, HighlightChoice(color)),
        child: Ink(
          width: _swatchSize,
          height: _swatchSize,
          decoration: BoxDecoration(
            color: shown,
            shape: BoxShape.circle,
            border: Border.all(
              color: selected ? scheme.primary : scheme.outlineVariant,
              width: selected ? 3 : 1,
            ),
          ),
          child: selected
              ? const Icon(Icons.check, color: Color(0xDD000000))
              : null,
        ),
      ),
    );
  }
}
