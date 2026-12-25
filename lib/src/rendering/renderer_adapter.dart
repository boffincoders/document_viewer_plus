import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import '../models/document_format.dart';
import '../models/document_highlight.dart';
import '../models/document_info.dart';
import '../models/document_ocr.dart';
import '../models/document_outline.dart';
import '../models/document_overlay.dart';
import '../models/document_page_size.dart';
import '../models/document_text.dart';
import 'cancellation.dart';
import 'source_loader.dart';

/// Renders one document format. Adapters keep the public API independent of
/// rendering engines: the PDF adapter wraps pdfrx, and future formats add
/// their own adapter to the `RendererRegistry`.
abstract class RendererAdapter {
  /// The format this adapter renders.
  DocumentFormat get format;

  /// What the adapter supports.
  DocumentCapabilities get capabilities;

  /// Opens [document]. Throws `DocumentException` on failure.
  Future<OpenedDocument> open(LoadedDocument document, {String? password});
}

/// A document opened by a [RendererAdapter]. Must be disposed.
abstract class OpenedDocument {
  /// Facts about the document.
  DocumentInfo get info;

  /// Renders the page at zero-based [pageIndex] as PNG bytes that fit inside
  /// [maxWidth] x [maxHeight] pixels, preserving the aspect ratio.
  Future<Uint8List> renderThumbnail({
    required int pageIndex,
    required int maxWidth,
    required int maxHeight,
    CancellationToken? cancellation,
  });

  /// The text of every page, in page order. Pages without a text layer are
  /// empty strings.
  Future<List<String>> extractText({CancellationToken? cancellation});

  /// Finds [query] in the document's text. See `findMatches`.
  Future<List<DocumentSearchMatch>> search(
    String query, {
    bool caseSensitive = false,
    int? maxMatches,
    CancellationToken? cancellation,
  });

  /// Builds the interactive viewer for this document.
  Widget buildViewer(ViewerBinding binding);

  /// The document outline: PDF bookmarks, headings of a Word or Markdown
  /// document, slide titles or sheet names, with zero-based pages. Formats
  /// without an outline, and documents that have none, return an empty
  /// list.
  Future<List<DocumentOutlineEntry>> loadOutline() async => const [];

  /// This document laid out on pages of [pageSize], or with the format's
  /// own layout when [pageSize] is null. Formats without such a layout
  /// (see [DocumentCapabilities.pageSize]) return this document.
  ///
  /// The result shares this document's resources: the caller disposes the
  /// result, not both.
  OpenedDocument withPageSize(DocumentPageSize? pageSize);

  /// Releases native resources. Safe to call more than once.
  Future<void> dispose();
}

/// Commands a viewer accepts from a `DocumentController`.
abstract class ViewerDelegate {
  /// Scrolls to the zero-based page [pageIndex].
  Future<void> goToPage(int pageIndex);

  /// Sets the zoom level.
  Future<void> setZoom(double zoom);

  /// Zooms in one step.
  Future<void> zoomIn();

  /// Zooms out one step.
  Future<void> zoomOut();

  /// Highlights [matches], emphasising the one at [currentIndex].
  void showSearchMatches(List<DocumentSearchMatch> matches, int? currentIndex);

  /// Scrolls so that [match] is in view.
  Future<void> goToMatch(DocumentSearchMatch match);

  /// How far down the current page the top of the view is, as a share of
  /// the page's height. See `DocumentPosition.pageOffset`.
  double get pageOffset;

  /// Shows page [pageIndex] with the top of the view at [pageOffset], at
  /// [zoom] when that is not null.
  Future<void> restore(int pageIndex, double pageOffset, double? zoom);
}

/// An open document whose pages may be pictures of text.
abstract interface class OcrDocument {
  /// Reads the text of pages that have none, or null.
  abstract DocumentOcr? ocr;
}

/// An open document whose pages can be turned. Its viewer is a
/// [RotatingViewer].
abstract interface class RotatableDocument {
  /// How far the pages are turned: clockwise quarter turns, 0 to 3.
  abstract int quarterTurns;
}

/// An open document that can also be shown in reading mode.
abstract interface class ReflowableDocument {
  /// This document in one column that fits the screen.
  ///
  /// The result shares this document's resources: the caller disposes one
  /// of them, not both. Throws `DocumentException` on failure.
  Future<ReadingDocument> reading();
}

/// A document in reading mode.
abstract interface class ReadingDocument implements OpenedDocument {
  /// The same document on its pages.
  OpenedDocument get paged;
}

/// A viewer that can go to the exact place of an outline entry.
abstract interface class OutlineViewer {
  /// Shows [entry], or returns false when it is not one of this document.
  bool goToEntry(DocumentOutlineEntry entry);
}

