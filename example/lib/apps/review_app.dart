/// Review a document: pin notes and put stamps on its pages, drag them into
/// place, and change their color, style and size. They move and scale with
/// the page.
///
/// Run it on its own with `flutter run -t lib/apps/review_app.dart`.
library;

import 'package:document_viewer_plus/document_viewer_plus.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import 'sample_documents.dart';

void main() => runApp(
  MaterialApp(
    title: 'Review and approve',
    theme: ThemeData(colorSchemeSeed: const Color(0xFFB8860B)),
    home: const ReviewPage(),
  ),
);

/// The colors a mark can have, with names for screen readers.
const Map<String, Color> _colors = {
  'Green': Color(0xFF2E7D32),
  'Red': Color(0xFFC62828),
  'Blue': Color(0xFF1565C0),
  'Amber': Color(0xFFF9A825),
};

/// The words a stamp can show.
const List<String> _stampTexts = ['APPROVED', 'REJECTED', 'DRAFT'];

/// A note or a stamp on a page.
///
/// The place and the size are fractions of the page, so a mark looks the same
/// at every zoom level. An app would save these fields with the document.
class _Mark {
  _Mark({
    required this.page,
    required this.at,
    required this.text,
    required this.color,
    required this.size,
    required this.filled,
    required this.isStamp,
  });

  final int page;
  final bool isStamp;

  /// The center of the mark.
  Offset at;
  String text;
  Color color;

  /// The height of the pin or the text, as a fraction of the page's width.
  double size;
  bool filled;
}

/// Reviews one document.
class ReviewPage extends StatefulWidget {
  /// Creates the page.
  const ReviewPage({super.key});

  @override
  State<ReviewPage> createState() => _ReviewPageState();
}

class _ReviewPageState extends State<ReviewPage> {
  final Future<SampleDocument> _document = loadSampleDocuments().then(
    (documents) => documents.first,
  );
  final DocumentController _controller = DocumentController();
  final List<_Mark> _marks = [];

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// A place in the part of the page the reader sees, [across] its width.
  Offset _inView(double across) {
    // Marks start a little below the top of the view.
    const below = 0.12;
    final top = _controller.position?.pageOffset ?? 0;
    return Offset(across, (top + below).clamp(0, 1));
  }

  Future<void> _addNote() async {
    final text = await showDialog<String>(
      context: context,
      builder: (_) => const _NoteDialog(),
    );
    if (mounted && text != null && text.trim().isNotEmpty) {
      setState(
        () => _marks.add(
          _Mark(
            page: _controller.pageIndex,
            at: _inView(0.5),
            text: text.trim(),
            color: _colors['Red']!,
            size: 0.08,
            filled: true,
            isStamp: false,
          ),
        ),
      );
    }
  }

  void _addStamp() => setState(
    () => _marks.add(
      _Mark(
        page: _controller.pageIndex,
        at: _inView(0.75),
        text: _stampTexts.first,
        color: _colors['Green']!,
        size: 0.05,
        filled: false,
        isStamp: true,
      ),
    ),
  );

  Future<void> _edit(_Mark mark) => showModalBottomSheet<void>(
    context: context,
    // Leaves the page in view, so every change can be seen on it.
    barrierColor: Colors.transparent,
    builder: (_) => _MarkEditor(
      mark: mark,
      onChanged: () => setState(() {}),
      onDelete: () => setState(() => _marks.remove(mark)),
    ),
  );

