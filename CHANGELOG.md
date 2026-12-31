# Changelog

All notable changes to this package are documented here. This project follows
[Semantic Versioning](https://semver.org/).

## Unreleased

- Searching long PDF files on Android and iOS is faster. On iOS it also takes
  much less memory.

## 0.14.1

- Large Excel and CSV sheets scroll more smoothly, most of all on Android:
  cells that stay in view are kept instead of built again, and new cells take
  less work.
- Large sheets show their first cells sooner after they open.
- Fixed: after a jump in a vertical viewer, the last cells of a sheet in view
  could stay blank until the next scroll.

## 0.14.0

- Reading mode for Word documents (DOCX and DOC): the text wraps at the width
  of the screen instead of standing on pages, and zooming changes the size of
  the text. Turn it on with the toolbar's new reading button
  (`DocumentToolbarOptions.showReadingMode`), with
  `DocumentViewer.readingMode` or with `DocumentController.setReadingMode`.
  Search, selection, outline, links, overlays and the reading position work
  as on pages. Page headers, footers and margins are left out.
- `DocumentCapabilities.readingMode` tells which documents have it.

## 0.13.0

- PDF pages can be turned: a rotate button on the toolbar
  (`DocumentToolbarOptions.showRotate`), and `rotateClockwise`,
  `rotateCounterclockwise`, `setRotation` and `rotation` on
  `DocumentController`. Search, selection, overlays, highlights and the saved
  position follow the turn. Only the view turns, never the file.
- PDF text can be highlighted. Set `DocumentViewer.onHighlightsChanged` to add
  "Highlight" to the menu of selected text; tapping a highlight changes its
  color or removes it. A `DocumentHighlight` converts to and from JSON, so an
  app can store highlights and pass them back as `initialHighlights`. Nothing
  is written into the PDF.
- PowerPoint 97-2003 presentations (PPT and PPS) open like PPTX, on every
  platform: masters, color schemes, formatted text, bullets and numbering,
  shapes, tables, pictures, WMF and EMF drawings, backgrounds, footers and
  links, with search, selection, outline, thumbnails, overlays and zoom.
  Animations, video and sound are not shown. PowerPoint 95 and older are not
  supported.
- Arrows, check marks and smileys typed as characters of a symbol font are
  readable in PPTX, and the smiley shape is drawn.
- Hidden drawings in DOC files stay hidden.
- On Windows, a password-protected PDF could sometimes be reported as
  damaged. An open that fails without a clear reason is now tried again.
- Requires pdfrx 3.8.2, printing 6.0.0, archive 4.8.0 and path_provider 2.1.7
  or newer.

## 0.12.0

- Word 97-2003 documents (DOC) show their floating pictures, text boxes,
  shapes and groups, in the text and in headers and footers, with their
  place, size, fill and outline. An embedded object, such as an Excel table,
  shows as the picture saved with it.
- WMF and EMF pictures, the drawings of Windows programs, are drawn sharp at
  any zoom on every platform, in DOC, PPTX and XLSX, and in DOCX when it is
  drawn without a WebView.
- A DOC file that names the same bitmap picture very many times can no
  longer fill the memory.
- Damaged DOC files no longer take many seconds to open, and always fail
  with a `DocumentException` or show their text.

## 0.11.0

- Word 97-2003 documents (DOC) show Word's own pages with their formatting,
  drawn like DOCX on every platform: fonts, styles, headings, bulleted,
  numbered and nested lists, tables with borders, shading and merged cells,
  PNG, JPEG and BMP pictures, sections, headers, footers, page numbers, web
  links, footnotes and endnotes, with search, selection, an outline of the
  headings, thumbnails, overlays and zoom. Floating shapes, text boxes and
  the pictures of embedded objects are not drawn yet. When the formatting of
  a file cannot be read, its text is shown on reading pages, as before.
- Because DOC now has its own pages, a paper size no longer applies to it,
  and its pages scroll vertically by default, like DOCX.
- In Word documents (DOCX), a paragraph's own first-line indent now replaces
  a hanging indent it would take from its list or style, as in Word.

## 0.10.0

- Excel 97-2003 workbooks (XLS) on every platform, drawn like XLSX: values,
  number formats, styles, column and row sizes, merged cells, frozen panes,
  links, notes, and PNG and JPEG pictures, with search, selection, outline,
  thumbnails, overlays, zoom and paper sizes. Charts, shapes and conditional
  formats in XLS files are not drawn yet. Workbooks of Excel 95 and older fail
  with `unsupportedFormat`, and ones with a password with `passwordRequired`.
- `DocumentFormat` has a new value, `xls`. A `switch` that lists every format
  without a default needs it too.
- A Word 97-2003 document with another document embedded in it opens as
  itself, not as the embedded one.
- The API documentation no longer says that DOCX does not work on Windows and
  Linux.

## 0.9.0

- Word documents (DOCX) on Windows and Linux. The package has its own renderer
  for them, written in Dart: styles, lists, tables, pictures, shapes, charts,
  headers, footers, page numbers, sections, footnotes, endnotes, links and
  bookmarks, with search, selection, outline, thumbnails, overlays and zoom.
- `DocumentRendererConfig.docxWithoutWebView` uses that renderer on Android,
  iOS, macOS and the web too, instead of a WebView. It is off by default.
  Equations, text in columns and text around pictures are simplified there.
- PowerPoint, Excel and Word drawings fall back to a similar typeface when the
  device does not have the font.

## 0.8.0

- Windows and Linux, for every format except DOCX. DOCX needs a WebView, which
  the package does not have there: `DocumentRenderer.isSupported` returns
  `false` for it and opening one fails with `unsupportedFormat`. Linux has no
  share sheet, so the toolbar saves a copy to the downloads folder instead.
- PowerPoint, Excel, Word 97-2003, CSV, text and Markdown files are read in a
  background isolate on every platform except the web, so a large file does not
  freeze the app while it opens. Browsers have no isolates and still read them
  on the page. In a widget test, opening such a file now needs
  `tester.runAsync`.
- The README has a banner and more badges.
- The example has four small apps to copy: a reading library, a chat with
  attachments, a search across documents, and a review with notes and stamps
  that can be dragged and styled.

## 0.7.0

- New formats: CSV and TSV, plain text, and Markdown, with search, summaries,
  thumbnails and links like the other formats. `DocumentFormat` has three new
  values (`csv`, `txt`, `markdown`): add them to a `switch` over it.
- PowerPoint slides are drawn with their theme: formatted text, bullets and
  numbering, preset and custom shapes, gradients, shadows, rotation, tables,
  charts and SmartArt saved with its drawing.
- Excel sheets show charts, pictures, shapes, sparklines, borders, merged
  cells, theme colors, table styles, conditional formatting, notes, turned
  text, links between sheets and frozen panes. Gridlines cover empty rows.
- Text can be selected and copied in every format, not only PDF.
  `DocumentController.selectedText` and `copySelection` are new.
- Reading position: `DocumentPosition`, `DocumentViewer.initialPosition` and
  `onPositionChanged`, `DocumentController.position` and `goToPosition`.
- `DocumentRendererConfig.ocr` takes your own OCR engine, so scanned PDFs can
  be searched and summarised. No engine is included.
- Word and Markdown headings, slide titles and sheet names make an outline.
- Word: page numbers and other fields, headers and footers of later sections,
  page orientation per section, Symbol and Wingdings bullets, and the default
  paragraph style and fonts are shown.
- Closing a DOCX viewer while it was still busy could report an unhandled
  `cancelled` error. It no longer does.

## 0.6.0

- macOS 12 or later. PDF, Word (DOC and DOCX), PowerPoint and Excel open
  the same way as on iOS. DOCX uses WKWebView. The page paints its own
  background, because the WebView plugin has no background-color API on
  macOS. Windows and Linux are not supported yet.
- A sandboxed macOS app needs the outgoing-network entitlement for HTTP
  documents, the user-selected-files entitlement to open a file chosen
  in the system picker, and the print entitlement for the Print button.
- XLSX: every empty cell in a row keeps its fill and gridlines. Only the
  first empty cell of each row was drawn, so filled rows without text
  showed one colored cell.
- The toolbar's outline button appears only when the document has an
  outline (a PDF with bookmarks). It used to stay visible but disabled for
  every other document.
- On macOS the DOCX viewer paints the viewer background around the pages
  (it was white). The example's macOS app has the print entitlement, which
  printing needs in a sandboxed app.
- The example gallery includes colorful sample documents (`colorful.pdf`,
  `colorful.pptx`, `colorful.xlsx` and `colorful.docx`) beside the plainer
  files the tests use. `colorful.pdf` has bookmarks for the outline sheet.

## 0.5.1

- WebAssembly: sharing a document on the web no longer imports `share_plus`,
  so the package is WebAssembly-compatible again. A browser that can share a
  file opens its share sheet; otherwise the file downloads, as before, now
  through a blob URL so large documents download too. Dismissing the sheet is
  not an error. Android and iOS still use the system share sheet.

## 0.5.0

- PDF text can be selected and copied. `DocumentViewer.enableTextSelection`
  turns it off. Search highlights stay separate from the selection. Word,
  PowerPoint and Excel are not selectable yet.
- Outlines: `DocumentOutlineEntry`, `DocumentController.outline` and
  `goToOutline`, and `DocumentRenderer.outline`. PDF bookmarks have a title,
  a zero-based page and nested entries. The toolbar outline button jumps to
  the chosen entry. A PDF without bookmarks, and every other format, has an
  empty outline.
- The toolbar can share the original file and, for PDF, print it.
  `showOutline`, `showShare` and `showPrint` turn those buttons off. Both
  buttons are disabled while the file is being prepared. On the web, a
  browser that cannot share files downloads the file instead.
- DOCX pinch zoom (and ctrl+wheel or trackpad pinch on the web), within
  the same zoom limits as the buttons. The point between the fingers stays
  in place while zooming.
- Depends on `share_plus`, `printing`, and pdfrx 3.7.0. In a dark theme, a
  PDF renders in dark mode and keeps embedded images;
  `DocumentViewer.darkMode` turns that off (`false`) or on (`true`).
  Screen readers announce each PDF page through `PdfrxLocalizations`
  ("Page 1" in English). While a PDF lays its pages out, the visible page stays in place.

## 0.4.2

- XLSX: numbers, dates, times, currencies and percentages are shown with the
  cell's number format, as Excel shows them with an English (United States)
  locale: `01/01/17`, `€100.00`, `11:00` and `10.00%` instead of `42736`,
  `100`, `0.4583333333` and `0.1`. Built-in and custom formats, sections for
  negatives and zero, thousands separators, scientific notation, elapsed
  times and 1904 dates are handled; fractions show the plain number.
- XLSX: column widths and row heights come from the file, and hidden
  columns and rows are hidden. Long text runs into the empty cells next to
  it, as in Excel (to the right, to the left when right-aligned, both ways
  when centered); text with "Wrap text" wraps and its row grows to fit
  when the file sets no height. Numbers sit on the right unless the cell
  says otherwise, show `###` when the column is too narrow, and text
  follows the cell's vertical alignment (bottom by default). Paper pages
  split by the real column widths and row heights.
- Example: an "Open file" button picks a PDF, Word, PowerPoint or Excel file
  from the device.

## 0.4.1

- Requires pdfrx 3.5.0 and material_ui 1.13.0 or newer.
- On narrow screens the toolbar keeps the page indicator and moves the
  buttons that do not fit into a "More" menu (`DocumentToolbar.moreKey`).
  Search and zoom stay on the bar longest.
- PDF: the page indicator now shows the right page when several pages fit
  on screen. At the end of the document it shows the last page; before, a
  wide horizontal view could stay on page 1.

## 0.4.0

- `DocumentViewer.minZoom` and `maxZoom` limit how far the user can zoom out
  and in, for every format. Without them each format keeps its own limits.
- `DocumentToolbarOptions.style` takes a `DocumentToolbarStyle`, which sets
  the toolbar's background, text and icon colors, title and page indicator
  text styles, elevation and height.
- `DocumentViewer.scrollDirection` and `DocumentController.setScrollDirection`
  make pages follow each other vertically or horizontally, for every format.
  PowerPoint, Excel and Word 97-2003 can now scroll vertically through all
  pages. Without a direction each format keeps its own.
- `DocumentViewer.pageSize` and `DocumentController.setPageSize` lay Excel
  and Word 97-2003 pages out on paper: `DocumentPageSize.a4`, `letter`,
  `legal`, `a3`, `a5` or a size of your own. Sheets split across pages and
  text flows from page to page.
- The toolbar has a layout menu for the scroll direction and paper size
  (`DocumentToolbarOptions.showLayout` and `pageSizes`).
- `DocumentCapabilities` gains `scrollDirection` and `pageSize`.
- Web: menus, dialogs and the summary sheet over a DOCX document now get
  their taps; before, the document's frame could take them.
- Fixed "setState() or markNeedsBuild() called during build" when a
  `DocumentViewer` starts loading while another widget listens to the same
  `DocumentController`, for example a new viewer for each picked file, or a
  title built from the controller. The viewer now tells listeners about the
  loading state after the frame.
- A viewer leaving the tree no longer closes a document that a newer viewer
  has since loaded into the same controller; before, the new viewer could
  stay on its loading indicator.

## 0.3.2

- Web: a picked file's `blob:` URL (for example `XFile.path` from
  `file_selector` or `image_picker`) now opens with `DocumentSource.file`
  and `DocumentSource.network`. Before, both refused it: file paths are not
  available on the web, and network sources accepted only `http` and
  `https`.

