/// A reading library: covers, progress, and every document opens again where
/// the reader left it.
///
/// Run it on its own with `flutter run -t lib/apps/library_app.dart`.
library;

import 'package:document_viewer_plus/document_viewer_plus.dart';
import 'package:material_ui/material_ui.dart';

import 'sample_documents.dart';

void main() => runApp(
  MaterialApp(
    title: 'Reading library',
    theme: ThemeData(colorSchemeSeed: const Color(0xFF00695C)),
    home: const LibraryPage(),
  ),
);

/// Where the reader is in one document.
typedef _Progress = ({DocumentPosition position, int pageCount});

/// The library's home page.
class LibraryPage extends StatefulWidget {
  /// Creates the page.
  const LibraryPage({super.key});

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  final Future<List<SampleDocument>> _documents = loadSampleDocuments();

  /// Kept in memory here. To keep it between launches, store
  /// `position.toJson()`, for example with shared_preferences.
  final Map<String, _Progress> _progress = {};

  Future<void> _open(SampleDocument document) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _ReaderPage(
          document: document,
          start: _progress[document.title]?.position,
          onProgress: (progress) => _progress[document.title] = progress,
        ),
      ),
    );
    if (mounted) {
      setState(() {}); // Show the new progress.
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('My library')),
      body: FutureBuilder(
        future: _documents,
        builder: (context, snapshot) {
          final documents = snapshot.data;
          if (documents == null) {
            return const Center(child: CircularProgressIndicator());
          }
          return GridView.builder(
            padding: const EdgeInsets.all(16),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 200,
              mainAxisExtent: 270,
              mainAxisSpacing: 16,
              crossAxisSpacing: 16,
            ),
            itemCount: documents.length,
            itemBuilder: (context, index) => _Cover(
              document: documents[index],
              progress: _progress[documents[index].title],
              onTap: () => _open(documents[index]),
            ),
          );
        },
      ),
    );
  }
}

class _Cover extends StatelessWidget {
  const _Cover({
    required this.document,
    required this.progress,
    required this.onTap,
  });

  final SampleDocument document;
  final _Progress? progress;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final page = progress?.position.pageIndex ?? 0;
    final pages = progress?.pageCount;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('cover-${document.title}'),
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: LayoutBuilder(
                builder: (context, box) => DocumentThumbnail(
                  source: document.source,
                  // The cover is the page the reader is on.
                  pageIndex: page,
                  width: box.maxWidth,
                  height: box.maxHeight,
                ),
              ),
            ),
            LinearProgressIndicator(
              value: pages == null ? 0 : (page + 1) / pages,
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    document.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  Text(
                    pages == null
                        ? 'Not started'
                        : 'Continue on page ${page + 1} of $pages',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ReaderPage extends StatefulWidget {
  const _ReaderPage({
    required this.document,
    required this.start,
    required this.onProgress,
  });

  final SampleDocument document;
  final DocumentPosition? start;
  final ValueChanged<_Progress> onProgress;

  @override
  State<_ReaderPage> createState() => _ReaderPageState();
}

class _ReaderPageState extends State<_ReaderPage> {
  final DocumentController _controller = DocumentController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final position = _controller.position;
    final pageCount = _controller.pageCount;
    if (position != null && pageCount != null) {
      widget.onProgress((position: position, pageCount: pageCount));
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // Also remembers a document that was opened but not scrolled.
      onPopInvokedWithResult: (_, _) => _save(),
      child: Scaffold(
        body: DocumentViewer(
          source: widget.document.source,
          controller: _controller,
          toolbar: DocumentToolbarOptions(title: widget.document.title),
          initialPosition: widget.start,
          // Reported shortly after the reader stops scrolling.
          onPositionChanged: (_) => _save(),
        ),
      ),
    );
  }
}
