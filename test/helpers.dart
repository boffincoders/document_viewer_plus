import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:document_viewer_plus/document_viewer_plus.dart';
import 'package:document_viewer_plus/src/cache/disk_cache.dart';
import 'package:document_viewer_plus/src/models/document_text.dart';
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
  });

  /// The text of each page; defaults to `Page N text.` per page.
  List<String>? pageTexts;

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
class FakeDocument implements OpenedDocument {
  FakeDocument(this.adapter, {this.password});

  final FakeAdapter adapter;
  final String? password;
  bool disposed = false;
  FakeViewerState? viewer;

  @override
  DocumentInfo get info => DocumentInfo(
    format: DocumentFormat.pdf,
    pageCount: adapter.capabilities.pagination ? adapter.pageCount : null,
    capabilities: adapter.capabilities,
  );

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

class FakeViewerState extends State<FakeViewer> implements ViewerDelegate {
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
  Widget build(BuildContext context) => Text(
    'viewer page ${widget.binding.initialPageIndex}',
    textDirection: TextDirection.ltr,
  );
}