  Widget _pageOverlay(BuildContext context, DocumentPageOverlay page) {
    final Size(:width, :height) = page.size;
    return Stack(
      children: [
        for (final mark in _marks)
          if (mark.page == page.pageIndex)
            Positioned(
              key: ObjectKey(mark),
              left: mark.at.dx * width,
              top: mark.at.dy * height,
              child: FractionalTranslation(
                translation: const Offset(-0.5, -0.5),
                child: _DragHandle(
                  onTap: () => _edit(mark),
                  onDrag: (delta) => setState(
                    () => mark.at = Offset(
                      (mark.at.dx + delta.dx / width).clamp(0, 1),
                      (mark.at.dy + delta.dy / height).clamp(0, 1),
                    ),
                  ),
                  child: _MarkView(mark: mark, pageWidth: width),
                ),
              ),
            ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: FutureBuilder(
        future: _document,
        builder: (context, snapshot) {
          final document = snapshot.data;
          if (document == null) {
            return const Center(child: CircularProgressIndicator());
          }
          return DocumentViewer(
            source: document.source,
            controller: _controller,
            toolbar: DocumentToolbarOptions(title: document.title),
            pageOverlayBuilder: _pageOverlay,
          );
        },
      ),
      bottomNavigationBar: BottomAppBar(
        child: ListenableBuilder(
          listenable: _controller,
          builder: (context, _) => Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              TextButton.icon(
                icon: const Icon(Icons.push_pin_outlined),
                label: const Text('Add note'),
                onPressed: _controller.isReady ? _addNote : null,
              ),
              TextButton.icon(
                icon: const Icon(Icons.approval_outlined),
                label: const Text('Add stamp'),
                onPressed: _controller.isReady ? _addStamp : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Reports drags and taps on [child].
class _DragHandle extends StatelessWidget {
  const _DragHandle({
    required this.onTap,
    required this.onDrag,
    required this.child,
  });

  final VoidCallback onTap;
  final ValueChanged<Offset> onDrag;
  final Widget child;

  /// How far a finger moves before a drag starts. Shorter than the default,
  /// so the mark moves instead of the document below it.
  static const double _slop = 4;

  @override
  Widget build(BuildContext context) {
    return MediaQuery(
      data: MediaQuery.of(context).copyWith(
        gestureSettings: const DeviceGestureSettings(touchSlop: _slop),
      ),
      child: MouseRegion(
        cursor: SystemMouseCursors.move,
        child: GestureDetector(
          // Keeps the mark under the finger from the first movement.
          dragStartBehavior: DragStartBehavior.down,
          onTap: onTap,
          onPanUpdate: (details) => onDrag(details.delta),
          child: child,
        ),
      ),
    );
  }
}

/// Draws a pin for a note, or a stamp.
class _MarkView extends StatelessWidget {
  const _MarkView({required this.mark, required this.pageWidth});

  final _Mark mark;
  final double pageWidth;

  @override
  Widget build(BuildContext context) {
    final _Mark(:color, :filled) = mark;
    final fontSize = mark.size * pageWidth;
    if (!mark.isStamp) {
      // A mouse over the pin shows the note; a tap opens it.
      return Tooltip(
        message: mark.text,
        child: Icon(
          filled ? Icons.push_pin : Icons.push_pin_outlined,
          color: color,
          size: fontSize,
        ),
      );
    }
    final onColor =
        ThemeData.estimateBrightnessForColor(color) == Brightness.dark
        ? Colors.white
        : Colors.black;
    final view = Container(
      padding: EdgeInsets.symmetric(
        horizontal: fontSize * 0.6,
        vertical: fontSize * 0.3,
      ),
      decoration: BoxDecoration(
        color: filled ? color : Colors.white.withValues(alpha: 0.8),
        border: Border.all(color: color, width: fontSize * 0.12),
        borderRadius: BorderRadius.circular(fontSize * 0.3),
      ),
      child: Text(
        mark.text,
        // The text belongs to the page, so only the page's size changes it.
        textScaler: TextScaler.noScaling,
        style: TextStyle(
          fontSize: fontSize,
          color: filled ? onColor : color,
          fontWeight: FontWeight.w900,
          letterSpacing: fontSize * 0.1,
        ),
      ),
    );
    return Transform.rotate(angle: -0.12, child: view);
  }
}

/// Shows a note's text, and changes the color, style and size of a mark.
class _MarkEditor extends StatefulWidget {
  const _MarkEditor({
    required this.mark,
    required this.onChanged,
    required this.onDelete,
  });

  final _Mark mark;
  final VoidCallback onChanged;
  final VoidCallback onDelete;

  @override
  State<_MarkEditor> createState() => _MarkEditorState();
}

class _MarkEditorState extends State<_MarkEditor> {
  static const double _minSize = 0.02;
  static const double _maxSize = 0.12;

  void _change(VoidCallback change) {
    setState(change);
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final mark = widget.mark;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (mark.isStamp)
              Wrap(
                spacing: 8,
                children: [
                  for (final text in _stampTexts)
                    ChoiceChip(
                      label: Text(text),
                      selected: mark.text == text,
                      onSelected: (_) => _change(() => mark.text = text),
                    ),
                ],
              )
            else
              Text(mark.text, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                for (final MapEntry(key: name, value: color) in _colors.entries)
                  IconButton(
                    tooltip: name,
                    isSelected: mark.color == color,
                    icon: Icon(Icons.circle, color: color),
                    selectedIcon: Icon(Icons.check_circle, color: color),
                    onPressed: () => _change(() => mark.color = color),
                  ),
                FilterChip(
                  label: const Text('Filled'),
                  selected: mark.filled,
                  onSelected: (filled) => _change(() => mark.filled = filled),
                ),
                IconButton(
                  tooltip: 'Delete',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () {
                    Navigator.pop(context);
                    widget.onDelete();
                  },
                ),
              ],
            ),
            Row(
              children: [
                const Text('Size'),
                Expanded(
                  child: Slider(
                    min: _minSize,
                    max: _maxSize,
                    value: mark.size,
                    onChanged: (size) => _change(() => mark.size = size),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _NoteDialog extends StatefulWidget {
  const _NoteDialog();

  @override
  State<_NoteDialog> createState() => _NoteDialogState();
}

class _NoteDialogState extends State<_NoteDialog> {
  final TextEditingController _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('New note'),
      content: TextField(
        key: const ValueKey('note-text'),
        controller: _text,
        autofocus: true,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _text.text),
          child: const Text('Add'),
        ),
      ],
    );
  }
}
