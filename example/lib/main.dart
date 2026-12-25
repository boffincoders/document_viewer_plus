import 'dart:io';

import 'package:document_viewer_plus/document_viewer_plus.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'apps/apps.dart';

void main() => runApp(const DocumentViewerPlusExample());

/// The extensions the "Open file" picker offers.
const List<String> pickableExtensions = [
  'pdf',
  'docx',
  'doc',
  'pptx',
  'ppt',
  'xlsx',
  'xls',
  'csv',
  'txt',
  'md',
];

/// A document picked from the device: its name and where to read it.
typedef PickedDocument = ({String name, DocumentSource source});

/// Asks the user for a document, or returns null when they cancel.
typedef DocumentPicker = Future<PickedDocument?> Function();

/// Picks a document with the system file picker.
///
/// Phones give a local copy of the file, which the viewer reads from disk;
/// the web gives the bytes.
Future<PickedDocument?> pickDeviceDocument() async {
  final file = await FilePicker.pickFile(
    type: FileType.custom,
    allowedExtensions: pickableExtensions,
  );
  if (file == null) {
    return null;
  }
  final path = kIsWeb ? null : file.path;
  return (
    name: file.name,
    source: path != null
        ? DocumentSource.file(path)
        : DocumentSource.bytes(await file.readAsBytes(), name: file.name),
  );
}

/// The documents bundled in assets/documents.
///
/// `sample.pdf` stays first: the gallery test reads that item's page count.
/// The colorful samples follow it, so they are on the first screen.
const List<String> bundledDocuments = [
  'sample.pdf',
  'colorful.pdf',
  'colorful.pptx',
  'colorful.xlsx',
  'colorful.docx',
  'rotated.pdf',
  'encrypted.pdf',
  'corrupt.pdf',
  'features.pptx',
  'features.xlsx',
  'features.docx',
  'report.docx',
  'article.pdf',
  'sample.docx',
  'sample.pptx',
  'sample.xlsx',
  'sample.xls',
  'sample.ppt',
  'sample.doc',
  'formatted.doc',
  'drawings.doc',
  'sample.md',
  'sample.csv',
  'sample.txt',
];

/// Where each document was left, so it opens there again. An app would store
/// `position.toJson()` instead of keeping it in memory.
final Map<String, DocumentPosition> readingPositions = {};

/// The Word documents that were left in reading mode.
final Set<String> readingModes = {};

/// The highlights made in each PDF. An app would store `highlight.toJson()`
/// of each of them.
final Map<String, List<DocumentHighlight>> savedHighlights = {};

/// A gallery of thumbnails that opens each document in a full viewer.
class DocumentViewerPlusExample extends StatelessWidget {
  /// Creates the example app.
  const DocumentViewerPlusExample({
    super.key,
    this.pickDocument = pickDeviceDocument,
  });

  /// Opens the system file picker; tests pass their own.
  final DocumentPicker pickDocument;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'document_viewer_plus',
      theme: ThemeData(colorSchemeSeed: const Color(0xFF1F5499)),
      darkTheme: ThemeData(
        colorSchemeSeed: const Color(0xFF1F5499),
        brightness: Brightness.dark,
      ),
      home: _linkedApp ?? GalleryPage(pickDocument: pickDocument),
    );
  }
}

/// On the web, the example app named in the address, as in `?app=chat`.
Widget? get _linkedApp {
  final id = kIsWeb ? Uri.base.queryParameters['app'] : null;
  for (final app in exampleApps) {
    if (app.id == id) {
      return Builder(builder: app.builder);
    }
  }
  return null;
}

/// An entry in the gallery.
class GalleryItem {
  /// Creates an entry.
  const GalleryItem(this.title, this.source);

  /// The label under the thumbnail.
  final String title;

  /// The document.
  final DocumentSource source;
}

