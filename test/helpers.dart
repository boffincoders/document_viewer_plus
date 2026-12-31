import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:document_viewer_plus/document_viewer_plus.dart';
import 'package:document_viewer_plus/src/cache/disk_cache.dart';
import 'package:document_viewer_plus/src/models/document_text.dart';
import 'package:document_viewer_plus/src/platform/docx_surface.dart';
import 'package:document_viewer_plus/src/rendering/cancellation.dart';
import 'package:document_viewer_plus/src/rendering/pdf/pdf_adapter.dart';
import 'package:document_viewer_plus/src/rendering/renderer_adapter.dart';
import 'package:document_viewer_plus/src/rendering/rendering_engine.dart';
import 'package:document_viewer_plus/src/rendering/source_loader.dart';
import 'package:flutter/widgets.dart';
import 'package:pdfrx/pdfrx.dart' show pdfrxInitialize;

/// Path of a file in test/fixtures.
String fixturePath(String name) => 'test/fixtures/$name';

/// Bytes of a file in test/fixtures.
Uint8List fixtureBytes(String name) =>
    File(fixturePath(name)).readAsBytesSync();

/// A PDF adapter that initialises pdfrx for plain Dart, so PDFium works in
/// `flutter test` without platform channels.
const PdfRendererAdapter testPdfAdapter = PdfRendererAdapter(
  initialize: pdfrxInitialize,
);

/// Creates an engine with a private temporary disk cache.
RenderingEngine testEngine({
  List<RendererAdapter>? adapters,
  DocumentRendererConfig config = const DocumentRendererConfig(),
  Directory? cacheDirectory,
}) {
  final directory =
      cacheDirectory ?? Directory.systemTemp.createTempSync('dvp_cache_');
  return RenderingEngine(
    adapters: adapters ?? const [testPdfAdapter],
    config: config,
    diskCache: DiskCache(
      directory: () async => directory,
      maxBytes: config.diskCacheBytes,
    ),
  );
}

/// A valid 1x1 transparent PNG, used as fake thumbnail output.
final Uint8List fakePng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA'
  '60e6kgAAAABJRU5ErkJggg==',
);

/// A scriptable adapter for PDF-format sources.
class FakeAdapter implements RendererAdapter {
  FakeAdapter({
    this.pageCount = 3,
    this.capabilities = pdfCapabilities,
    this.openError,
    this.renderGate,
    this.pageTexts,
    this.outline = const [],
    this.openedFormat = DocumentFormat.pdf,
  });

  /// The text of each page; defaults to `Page N text.` per page.
  List<String>? pageTexts;

  /// Returned by [FakeDocument.loadOutline].
  final List<DocumentOutlineEntry> outline;

  /// The format reported by an opened document. The adapter itself stays
  /// a PDF adapter so PDF bytes still reach it.
  final DocumentFormat openedFormat;

  /// Thrown by text extraction and search when set.
  DocumentException? textError;

  /// When set, text extraction and search wait for it to complete.
  Completer<void>? textGate;

  final int pageCount;
  @override
  final DocumentCapabilities capabilities;

  /// Thrown by [open] when set.
  DocumentException? openError;

  /// When set, renders wait for it to complete.
  Completer<void>? renderGate;

  int opens = 0;
  int renders = 0;
  int activeRenders = 0;
  int maxActiveRenders = 0;
  int? lastPageIndex;
  int? lastMaxWidth;
  final List<FakeDocument> documents = [];

  @override
  DocumentFormat get format => DocumentFormat.pdf;

  @override
  Future<OpenedDocument> open(
    LoadedDocument document, {
    String? password,
  }) async {
    opens++;
    final error = openError;
    if (error != null) {
      throw error;
    }
    final opened = FakeDocument(this, password: password);
    documents.add(opened);
    return opened;
  }
}

/// A document opened by [FakeAdapter].
class FakeDocument implements OpenedDocument, RotatableDocument {
  FakeDocument(this.adapter, {this.password});

