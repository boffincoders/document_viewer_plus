import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../controllers/document_controller.dart';
import '../models/document_exception.dart';
import '../models/document_highlight.dart';
import '../models/document_overlay.dart';
import '../models/document_page_size.dart';
import '../models/document_position.dart';
import '../models/document_source.dart';
import '../models/link_policy.dart';
import '../rendering/renderer_adapter.dart';
import 'default_states.dart';
import 'document_links.dart';
import 'document_toolbar.dart';
import 'highlight_sheet.dart';

/// Builds the widget shown while a document loads.
typedef DocumentLoadingBuilder = Widget Function(BuildContext context);

/// Builds the widget shown when a document fails to load or render.
typedef DocumentErrorBuilder = Widget Function(
  BuildContext context,
  DocumentException error,
);

/// Builds a layer over the whole viewer from its [DocumentController].
typedef DocumentOverlayBuilder = Widget Function(
  BuildContext context,
  DocumentController controller,
);

/// Receives the place the user is at in a document.
typedef DocumentPositionCallback = void Function(DocumentPosition position);

/// Receives every highlight of a document after one changed.
typedef DocumentHighlightsCallback = void Function(
  List<DocumentHighlight> highlights,
);

/// How long the view must stay still before its place is reported.
const Duration _settleTime = Duration(milliseconds: 300);

/// Displays a document with scrolling, page navigation and pinch zoom.
///
/// ```dart
/// DocumentViewer.file(
///   path: '/documents/report.pdf',
///   controller: controller,
/// );
/// ```
///
/// PDF, Word (DOCX and DOC), PowerPoint, Excel, CSV, plain text and Markdown
/// are supported. Other formats show the error state with
/// [DocumentErrorCode.unsupportedFormat]. Text can be selected and copied
/// when [enableTextSelection] is true (the default). Search highlights stay
/// separate from that selection.
///
/// A dark theme renders a PDF in dark mode, unless [darkMode] says
/// otherwise: text and graphics invert and embedded images stay as they
/// are. Screen readers name each PDF page through `PdfrxLocalizations`.
/// Pass a [DocumentController] to observe loading and page changes or to
/// navigate and zoom from code.
class DocumentViewer extends StatefulWidget {
  /// Displays the document from [source].
  const DocumentViewer({
    super.key,
    required this.source,
    this.controller,
    this.password,
    this.initialPageIndex = 0,
    this.initialPosition,
    this.onPositionChanged,
    this.initialHighlights = const [],
    this.onHighlightsChanged,
    this.highlightColors = DocumentHighlight.defaultColors,
    this.backgroundColor,
    this.searchHighlightColor,
    this.activeSearchHighlightColor,
    this.toolbar,
    this.pageOverlayBuilder,
    this.overlayBuilder,
    this.enableLinks = true,
    this.onLinkTap,
    this.loadingBuilder,
    this.errorBuilder,
    this.semanticLabel,
    this.minZoom,
    this.maxZoom,
    this.scrollDirection,
    this.pageSize,
    this.readingMode,
    this.enableTextSelection = true,
    this.darkMode,
  }) : assert(initialPageIndex >= 0, 'initialPageIndex cannot be negative'),
       assert(minZoom == null || minZoom > 0, 'minZoom must be positive'),
       assert(maxZoom == null || maxZoom > 0, 'maxZoom must be positive'),
       assert(
         minZoom == null || maxZoom == null || minZoom <= maxZoom,
         'minZoom cannot be larger than maxZoom',
       );