/// Copies the bundled documents to local files, so the gallery shows file
/// sources (the most common case) plus one in-memory source.
///
/// The web has no local files: there the documents are bytes, plus one
/// network source downloaded from the app's own origin.
Future<List<GalleryItem>> loadGallery() async {
  if (kIsWeb) {
    return [
      for (final name in bundledDocuments)
        GalleryItem(
          name,
          DocumentSource.bytes(
            (await rootBundle.load('assets/documents/$name')).buffer
                .asUint8List(),
            name: name,
            id: 'bundled-$name',
          ),
        ),
      GalleryItem(
        'article.pdf (URL)',
        DocumentSource.network(
          Uri.base.resolve('assets/assets/documents/article.pdf'),
        ),
      ),
    ];
  }
  final dir = await getApplicationDocumentsDirectory();
  final items = <GalleryItem>[];
  for (final name in bundledDocuments) {
    final data = await rootBundle.load('assets/documents/$name');
    final file = File('${dir.path}/$name');
    await file.writeAsBytes(data.buffer.asUint8List(), flush: true);
    items.add(GalleryItem(name, DocumentSource.file(file.path)));
  }
  // In-memory sources, as an app gets them from a database or an API.
  for (final name in [
    'sample.pdf',
    'sample.docx',
    'sample.pptx',
    'sample.xlsx',
    'sample.xls',
    'sample.doc',
  ]) {
    final bytes = await rootBundle.load('assets/documents/$name');
    items.add(
      GalleryItem(
        '$name (bytes)',
        DocumentSource.bytes(
          bytes.buffer.asUint8List(),
          name: name,
          id: 'bundled-bytes-$name',
        ),
      ),
    );
  }
  return items;
}

/// Shows a thumbnail for every document.
class GalleryPage extends StatefulWidget {
  /// Creates the gallery.
  const GalleryPage({super.key, this.pickDocument = pickDeviceDocument});

  /// Asks the user for a document to open.
  final DocumentPicker pickDocument;

  @override
  State<GalleryPage> createState() => _GalleryPageState();
}

class _GalleryPageState extends State<GalleryPage> {
  late Future<List<GalleryItem>> _items = loadGallery();

  /// Draws Word documents with Flutter instead of a WebView, or goes back.
  ///
  /// Windows and Linux have no WebView and always draw them with Flutter. An
  /// app sets this once, before it shows documents.
  void _toggleWordWithoutWebView() {
    setState(() {
      DocumentRenderer.configure(
        DocumentRendererConfig(
          docxWithoutWebView: !DocumentRenderer.config.docxWithoutWebView,
        ),
      );
    });
  }

  Future<void> _clearCache() async {
    await DocumentRenderer.clearCache();
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Thumbnail cache cleared')));
    setState(() => _items = loadGallery());
  }

  Future<void> _openFile() async {
    final PickedDocument? picked;
    try {
      picked = await widget.pickDocument();
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open the file picker')),
        );
      }
      return;
    }
    if (picked == null || !mounted) {
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ViewerPage(title: picked!.name, source: picked.source),
      ),
    );
  }

  Future<void> _openUrl() async {
    final url = await showDialog<String>(
      context: context,
      builder: (context) => const _UrlDialog(),
    );
    final uri = url == null ? null : Uri.tryParse(url.trim());
    if (uri == null || !mounted) {
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ViewerPage(
          title: uri.pathSegments.lastOrNull ?? 'Document',
          source: DocumentSource.network(uri),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Documents'),
        actions: [
          IconButton(
            key: const ValueKey('example-apps'),
            tooltip: 'Example apps',
            icon: const Icon(Icons.apps),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const ExampleAppsPage()),
            ),
          ),
          IconButton(
            tooltip: 'Open file',
            icon: const Icon(Icons.folder_open_outlined),
            onPressed: _openFile,
          ),
          IconButton(
            tooltip: 'Open URL',
            icon: const Icon(Icons.link),
            onPressed: _openUrl,
          ),
          PopupMenuButton<VoidCallback>(
            key: const ValueKey('gallery-menu'),
            onSelected: (action) => action(),
            itemBuilder: (context) => [
              CheckedPopupMenuItem(
                value: _toggleWordWithoutWebView,
                checked: DocumentRenderer.config.docxWithoutWebView,
                child: const Text('Word without WebView'),
              ),
              PopupMenuItem(
                value: _clearCache,
                child: const Text('Clear thumbnail cache'),
              ),
            ],
          ),
        ],
      ),
      body: FutureBuilder<List<GalleryItem>>(
        future: _items,
        builder: (context, snapshot) {
          final items = snapshot.data;
          if (items == null) {
            return const Center(child: CircularProgressIndicator());
          }
          return GridView.builder(
            // New thumbnails when Word documents are drawn another way.
            key: ValueKey(DocumentRenderer.config.docxWithoutWebView),
            padding: const EdgeInsets.all(16),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 180,
              mainAxisSpacing: 16,
              crossAxisSpacing: 16,
              childAspectRatio: 0.62,
            ),
            itemCount: items.length,
            itemBuilder: (context, index) => _GalleryTile(item: items[index]),
          );
        },
      ),
    );
  }
}