  final FakeAdapter adapter;
  final String? password;
  bool disposed = false;
  FakeViewerState? viewer;

  @override
  int quarterTurns = 0;

  @override
  DocumentInfo get info => DocumentInfo(
    format: adapter.openedFormat,
    pageCount: adapter.capabilities.pagination ? adapter.pageCount : null,
    capabilities: adapter.capabilities,
  );

  @override
  Future<List<DocumentOutlineEntry>> loadOutline() async => adapter.outline;

  @override
  Future<Uint8List> renderThumbnail({
    required int pageIndex,
    required int maxWidth,
    required int maxHeight,
    CancellationToken? cancellation,
  }) async {
    adapter
      ..renders += 1
      ..activeRenders += 1;
    if (adapter.activeRenders > adapter.maxActiveRenders) {
      adapter.maxActiveRenders = adapter.activeRenders;
    }
    try {
      await adapter.renderGate?.future;
      cancellation?.throwIfCancelled();
      adapter
        ..lastPageIndex = pageIndex
        ..lastMaxWidth = maxWidth;
      return fakePng;
    } finally {
      adapter.activeRenders -= 1;
    }
  }

  @override
  Future<List<String>> extractText({CancellationToken? cancellation}) async {
    await adapter.textGate?.future;
    cancellation?.throwIfCancelled();
    final error = adapter.textError;
    if (error != null) {
      throw error;
    }
    return adapter.pageTexts ??
        [for (var i = 0; i < adapter.pageCount; i++) 'Page ${i + 1} text.'];
  }

  @override
  Future<List<DocumentSearchMatch>> search(
    String query, {
    bool caseSensitive = false,
    int? maxMatches,
    CancellationToken? cancellation,
  }) async => findMatches(
    await extractText(cancellation: cancellation),
    query,
    caseSensitive: caseSensitive,
    maxMatches: maxMatches,
  );

  @override
  OpenedDocument withPageSize(DocumentPageSize? pageSize) => this;

  @override
  Widget buildViewer(ViewerBinding binding) =>
      FakeViewer(document: this, binding: binding);

  @override
  Future<void> dispose() async {
    disposed = true;
  }
}

/// A stand-in viewer that records the controller's commands.
class FakeViewer extends StatefulWidget {
  const FakeViewer({super.key, required this.document, required this.binding});

  final FakeDocument document;
  final ViewerBinding binding;

  @override
  State<FakeViewer> createState() => FakeViewerState();
}