  /// Displays the local file at [path].
  DocumentViewer.file({
    Key? key,
    required String path,
    DocumentController? controller,
    String? password,
    int initialPageIndex = 0,
    DocumentPosition? initialPosition,
    DocumentPositionCallback? onPositionChanged,
    List<DocumentHighlight> initialHighlights = const [],
    DocumentHighlightsCallback? onHighlightsChanged,
    List<Color> highlightColors = DocumentHighlight.defaultColors,
    Color? backgroundColor,
    Color? searchHighlightColor,
    Color? activeSearchHighlightColor,
    DocumentToolbarOptions? toolbar,
    DocumentPageOverlayBuilder? pageOverlayBuilder,
    DocumentOverlayBuilder? overlayBuilder,
    bool enableLinks = true,
    DocumentLinkHandler? onLinkTap,
    DocumentLoadingBuilder? loadingBuilder,
    DocumentErrorBuilder? errorBuilder,
    String? semanticLabel,
    double? minZoom,
    double? maxZoom,
    Axis? scrollDirection,
    DocumentPageSize? pageSize,
    bool? readingMode,
    bool enableTextSelection = true,
    bool? darkMode,
  }) : this(
         key: key,
         source: DocumentSource.file(path),
         controller: controller,
         password: password,
         initialPageIndex: initialPageIndex,
         initialPosition: initialPosition,
         onPositionChanged: onPositionChanged,
         initialHighlights: initialHighlights,
         onHighlightsChanged: onHighlightsChanged,
         highlightColors: highlightColors,
         backgroundColor: backgroundColor,
         searchHighlightColor: searchHighlightColor,
         activeSearchHighlightColor: activeSearchHighlightColor,
         toolbar: toolbar,
         pageOverlayBuilder: pageOverlayBuilder,
         overlayBuilder: overlayBuilder,
         enableLinks: enableLinks,
         onLinkTap: onLinkTap,
         loadingBuilder: loadingBuilder,
         errorBuilder: errorBuilder,
         semanticLabel: semanticLabel,
         minZoom: minZoom,
         maxZoom: maxZoom,
         scrollDirection: scrollDirection,
         pageSize: pageSize,
         readingMode: readingMode,
         enableTextSelection: enableTextSelection,
         darkMode: darkMode,
       );

  /// Displays a document held in memory. [name] helps format detection.
  DocumentViewer.bytes({
    Key? key,
    required Uint8List bytes,
    String? name,
    DocumentController? controller,
    String? password,
    int initialPageIndex = 0,
    DocumentPosition? initialPosition,
    DocumentPositionCallback? onPositionChanged,
    List<DocumentHighlight> initialHighlights = const [],
    DocumentHighlightsCallback? onHighlightsChanged,
    List<Color> highlightColors = DocumentHighlight.defaultColors,
    Color? backgroundColor,
    Color? searchHighlightColor,
    Color? activeSearchHighlightColor,
    DocumentToolbarOptions? toolbar,
    DocumentPageOverlayBuilder? pageOverlayBuilder,
    DocumentOverlayBuilder? overlayBuilder,
    bool enableLinks = true,
    DocumentLinkHandler? onLinkTap,
    DocumentLoadingBuilder? loadingBuilder,
    DocumentErrorBuilder? errorBuilder,
    String? semanticLabel,
    double? minZoom,
    double? maxZoom,
    Axis? scrollDirection,
    DocumentPageSize? pageSize,
    bool? readingMode,
    bool enableTextSelection = true,
    bool? darkMode,
  }) : this(
         key: key,
         source: DocumentSource.bytes(bytes, name: name),
         controller: controller,
         password: password,
         initialPageIndex: initialPageIndex,
         initialPosition: initialPosition,
         onPositionChanged: onPositionChanged,
         initialHighlights: initialHighlights,
         onHighlightsChanged: onHighlightsChanged,
         highlightColors: highlightColors,
         backgroundColor: backgroundColor,
         searchHighlightColor: searchHighlightColor,
         activeSearchHighlightColor: activeSearchHighlightColor,
         toolbar: toolbar,
         pageOverlayBuilder: pageOverlayBuilder,
         overlayBuilder: overlayBuilder,
         enableLinks: enableLinks,
         onLinkTap: onLinkTap,
         loadingBuilder: loadingBuilder,
         errorBuilder: errorBuilder,
         semanticLabel: semanticLabel,
         minZoom: minZoom,
         maxZoom: maxZoom,
         scrollDirection: scrollDirection,
         pageSize: pageSize,
         readingMode: readingMode,
         enableTextSelection: enableTextSelection,
         darkMode: darkMode,
       );

