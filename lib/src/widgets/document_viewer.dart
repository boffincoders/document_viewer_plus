import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import '../controllers/document_controller.dart';
import '../models/document_exception.dart';
import '../models/document_source.dart';
import '../rendering/renderer_adapter.dart';
import 'default_states.dart';
import 'document_toolbar.dart';

/// Builds the widget shown while a document loads.
typedef DocumentLoadingBuilder = Widget Function(BuildContext context);

/// Builds the widget shown when a document fails to load or render.
typedef DocumentErrorBuilder = Widget Function(
  BuildContext context,
  DocumentException error,
);

/// Displays a document with scrolling, page navigation and pinch zoom.
///
/// ```dart
/// DocumentViewer.file(
///   path: '/documents/report.pdf',
///   controller: controller,
/// );
/// ```
///
/// PDF is supported in this version. Other formats show the error state with
/// [DocumentErrorCode.unsupportedFormat]. Pass a [DocumentController] to
/// observe loading and page changes or to navigate and zoom from code.
class DocumentViewer extends StatefulWidget {
  /// Displays the document from [source].
  const DocumentViewer({
    super.key,
    required this.source,
    this.controller,
    this.password,
    this.initialPageIndex = 0,
    this.backgroundColor,
    this.searchHighlightColor,
    this.activeSearchHighlightColor,
    this.toolbar,
    this.loadingBuilder,
    this.errorBuilder,
    this.semanticLabel,
  }) : assert(initialPageIndex >= 0, 'initialPageIndex cannot be negative');

  /// Displays the local file at [path].
  DocumentViewer.file({
    Key? key,
    required String path,
    DocumentController? controller,
    String? password,
    int initialPageIndex = 0,
    Color? backgroundColor,
    Color? searchHighlightColor,
    Color? activeSearchHighlightColor,
    DocumentToolbarOptions? toolbar,
    DocumentLoadingBuilder? loadingBuilder,
    DocumentErrorBuilder? errorBuilder,
    String? semanticLabel,
  }) : this(
         key: key,
         source: DocumentSource.file(path),
         controller: controller,
         password: password,
         initialPageIndex: initialPageIndex,
         backgroundColor: backgroundColor,
         searchHighlightColor: searchHighlightColor,
         activeSearchHighlightColor: activeSearchHighlightColor,
         toolbar: toolbar,
         loadingBuilder: loadingBuilder,
         errorBuilder: errorBuilder,
         semanticLabel: semanticLabel,
       );

  /// Displays a document held in memory. [name] helps format detection.
  DocumentViewer.bytes({
    Key? key,
    required Uint8List bytes,
    String? name,
    DocumentController? controller,
    String? password,
    int initialPageIndex = 0,
    Color? backgroundColor,
    Color? searchHighlightColor,
    Color? activeSearchHighlightColor,
    DocumentToolbarOptions? toolbar,
    DocumentLoadingBuilder? loadingBuilder,
    DocumentErrorBuilder? errorBuilder,
    String? semanticLabel,
  }) : this(
         key: key,
         source: DocumentSource.bytes(bytes, name: name),
         controller: controller,
         password: password,
         initialPageIndex: initialPageIndex,
         backgroundColor: backgroundColor,
         searchHighlightColor: searchHighlightColor,
         activeSearchHighlightColor: activeSearchHighlightColor,
         toolbar: toolbar,
         loadingBuilder: loadingBuilder,
         errorBuilder: errorBuilder,
         semanticLabel: semanticLabel,
       );

  /// Downloads and displays the document at [uri].
  DocumentViewer.network({
    Key? key,
    required Uri uri,
    Map<String, String> headers = const {},
    DocumentController? controller,
    String? password,
    int initialPageIndex = 0,
    Color? backgroundColor,
    Color? searchHighlightColor,
    Color? activeSearchHighlightColor,
    DocumentToolbarOptions? toolbar,
    DocumentLoadingBuilder? loadingBuilder,
    DocumentErrorBuilder? errorBuilder,
    String? semanticLabel,
  }) : this(
         key: key,
         source: DocumentSource.network(uri, headers: headers),
         controller: controller,
         password: password,
         initialPageIndex: initialPageIndex,
         backgroundColor: backgroundColor,
         searchHighlightColor: searchHighlightColor,
         activeSearchHighlightColor: activeSearchHighlightColor,
         toolbar: toolbar,
         loadingBuilder: loadingBuilder,
         errorBuilder: errorBuilder,
         semanticLabel: semanticLabel,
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

  /// Builds the loading state. Defaults to a centered progress indicator.
  final DocumentLoadingBuilder? loadingBuilder;

  /// Builds the error state. Defaults to a centered icon and short message.
  final DocumentErrorBuilder? errorBuilder;

  /// A label for screen readers, such as the document title.
  final String? semanticLabel;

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

  DocumentController get _controller =>
      widget.controller ?? (_ownController ??= DocumentController());

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onControllerChanged);
    _load();
  }

  @override
  void didUpdateWidget(DocumentViewer oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldController = oldWidget.controller ?? _ownController!;
    if (widget.controller != oldWidget.controller) {
      oldController.removeListener(_onControllerChanged);
      controllerRelease(oldController);
      if (widget.controller != null) {
        _ownController?.dispose();
        _ownController = null;
      }
      _controller.addListener(_onControllerChanged);
      _load();
    } else if (widget.source != oldWidget.source ||
        widget.password != oldWidget.password) {
      _load();
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_onControllerChanged);
    if (_ownController != null) {
      _ownController!.dispose();
    } else {
      controllerRelease(_controller);
    }
    super.dispose();
  }

  void _load() {
    unawaited(
      controllerLoad(
        _controller,
        widget.source,
        password: widget.password,
        initialPageIndex: widget.initialPageIndex,
      ),
    );
  }

  void _onControllerChanged() {
    if (mounted) {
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
    final viewer = Semantics(
      container: true,
      label: widget.semanticLabel ?? widget.toolbar?.title,
      value: _semanticValue(controller),
      child: child,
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
        _bindingActiveHighlight == widget.activeSearchHighlightColor) {
      return current;
    }
    _bindingDocument = document;
    _bindingBackground = widget.backgroundColor;
    _bindingHighlight = widget.searchHighlightColor;
    _bindingActiveHighlight = widget.activeSearchHighlightColor;
    return _binding = controllerBinding(
      controller,
      backgroundColor: widget.backgroundColor,
      searchHighlightColor: widget.searchHighlightColor,
      activeSearchHighlightColor: widget.activeSearchHighlightColor,
    );
  }

  String? _semanticValue(DocumentController controller) {
    final count = controller.pageCount;
    if (!controller.isReady || count == null) {
      return null;
    }
    return 'Page ${controller.pageIndex + 1} of $count';
  }
}
