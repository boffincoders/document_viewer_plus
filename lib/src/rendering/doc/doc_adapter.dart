import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../../models/document_exception.dart';
import '../../models/document_format.dart';
import '../../models/document_info.dart';
import '../../models/document_outline.dart';
import '../../models/document_page_size.dart';
import '../../models/document_text.dart';
import '../background_parse.dart';
import '../cancellation.dart';
import '../docx/docx_adapter.dart' show docxCapabilities;
import '../docx/docx_layout.dart';
import '../docx/docx_page_adapter.dart';
import '../docx/docx_reader.dart';
import '../office/office_raster.dart';
import '../office/office_view.dart';
import '../renderer_adapter.dart';
import '../source_loader.dart';
import 'doc_document.dart';
import 'doc_parts.dart';

/// The capabilities of a Word 97-2003 document whose formatting could not
/// be read: reading pages, zoom, thumbnails and text.
const DocumentCapabilities docCapabilities = DocumentCapabilities(
  pagination: true,
  zoom: true,
  thumbnails: true,
  anyPageThumbnail: true,
  text: true,
  scrollDirection: Axis.horizontal,
  pageSize: true,
);

const double _docFont = 16;
const double _docLineHeight = 1.4;
const double _docPadding = 24;
const Size _docPage = Size(612, 792);

/// Renders Word 97-2003 documents on Word's own pages, with their
/// formatting, as DOCX documents are drawn with Flutter alone.
///
/// When the formatting cannot be read, the document opens as pages of its
/// text with [docCapabilities] instead. A password is not used to decrypt
/// the file. An encrypted document fails with
/// [DocumentErrorCode.passwordRequired].
class DocRendererAdapter implements RendererAdapter {
  /// Creates the adapter.
  const DocRendererAdapter();

  @override
  DocumentFormat get format => DocumentFormat.doc;

  @override
  DocumentCapabilities get capabilities => docxCapabilities;

  @override
  Future<OpenedDocument> open(
    LoadedDocument document, {
    String? password,
  }) async {
    final DocxFile file;
    try {
      file = await parseInBackground(document, parseDoc);
    } on DocumentException catch (error) {
      if (_final.contains(error.code)) {
        rethrow;
      }
      return DocOpenedDocument(await parseInBackground(document, readDocText));
    }
    return DocxPagesDocument(
      file,
      await layoutDocx(file),
      format: DocumentFormat.doc,
    );
  }

  /// Errors the text of the document would fail with as well.
  static const Set<DocumentErrorCode> _final = {
    DocumentErrorCode.passwordRequired,
    DocumentErrorCode.tooLarge,
  };
}

/// An open Word 97-2003 document.
class DocOpenedDocument implements OpenedDocument {
  /// Creates an open document of reading pages, or of [pageSize] pages
  /// when that is set.
  DocOpenedDocument(DocText text, {DocumentPageSize? pageSize})
    : this._(
        text,
        pageSize,
        pageSize == null ? text.pages : docPaperPages(text.sections, pageSize),
      );

  DocOpenedDocument._(this.text, this.pageSize, this.pages)
    : info = DocumentInfo(
        format: DocumentFormat.doc,
        pageCount: pages.length,
        capabilities: docCapabilities,
      );

  /// The extracted text.
  final DocText text;

  /// The paper size of the pages, or null for reading pages.
  final DocumentPageSize? pageSize;

  /// The text of each page.
  final List<String> pages;

  @override
  final DocumentInfo info;

  @override
  Future<Uint8List> renderThumbnail({
    required int pageIndex,
    required int maxWidth,
    required int maxHeight,
    CancellationToken? cancellation,
  }) {
    cancellation?.throwIfCancelled();
    _checkPage(pageIndex);
    final paper = pageSize;
    final fitted = fitInside(
      paper == null ? _docPage : Size(paper.width, paper.height),
      maxWidth,
      maxHeight,
    );
    return rasterize(fitted.width, fitted.height, (canvas, size) {
      canvas.drawRect(
        ui.Offset.zero & size,
        ui.Paint()..color = const ui.Color(0xFFFFFFFF),
      );
      paintOfficeText(
        canvas,
        pages[pageIndex],
        ui.Rect.fromLTWH(12, 12, size.width - 24, size.height - 24),
      );
    });
  }

  @override
  Future<List<String>> extractText({CancellationToken? cancellation}) async {
    cancellation?.throwIfCancelled();
    return pages;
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
  OpenedDocument withPageSize(DocumentPageSize? pageSize) =>
      pageSize == this.pageSize
      ? this
      : DocOpenedDocument(text, pageSize: pageSize);

  @override
  Future<List<DocumentOutlineEntry>> loadOutline() async => const [];

  @override
  Widget buildViewer(ViewerBinding binding) {
    final paper = pageSize;
    return paper == null
        ? _DocView(pages: pages, binding: binding)
        : _DocPaperView(pages: pages, paper: paper, binding: binding);
  }

  @override
  Future<void> dispose() async {}

  void _checkPage(int pageIndex) {
    final count = pages.length;
    if (pageIndex < 0 || pageIndex >= count) {
      throw DocumentException(
        DocumentErrorCode.pageOutOfRange,
        'Page index $pageIndex is outside 0..${count - 1}.',
      );
    }
  }
}

class _DocView extends StatelessWidget {
  const _DocView({required this.pages, required this.binding});

  final List<String> pages;
  final ViewerBinding binding;

