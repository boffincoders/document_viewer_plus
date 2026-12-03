# Document Viewer Plus — Flutter PDF Viewer, PDF Search & PDF Thumbnails

[![pub package](https://img.shields.io/pub/v/document_viewer_plus.svg)](https://pub.dev/packages/document_viewer_plus)
[![CI](https://github.com/boffincoders/document_viewer_plus/actions/workflows/ci.yml/badge.svg)](https://github.com/boffincoders/document_viewer_plus/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

One small API to **display, search and summarise PDF documents** in a
Flutter app and to **generate PDF thumbnails** (PNG preview images) on
**Android, iOS and the web**, offline, without an external app or a backend.

**[Live demo](https://boffincoders.github.io/document_viewer_plus/demo/)** ·
**[Website and guides](https://boffincoders.github.io/document_viewer_plus/)** ·
**[API reference](https://pub.dev/documentation/document_viewer_plus/latest/)**

<p align="center">
  <img src="https://raw.githubusercontent.com/boffincoders/document_viewer_plus/main/screenshots/pdf-thumbnail-gallery.png" alt="Flutter PDF thumbnail gallery" width="200">
  <img src="https://raw.githubusercontent.com/boffincoders/document_viewer_plus/main/screenshots/pdf-search.png" alt="Flutter PDF viewer with highlighted search matches" width="200">
  <img src="https://raw.githubusercontent.com/boffincoders/document_viewer_plus/main/screenshots/pdf-summary.png" alt="On-device PDF summary with page numbers and keywords" width="200">
</p>

- `DocumentViewer` — scrolling PDF viewer with pinch zoom and page navigation,
  and an optional toolbar (document name, zoom, search, summary).
- `DocumentThumbnail` — a cached preview image of any page, for lists and grids.
- `DocumentRenderer` — PNG thumbnails and page counts without a widget.
- PDF text search with highlighted matches, text extraction and an
  extractive summary made on the device.
- Local files, bytes in memory and HTTP(S) URLs.
- Typed errors for unsupported, damaged and password-protected files.
- Bounded memory and disk thumbnail cache, request de-duplication and a
  limit on concurrent renders.

> DOCX preview is planned for 0.2.0. Version 0.1.x renders PDF only and
> reports other formats as `DocumentErrorCode.unsupportedFormat`.

## Installation

```bash
flutter pub add document_viewer_plus
```

Requirements: Flutter 3.50 (Dart 3.14) or later; Android, iOS 15 or later, or
a modern browser. PDF
rendering uses [PDFium](https://pdfium.googlesource.com/pdfium/) through the
[pdfrx](https://pub.dev/packages/pdfrx) package (WebAssembly on the web; both
the JavaScript and the `--wasm` web builds work).

## Flutter PDF viewer

```dart
import 'package:document_viewer_plus/document_viewer_plus.dart';

DocumentViewer.file(path: '/path/to/report.pdf');
```

Other sources:

```dart
DocumentViewer.bytes(bytes: pdfBytes, name: 'report.pdf');

DocumentViewer.network(
  uri: Uri.parse('https://example.com/report.pdf'),
  headers: {'Authorization': 'Bearer $token'},
);
```

### Built-in toolbar: name, zoom, search and summary

Pass `toolbar` to show a toolbar above the document with the document name,
the page indicator, zoom buttons, search and an on-device summary. A back
button appears when the route can be popped. Each control can be turned off:

```dart
DocumentViewer.file(
  path: path,
  toolbar: const DocumentToolbarOptions(
    title: 'Annual report.pdf',
    showZoom: true,
    showSearch: true,
    showSummary: false, // hide the summary button
  ),
);
```

Without `toolbar` (the default) the viewer shows the document alone, so you
can build your own controls on `DocumentController`. To place the toolbar
somewhere else, build `DocumentToolbar(controller: controller)` yourself.
The toolbar uses Material widgets and works in apps built with
`package:flutter/material.dart` or `package:material_ui`; its labels are in
English.

### Page navigation and zoom

Page indices are zero-based everywhere.

```dart
class ReportPage extends StatefulWidget {
  const ReportPage({super.key, required this.path});

  final String path;

  @override
  State<ReportPage> createState() => _ReportPageState();
}

class _ReportPageState extends State<ReportPage> {
  final controller = DocumentController();

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: ListenableBuilder(
          listenable: controller,
          builder: (context, _) => Text(
            controller.isReady
                ? 'Page ${controller.pageIndex + 1} of ${controller.pageCount}'
                : 'Loading…',
          ),
        ),
        actions: [
          IconButton(icon: const Icon(Icons.zoom_in), onPressed: controller.zoomIn),
          IconButton(icon: const Icon(Icons.navigate_next), onPressed: controller.nextPage),
        ],
      ),
      body: DocumentViewer.file(path: widget.path, controller: controller),
    );
  }
}
```

`DocumentController` exposes `state`, `info`, `error`, `pageIndex`,
`pageCount`, `zoom`, `goToPage`, `nextPage`, `previousPage`, `setZoom`,
`zoomIn`, `zoomOut` and `reload`.

### Loading, errors and passwords

```dart
DocumentViewer.file(
  path: path,
  controller: controller,
  loadingBuilder: (context) => const Center(child: CircularProgressIndicator()),
  errorBuilder: (context, error) => switch (error.code) {
    DocumentErrorCode.passwordRequired => PasswordForm(
        onSubmit: (password) => controller.reload(password: password),
      ),
    _ => Center(child: Text(DefaultDocumentError.describe(error.code))),
  },
);
```

Error codes: `unsupportedFormat`, `fileNotFound`, `invalidFile`,
`passwordRequired`, `network`, `tooLarge`, `pageOutOfRange`, `renderFailed`,
`noText` and `cancelled`. Messages never include document contents.

## PDF search, text extraction and summary

Search the open document through its controller. Every match is
highlighted, the current one in a stronger color, and the viewer scrolls to
it:

```dart
final count = await controller.search('storage tank');
print('${controller.currentMatchIndex! + 1} of $count');

await controller.nextMatch(); // wraps to the first match at the end
await controller.previousMatch();
controller.clearSearch();
```

Matching ignores case by default (`caseSensitive: true` to change it), and
spaces in the query match line breaks, so phrases are found across lines.
Set `searchHighlightColor` and `activeSearchHighlightColor` on
`DocumentViewer` to change the highlight colors.

Without a widget, `DocumentRenderer` searches, extracts and summarises a
source:

```dart
final matches = await DocumentRenderer.search(source, 'invoice');
for (final match in matches) {
  print('Page ${match.pageIndex + 1}: ${match.context}');
}

final text = await DocumentRenderer.extractText(source);
print(text.pages.first);

final summary = await DocumentRenderer.summarize(source, maxSentences: 3);
for (final sentence in summary.sentences) {
  print('p. ${sentence.pageIndex! + 1}: ${sentence.text}');
}
print(summary.keywords); // [tank, water, rainwater, ...]
```

The summary is **extractive**: it picks the most representative sentences
of the document (weighted by how characteristic their words are, skipping
headings and near-duplicates) and returns them in reading order. It runs
entirely on the device with no model download and no network request. It
does not rewrite or paraphrase text. Stop words are English by default;
pass your own to `DocumentSummarizer` for other languages:

```dart
final summary = await DocumentRenderer.summarize(
  source,
  summarizer: DocumentSummarizer(stopWords: {...englishStopWords, 'page'}),
);
```

Scanned PDFs without a text layer have no text: search finds nothing and
`summarize` throws `DocumentErrorCode.noText`. OCR is not included.

## PDF thumbnail generation

As a widget (rendered at the device pixel ratio, cached, and cancelled when it
scrolls out of a list):

```dart
DocumentThumbnail.file(
  path: '/path/to/report.pdf',
  width: 120,
  height: 160,
  pageIndex: 0,
);
```

As PNG bytes, for uploads or your own caching:

```dart
final Uint8List png = await DocumentRenderer.thumbnail(
  source: DocumentSource.file(path),
  pageIndex: 0,
  maxWidth: 300,
  maxHeight: 400,
);
```

The image fits inside `maxWidth` x `maxHeight` pixels and keeps the page's
aspect ratio, including rotated pages.

Document information without rendering a page:

```dart
final info = await DocumentRenderer.inspect(DocumentSource.file(path));
print('${info.format.name}: ${info.pageCount} pages');
```

## Capability matrix

| Feature | PDF (0.1.x) | DOCX |
| --- | --- | --- |
| Viewer with scrolling and pinch zoom | Yes | Planned (0.2.0) |
| Page count and page navigation | Yes | Planned |
| Thumbnail of any page | Yes | First preview only, planned |
| Password-protected documents | Yes | — |
| Text search with highlights | Yes | Planned |
| Text extraction and on-device summary | Yes | Planned |
| Local file, bytes, HTTP(S) URL | Yes | Planned |

| Platform | Status |
| --- | --- |
| Android | Supported |
| iOS 15+ | Supported |
| Web (JavaScript and WebAssembly builds) | Supported; no local file paths |
| macOS, Windows, Linux | Not supported yet |

Check support at runtime with `DocumentRenderer.isSupported(format)` and
`DocumentRenderer.capabilitiesOf(format)`.

## Offline viewing, caching and privacy

- File and byte sources work offline (for example in airplane mode). Network
  sources need connectivity and are downloaded into memory.
- Thumbnails are cached in memory (32 MiB by default) and, on Android and
  iOS, in the app's private cache directory (100 MiB by default). The web
  uses the memory cache only. Cache file names are SHA-256 hashes,
  so file paths and URLs never appear on disk. Cache keys for files include
  the size and modification time, so edited files are re-rendered.
- Request headers are part of the cache key only as a hash: different
  credentials never share cached thumbnails.
- Clear the cache at any time, for example on sign-out:

  ```dart
  await DocumentRenderer.clearCache();
  ```

- Adjust limits once at startup:

  ```dart
  DocumentRenderer.configure(
    const DocumentRendererConfig(
      maxDocumentBytes: 50 * 1024 * 1024,
      memoryCacheBytes: 16 * 1024 * 1024,
      diskCacheBytes: 0, // memory cache only
      maxConcurrentRenders: 2,
      downloadTimeout: Duration(seconds: 60),
    ),
  );
  ```

## Permissions

- **Network sources on Android** need
  `<uses-permission android:name="android.permission.INTERNET"/>` in
  `android/app/src/main/AndroidManifest.xml` (debug builds add it
  automatically). Plain `http://` URLs also need cleartext traffic to be
  allowed; prefer `https://`.
- **iOS** needs no extra keys for `https://` URLs. Plain `http://` URLs need
  an App Transport Security exception.
- Reading files only needs access to the path you pass; the package does not
  request storage permissions.
- **Web**: `DocumentSource.file` is not available (browsers have no file
  paths); use `DocumentSource.bytes` (for example from a file picker) or
  `DocumentSource.network`. Network documents are fetched by the browser, so
  the server must allow your site's origin (CORS).

## Known limitations

- PDF only in 0.1.x; DOCX is planned for 0.2.0, with layout that may differ
  from Microsoft Word.
- Text selection, annotations and form filling are not exposed by this
  package's API yet.
- Search and summaries need a text layer; scanned PDFs need OCR, which is
  not included. Summaries are extractive and use English stop words by
  default.
- Network documents are held in memory, up to `maxDocumentBytes`
  (100 MiB by default); larger documents fail with `tooLarge`.
- Android, iOS and web; desktop platforms are not supported yet.
- `DefaultDocumentError` messages and the viewer's page announcement for
  screen readers are in English; use `errorBuilder` for localised messages.

## Example

The [example app](example/) shows a thumbnail gallery, a full viewer with page
navigation and zoom, a password prompt, error states and opening a URL.

## License

MIT. PDF rendering uses PDFium (BSD-3-Clause and Apache-2.0) through pdfrx
(MIT); their notices are shipped with those packages.