## 0.3.1

- PowerPoint: slide placeholders take their position, size, color, bold
  and alignment from the slide layout and master, so titles and subtitles
  no longer overlap. Theme colors are resolved, backgrounds (colors and
  pictures) and the master's own shapes are drawn, text keeps its vertical
  anchor and insets, and line breaks inside a paragraph are kept.
- Excel: cells show bold, italic and underlined text, font colors, solid
  fills and horizontal alignment from the workbook's cell styles.

## 0.3.0

- PowerPoint (`.pptx`): one page per slide, with text, solid fills, pictures
  and links, pinch zoom, thumbnails, search and on-device summaries.
  Charts, SmartArt, animations and theme colors are not drawn. Shapes inside
  groups are placed and scaled with the group's transform.
- Excel (`.xlsx`): one page per worksheet. Formulas show the cached value
  stored in the file. Shared strings, inline strings and `http`, `https`,
  `mailto` and `tel` links are read. Error cells show their error text, and
  numbers show at most 15 significant digits, as in Excel. Dates may appear
  as serial numbers. Only the cells near the visible part of a sheet are
  built, so large sheets scroll smoothly.
- Word 97-2003 (`.doc`): extracted text on reading pages (a page break, then
  40 lines). Images and tables are not laid out. Documents older than Word
  97 are refused.
- A whole ZIP or OLE file is recognised from its contents, so a presentation
  saved as `slides.bin` is still a presentation. PDF files are still
  recognised from the header alone.
- Password-protected `.doc`, `.pptx` and `.xlsx` files fail with
  `passwordRequired`. The password is not used to decrypt them, so entering
  one and reloading fails again.
- `DocumentToolbarOptions.actions` adds the app's own buttons
  (`DocumentToolbarAction`: icon, tooltip, `onPressed`) after the built-in
  controls.
- The `archive` package is now a direct dependency, used to read Office Open
  XML packages.

## 0.2.0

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
