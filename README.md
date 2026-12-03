# Document Viewer Plus — Flutter PDF Viewer & PDF Thumbnails

[![pub package](https://img.shields.io/pub/v/document_viewer_plus.svg)](https://pub.dev/packages/document_viewer_plus)
[![CI](https://github.com/boffincoders/document_viewer_plus/actions/workflows/ci.yml/badge.svg)](https://github.com/boffincoders/document_viewer_plus/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

One small API to **display PDF documents** in a Flutter app and to **generate
PDF thumbnails** (PNG preview images), offline, without an external app or a
backend.

- `DocumentViewer` — scrolling PDF viewer with pinch zoom and page navigation.
- `DocumentThumbnail` — a cached preview image of any page, for lists and grids.
- `DocumentRenderer` — PNG thumbnails and page counts without a widget.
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

Requirements: Flutter 3.50 (Dart 3.14) or later, Android, or iOS 15 or later. PDF
rendering uses [PDFium](https://pdfium.googlesource.com/pdfium/) through the
[pdfrx](https://pub.dev/packages/pdfrx) package.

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
`passwordRequired`, `network`, `tooLarge`, `pageOutOfRange`, `renderFailed`
and `cancelled`. Messages never include document contents.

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
| Local file, bytes, HTTP(S) URL | Yes | Planned |

| Platform | Status |
| --- | --- |
| Android | Supported |
| iOS 15+ | Supported |
| Web, macOS, Windows, Linux | Not supported yet |

Check support at runtime with `DocumentRenderer.isSupported(format)` and
`DocumentRenderer.capabilitiesOf(format)`.

## Offline viewing, caching and privacy

- File and byte sources work offline (for example in airplane mode). Network
  sources need connectivity and are downloaded into memory.
- Thumbnails are cached in memory (32 MiB by default) and in the app's private
  cache directory (100 MiB by default). Cache file names are SHA-256 hashes,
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

## Known limitations

- PDF only in 0.1.x; DOCX is planned for 0.2.0, with layout that may differ
  from Microsoft Word.
- Text selection, search, annotations and form filling are not exposed by
  this package's API yet.
- Network documents are held in memory, up to `maxDocumentBytes`
  (100 MiB by default); larger documents fail with `tooLarge`.
- Android and iOS only.
- `DefaultDocumentError` messages and the viewer's page announcement for
  screen readers are in English; use `errorBuilder` for localised messages.

## Example

The [example app](example/) shows a thumbnail gallery, a full viewer with page
navigation and zoom, a password prompt, error states and opening a URL.

## License

MIT. PDF rendering uses PDFium (BSD-3-Clause and Apache-2.0) through pdfrx
(MIT); their notices are shipped with those packages.
