import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import '../../models/document_exception.dart';
import '../../models/document_format.dart';
import '../../models/document_info.dart';
import '../../models/document_outline.dart';
import '../../models/document_page_size.dart';
import '../../models/document_text.dart';
import '../background_parse.dart';
import '../cancellation.dart';
import '../office/heading_outline.dart';
import '../office/office_raster.dart';
import '../office/office_view.dart';
import '../pptx/pptx_model.dart';
import '../pptx/pptx_shape_view.dart';
import '../renderer_adapter.dart';
import '../source_loader.dart';
import '../xlsx/xlsx_adapter.dart';
import '../xlsx/xlsx_workbook.dart';
import 'csv_parser.dart';
import 'flow_document.dart';
import 'flow_layout.dart';
import 'markdown_parser.dart';
import 'text_decoding.dart';

/// Text and Markdown capabilities: one long page after another, zoom,
/// thumbnails and text.
const DocumentCapabilities flowCapabilities = DocumentCapabilities(
  pagination: true,
  zoom: true,
  thumbnails: true,
  anyPageThumbnail: true,
  text: true,
);

/// Renders CSV and other separated values as a sheet.
class CsvRendererAdapter implements RendererAdapter {
  /// Creates the adapter.
  const CsvRendererAdapter();

  @override
  DocumentFormat get format => DocumentFormat.csv;

  @override
  DocumentCapabilities get capabilities => xlsxCapabilities;

  @override
  Future<OpenedDocument> open(
    LoadedDocument document, {
    String? password,
  }) async => XlsxOpenedDocument(
    await parseInBackground(document, _parseCsv),
    format: DocumentFormat.csv,
  );
}

/// Renders plain text files.
class TextRendererAdapter implements RendererAdapter {
  /// Creates the adapter.
  const TextRendererAdapter();

  @override
  DocumentFormat get format => DocumentFormat.txt;

  @override
  DocumentCapabilities get capabilities => flowCapabilities;

  @override
  Future<OpenedDocument> open(
    LoadedDocument document, {
    String? password,
  }) async => FlowOpenedDocument(
    await parseInBackground(document, _parseText),
    DocumentFormat.txt,
  );
}

/// Renders Markdown files with their formatting.
class MarkdownRendererAdapter implements RendererAdapter {
  /// Creates the adapter.
  const MarkdownRendererAdapter();

  @override
  DocumentFormat get format => DocumentFormat.markdown;

  @override
  DocumentCapabilities get capabilities => flowCapabilities;

  @override
  Future<OpenedDocument> open(
    LoadedDocument document, {
    String? password,
  }) async => FlowOpenedDocument(
    await parseInBackground(document, _parseMarkdown),
    DocumentFormat.markdown,
  );
}

XlsxWorkbook _parseCsv(Uint8List bytes) => csvWorkbook(decodeText(bytes));

FlowDocument _parseText(Uint8List bytes) =>
    FlowDocument.plain(decodeText(bytes));

FlowDocument _parseMarkdown(Uint8List bytes) =>
    parseMarkdown(decodeText(bytes));

/// The space around the text, and the widest a line of it gets, at 100% zoom.
const double _padding = 20;
const double _widestText = 760;

/// The size a thumbnail shows, at 100% zoom.
const Size _thumbnailPage = Size(612, 792);

/// An open text or Markdown document.
class FlowOpenedDocument implements OpenedDocument {
  /// Creates an open document.
  FlowOpenedDocument(this.document, DocumentFormat format)
    : info = DocumentInfo(
        format: format,
        pageCount: document.pages.length,
        capabilities: flowCapabilities,
      );

  /// The parsed document.
  final FlowDocument document;

  @override
  final DocumentInfo info;