class FakeViewerState extends State<FakeViewer>
    implements ViewerDelegate, RotatingViewer, HighlightingViewer {
  final List<String> calls = [];

  @override
  void initState() {
    super.initState();
    widget.document.viewer = this;
    widget.binding.onAttach(this);
  }

  @override
  void didUpdateWidget(FakeViewer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.binding, widget.binding)) {
      oldWidget.binding.onDetach(this);
      widget.binding.onAttach(this);
    }
  }

  @override
  void dispose() {
    widget.binding.onDetach(this);
    super.dispose();
  }

  /// Simulates the user scrolling to [pageIndex].
  void scrollTo(int pageIndex) => widget.binding.onPageChanged(pageIndex);

  /// Simulates a pinch to [zoom].
  void pinchTo(double zoom) => widget.binding.onZoomChanged(zoom);

  @override
  Future<void> goToPage(int pageIndex) async {
    calls.add('goToPage($pageIndex)');
    widget.binding.onPageChanged(pageIndex);
  }

  @override
  Future<void> setZoom(double zoom) async {
    calls.add('setZoom($zoom)');
    widget.binding.onZoomChanged(zoom);
  }

  @override
  Future<void> zoomIn() async => calls.add('zoomIn');

  @override
  Future<void> zoomOut() async => calls.add('zoomOut');

  @override
  void showSearchMatches(
    List<DocumentSearchMatch> matches,
    int? currentIndex,
  ) => calls.add('showSearchMatches(${matches.length}, $currentIndex)');

  @override
  Future<void> goToMatch(DocumentSearchMatch match) async {
    calls.add('goToMatch(${match.pageIndex}:${match.start})');
    widget.binding.onPageChanged(match.pageIndex);
  }

  @override
  double pageOffset = 0;

  @override
  Future<void> restore(int pageIndex, double pageOffset, double? zoom) async {
    calls.add('restore($pageIndex, $pageOffset, $zoom)');
    this.pageOffset = pageOffset;
    widget.binding.onPageChanged(pageIndex);
  }

  @override
  Future<void> rotate(int quarterTurns) async {
    calls.add('rotate($quarterTurns)');
    widget.document.quarterTurns = quarterTurns;
  }

  /// The highlights last shown.
  List<DocumentHighlight> highlights = const [];

  /// The ranges (page, start, end) of the simulated selection.
  List<(int, int, int)> selection = const [];

  @override
  void showHighlights(List<DocumentHighlight> highlights) =>
      this.highlights = highlights;

  @override
  Future<List<DocumentHighlight>> highlightsOfSelection(Color color) async => [
    for (final (page, start, end) in selection)
      DocumentHighlight(
        pageIndex: page,
        start: start,
        end: end,
        color: color,
        text: 'marked',
      ),
  ];

  @override
  Future<void> clearSelection() async => selection = const [];

  /// Simulates choosing "Highlight" in the text menu.
  void askToHighlight() => widget.binding.onHighlightSelection!();

  /// Simulates tapping [highlight].
  void tapHighlight(DocumentHighlight highlight) =>
      widget.binding.onHighlightTap!(highlight);

  /// Whether the user may make and change highlights.
  bool get canHighlight =>
      widget.binding.onHighlightSelection != null &&
      widget.binding.onHighlightTap != null;

  /// Simulates scrolling within the page to [offset].
  void scrollWithin(double offset) {
    pageOffset = offset;
    widget.binding.onScroll?.call();
  }

  /// Simulates selecting [text].
  void select(String text) => widget.binding.onSelectionChanged?.call(text);

  /// Simulates a tap on a link to [uri].
  void tapLink(Uri uri) => widget.binding.onLinkTap?.call(uri);

  @override
  Widget build(BuildContext context) {
    final overlay = widget.binding.pageOverlayBuilder?.call(
      context,
      const DocumentPageOverlay(pageIndex: 0, size: Size(100, 140)),
    );
    final label = Text(
      'viewer page ${widget.binding.initialPageIndex}',
      textDirection: TextDirection.ltr,
    );
    return overlay == null
        ? label
        : Column(mainAxisSize: MainAxisSize.min, children: [label, overlay]);
  }
}

/// A scriptable DOCX viewer page: answers requests like the bundled
/// viewer.js, records them, and can post events.
class FakeDocxSurface implements DocxSurface {
  FakeDocxSurface({
    this.pageTexts = const ['First page text.', 'Second page text.'],
    this.failCalls = const {},
    this.silentCalls = const {},
    this.postLoaded = true,
    this.headings = const [],
  });

  /// What the page answers to `headings`.
  final List<Map<String, Object?>> headings;

  /// The text of each page; also sets the page count.
  final List<String> pageTexts;

  /// Calls answered with an error.
  final Set<String> failCalls;

  /// Calls never answered.
  final Set<String> silentCalls;

  /// Whether [load] posts the loaded event.
  final bool postLoaded;

  final StreamController<String> _messages = StreamController.broadcast();
  final List<Map<String, Object?>> requests = [];
  int appendedBytes = 0;
  bool disposed = false;
  int views = 0;

  List<String> get calls => [for (final r in requests) r['call']! as String];

  @override
  Stream<String> get messages => _messages.stream;

  /// Posts an event the way the page does.
  void post(Map<String, Object?> message) {
    if (!_messages.isClosed) {
      _messages.add(jsonEncode(message));
    }
  }

  @override
  Future<void> load() async {
    if (postLoaded) {
      scheduleMicrotask(() => post({'event': 'loaded'}));
    }
  }