class _GalleryTile extends StatelessWidget {
  const _GalleryTile({required this.item});

  final GalleryItem item;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      key: ValueKey('tile-${item.title}'),
      borderRadius: BorderRadius.circular(8),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ViewerPage(title: item.title, source: item.source),
        ),
      ),
      child: Column(
        children: [
          Expanded(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(8),
              ),
              child: LayoutBuilder(
                builder: (context, constraints) => DocumentThumbnail(
                  source: item.source,
                  width: constraints.maxWidth,
                  height: constraints.maxHeight,
                  semanticLabel: 'First page of ${item.title}',
                  // Decorates the rendered page; return any widget to
                  // replace it.
                  thumbnailBuilder: (context, image, png) => Stack(
                    fit: StackFit.expand,
                    children: [
                      image,
                      Positioned(
                        left: 6,
                        bottom: 6,
                        child: _FormatBadge(title: item.title),
                      ),
                    ],
                  ),
                  errorBuilder: (context, error) => Center(
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Text(
                        error.code == DocumentErrorCode.passwordRequired
                            ? 'Locked'
                            : DefaultDocumentError.describe(error.code),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        ],
      ),
    );
  }
}

/// A small label with the document's format, drawn on its thumbnail.
class _FormatBadge extends StatelessWidget {
  const _FormatBadge({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // 'sample.pdf (bytes)' has the format PDF.
    final label = title.split(' ').first.split('.').last.toUpperCase();
    return DecoratedBox(
      key: ValueKey('badge-$title'),
      decoration: BoxDecoration(
        color: scheme.primary,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Text(
          label,
          style: TextStyle(
            color: scheme.onPrimary,
            fontSize: 10,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

/// A full-screen viewer: the package's toolbar (name, zoom, search,
/// summary) on top and page navigation at the bottom.
class ViewerPage extends StatefulWidget {
  /// Creates the viewer page.
  const ViewerPage({super.key, required this.title, required this.source});

  /// The app bar title.
  final String title;

  /// The document.
  final DocumentSource source;

  @override
  State<ViewerPage> createState() => _ViewerPageState();
}

class _ViewerPageState extends State<ViewerPage> {
  final DocumentController _controller = DocumentController();
  late final bool _startsReading = readingModes.contains(widget.title);
  bool _overlays = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_rememberReadingMode);
  }

  /// A position belongs to pages or to reading mode, so keep both.
  void _rememberReadingMode() {
    if (_controller.readingMode) {
      readingModes.add(widget.title);
    } else {
      readingModes.remove(widget.title);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: DocumentViewer(
        source: widget.source,
        controller: _controller,
        // Word documents only: text that fits the screen instead of pages.
        readingMode: _startsReading,
        initialPosition: readingPositions[widget.title],
        onPositionChanged: (position) =>
            readingPositions[widget.title] = position,
        // Select text in a PDF and choose Highlight. Tap a highlight to change
        // or remove it.
        initialHighlights: savedHighlights[widget.title] ?? const [],
        onHighlightsChanged: (highlights) =>
            savedHighlights[widget.title] = highlights,
        // The built-in toolbar, plus one app action. Turn controls off
        // with showZoom, showSearch, and so on.
        toolbar: DocumentToolbarOptions(
          title: widget.title,
          summarySentences: 4,
          actions: [
            DocumentToolbarAction(
              icon: Icons.info_outline,
              tooltip: 'About this document',
              onPressed: () {
                final info = _controller.info;
                final message = info == null
                    ? 'Still opening ${widget.title}'
                    : '${info.format.name.toUpperCase()} · '
                          '${info.pageCount} pages';
                ScaffoldMessenger.of(context)
                    .showSnackBar(SnackBar(content: Text(message)));
              },
            ),
          ],
        ),
        // A stamp on every page; it moves and scales with the page.
        pageOverlayBuilder: _overlays
            ? (context, page) => Align(
                alignment: Alignment.topRight,
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Text(
                    'PAGE ${page.pageIndex + 1}',
                    key: ValueKey('page-overlay-${page.pageIndex}'),
                    style: const TextStyle(
                      color: Color(0x99C62828),
                      fontWeight: FontWeight.w800,
                      letterSpacing: 2,
                    ),
                  ),
                ),
              )
            : null,
        // One layer over the whole viewer, rebuilt as the controller changes.
        overlayBuilder: _overlays
            ? (context, controller) => Align(
                alignment: Alignment.bottomRight,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Chip(
                    key: const ValueKey('viewer-overlay'),
                    label: Text(
                      '${controller.info?.format.name.toUpperCase() ?? ''} '
                      '· ${(100 * (controller.zoom ?? 1)).round()}%',
                    ),
                  ),
                ),
              )
            : null,
        errorBuilder: (context, error) =>
            error.code == DocumentErrorCode.passwordRequired
            ? _PasswordPrompt(
                wrongPassword: error.message.contains('not correct'),
                onSubmit: (password) => _controller.reload(password: password),
              )
            : Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.error_outline, size: 40),
                    const SizedBox(height: 12),
                    Text(DefaultDocumentError.describe(error.code)),
                    if (error.code == DocumentErrorCode.network) ...[
                      const SizedBox(height: 12),
                      FilledButton(
                        onPressed: _controller.reload,
                        child: const Text('Retry'),
                      ),
                    ],
                  ],
                ),
              ),
      ),
      bottomNavigationBar: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) {
          final count = _controller.pageCount;
          return BottomAppBar(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                IconButton(
                  key: const ValueKey('previous-page'),
                  tooltip: 'Previous page',
                  icon: const Icon(Icons.chevron_left),
                  onPressed: _controller.hasPreviousPage
                      ? _controller.previousPage
                      : null,
                ),
                Text(
                  count == null ? '–' : '${_controller.pageIndex + 1} / $count',
                  key: const ValueKey('page-indicator'),
                ),
                IconButton(
                  key: const ValueKey('overlay-toggle'),
                  tooltip: _overlays ? 'Hide overlays' : 'Show overlays',
                  isSelected: _overlays,
                  icon: const Icon(Icons.layers_outlined),
                  selectedIcon: const Icon(Icons.layers),
                  onPressed: () => setState(() => _overlays = !_overlays),
                ),
                IconButton(
                  key: const ValueKey('next-page'),
                  tooltip: 'Next page',
                  icon: const Icon(Icons.chevron_right),
                  onPressed: _controller.hasNextPage
                      ? _controller.nextPage
                      : null,
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _PasswordPrompt extends StatefulWidget {
  const _PasswordPrompt({required this.onSubmit, required this.wrongPassword});

  final ValueChanged<String> onSubmit;
  final bool wrongPassword;

  @override
  State<_PasswordPrompt> createState() => _PasswordPromptState();
}

class _PasswordPromptState extends State<_PasswordPrompt> {
  final TextEditingController _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Scrolls when the keyboard and the error line leave little vertical room.
    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 320),
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.lock_outline, size: 40),
                      const SizedBox(height: 12),
                      const Text('This document is password protected.'),
                      const SizedBox(height: 12),
                      TextField(
                        key: const ValueKey('password-field'),
                        controller: _text,
                        obscureText: true,
                        textInputAction: TextInputAction.done,
                        decoration: InputDecoration(
                          labelText: 'Password',
                          errorText: widget.wrongPassword
                              ? 'Wrong password'
                              : null,
                        ),
                        onSubmitted: widget.onSubmit,
                      ),
                      const SizedBox(height: 12),
                      FilledButton(
                        key: const ValueKey('unlock'),
                        onPressed: () => widget.onSubmit(_text.text),
                        child: const Text('Unlock'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _UrlDialog extends StatefulWidget {
  const _UrlDialog();

  @override
  State<_UrlDialog> createState() => _UrlDialogState();
}

class _UrlDialogState extends State<_UrlDialog> {
  final TextEditingController _text = TextEditingController(text: 'https://');

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Open a PDF URL'),
      content: TextField(
        controller: _text,
        keyboardType: TextInputType.url,
        autofocus: true,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _text.text),
          child: const Text('Open'),
        ),
      ],
    );
  }
}