  @override
  Future<Uint8List> renderThumbnail({
    required int pageIndex,
    required int maxWidth,
    required int maxHeight,
    CancellationToken? cancellation,
  }) async {
    cancellation?.throwIfCancelled();
    final pages = document.pages;
    if (pageIndex < 0 || pageIndex >= pages.length) {
      throw DocumentException(
        DocumentErrorCode.pageOutOfRange,
        'Page index $pageIndex is outside 0..${pages.length - 1}.',
      );
    }
    final fitted = fitInside(_thumbnailPage, maxWidth, maxHeight);
    final scale = fitted.width / _thumbnailPage.width;
    final padding = _padding * scale;
    final shapes = pages[pageIndex]
        .layout(fitted.width - 2 * padding, scale)
        .shapes;
    return rasterize(fitted.width, fitted.height, (canvas, size) {
      canvas
        ..drawRect(Offset.zero & size, Paint()..color = const Color(0xFFFFFFFF))
        ..translate(padding, padding);
      for (final shape in shapes) {
        if (shape.rect.top < size.height) {
          paintPptxObject(canvas, shape, shape.rect, null, scale);
        }
      }
    });
  }

  @override
  Future<List<String>> extractText({CancellationToken? cancellation}) async {
    cancellation?.throwIfCancelled();
    return [for (final page in document.pages) page.text];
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
  Future<List<DocumentOutlineEntry>> loadOutline() async =>
      headingOutline(document.headings);

  @override
  Widget buildViewer(ViewerBinding binding) =>
      _FlowView(document: document, binding: binding);

  @override
  Future<void> dispose() async {}
}

class _FlowView extends StatefulWidget {
  const _FlowView({required this.document, required this.binding});

  final FlowDocument document;
  final ViewerBinding binding;

  @override
  State<_FlowView> createState() => _FlowViewState();
}

typedef _PageLayout = ({List<PptxShape> shapes, double height});

class _FlowViewState extends State<_FlowView> {
  /// The pages laid out so far at [_width] and [_scale].
  final Map<int, _PageLayout> _layouts = {};
  double _width = 0;
  double _scale = 0;

  _PageLayout _layoutOf(int index, double width, double scale) {
    if (width != _width || scale != _scale) {
      _layouts.clear();
      _width = width;
      _scale = scale;
    }
    return _layouts[index] ??= widget.document.pages[index].layout(
      width,
      scale,
    );
  }

  /// The width of the text on a page [pageWidth] wide.
  static double _textWidth(double pageWidth, double zoom) => math.max(
    1,
    math.min(pageWidth - 2 * _padding * zoom, _widestText * zoom),
  );

  @override
  Widget build(BuildContext context) {
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    return OfficePageView(
      binding: widget.binding,
      pageCount: widget.document.pages.length,
      pageSize: (index, zoom, view) {
        final width = math.max(view.width, view.width * zoom);
        final layout = _layoutOf(
          index,
          _textWidth(width, zoom),
          zoom * textScale,
        );
        return Size(
          width,
          math.max(view.height, layout.height + 2 * _padding * zoom),
        );
      },
      pageBuilder: (context, details) => LayoutBuilder(
        builder: (context, constraints) {
          final zoom = details.zoom;
          final width = _textWidth(constraints.maxWidth, zoom);
          final layout = _layoutOf(details.index, width, zoom * textScale);
          final origin = Offset(
            (constraints.maxWidth - width) / 2,
            _padding * zoom,
          );
          final current = layout.shapes.indexWhere(
            (shape) =>
                shape.end > shape.start &&
                officeCurrentHit(
                  details.matches,
                  details.currentMatch,
                  details.index,
                  shape.start,
                  shape.end,
                ),
          );
          return ColoredBox(
            color: const Color(0xFFFFFFFF),
            child: Stack(
              children: [
                for (final (i, shape) in layout.shapes.indexed)
                  PptxShapeView(
                    shape: shape,
                    rect: shape.rect.shift(origin),
                    details: details,
                    scale: zoom * textScale,
                    current: i == current,
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}