  @override
  Future<void> send(String json) async {
    final request = jsonDecode(json) as Map<String, Object?>;
    requests.add(request);
    final call = request['call']! as String;
    final args = request['args']! as Map<String, Object?>;
    if (silentCalls.contains(call)) {
      return;
    }
    final id = request['id'];
    if (failCalls.contains(call)) {
      scheduleMicrotask(
        () => post({'id': id, 'ok': false, 'error': 'TypeError'}),
      );
      return;
    }
    final Object? result = switch (call) {
      'append' => () {
        appendedBytes += base64Decode(args['data']! as String).length;
        return null;
      }(),
      'render' => {
        'pages': [
          for (final _ in pageTexts) {'width': 816, 'height': 1056},
        ],
      },
      'text' => pageTexts,
      'headings' => headings,
      'thumbnail' => base64Encode(fakePng),
      _ => null,
    };
    scheduleMicrotask(() => post({'id': id, 'ok': true, 'result': result}));
  }

  @override
  set interactive(bool value) => interactiveValues.add(value);

  /// Every value given to [interactive], in order.
  final List<bool> interactiveValues = [];

  @override
  Widget buildView() {
    views++;
    return const SizedBox.expand(key: ValueKey('fake-docx-view'));
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    await _messages.close();
  }
}

/// Builds ZIP bytes with uncompressed [entries], in order.
Uint8List zipStored(List<(String, List<int>)> entries) {
  final out = BytesBuilder();
  final central = BytesBuilder();
  void u16(BytesBuilder b, int v) => b.add([v & 0xFF, (v >> 8) & 0xFF]);
  void u32(BytesBuilder b, int v) =>
      b.add([v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF]);
  for (final (name, data) in entries) {
    final offset = out.length;
    final nameBytes = utf8.encode(name);
    u32(out, 0x04034b50);
    u16(out, 20);
    u16(out, 0);
    u16(out, 0); // stored
    u32(out, 0); // time, date
    u32(out, 0); // crc (not checked here)
    u32(out, data.length);
    u32(out, data.length);
    u16(out, nameBytes.length);
    u16(out, 0);
    out
      ..add(nameBytes)
      ..add(data);
    u32(central, 0x02014b50);
    u16(central, 20);
    u16(central, 20);
    u16(central, 0);
    u16(central, 0);
    u32(central, 0);
    u32(central, 0);
    u32(central, data.length);
    u32(central, data.length);
    u16(central, nameBytes.length);
    u16(central, 0);
    u16(central, 0);
    u16(central, 0);
    u16(central, 0);
    u32(central, 0);
    u32(central, offset);
    central.add(nameBytes);
  }
  final directoryOffset = out.length;
  final directory = central.takeBytes();
  out.add(directory);
  u32(out, 0x06054b50);
  u16(out, 0);
  u16(out, 0);
  u16(out, entries.length);
  u16(out, entries.length);
  u32(out, directory.length);
  u32(out, directoryOffset);
  u16(out, 0);
  return out.takeBytes();
}

const String _drawingNs =
    'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"';

String _relationships(Map<String, String> targets) =>
    '<Relationships>'
    '${[for (final MapEntry(:key, :value) in targets.entries) '<Relationship Id="$key" Target="$value"/>'].join()}'
    '</Relationships>';

