# Changelog

All notable changes to this package are documented here. This project follows
[Semantic Versioning](https://semver.org/).

## Unreleased

- DOCX (Word) documents: viewer, page count and navigation, zoom, thumbnails
  of any page, text search with highlights, text extraction and summaries,
  from files, bytes and URLs on Android, iOS and the web. Rendered on the
  device by the bundled docx-preview library in a local page without network
  access (WebView on Android and iOS, iframe on the web). DOCX archives are
  checked before rendering (256 MiB expansion limit).
- Bytes without a file name are recognised as DOCX from the archive
  contents.
- `DocumentViewer.pageOverlayBuilder` draws a widget over each page and
  `DocumentViewer.overlayBuilder` a layer over the whole viewer, for PDF and
  DOCX (`DocumentPageOverlay`, `DocumentPageOverlayBuilder`,
  `DocumentOverlayBuilder`).
- Links in PDF and DOCX documents open in the default browser, mail or phone
  app; `DocumentViewer.onLinkTap` handles them instead and
  `DocumentViewer.enableLinks` turns them off. Only `http`, `https`,
  `mailto` and `tel` links are opened. Links inside a document scroll to
  their target.
- `DocumentThumbnail.thumbnailBuilder` decorates or replaces the rendered
  thumbnail (`DocumentThumbnailBuilder`).
- New dependencies: webview_flutter and url_launcher.

## 0.1.0

- First release: PDF viewer, PDF thumbnails, text search and summaries for
  Android, iOS and the web (JavaScript and WebAssembly builds). Requires
  Flutter 3.50 (Dart 3.14) or later.
- Optional built-in toolbar (`DocumentViewer.toolbar`,
  `DocumentToolbarOptions`, `DocumentToolbar`): document name, page
  indicator, zoom, search and summary, each of which can be turned off.
- `DocumentViewer` (`.file`, `.bytes`, `.network`) with scrolling, pinch zoom,
  page navigation, custom loading and error builders, and screen reader
  page announcements.
- `DocumentController` for loading state, zero-based page navigation, zoom
  and reloading with a password.
- `DocumentThumbnail` (`.file`, `.bytes`, `.network`): page previews rendered
  at the device pixel ratio, cached, and cancelled when removed.
- `DocumentRenderer.thumbnail` (PNG bytes, aspect ratio preserved),
  `DocumentRenderer.inspect`, `isSupported`, `capabilitiesOf`, `configure`
  and `clearCache`.
- PDF text search: `DocumentController.search`, `nextMatch`,
  `previousMatch`, `goToMatch` and `clearSearch`, with highlighted matches
  and configurable highlight colors on `DocumentViewer`.
- `DocumentRenderer.extractText`, `DocumentRenderer.search` and
  `DocumentRenderer.summarize`: an extractive, on-device summary with page
  numbers and keywords, built with a configurable `DocumentSummarizer`;
  `DocumentController.extractText` and `DocumentController.summarize` for
  the open document.
- Memory LRU and bounded disk thumbnail caches (memory only on the web) with hashed file names,
  de-duplication of identical requests and a limit on concurrent renders.
- Typed `DocumentException` errors for unsupported formats, missing, damaged,
  encrypted and oversized files, documents without text, network failures
  and cancellation.
- DOCX is detected and reported as unsupported; DOCX preview is planned for
  0.2.0.