  /// Downloads and displays the document at [uri].
  DocumentViewer.network({
    Key? key,
    required Uri uri,
    Map<String, String> headers = const {},
    DocumentController? controller,
    String? password,
    int initialPageIndex = 0,
    DocumentPosition? initialPosition,
    DocumentPositionCallback? onPositionChanged,
    List<DocumentHighlight> initialHighlights = const [],
    DocumentHighlightsCallback? onHighlightsChanged,
    List<Color> highlightColors = DocumentHighlight.defaultColors,
    Color? backgroundColor,
    Color? searchHighlightColor,
    Color? activeSearchHighlightColor,
    DocumentToolbarOptions? toolbar,
    DocumentPageOverlayBuilder? pageOverlayBuilder,
    DocumentOverlayBuilder? overlayBuilder,
    bool enableLinks = true,
    DocumentLinkHandler? onLinkTap,
    DocumentLoadingBuilder? loadingBuilder,
    DocumentErrorBuilder? errorBuilder,
    String? semanticLabel,
    double? minZoom,
    double? maxZoom,
    Axis? scrollDirection,
    DocumentPageSize? pageSize,
    bool? readingMode,
    bool enableTextSelection = true,
    bool? darkMode,
  }) : this(
         key: key,
         source: DocumentSource.network(uri, headers: headers),
         controller: controller,
         password: password,
         initialPageIndex: initialPageIndex,
         initialPosition: initialPosition,
         onPositionChanged: onPositionChanged,
         initialHighlights: initialHighlights,
         onHighlightsChanged: onHighlightsChanged,
         highlightColors: highlightColors,
         backgroundColor: backgroundColor,
         searchHighlightColor: searchHighlightColor,
         activeSearchHighlightColor: activeSearchHighlightColor,
         toolbar: toolbar,
         pageOverlayBuilder: pageOverlayBuilder,
         overlayBuilder: overlayBuilder,
         enableLinks: enableLinks,
         onLinkTap: onLinkTap,
         loadingBuilder: loadingBuilder,
         errorBuilder: errorBuilder,
         semanticLabel: semanticLabel,
         minZoom: minZoom,
         maxZoom: maxZoom,
         scrollDirection: scrollDirection,
         pageSize: pageSize,
         readingMode: readingMode,
         enableTextSelection: enableTextSelection,
         darkMode: darkMode,
       );

  /// Where the document comes from. Changing it loads the new document.
  final DocumentSource source;

  /// Observes and drives the viewer. When `null`, the viewer uses an
  /// internal controller.
  final DocumentController? controller;

  /// The password for encrypted documents.
  final String? password;

  /// The zero-based page shown first.
  final int initialPageIndex;

  /// Where to open the document, such as the place the reader left it, or
  /// `null` to start at [initialPageIndex].
  ///
  /// ```dart
  /// DocumentViewer.file(path: path, initialPosition: saved)
  /// ```
  final DocumentPosition? initialPosition;

  /// Called with the new place shortly after the user stops scrolling or
  /// zooming, and when the viewer goes away. Store it and pass it to
  /// [initialPosition] later.
  ///
  /// ```dart
  /// DocumentViewer.file(
  ///   path: path,
  ///   initialPosition: saved,
  ///   onPositionChanged: (position) => save(position.toJson()),
  /// )
  /// ```
  final DocumentPositionCallback? onPositionChanged;

  /// The highlights shown when the document opens, as saved from
  /// [onHighlightsChanged]. Later changes to this list have no effect; use
  /// `DocumentController.setHighlights`.
  final List<DocumentHighlight> initialHighlights;

  /// Called with all highlights when they change, to save them. Nothing is
  /// written into the file.
  ///
  /// Setting it is also what lets the user highlight: the menu of selected
  /// text gets a "Highlight" entry, and tapping a highlight changes its
  /// color or removes it. Without it, highlights are only shown. Works for
  /// formats with `DocumentCapabilities.highlights`: PDF.
  ///
  /// ```dart
  /// DocumentViewer.file(
  ///   path: path,
  ///   initialHighlights: saved,
  ///   onHighlightsChanged: (highlights) => store(
  ///     jsonEncode([for (final h in highlights) h.toJson()]),
  ///   ),
  /// )
  /// ```
  final DocumentHighlightsCallback? onHighlightsChanged;