/// A two-slide PPTX whose slides set only their text: positions, the text
/// style and the background come from the layout, master and theme.
///
/// The layout places the centered title at 10, 20 (200 by 100 pixels),
/// right-aligned and anchored to the bottom, over a background picture
/// ([fakePng]). The master's title style is 40 point bold in the theme's
/// `lt2` color (#ABCDEF, mapped from `tx2`), and the master draws a
/// "Master logo" text box. The second slide hides master shapes.
Uint8List themedPptx() {
  const presentation =
      '<p:presentation $_drawingNs><p:sldSz cx="9144000" cy="6858000"/>'
      '<p:sldIdLst><p:sldId r:id="rId1"/><p:sldId r:id="rId2"/></p:sldIdLst>'
      '</p:presentation>';
  String slide(String attributes, String text) =>
      '<p:sld $_drawingNs$attributes><p:cSld><p:spTree>'
      '<p:sp><p:nvSpPr><p:nvPr><p:ph type="ctrTitle"/></p:nvPr></p:nvSpPr>'
      '<p:spPr/><p:txBody><a:bodyPr/><a:p><a:r><a:rPr lang="en-US"/>'
      '<a:t>$text</a:t></a:r><a:br><a:rPr/></a:br><a:r>'
      '<a:t>second line</a:t></a:r></a:p></p:txBody></p:sp>'
      '</p:spTree></p:cSld></p:sld>';
  const layout =
      '<p:sldLayout $_drawingNs><p:cSld><p:bg><p:bgPr><a:blipFill>'
      '<a:blip r:embed="rIdBg"/></a:blipFill></p:bgPr></p:bg><p:spTree>'
      '<p:sp><p:nvSpPr><p:nvPr><p:ph type="ctrTitle"/></p:nvPr></p:nvSpPr>'
      '<p:spPr><a:xfrm><a:off x="95250" y="190500"/>'
      '<a:ext cx="1905000" cy="952500"/></a:xfrm></p:spPr>'
      '<p:txBody><a:bodyPr anchor="b"/><a:lstStyle><a:lvl1pPr algn="r"/>'
      '</a:lstStyle><a:p><a:r><a:t>Click to edit</a:t></a:r></a:p>'
      '</p:txBody></p:sp></p:spTree></p:cSld></p:sldLayout>';
  const master =
      '<p:sldMaster $_drawingNs><p:cSld><p:bg><p:bgPr><a:solidFill>'
      '<a:srgbClr val="003366"/></a:solidFill></p:bgPr></p:bg><p:spTree>'
      '<p:sp><p:nvSpPr><p:nvPr><p:ph type="title"/></p:nvPr></p:nvSpPr>'
      '<p:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="9144000" '
      'cy="952500"/></a:xfrm></p:spPr><p:txBody><a:bodyPr anchor="ctr"/>'
      '<a:p><a:r><a:t>Master title</a:t></a:r></a:p></p:txBody></p:sp>'
      '<p:sp><p:spPr><a:xfrm><a:off x="0" y="6000000"/><a:ext cx="952500" '
      'cy="476250"/></a:xfrm></p:spPr><p:txBody><a:p><a:r>'
      '<a:t>Master logo</a:t></a:r></a:p></p:txBody></p:sp>'
      '</p:spTree></p:cSld>'
      '<p:clrMap bg1="lt1" tx1="dk1" bg2="lt2" tx2="lt2"/>'
      '<p:txStyles><p:titleStyle><a:lvl1pPr algn="ctr"><a:defRPr sz="4000" '
      'b="1"><a:solidFill><a:schemeClr val="tx2"/></a:solidFill>'
      '<a:effectLst><a:outerShdw><a:srgbClr val="000000"/></a:outerShdw>'
      '</a:effectLst></a:defRPr></a:lvl1pPr><a:lvl2pPr><a:defRPr sz="1000"/>'
      '</a:lvl2pPr></p:titleStyle></p:txStyles></p:sldMaster>';
  const theme =
      '<a:theme $_drawingNs><a:themeElements><a:clrScheme name="t">'
      '<a:dk1><a:sysClr val="windowText" lastClr="000000"/></a:dk1>'
      '<a:lt1><a:srgbClr val="FFFFFF"/></a:lt1>'
      '<a:dk2><a:srgbClr val="1F497D"/></a:dk2>'
      '<a:lt2><a:srgbClr val="ABCDEF"/></a:lt2>'
      '</a:clrScheme></a:themeElements></a:theme>';
  return zipStored([
    ('ppt/presentation.xml', utf8.encode(presentation)),
    (
      'ppt/_rels/presentation.xml.rels',
      utf8.encode(
        _relationships({
          'rId1': 'slides/slide1.xml',
          'rId2': 'slides/slide2.xml',
        }),
      ),
    ),
    ('ppt/slides/slide1.xml', utf8.encode(slide('', 'Deck title'))),
    (
      'ppt/slides/slide2.xml',
      utf8.encode(slide(' showMasterSp="0"', 'Plain title')),
    ),
    for (final number in [1, 2])
      (
        'ppt/slides/_rels/slide$number.xml.rels',
        utf8.encode(
          _relationships({'rId1': '../slideLayouts/slideLayout1.xml'}),
        ),
      ),
    ('ppt/slideLayouts/slideLayout1.xml', utf8.encode(layout)),
    (
      'ppt/slideLayouts/_rels/slideLayout1.xml.rels',
      utf8.encode(
        _relationships({
          'rId1': '../slideMasters/slideMaster1.xml',
          'rIdBg': '../media/background.png',
        }),
      ),
    ),
    ('ppt/slideMasters/slideMaster1.xml', utf8.encode(master)),
    (
      'ppt/slideMasters/_rels/slideMaster1.xml.rels',
      utf8.encode(_relationships({'rId1': '../theme/theme1.xml'})),
    ),
    ('ppt/theme/theme1.xml', utf8.encode(theme)),
    ('ppt/media/background.png', fakePng),
  ]);
}

