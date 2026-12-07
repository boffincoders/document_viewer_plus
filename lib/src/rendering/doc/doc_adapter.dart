import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../../models/document_exception.dart';
import '../../models/document_format.dart';
import '../../models/document_info.dart';
import '../../models/document_text.dart';
import '../../platform/platform.dart';
import '../cancellation.dart';
import '../office/office_raster.dart';
import '../office/office_view.dart';
import '../renderer_adapter.dart';
import '../source_loader.dart';
import 'doc_document.dart';

/// Word 97-2003 capabilities: reading pages, zoom, thumbnails and text.
const DocumentCapabilities docCapabilities = DocumentCapabilities(
  pagination: true,
  zoom: true,
  thumbnails: true,
  anyPageThumbnail: true,
  text: true,
);

const double _docFont = 16;
const double _docLineHeight = 1.4;
const double _docPadding = 24;
const Size _docPage = Size(612, 792);

/// Renders Word 97-2003 documents as pages of extracted text.
///
/// A password is not used to decrypt the file. An encrypted document fails
/// with [DocumentErrorCode.passwordRequired].
class DocRendererAdapter implements RendererAdapter {
  /// Creates the adapter.
  const DocRendererAdapter();

  @override
  DocumentFormat get format => DocumentFormat.doc;

  @override
  DocumentCapabilities get capabilities => docCapabilities;

  @override
  Future<OpenedDocument> open(
    LoadedDocument document, {
    String? password,
  }) async {
    final bytes = await _bytes(document);
    return DocOpenedDocument(readDocText(bytes));
  }
}

/// An open Word 97-2003 document.
class DocOpenedDocument implements OpenedDocument {
  /// Creates an open document.
  DocOpenedDocument(this.text)
    : info = DocumentInfo(
        format: DocumentFormat.doc,
        pageCount: text.pages.length,
        capabilities: docCapabilities,
      );

  /// The extracted reading pages.
  final DocText text;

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
    final fitted = fitInside(_docPage, maxWidth, maxHeight);
    return rasterize(fitted.width, fitted.height, (canvas, size) {
      canvas.drawRect(
        ui.Offset.zero & size,
        ui.Paint()..color = const ui.Color(0xFFFFFFFF),
      );
      paintOfficeText(
        canvas,
        text.pages[pageIndex],
        ui.Rect.fromLTWH(12, 12, size.width - 24, size.height - 24),
      );
    });
  }

  @override
  Future<List<String>> extractText({CancellationToken? cancellation}) async {
    cancellation?.throwIfCancelled();
    return text.pages;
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
      _DocView(text: text, binding: binding);

  @override
  Future<void> dispose() async {}

  void _checkPage(int pageIndex) {
    final count = text.pages.length;
    if (pageIndex < 0 || pageIndex >= count) {
      throw DocumentException(
        DocumentErrorCode.pageOutOfRange,
        'Page index $pageIndex is outside 0..${count - 1}.',
      );
    }
  }
}

class _DocView extends StatelessWidget {
  const _DocView({required this.text, required this.binding});

  final DocText text;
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
      pageCount: text.pages.length,
      pageSize: (index, zoom, view) =>
          docPageSize(text.pages[index], style(zoom), scaler, zoom, view),
      pageBuilder: (context, details) => ColoredBox(
        color: const Color(0xFFFFFFFF),
        child: Padding(
          padding: EdgeInsets.all(_docPadding * details.zoom),
          child: Text.rich(
            _spans(text.pages[details.index], style(details.zoom), details),
            textScaler: scaler,
          ),
        ),
      ),
    );
  }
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

Future<Uint8List> _bytes(LoadedDocument document) => switch (document) {
  LoadedBytes(:final bytes) => Future.value(bytes),
  LoadedFile(:final path) => readFileBytes(path),
};