  /// The colors the user can pick from.
  final List<Color> highlightColors;

  /// The color behind the pages, or `null` for the renderer's default.
  final Color? backgroundColor;

  /// The color painted over search matches, or `null` for translucent
  /// yellow.
  final Color? searchHighlightColor;

  /// The color painted over the current search match, or `null` for
  /// translucent orange.
  final Color? activeSearchHighlightColor;

  /// When set, shows a [DocumentToolbar] above the document with a title,
  /// page indicator, zoom, search and summary; each can be turned off.
  /// `null` (the default) shows the document alone.
  ///
  /// The toolbar uses Material widgets, so it needs a `MaterialApp` (or a
  /// `Material` ancestor and `MaterialLocalizations`) above the viewer.
  final DocumentToolbarOptions? toolbar;

  /// Builds a widget over each page of PDF and DOCX documents; it moves and
  /// scales with the page. Return `null` to leave a page undecorated.
  ///
  /// On DOCX the page position comes from the web page that renders it, so
  /// overlays can trail by a frame while scrolling.
  final DocumentPageOverlayBuilder? pageOverlayBuilder;

  /// Builds one layer over the whole viewer, such as a page badge or custom
  /// controls. It is rebuilt whenever [controller] changes; check
  /// `controller.state` to show it only when a document is open.
  ///
  /// ```dart
  /// DocumentViewer(
  ///   source: source,
  ///   overlayBuilder: (context, controller) => Align(
  ///     alignment: Alignment.bottomCenter,
  ///     child: Text('${controller.pageIndex + 1} / ${controller.pageCount ?? '-'}'),
  ///   ),
  /// )
  /// ```
  final DocumentOverlayBuilder? overlayBuilder;

  /// Whether tapping a link to a web page, email address or phone number
  /// opens it. Links to a place inside the document always work.
  final bool enableLinks;

  /// Handles a tapped link instead of the default, which opens it in the
  /// browser, mail or phone app. Only `http`, `https`, `mailto` and `tel`
  /// links are passed on; others (such as `javascript:`) are ignored.
  ///
  /// ```dart
  /// DocumentViewer(
  ///   source: source,
  ///   onLinkTap: (uri) => showDialog<void>(
  ///     context: context,
  ///     builder: (context) => AlertDialog(content: Text('Open $uri?')),
  ///   ),
  /// )
  /// ```
  final DocumentLinkHandler? onLinkTap;

  /// Builds the loading state. Defaults to a centered progress indicator.
  final DocumentLoadingBuilder? loadingBuilder;

  /// Builds the error state. Defaults to a centered icon and short message.
  final DocumentErrorBuilder? errorBuilder;

  /// A label for screen readers, such as the document title.
  final String? semanticLabel;

  /// The smallest zoom the user can reach with pinch or the zoom buttons,
  /// or `null` for the format's default. 1 is the page's natural size:
  /// for PDF one point per logical pixel, for PowerPoint, Excel and Word
  /// 97-2003 the page fitted to the viewer's width, for DOCX one CSS pixel
  /// per logical pixel.
  ///
  /// The defaults are 0.25 to 5 for PowerPoint, Excel, Word 97-2003 and
  /// DOCX. PDF by default lets the page fit the viewer at the smallest and
  /// zooms in to 8.
  ///
  /// ```dart
  /// DocumentViewer(source: source, minZoom: 0.5, maxZoom: 3)
  /// ```
  final double? minZoom;

  /// The largest zoom the user can reach, or `null` for the format's
  /// default. See [minZoom].
  final double? maxZoom;

  /// The direction pages follow each other in, or `null` for the format's
  /// default: vertical for PDF and Word, horizontal, one page at a time,
  /// for PowerPoint and Excel.
  ///
  /// The toolbar's layout menu and `DocumentController.setScrollDirection`
  /// change it while the viewer is shown; a new value here replaces their
  /// choice.
  ///
  /// ```dart
  /// DocumentViewer.file(path: path, scrollDirection: Axis.horizontal)
  /// ```
  final Axis? scrollDirection;