/// An XLSX with one sheet whose header cell (A1) uses a bold, italic,
/// underlined font in the theme's `accent1` color (#4F81BD) on a solid
/// yellow fill, centered; B1 uses the plain style and C1 an unknown one.
Uint8List styledXlsx() {
  const styles =
      '<styleSheet><fonts count="2"><font><sz val="11"/><color theme="1"/>'
      '</font><font><b/><i/><u/><color theme="4"/></font></fonts>'
      '<fills count="3"><fill><patternFill patternType="none"/></fill>'
      '<fill><patternFill patternType="gray125"/></fill>'
      '<fill><patternFill patternType="solid"><fgColor rgb="FFFFFF00"/>'
      '<bgColor indexed="64"/></patternFill></fill></fills>'
      '<cellStyleXfs count="1"><xf fontId="1" fillId="2"/></cellStyleXfs>'
      '<cellXfs count="2"><xf fontId="0" fillId="0"/>'
      '<xf fontId="1" fillId="2" applyFont="1"><alignment '
      'horizontal="center"/></xf></cellXfs></styleSheet>';
  const theme =
      '<a:theme $_drawingNs><a:themeElements><a:clrScheme name="t">'
      '<a:dk1><a:sysClr val="windowText" lastClr="000000"/></a:dk1>'
      '<a:lt1><a:srgbClr val="FFFFFF"/></a:lt1>'
      '<a:dk2><a:srgbClr val="1F497D"/></a:dk2>'
      '<a:lt2><a:srgbClr val="EEECE1"/></a:lt2>'
      '<a:accent1><a:srgbClr val="4F81BD"/></a:accent1>'
      '</a:clrScheme></a:themeElements></a:theme>';
  const sheet =
      '<worksheet><sheetData><row r="1">'
      '<c r="A1" s="1" t="inlineStr"><is><t>Heading</t></is></c>'
      '<c r="B1" s="0"><v>2</v></c><c r="C1" s="9"><v>3</v></c>'
      '</row></sheetData></worksheet>';
  return zipStored([
    (
      'xl/workbook.xml',
      utf8.encode(
        '<workbook><sheets><sheet name="Styled" r:id="rId1"/></sheets>'
        '</workbook>',
      ),
    ),
    (
      'xl/_rels/workbook.xml.rels',
      utf8.encode(
        _relationships({
          'rId1': 'worksheets/sheet1.xml',
          'rId2': 'styles.xml',
          'rId3': 'theme/theme1.xml',
        }),
      ),
    ),
    ('xl/worksheets/sheet1.xml', utf8.encode(sheet)),
    ('xl/styles.xml', utf8.encode(styles)),
    ('xl/theme/theme1.xml', utf8.encode(theme)),
  ]);
}