/// A viewer that turns the pages of a [RotatableDocument].
abstract interface class RotatingViewer {
  /// Turns the pages to [quarterTurns], keeping the user's place.
  Future<void> rotate(int quarterTurns);
}

/// A viewer that draws highlights over the text of its pages.
abstract interface class HighlightingViewer {
  /// Draws [highlights] instead of the ones before.
  void showHighlights(List<DocumentHighlight> highlights);

  /// The selected text as highlights in [color], one for each page, or an
  /// empty list when nothing is selected.
  Future<List<DocumentHighlight>> highlightsOfSelection(Color color);

  /// Selects nothing.
  Future<void> clearSelection();
}

/// Connects an adapter's viewer widget to a `DocumentController`.
@immutable
class ViewerBinding {
  /// Creates a binding.
  const ViewerBinding({
    required this.initialPageIndex,
    required this.onAttach,
    required this.onDetach,
    required this.onPageChanged,
    required this.onZoomChanged,
    this.backgroundColor,
    this.searchHighlightColor = defaultSearchHighlightColor,
    this.activeSearchHighlightColor = defaultActiveSearchHighlightColor,
    this.pageOverlayBuilder,
    this.onLinkTap,
    this.minZoom,
    this.maxZoom,
    this.scrollDirection = Axis.vertical,
    this.enableTextSelection = true,
    this.darkMode = false,
    this.onScroll,
    this.onSelectionChanged,
    this.onHighlightSelection,
    this.onHighlightTap,
  });

  /// The default color of search matches: translucent yellow.
  static const Color defaultSearchHighlightColor = Color(0x7FFFEB3B);

  /// The default color of the current search match: translucent orange.
  static const Color defaultActiveSearchHighlightColor = Color(0x7FFF9800);

  /// The zero-based page shown first.
  final int initialPageIndex;

  /// Called when the viewer is ready to accept commands.
  final void Function(ViewerDelegate delegate) onAttach;

  /// Called when the viewer goes away.
  final void Function(ViewerDelegate delegate) onDetach;

  /// Called with the zero-based index of the page now in view.
  final void Function(int pageIndex) onPageChanged;

  /// Called when the zoom level changes.
  final void Function(double zoom) onZoomChanged;

  /// The color behind the pages, or `null` for the adapter's default.
  final Color? backgroundColor;

  /// The color painted over search matches.
  final Color searchHighlightColor;

  /// The color painted over the current search match.
  final Color activeSearchHighlightColor;

  /// Builds a widget over each page, or `null` for no page overlays.
  final DocumentPageOverlayBuilder? pageOverlayBuilder;

  /// Called when the user taps a link to another document or app, or `null`
  /// when such links are disabled. Links inside the document still work.
  final void Function(Uri uri)? onLinkTap;

  /// The smallest zoom the user may reach, or `null` for the adapter's own.
  final double? minZoom;

  /// The largest zoom the user may reach, or `null` for the adapter's own.
  final double? maxZoom;

  /// The direction pages follow each other in.
  final Axis scrollDirection;

  /// Whether the user can select and copy text.
  final bool enableTextSelection;

  /// Called when the document scrolls, also within a page.
  final void Function()? onScroll;

  /// Called with the selected text, empty when nothing is selected.
  final void Function(String text)? onSelectionChanged;

  /// Called when the user asks to highlight the selected text, or `null`
  /// when the user may not.
  final void Function()? onHighlightSelection;

  /// Called when the user taps a highlight, or `null` when that does
  /// nothing.
  final void Function(DocumentHighlight highlight)? onHighlightTap;

  /// Whether a PDF renders in dark mode. The viewer sets this from the
  /// surrounding theme. Other formats ignore it. Embedded images stay as
  /// they are; text and graphics invert.
  final bool darkMode;

  /// [zoom] limited to [minZoom] and [maxZoom], or to [defaultMin] and
  /// [defaultMax] where those are not set.
  double clampZoom(double zoom, double defaultMin, double defaultMax) {
    final low = minZoom ?? defaultMin;
    final high = math.max(maxZoom ?? defaultMax, low);
    return zoom.clamp(low, high).toDouble();
  }
}

/// The largest size with the aspect ratio of [page] that fits inside
/// [maxWidth] x [maxHeight], at least one pixel in each dimension.
Size fitInside(Size page, int maxWidth, int maxHeight) {
  final scale = math.min(maxWidth / page.width, maxHeight / page.height);
  return Size(
    math.max(1, (page.width * scale).floorToDouble()),
    math.max(1, (page.height * scale).floorToDouble()),
  );
}