  /// The paper size of the pages of Excel and CSV documents, or
  /// `null` for their screen layout. Other formats keep their own pages.
  /// See [DocumentPageSize].
  ///
  /// The toolbar's layout menu and `DocumentController.setPageSize` change
  /// it while the viewer is shown; a new value here replaces their choice.
  ///
  /// ```dart
  /// DocumentViewer.file(path: path, pageSize: DocumentPageSize.a4)
  /// ```
  final DocumentPageSize? pageSize;

  /// Whether Word documents are shown in reading mode: one column of text
  /// that fits the screen instead of pages, where zooming changes the size
  /// of the text. Null, the default, leaves the choice to the controller,
  /// which starts with pages. Other formats keep their pages.
  ///
  /// The toolbar's reading button and `DocumentController.setReadingMode`
  /// change it while the viewer is shown; a new value here replaces their
  /// choice.
  ///
  /// ```dart
  /// DocumentViewer.file(path: path, readingMode: true)
  /// ```
  final bool? readingMode;

  /// Whether text can be selected and copied.
  ///
  /// The default is true, for every format. The selected text is in
  /// `DocumentController.selectedText`. Search highlights are not part of
  /// the selection.
  ///
  /// ```dart
  /// DocumentViewer.file(path: path, enableTextSelection: false)
  /// ```
  final bool enableTextSelection;

  /// Whether a PDF renders in dark mode.
  ///
  /// Null, the default, follows the surrounding theme: a dark theme inverts
  /// the PDF's text and graphics and keeps embedded images as they are.
  /// Pass false to always show the PDF's own colors, or true to always
  /// render it dark. Word, PowerPoint and Excel ignore this.
  ///
  /// ```dart
  /// DocumentViewer.file(path: path, darkMode: false)
  /// ```
  final bool? darkMode;

  @override
  State<DocumentViewer> createState() => _DocumentViewerState();
}

class _DocumentViewerState extends State<DocumentViewer> {
  DocumentController? _ownController;

  // Reused across rebuilds so the adapter's viewer does not detach and
  // re-attach every time the controller notifies.
  ViewerBinding? _binding;
  Object? _bindingDocument;
  Color? _bindingBackground;
  Color? _bindingHighlight;
  Color? _bindingActiveHighlight;
  bool _bindingHasPageOverlay = false;
  bool _bindingLinks = true;
  double? _bindingMinZoom;
  double? _bindingMaxZoom;
  Axis _bindingDirection = Axis.vertical;
  bool _bindingTextSelection = true;
  bool _bindingDarkMode = false;
  bool _bindingHighlighting = false;

  Timer? _moved;
  DocumentPosition? _reported;

  /// The highlights the app knows about.
  List<DocumentHighlight> _knownHighlights = const [];

  bool _darkMode(BuildContext context) =>
      widget.darkMode ?? Theme.brightnessOf(context) == Brightness.dark;

  DocumentController get _controller =>
      widget.controller ?? (_ownController ??= DocumentController());

  @override
  void initState() {
    super.initState();
    _configure(_controller);
    _controller.addListener(_onControllerChanged);
    controllerListenToMoves(_controller, _onMoved);
    _load();
  }

  /// Gives [controller] the layout this widget asks for, keeping its own
  /// choices where the widget asks for none.
  void _configure(DocumentController controller) {
    if (widget.scrollDirection != null) {
      controllerSetScrollDirection(controller, widget.scrollDirection);
    }
    if (widget.pageSize != null) {
      controllerSetPageSize(controller, widget.pageSize);
    }
    if (widget.readingMode case final enabled?) {
      controllerSetReadingMode(controller, enabled);
    }
  }