/// The opaque colors found in a picture of [size] drawn by [paint].
Future<Set<int>> paintedColors(
  Size size,
  void Function(Canvas canvas) paint,
) async {
  final recorder = PictureRecorder();
  paint(Canvas(recorder));
  final picture = recorder.endRecording();
  final image = await picture.toImage(size.width.ceil(), size.height.ceil());
  final data = await image.toByteData(format: ImageByteFormat.rawRgba);
  image.dispose();
  picture.dispose();
  final bytes = data!.buffer.asUint8List();
  return {
    for (var i = 0; i < bytes.length; i += 4)
      if (bytes[i + 3] == 0xFF)
        0xFF000000 | bytes[i] << 16 | bytes[i + 1] << 8 | bytes[i + 2],
  };
}

/// A Word document made of [body], the XML inside `w:body`. [parts] are more
/// files of the package by name, and [links] the addresses of hyperlinks by
/// id. Styles, numbering, settings and notes are found by their usual names.
Uint8List wordFile(
  String body, {
  Map<String, String> parts = const {},
  Map<String, List<int>> media = const {},
  Map<String, String> links = const {},
}) {
  const office =
      'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
  String type(String name) => name.startsWith('word/theme')
      ? 'theme'
      : name.startsWith('word/media')
      ? 'image'
      : RegExp(r'word/([a-z]+)').firstMatch(name)![1]!;
  final names = [...parts.keys, ...media.keys];
  final relations = [
    for (final name in names)
      '<Relationship Id="${name.split('/').last.split('.').first}" '
          'Type="$office/${type(name)}" Target="${name.substring(5)}"/>',
    for (final MapEntry(:key, :value) in links.entries)
      '<Relationship Id="$key" Type="$office/hyperlink" Target="$value" '
          'TargetMode="External"/>',
  ].join();
  return zipStored([
    (
      'word/document.xml',
      utf8.encode('<w:document><w:body>$body</w:body></w:document>'),
    ),
    (
      'word/_rels/document.xml.rels',
      utf8.encode('<Relationships>$relations</Relationships>'),
    ),
    for (final MapEntry(:key, :value) in parts.entries)
      (key, utf8.encode(value)),
    for (final MapEntry(:key, :value) in media.entries) (key, value),
  ]);
}

/// A Word paragraph with [text] and the paragraph [properties].
String wordParagraph(String text, [String properties = '']) =>
    '<w:p><w:pPr>$properties</w:pPr>'
    '<w:r><w:t xml:space="preserve">$text</w:t></w:r></w:p>';

/// A PDF with a page for each of [pages], which holds that text and nothing
/// when it is empty.
Uint8List pdfWithPages(List<String> pages) {
  final objects = [
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Count ${pages.length} /Kids '
        '[${[for (var i = 0; i < pages.length; i++) '${4 + i * 2} 0 R'].join(' ')}] >>',
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
    for (final (i, text) in pages.indexed) ...[
      '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 200] /Contents '
          '${5 + i * 2} 0 R /Resources << /Font << /F1 3 0 R >> >> >>',
      () {
        final content = text.isEmpty
            ? ''
            : 'BT /F1 12 Tf 20 100 Td ($text) Tj ET';
        return '<< /Length ${content.length} >>\nstream\n$content\nendstream';
      }(),
    ],
  ];
  final out = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[];
  for (final (i, object) in objects.indexed) {
    offsets.add(out.length);
    out.write('${i + 1} 0 obj\n$object\nendobj\n');
  }
  final xref = out.length;
  out.write('xref\n0 ${objects.length + 1}\n0000000000 65535 f \n');
  for (final offset in offsets) {
    out.write('${'$offset'.padLeft(10, '0')} 00000 n \n');
  }
  out.write(
    'trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\n'
    'startxref\n$xref\n%%EOF\n',
  );
  return ascii.encode(out.toString());
}
