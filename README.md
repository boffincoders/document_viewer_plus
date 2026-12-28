# Document Viewer Plus — Flutter document viewer for PDF, DOCX, XLSX and PPTX

<p align="center">
  <img src="https://raw.githubusercontent.com/boffincoders/document_viewer_plus/main/screenshots/banner.png" alt="Document Viewer Plus: PDF, Word, Excel and PowerPoint in one Flutter widget, by Boffin Coders" width="100%">
</p>

<p align="center">
  <a href="https://github.com/boffincoders/document_viewer_plus/actions/workflows/ci.yml"><img src="https://github.com/boffincoders/document_viewer_plus/actions/workflows/ci.yml/badge.svg?branch=main" alt="CI build status"></a>
  <a href="https://github.com/boffincoders/document_viewer_plus/actions/workflows/deploy-pages.yml"><img src="https://img.shields.io/endpoint?url=https%3A%2F%2Fboffincoders.github.io%2Fdocument_viewer_plus%2Fcoverage.json" alt="code coverage"></a>
  <a href="https://pub.dev/packages/document_viewer_plus"><img src="https://img.shields.io/pub/v/document_viewer_plus?color=2563eb" alt="pub.dev version"></a>
  <a href="https://pub.dev/packages/document_viewer_plus/score"><img src="https://img.shields.io/pub/points/document_viewer_plus?color=d4a012" alt="pub points"></a>
  <a href="https://pub.dev/packages/document_viewer_plus/score"><img src="https://img.shields.io/pub/dm/document_viewer_plus?color=10b981" alt="monthly downloads"></a>
  <a href="https://github.com/boffincoders/document_viewer_plus/blob/main/LICENSE"><img src="https://img.shields.io/badge/license-MIT-059669" alt="license: MIT"></a>
  <a href="https://boffincoders.github.io/document_viewer_plus/documentation/"><img src="https://img.shields.io/badge/documentation-website-0ea5e9" alt="documentation"></a>
  <a href="https://pub.dev/packages/document_viewer_plus/score"><img src="https://img.shields.io/badge/wasm-compatible-654ff0" alt="WASM compatible"></a>
  <a href="https://pub.dev/packages/document_viewer_plus"><img src="https://img.shields.io/badge/platforms-android%20%7C%20ios%20%7C%20macos%20%7C%20web%20%7C%20windows%20%7C%20linux-0284c7" alt="platforms: Android, iOS, macOS, web, Windows and Linux"></a>
  <a href="https://pub.dev/packages/document_viewer_plus"><img src="https://img.shields.io/badge/formats-pdf%20%7C%20docx%20%7C%20doc%20%7C%20pptx%20%7C%20xlsx%20%7C%20xls%20%7C%20ppt%20%7C%20csv%20%7C%20txt%20%7C%20md-7c3aed" alt="formats: PDF, DOCX, DOC, PPTX, XLSX, XLS, CSV, TXT and Markdown"></a>
  <a href="https://boffincoders.com"><img src="https://img.shields.io/badge/made%20by-Boffin%20Coders-d4a012" alt="made by Boffin Coders"></a>
</p>

A document and office file viewer in one widget: PDF (password-protected
files too), Word (DOC and DOCX), PowerPoint (PPTX and PPT), Excel
(XLSX and XLS), CSV, plain text and Markdown. Display, search, select, copy and summarise documents on
the device, and generate thumbnails (PNG preview images), on Android, iOS,
macOS, Windows, Linux and the web. MIT, no license key, and nothing is
uploaded.