  @override
  void didUpdateWidget(DocumentViewer oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldController = oldWidget.controller ?? _ownController!;
    if (widget.controller != oldWidget.controller) {
      oldController.removeListener(_onControllerChanged);
      controllerRelease(oldController, owner: this);
      if (widget.controller != null) {
        _ownController?.dispose();
        _ownController = null;
      }
      _configure(_controller);
      _controller.addListener(_onControllerChanged);
      controllerStopListeningToMoves(oldController, _onMoved);
      controllerListenToMoves(_controller, _onMoved);
      _load();
      return;
    }
    var changed = false;
    if (widget.scrollDirection != oldWidget.scrollDirection) {
      controllerSetScrollDirection(_controller, widget.scrollDirection);
      changed = true;
    }
    if (widget.pageSize != oldWidget.pageSize) {
      controllerSetPageSize(_controller, widget.pageSize);
      changed = true;
    }
    if (widget.readingMode != oldWidget.readingMode) {
      controllerSetReadingMode(_controller, widget.readingMode ?? false);
      changed = true;
    }
    if (widget.source != oldWidget.source ||
        widget.password != oldWidget.password) {
      _load();
    } else if (changed) {
      // This widget rebuilds anyway; other listeners, such as a toolbar
      // elsewhere, hear about it after the frame.
      controllerNotifyAfterFrame(_controller);
    }
  }

  @override
  void deactivate() {
    if (_moved?.isActive ?? false) {
      // The page is still there now, but not in dispose. Ancestors may not
      // rebuild while the tree changes, so tell the app just after.
      _moved!.cancel();
      final position = _controller.position;
      final report = widget.onPositionChanged;
      if (position != null && report != null) {
        scheduleMicrotask(() => report(position));
      }
    }
    super.deactivate();
  }

  /// Waits for the view to settle, then reports where it is.
  void _onMoved() {
    if (!mounted || widget.onPositionChanged == null) {
      return;
    }
    _moved?.cancel();
    _moved = Timer(_settleTime, () {
      final position = _controller.position;
      if (mounted && position != null && position != _reported) {
        _reported = position;
        widget.onPositionChanged?.call(position);
      }
    });
  }

  @override
  void dispose() {
    _moved?.cancel();
    controllerStopListeningToMoves(_controller, _onMoved);
    _controller.removeListener(_onControllerChanged);
    if (_ownController != null) {
      _ownController!.dispose();
    } else {
      controllerRelease(_controller, owner: this);
    }
    super.dispose();
  }

  void _load() {
    _moved?.cancel();
    _reported = null;
    unawaited(
      controllerLoad(
        _controller,
        widget.source,
        password: widget.password,
        initialPageIndex: widget.initialPageIndex,
        initialPosition: widget.initialPosition,
        initialHighlights: widget.initialHighlights,
        owner: this,
        // Called from initState and didUpdateWidget, during a build: other
        // widgets listening to the controller rebuild after this frame.
        deferNotify: (notify) =>
            WidgetsBinding.instance.addPostFrameCallback((_) => notify()),
      ),
    );
    _knownHighlights = _controller.highlights;
  }