  @override
  Widget build(BuildContext context) {
    // The page is measured with the style and text scale it is drawn with,
    // so a page never cuts off its last lines.
    final base = DefaultTextStyle.of(context).style;
    final scaler = MediaQuery.textScalerOf(context);
    TextStyle style(double zoom) => base.merge(
      TextStyle(
        fontSize: _docFont * zoom,
        height: _docLineHeight,
        color: const Color(0xFF222222),
      ),
    );
    return OfficePageView(
      binding: binding,
      pageCount: pages.length,
      pageSize: (index, zoom, view) =>
          docPageSize(pages[index], style(zoom), scaler, zoom, view),
      pageBuilder: (context, details) => ColoredBox(
        color: const Color(0xFFFFFFFF),
        child: Padding(
          padding: EdgeInsets.all(_docPadding * details.zoom),
          child: Text.rich(
            _spans(pages[details.index], style(details.zoom), details),
            textScaler: scaler,
          ),
        ),
      ),
    );
  }
}

/// The text style of paper pages. It inherits nothing from the app, so the
/// pages are drawn exactly as [docPaperPages] measured them.
const TextStyle _paperStyle = TextStyle(
  inherit: false,
  fontSize: _docFont,
  height: _docLineHeight,
  color: Color(0xFF222222),
);

/// Lays out [sections] on pages of [paper], at one point per logical pixel,
/// and returns the text of each page. A section always starts a new page.
///
/// Concatenating a section's pages gives the section back.
List<String> docPaperPages(List<String> sections, DocumentPageSize paper) {
  final width = math.max(1.0, paper.width - 2 * _docPadding);
  final height = math.max(1.0, paper.height - 2 * _docPadding);
  final pages = <String>[];
  for (final section in sections) {
    if (section.isEmpty) {
      pages.add('');
      continue;
    }
    final painter = TextPainter(
      text: TextSpan(text: section, style: _paperStyle),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: width);
    var start = 0;
    var top = 0.0;
    for (final line in painter.computeLineMetrics()) {
      final lineTop = line.baseline - line.ascent;
      if (lineTop + line.height - top > height && lineTop > top) {
        final inLine = painter.getPositionForOffset(
          Offset(0, lineTop + line.height / 2),
        );
        final cut = painter.getLineBoundary(inLine).start;
        if (cut > start) {
          pages.add(section.substring(start, cut));
          start = cut;
        }
        top = lineTop;
      }
    }
    pages.add(section.substring(start));
    painter.dispose();
  }
  return pages.isEmpty ? const [''] : pages;
}

class _DocPaperView extends StatelessWidget {
  const _DocPaperView({
    required this.pages,
    required this.paper,
    required this.binding,
  });

  final List<String> pages;
  final DocumentPageSize paper;
  final ViewerBinding binding;

  @override
  Widget build(BuildContext context) => OfficePageView(
    binding: binding,
    pageCount: pages.length,
    pageSize: (index, zoom, view) => officePaperSize(paper, view, zoom),
    pageBuilder: (context, details) => officePaperPage(
      paper,
      Padding(
        padding: const EdgeInsets.all(_docPadding),
        child: Text.rich(
          _spans(pages[details.index], _paperStyle, details),
          textScaler: TextScaler.noScaling,
        ),
      ),
    ),
  );
}

/// The size of a reading page showing [page] in [style] at [zoom].
///
/// The page is at least as wide as the view and as tall as its laid-out
/// text, measured with [scaler], plus one spare line.
Size docPageSize(
  String page,
  TextStyle style,
  TextScaler scaler,
  double zoom,
  Size view,
) {
  final width = _pageWidth(view, zoom);
  final padding = _docPadding * 2 * zoom;
  final inner = math.max(1.0, width - padding);
  final painter = TextPainter(
    text: TextSpan(text: page, style: style),
    textDirection: TextDirection.ltr,
    textScaler: scaler,
  )..layout(maxWidth: inner);
  final spare = painter.preferredLineHeight;
  final content = padding + painter.height + spare;
  painter.dispose();
  final viewHeight = view.height.isFinite ? view.height : content;
  return Size(width, math.max(viewHeight, content));
}

double _pageWidth(Size view, double zoom) {
  final natural = _docPage.width * zoom;
  if (!view.width.isFinite || view.width <= 0) {
    return natural;
  }
  return math.max(view.width, natural);
}

TextSpan _spans(String page, TextStyle style, OfficePageDetails details) {
  final matches =
      details.matches
          .where((match) => match.pageIndex == details.index)
          .toList()
        ..sort((a, b) => a.start.compareTo(b.start));
  if (matches.isEmpty) {
    return TextSpan(text: page, style: style);
  }
  final children = <InlineSpan>[];
  var cursor = 0;
  var usedCurrentKey = false;
  for (final match in matches) {
    final start = match.start < 0 ? 0 : match.start;
    final end = match.end > page.length ? page.length : match.end;
    if (end <= cursor || start >= page.length || end <= start) {
      continue;
    }
    final from = start < cursor ? cursor : start;
    if (from > cursor) {
      children.add(TextSpan(text: page.substring(cursor, from)));
    }
    final current =
        !usedCurrentKey &&
        officeCurrentHit(
          details.matches,
          details.currentMatch,
          details.index,
          from,
          end,
        );
    if (current) {
      usedCurrentKey = true;
    }
    children.add(
      WidgetSpan(
        child: Text(
          page.substring(from, end),
          key: current
              ? details.currentKey
              : const ValueKey<String>('office-hit'),
          style: style.copyWith(
            backgroundColor: current
                ? details.activeHighlightColor
                : details.highlightColor,
          ),
        ),
      ),
    );
    cursor = end;
  }
  if (cursor < page.length) {
    children.add(TextSpan(text: page.substring(cursor)));
  }
  return TextSpan(style: style, children: children);
}