**[Live demo](https://boffincoders.github.io/document_viewer_plus/demo/)** ·
**[Website and guides](https://boffincoders.github.io/document_viewer_plus/)** ·
**[Example apps](#example-apps)** ·
**[FAQ](https://boffincoders.github.io/document_viewer_plus/faq/)** ·
**[Compare packages](https://boffincoders.github.io/document_viewer_plus/compare/)** ·
**[API reference](https://pub.dev/documentation/document_viewer_plus/latest/)**

<p align="center">
  <img src="https://raw.githubusercontent.com/boffincoders/document_viewer_plus/main/screenshots/demo.gif" alt="Flutter document viewer opening colorful PDF, PowerPoint, Excel and Word DOCX files" width="260">
</p>

<p align="center">
  <img src="https://raw.githubusercontent.com/boffincoders/document_viewer_plus/main/screenshots/pptx-charts.png" alt="Flutter PowerPoint PPTX viewer with charts, shapes and tables" width="160">
  <img src="https://raw.githubusercontent.com/boffincoders/document_viewer_plus/main/screenshots/xlsx-charts.png" alt="Flutter Excel XLSX viewer with conditional formatting and sparklines" width="160">
  <img src="https://raw.githubusercontent.com/boffincoders/document_viewer_plus/main/screenshots/markdown-viewer.png" alt="Flutter Markdown viewer" width="160">
  <img src="https://raw.githubusercontent.com/boffincoders/document_viewer_plus/main/screenshots/docx-viewer.png" alt="Flutter Word DOCX viewer" width="160">
</p>

<p align="center">
  <img src="https://raw.githubusercontent.com/boffincoders/document_viewer_plus/main/screenshots/pdf-viewer.png" alt="Flutter PDF viewer showing a colorful PDF" width="160">
  <img src="https://raw.githubusercontent.com/boffincoders/document_viewer_plus/main/screenshots/pdf-outline.png" alt="PDF outline sheet with bookmarks" width="160">
  <img src="https://raw.githubusercontent.com/boffincoders/document_viewer_plus/main/screenshots/pdf-search.png" alt="Flutter PDF viewer with highlighted search matches" width="160">
  <img src="https://raw.githubusercontent.com/boffincoders/document_viewer_plus/main/screenshots/pdf-summary.png" alt="On-device PDF summary with page numbers and keywords" width="160">
  <img src="https://raw.githubusercontent.com/boffincoders/document_viewer_plus/main/screenshots/office-gallery.png" alt="Thumbnails of PDF, Word, PowerPoint and Excel documents with format badges" width="160">
  <img src="https://raw.githubusercontent.com/boffincoders/document_viewer_plus/main/screenshots/layout-menu.png" alt="Layout menu with scroll direction and paper sizes" width="160">
</p>

- `DocumentViewer` — scrolling viewer for PDF, Word, PowerPoint, Excel, CSV,
  text and Markdown, with zoom limits, vertical or horizontal scrolling, page navigation and an
  optional, styleable toolbar (document name, zoom, layout, search, summary,
  outline, share and print).
- PowerPoint slides with theme colors, shapes, gradients, tables, bullets and
  charts. Excel sheets with charts, conditional formatting, borders, merged
  cells and frozen panes.
- Opens password-protected PDFs (`controller.reload(password: ...)`).
- Reading mode for Word files: one column of text that fits the phone, with a
  text size the reader can change.
- Text selection and copy in every format, and an outline you can jump
  through: PDF bookmarks, headings, slide titles and sheet names.
- Reading position: open a document again where the reader left it.
- PDF highlights: the reader marks text in a color, and your app saves the
  highlights as JSON. PDF pages can be turned.
- A hook for your own OCR engine, so scanned PDFs can be searched.
- Paper sizes (A4, Letter, Legal, A3, A5 or your own) for Excel and CSV
  pages.
- Overlays: a widget on every page (stamps, watermarks, signature boxes) and
  a layer over the whole viewer (badges, custom controls).
- Links in documents open in the default browser, mail or phone app, or in
  your own handler.
- `DocumentThumbnail` — a cached preview image of any page, for lists and
  grids, with a builder to decorate or replace it.
- `DocumentRenderer` — PNG thumbnails and page counts without a widget.
- Text search with highlighted matches, text extraction and an extractive
  summary made on the device.
- Local files, bytes in memory and HTTP(S) URLs.
- Typed errors for unsupported, damaged and password-protected files.
- Bounded memory and disk thumbnail cache, request de-duplication and a
  limit on concurrent renders.

> DOCX is rendered on the device by the bundled
> [docx-preview](https://github.com/VolodymyrBaydalka/docxjs) library in a
> local page with no network access. PPTX, PPT, XLSX, XLS, CSV, text and Markdown are
> drawn by the package itself, and so is DOC, on Word's own pages. None of these is a
> pixel-perfect Office layout; see [Known limitations](#known-limitations).

## Installation

```bash
flutter pub add document_viewer_plus
```

Requirements: Flutter 3.50 (Dart 3.14) or later; Android, iOS 15 or later,
macOS 12 or later, Windows, Linux, or a modern browser. PDF
rendering uses [PDFium](https://pdfium.googlesource.com/pdfium/) through the
[pdfrx](https://pub.dev/packages/pdfrx) package (WebAssembly on the web; both
the JavaScript and the `--wasm` web builds work). DOCX is drawn with Flutter
widgets on Windows and Linux. On Android, iOS and macOS it renders in a
[WebView](https://pub.dev/packages/webview_flutter) and on the web in an
iframe, unless you [turn the Flutter renderer on](#word-documents-without-a-webview)
there too. The other formats are drawn with Flutter widgets.

## Flutter document viewer

```dart
import 'package:document_viewer_plus/document_viewer_plus.dart';

DocumentViewer.file(path: '/path/to/report.pdf');
DocumentViewer.file(path: '/path/to/notes.docx');
```

Other sources:

```dart
// From memory, for example a database or an API. The name is optional:
// the format is detected from the content.
DocumentViewer.bytes(bytes: pdfBytes, name: 'report.pdf');
DocumentViewer.bytes(bytes: docxBytes);

DocumentViewer.network(
  uri: Uri.parse('https://example.com/report.pdf'),
  headers: {'Authorization': 'Bearer $token'},
);
```

### Open a file from the device

`file_picker` is an app dependency. Phones hand the viewer a local path; the
web hands it the bytes. This is the same choice the example app makes:

```dart
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';

final file = await FilePicker.pickFile(
  type: FileType.custom,
  allowedExtensions: [
    'pdf', 'docx', 'doc', 'pptx', 'ppt', 'xlsx', 'xls', 'csv', 'txt', 'md', //
  ],
);
if (file != null) {
  final path = kIsWeb ? null : file.path;
  final source = path != null
      ? DocumentSource.file(path)
      : DocumentSource.bytes(await file.readAsBytes(), name: file.name);
  // DocumentViewer(source: source, toolbar: DocumentToolbarOptions(title: file.name))
}
```

### Built-in toolbar: name, zoom, layout, search, summary, outline, share and print

Pass `toolbar` to show a toolbar above the document with the document name,
the page indicator, zoom buttons, a layout menu, search, an on-device
summary, the outline, share and print. A back button appears when the route
can be popped. The layout menu switches between vertical and horizontal
scrolling and, for Excel and CSV documents, picks a paper size.
Each control can be turned off:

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

`actions` adds the app's own buttons after the built-in ones. Each
`DocumentToolbarAction` has an icon, a tooltip and an `onPressed` callback.
A null callback leaves the button disabled. `showOutline`, `showShare` and
`showPrint` hide those buttons. Share sends the original file; on the web,
a browser that cannot share files downloads it instead, and Linux saves a
copy to the downloads folder. Print sends
the original PDF to the platform print dialog and is disabled for Word,
PowerPoint and Excel.

`style` sets the toolbar's colors, text styles and size; anything left out
follows the app's theme:

```dart
DocumentToolbarOptions(
  title: 'Annual report.pdf',
  style: DocumentToolbarStyle(
    backgroundColor: Colors.indigo,
    foregroundColor: Colors.white, // title, page indicator, search, icons
    iconColor: Colors.amber, // icons only, overrides foregroundColor
    titleTextStyle: TextStyle(fontWeight: FontWeight.w600),
    elevation: 2,
    height: 64,
  ),
  pageSizes: [DocumentPageSize.a4, DocumentPageSize.letter], // layout menu
)
```

Without `toolbar` (the default) the viewer shows the document alone, so you
can build your own controls on `DocumentController`. To place the toolbar
somewhere else, build `DocumentToolbar(controller: controller)` yourself.
The toolbar uses Material widgets and works in apps built with
`package:flutter/material.dart` or `package:material_ui`; its labels are in
English. When the screen is too narrow for every button, the page indicator
stays and the buttons that do not fit move into a "More" menu
(`DocumentToolbar.moreKey`); search and zoom stay on the bar longest.

### Text selection

Text can be selected and copied in every format. It is on by default. The
selected text is in `controller.selectedText`, and `copySelection` puts it on
the clipboard, for a copy button of your own.

```dart
if (await controller.copySelection()) {
  // Tell the user the text was copied.
}

DocumentViewer.file(path: path, enableTextSelection: false); // turn it off
```

Search highlights are not part of the selection.

### Reading position

`onPositionChanged` reports the page, the place on the page and the zoom
shortly after the reader stops scrolling. Store it as JSON and pass it to
`initialPosition` next time:

```dart
DocumentViewer.file(
  path: path,
  initialPosition: saved == null
      ? null
      : DocumentPosition.fromJson(jsonDecode(saved) as Map<String, Object?>),
  onPositionChanged: (position) =>
      preferences.setString(path, jsonEncode(position.toJson())),
);
```

`controller.position` reads the current place and `controller.goToPosition`
returns to one.

### Dark mode and screen readers

In a dark theme, PDF text and graphics render dark and embedded images stay
as they are. The area around the pages darkens too, unless you set
`backgroundColor`. `darkMode: false` keeps the PDF's own colors in a dark
theme, and `darkMode: true` renders it dark in a light one. Screen readers announce each PDF page as "Page 1". To
translate that, add a `PdfrxLocalizations` delegate beside the app's other
localization delegates and override `pageLabel`:

```dart
class GermanPdfStrings extends PdfrxLocalizations {
  const GermanPdfStrings();

  @override
  String pageLabel(int pageNumber) => 'Seite $pageNumber';
}

PdfrxLocalizations.delegate((locale) => switch (locale.languageCode) {
  'de' => const GermanPdfStrings(),
  _ => const PdfrxLocalizations(),
});
```

### Outline

`DocumentRenderer.outline` reads the outline without a widget.
`DocumentController.outline` is filled after the document opens, and
`goToOutline` scrolls to an entry. The toolbar's outline button does the
same. The entries are PDF bookmarks, Word and Markdown headings, PowerPoint
slide titles, or the sheets of a workbook. The toolbar shows no outline button
for a document without them.

```dart
final outline = await DocumentRenderer.outline(DocumentSource.file(path));
await controller.goToOutline(outline.first);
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
`pageCount`, `zoom`, `scrollDirection`, `pageSize`, `goToPage`, `nextPage`,
`previousPage`, `setZoom`, `zoomIn`, `zoomOut`, `setScrollDirection`,
`setPageSize`, `readingMode`, `setReadingMode` and `reload`. For PDFs it also has `rotation`,
`rotateClockwise`, `rotateCounterclockwise`, `setRotation` and the
[highlights](#highlights-pdf).

`minZoom` and `maxZoom` limit how far the user can zoom out and in, with
pinch and with the controls. Without them each format keeps its own limits:
0.25 to 5 for Word, PowerPoint and Excel; PDF pages shrink until they fit
the viewer and zoom in to 8.

```dart
DocumentViewer.file(path: path, minZoom: 0.5, maxZoom: 3);
```

### Scroll direction and paper size

`scrollDirection` makes pages follow each other vertically or horizontally.
Without it, PDF, Word, text and Markdown scroll vertically, and PowerPoint, Excel and Word
97-2003 show one page at a time, swiping horizontally. The toolbar's layout
menu and `controller.setScrollDirection` change it while the document is
shown, keeping the current page in view.

```dart
DocumentViewer.file(path: path, scrollDirection: Axis.horizontal);
```

Excel and CSV pages are laid out by the viewer, so they can use a paper
size. Without `pageSize` a sheet is one page as large as its cells. With a
size, every page has that shape and scales with the zoom: a sheet is split
into as many pages as its cells need, down then across. PDF, Word
(DOCX) and PowerPoint keep their own page sizes.

```dart
DocumentViewer.file(path: path, pageSize: DocumentPageSize.a4);

// Your own size, in points (1/72 inch), or a landscape page:
const receipt = DocumentPageSize(226, 600, name: 'Receipt');
await controller.setPageSize(DocumentPageSize.letter.landscape);
```

### Page and viewer overlays

`pageOverlayBuilder` draws a widget over each page; it is laid out in a box
covering the page, so it moves and scales with it. `overlayBuilder` draws one
layer over the whole viewer and rebuilds as the controller changes.

```dart
DocumentViewer.file(
  path: path,
  controller: controller,
  pageOverlayBuilder: (context, page) => page.pageIndex == 0
      ? const Align(
          alignment: Alignment.topRight,
          child: Padding(padding: EdgeInsets.all(8), child: Text('DRAFT')),
        )
      : null,
  overlayBuilder: (context, controller) => Align(
    alignment: Alignment.bottomRight,
    child: Text('${controller.pageIndex + 1} / ${controller.pageCount ?? '-'}'),
  ),
);
```

On DOCX the page positions come from the page that renders the document, so
page overlays can trail the page by a frame while scrolling. PPTX, PPT,
XLSX, XLS and DOC overlays use the page's on-screen size.

### Links

Tapping a link to a web page, email address or phone number opens it in the
default browser, mail or phone app. Links to a place inside the document
scroll there. Only `http`, `https`, `mailto` and `tel` links are opened;
others, such as `javascript:`, are ignored.

```dart
DocumentViewer.file(
  path: path,
  onLinkTap: (uri) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(content: Text('Open $uri?')),
  ),
  // enableLinks: false, // ignore links to other apps entirely
);
```

### Reading mode (Word)

A Word page is as wide as paper, which makes its text small on a phone. In
reading mode the text wraps at the width of the screen, and zooming changes
the size of the text.

```dart
DocumentViewer.file(path: path, readingMode: true);

await controller.setReadingMode(false); // back to pages
```

The toolbar has a button for it (`showReadingMode: false` hides it). Page
numbers, search, selection, outline and links work as on pages, and the
reader stays at about the same place when the view changes. Headers, footers
and page margins are left out, notes follow the page they belong to, and a
table too wide for the screen is drawn smaller. Other formats ignore the
option.

### Highlights (PDF)

Set `onHighlightsChanged` and the menu of selected text gets a "Highlight"
entry with a choice of colors. Tapping a highlight changes its color or
removes it. The package does not store highlights and never writes them into
the PDF: save them, and pass them back when the document opens again.

```dart
DocumentViewer.file(
  path: path,
  initialHighlights: [
    for (final json in jsonDecode(saved) as List)
      DocumentHighlight.fromJson(json as Map<String, Object?>),
  ],
  onHighlightsChanged: (highlights) =>
      store(jsonEncode([for (final h in highlights) h.toJson()])),
);
```

`highlightColors` sets the colors to choose from. From code, use
`controller.highlightSelection(color)`, `setHighlights`, `recolorHighlight`
and `removeHighlight`. Without `onHighlightsChanged`, highlights are only
shown.

### Turning PDF pages

The toolbar has a rotate button (`showRotate: false` hides it), and the
controller turns pages from code. Search, selection, overlays, highlights and
the saved position follow. Only the view turns, not the file.

```dart
await controller.rotateClockwise();
await controller.setRotation(0); // upright again
```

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

## Search, text extraction and summary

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

### Scanned PDFs and OCR

Scanned PDFs without a text layer have no text: search finds nothing and
`summarize` throws `DocumentErrorCode.noText`. The package has no OCR engine,
but it can use yours. The engine gets a picture of each page without text:

```dart
DocumentRenderer.configure(
  DocumentRendererConfig(
    ocr: (page) async => DocumentOcrResult(await myOcrEngine(page.png)),
  ),
);
```

Return the words with their places as well (`DocumentOcrWord`) to have
matches highlighted on the page.

## Thumbnail generation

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

Decorate the rendered image, or show something else, with
`thumbnailBuilder`:

```dart
DocumentThumbnail.file(
  path: path,
  width: 120,
  height: 160,
  thumbnailBuilder: (context, image, png) => Stack(
    fit: StackFit.expand,
    children: [image, const Positioned(left: 4, bottom: 4, child: Text('DOCX'))],
  ),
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

| Feature | PDF | DOCX | PPTX, PPT | XLSX, XLS, CSV | DOC | TXT, Markdown |
| --- | --- | --- | --- | --- | --- | --- |
| Viewer with scrolling and zoom | Yes | Yes | Yes | Yes | Yes | Yes |
| Text selection and copy | Yes | Yes | Yes | Yes | Yes | Yes |
| Text search with highlights | Yes | Yes | Yes | Yes | Yes | Yes |
| Text extraction and on-device summary | Yes | Yes | Yes | Yes | Yes | Yes |
| Outline | Bookmarks | Headings | Slide titles | Sheets | Headings | Markdown headings |
| Reading position | Yes | Yes | Yes | Yes | Yes | Yes |
| Charts | Yes | No | PPTX; PPT shows their saved picture | Yes (XLSX) | No | No |
| Links | Yes | Yes | Yes, including other slides | XLSX and XLS, including other sheets | Web links | Markdown |
| Reading mode | No | Yes | No | No | Yes, when its formatting can be read | Always fits the screen |
| Highlights the reader makes | Yes | No | No | No | No | No |
| Turn pages | Yes | No | No | No | No | No |
| Page and viewer overlays | Yes | Yes | Yes | Yes | Yes | Yes |
| Vertical or horizontal scrolling | Yes | Yes | Yes | Yes | Yes | Yes |
| Paper size | No (own pages) | No (own pages) | No (own slides) | Yes | No (own pages) | No |
| One page is | A page | A laid-out page | A slide | A sheet | A laid-out page | A reading page |
| Thumbnail of any page | Yes | Yes | Yes | Yes | Yes | Yes |
| Password-protected documents | Yes | No | No | No | No | – |
| Share the original file | Yes | Yes | Yes | Yes | Yes | Yes |
| Print | Yes | No | No | No | No | No |
| Local file, bytes, HTTP(S) URL | Yes | Yes | Yes | Yes | Yes | Yes |

| Platform | Status |
| --- | --- |
| Android | Supported |
| iOS 15+ | Supported |
| Web (JavaScript and WebAssembly builds) | Supported; files as bytes or `blob:` URLs |
| macOS 12+ | Supported |
| Windows, Linux | Supported |

Check support at runtime with `DocumentRenderer.isSupported(format)` and
`DocumentRenderer.capabilitiesOf(format)`.

## Offline viewing, caching and privacy

- File and byte sources work offline (for example in airplane mode). Network
  sources need connectivity and are downloaded into memory.
- Thumbnails are cached in memory (32 MiB by default) and in the app's cache
  directory (100 MiB by default). The web uses the memory cache only. Cache file names are SHA-256 hashes,
  so file paths and URLs never appear on disk. Cache keys for files include
  the size and modification time, so edited files are re-rendered.
- Request headers are part of the cache key only as a hash: different
  credentials never share cached thumbnails.
- DOCX files render in a local page whose content security policy blocks
  all network access, scripts from the document and navigation. Document
  text never leaves the device.
- Clear the cache at any time, for example on sign-out:

  ```dart
  await DocumentRenderer.clearCache();
  ```

- The first build of an app needs the internet: `pdfrx` downloads its PDFium
  library then. The finished app needs no network to open local files.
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

## Word documents without a WebView

The package has its own renderer for DOCX files, written in Dart. Windows and
Linux always use it. Turn it on for the other platforms once at startup:

```dart
DocumentRenderer.configure(
  const DocumentRendererConfig(docxWithoutWebView: true),
);
```

It draws styles, lists, tables, pictures, shapes, charts, headers, footers,
page numbers, sections, footnotes, endnotes, links and bookmarks. Search,
selection, outline, thumbnails, overlays and zoom work as in the other
formats. Equations, text in columns and text around pictures are
simplified, see [Known limitations](#known-limitations).

[Reading mode](#reading-mode-word) uses this renderer on every platform.

## Android release builds

With version 9.3.1 of the Android Gradle plugin, `flutter build apk` can stop
at `:webview_flutter_android:lintVitalAnalyzeRelease` with "Unexpected failure
during lint analysis". Android's lint tool crashes there on
`webview_flutter`, which this package uses. Raise the plugin in
`android/settings.gradle.kts` to 9.5.3 (with Gradle 9.6.1 in
`gradle-wrapper.properties`), or skip that check in
`android/app/build.gradle.kts`:

```kotlin
android {
    lint { checkReleaseBuilds = false }
}
```

## Permissions

- **Network sources on Android** need
  `<uses-permission android:name="android.permission.INTERNET"/>` in
  `android/app/src/main/AndroidManifest.xml` (debug builds add it
  automatically). Plain `http://` URLs also need cleartext traffic to be
  allowed; prefer `https://`.
- **iOS** needs no extra keys for `https://` URLs. Plain `http://` URLs need
  an App Transport Security exception.
- **macOS**: a sandboxed app needs `com.apple.security.network.client` for
  HTTP documents, `com.apple.security.files.user-selected.read-only` to
  read a file the user picks and `com.apple.security.print` for the Print
  button. The example app sets all three.
- Reading files only needs access to the path you pass; the package does not
  request storage permissions.
- **Web**: browsers have no file paths. Pass a picked file's bytes with
  `DocumentSource.bytes` (with its file name), or its `blob:` URL, such as
  the `XFile.path` from `file_selector` or `image_picker`, to
  `DocumentSource.file` or `DocumentSource.network`. Other file paths fail
  with `fileNotFound`. Network documents are fetched by the browser, so the
  server must allow your site's origin (CORS).

  ```dart
  // Web: a file picked with file_selector.
  final file = await openFile();
  if (file != null) {
    DocumentViewer.bytes(bytes: await file.readAsBytes(), name: file.name);
  }
  ```

## Known limitations

- DOCX layout may differ from Microsoft Word, mostly because fonts the device
  does not have are replaced. Pages follow the page breaks Word saved in the
  file and explicit breaks. Comments and tracked changes are not shown (the
  text appears as if every change was accepted), and embedded HTML parts are
  skipped.
- DOCX in a WebView (the default on Android, iOS, macOS and the web) does not
  draw charts, and shows a document saved without page breaks as one page up
  to the next break.
- DOCX without a WebView writes equations as plain text, shows text columns
  as one column, and puts text below a picture instead of around it.
- PPTX slides are drawn with their theme, layout and master: text with its
  own formatting, bullets and numbering, shapes, gradients, shadows,
  pictures, tables, charts, and SmartArt that PowerPoint saved with its
  drawing. Animations, transitions, video, sound, 3-D effects and speaker
  notes are not shown. Fonts the device does not have are replaced, so line
  breaks can differ. 3-D charts are drawn flat.
- PPT (PowerPoint 97-2003) is drawn like PPTX, with the same limits. A chart
  or another embedded object shows as the picture saved with it, WordArt
  becomes plain text, rare shapes become rectangles, and dates that update
  themselves are left out. PowerPoint 95 and older are not supported.
- XLSX shows the cached value of a formula, not a recalculated result.
  Number formats are applied as Excel does with an English (United States)
  locale; fraction formats show the plain number. Charts, pictures, shapes,
  borders, merged cells, sparklines, notes and frozen panes are drawn.
  Conditional formatting covers color scales, data bars, icon sets and rules
  on values, text, duplicates, top values and averages, plus formulas that
  use common functions; date rules and other functions are left out. Pattern
  and gradient fills become one color. Pivot tables show their saved cells.
  One worksheet is one page, or several with a paper size; the sheet's own
  print settings are not read.
- XLS (Excel 97-2003) is drawn like XLSX, with the same limits. Charts, shapes,
  conditional formats, and pictures other than PNG and JPEG are not drawn. A
  link made with the HYPERLINK function shows its text only. Excel 95 and
  older are not supported.
- WMF and EMF pictures are drawn in PPTX, PPT, XLSX, DOC, and DOCX without a
  WebView; a WebView leaves them out. Hatched and patterned fills become one
  color, and the newer EMF+ records are skipped, so a picture with nothing
  else stays empty.
- CSV shows up to 100,000 rows and 1,000 columns. The separator is detected.
- Markdown leaves HTML tags out and shows the description of a picture
  instead of the picture.
- Text formats have no signature, so bytes need a `name` ending in `.csv`,
  `.tsv`, `.txt`, `.log` or `.md`.
- DOC (Word 97-2003) is drawn by the same Dart renderer as DOCX, on the
  document's own pages: fonts, styles, headings, lists, tables, pictures,
  shapes, text boxes, sections, headers, footers, page numbers, web links,
  footnotes and endnotes. An embedded object (an Excel table in a Word file,
  say) shows as the picture saved with it. Text goes below a floating
  picture instead of around it, rare shapes become rectangles, and WordArt
  becomes plain text. When the formatting of a file cannot be read, its text is
  shown on reading pages instead, as in earlier versions. Word 6 and older
  are not supported.
- Password-protected PDFs open with their password. Password-protected DOCX,
  PPTX, PPT, XLSX, XLS and DOC files are not decrypted. They
  fail with `passwordRequired`. Supplying a password and reloading fails
  again, because the password is never checked. Office Open XML archives
  that would expand beyond 256 MiB, or contain more than 10,000 parts, fail
  with `tooLarge`.
- Highlights and turned pages belong to the view and are not written into the
  PDF. Other annotations and form filling are not included.
- Search and summaries need a text layer; scanned PDFs need an OCR engine of
  your own. Summaries are extractive and use English stop words by
  default.
- Network documents are held in memory, up to `maxDocumentBytes`
  (100 MiB by default); larger documents fail with `tooLarge`.
- `DefaultDocumentError` messages and the viewer's page announcement for
  screen readers are in English; use `errorBuilder` for localised messages.

## Example apps

Four small apps to copy. Each is one file in
[example/lib/apps](https://github.com/boffincoders/document_viewer_plus/tree/main/example/lib/apps):

| App | Shows how to | |
| --- | --- | --- |
| Reading library | Show covers and progress, and reopen a document where the reader left it | [Try it](https://boffincoders.github.io/document_viewer_plus/demo/?app=library) |
| Chat with attachments | Preview a document in a message and open it on tap | [Try it](https://boffincoders.github.io/document_viewer_plus/demo/?app=chat) |
| Search every document | Search PDF, Word, slides, sheets and text at once | [Try it](https://boffincoders.github.io/document_viewer_plus/demo/?app=search) |
| Review and approve | Pin notes and put stamps on a page, drag them, and change their color, style and size | [Try it](https://boffincoders.github.io/document_viewer_plus/demo/?app=review) |

The [example app](example/) shows a thumbnail gallery of PDF, DOCX, PPTX,
PPT, XLSX, XLS, DOC, CSV, text and Markdown files (from files and from bytes) with format badges, including
colorful sample documents, a full viewer with page navigation, zoom and an
overlay toggle, a password prompt, error states, opening a URL and opening
a file picked from the device.

## License

MIT. PDF rendering uses PDFium (BSD-3-Clause and Apache-2.0) through pdfrx
(MIT); their notices are shipped with those packages. DOCX rendering bundles
docx-preview (Apache-2.0), JSZip (MIT) and html2canvas (MIT); see
[assets/docx/THIRD_PARTY_NOTICES.md](assets/docx/THIRD_PARTY_NOTICES.md).
PPTX and XLSX packages are read with the `archive` package (MIT). DOC,
XLS and PPT are read by this package.