  void _onControllerChanged() {
    if (mounted) {
      if (_controller.position case final position?
          when position.pageIndex != _reported?.pageIndex ||
              position.zoom != _reported?.zoom ||
              position.rotation != _reported?.rotation) {
        _onMoved();
      }
      final highlights = _controller.highlights;
      if (!identical(highlights, _knownHighlights)) {
        _knownHighlights = highlights;
        widget.onHighlightsChanged?.call(highlights);
      }
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final Widget child;
    switch (controller.state) {
      case DocumentLoadState.idle:
      case DocumentLoadState.loading:
        child =
            widget.loadingBuilder?.call(context) ??
            const DefaultDocumentLoading();
      case DocumentLoadState.error:
        final error = controller.error!;
        child =
            widget.errorBuilder?.call(context, error) ??
            DefaultDocumentError(error: error);
      case DocumentLoadState.ready:
        final document = controllerDocument(controller)!;
        child = KeyedSubtree(
          key: ObjectKey(document),
          child: document.buildViewer(_bindingFor(controller, document)),
        );
    }
    final overlay = widget.overlayBuilder?.call(context, controller);
    final viewer = Semantics(
      container: true,
      label: widget.semanticLabel ?? widget.toolbar?.title,
      value: _semanticValue(controller),
      child: overlay == null
          ? child
          : Stack(fit: StackFit.expand, children: [child, overlay]),
    );
    final toolbar = widget.toolbar;
    if (toolbar == null) {
      return viewer;
    }
    return Column(
      children: [
        DocumentToolbar(controller: controller, options: toolbar),
        Expanded(child: viewer),
      ],
    );
  }

  ViewerBinding _bindingFor(DocumentController controller, Object document) {
    final current = _binding;
    if (current != null &&
        identical(_bindingDocument, document) &&
        _bindingBackground == widget.backgroundColor &&
        _bindingHighlight == widget.searchHighlightColor &&
        _bindingActiveHighlight == widget.activeSearchHighlightColor &&
        _bindingHasPageOverlay == (widget.pageOverlayBuilder != null) &&
        _bindingLinks == widget.enableLinks &&
        _bindingMinZoom == widget.minZoom &&
        _bindingMaxZoom == widget.maxZoom &&
        _bindingDirection == controller.scrollDirection &&
        _bindingTextSelection == widget.enableTextSelection &&
        _bindingDarkMode == _darkMode(context) &&
        _bindingHighlighting == (widget.onHighlightsChanged != null)) {
      return current;
    }
    _bindingDocument = document;
    _bindingBackground = widget.backgroundColor;
    _bindingHighlight = widget.searchHighlightColor;
    _bindingActiveHighlight = widget.activeSearchHighlightColor;
    _bindingHasPageOverlay = widget.pageOverlayBuilder != null;
    _bindingLinks = widget.enableLinks;
    _bindingMinZoom = widget.minZoom;
    _bindingMaxZoom = widget.maxZoom;
    _bindingDirection = controller.scrollDirection;
    _bindingTextSelection = widget.enableTextSelection;
    _bindingDarkMode = _darkMode(context);
    _bindingHighlighting = widget.onHighlightsChanged != null;
    return _binding = controllerBinding(
      controller,
      backgroundColor: widget.backgroundColor,
      searchHighlightColor: widget.searchHighlightColor,
      activeSearchHighlightColor: widget.activeSearchHighlightColor,
      pageOverlayBuilder: _bindingHasPageOverlay ? _buildPageOverlay : null,
      onLinkTap: _bindingLinks ? _openLink : null,
      onHighlightSelection: _bindingHighlighting ? _highlightSelection : null,
      onHighlightTap: _bindingHighlighting ? _changeHighlight : null,
      minZoom: widget.minZoom,
      maxZoom: widget.maxZoom,
      enableTextSelection: widget.enableTextSelection,
      darkMode: _bindingDarkMode,
    );
  }

  // Stable for the binding. The selection stays while the sheet is open.
  void _highlightSelection() => unawaited(_pickColor(null));

  void _changeHighlight(DocumentHighlight highlight) =>
      unawaited(_pickColor(highlight));

  /// Asks for a color for the selection, or for [highlight], which can also
  /// be removed.
  Future<void> _pickColor(DocumentHighlight? highlight) async {
    if (!mounted) {
      return;
    }
    final controller = _controller;
    final choice = await showHighlightSheet(
      context,
      colors: widget.highlightColors,
      current: highlight,
    );
    if (choice == null || !mounted || !identical(controller, _controller)) {
      return;
    }
    final color = choice.color;
    if (highlight == null) {
      if (color != null) {
        await controller.highlightSelection(color);
      }
    } else if (color == null) {
      controller.removeHighlight(highlight);
    } else {
      controller.recolorHighlight(highlight, color);
    }
  }

  // Stable for the binding; only openable schemes reach the handler.
  void _openLink(Uri uri) {
    if (!mounted || !widget.enableLinks || !isOpenableLink(uri)) {
      return;
    }
    unawaited(Future.sync(() => (widget.onLinkTap ?? openDocumentLink)(uri)));
  }

  // Stable for the binding; reads the builder of the current widget.
  Widget? _buildPageOverlay(BuildContext context, DocumentPageOverlay page) =>
      widget.pageOverlayBuilder?.call(context, page);

  String? _semanticValue(DocumentController controller) {
    final count = controller.pageCount;
    if (!controller.isReady || count == null) {
      return null;
    }
    return 'Page ${controller.pageIndex + 1} of $count';
  }
}
