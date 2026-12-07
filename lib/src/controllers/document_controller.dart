import 'dart:async';

import 'package:flutter/widgets.dart';

import '../models/document_exception.dart';
import '../models/document_info.dart';
import '../models/document_overlay.dart';
import '../models/document_source.dart';
import '../models/document_text.dart';
import '../rendering/cancellation.dart';
import '../rendering/renderer_adapter.dart';
import '../rendering/rendering_engine.dart';
import '../summary/document_summarizer.dart';

/// The loading state of a [DocumentController].
enum DocumentLoadState {
  /// No document is attached yet.
  idle,

  /// The document is being downloaded, read or opened.
  loading,

  /// The document is open; navigation and zoom are available.
  ready,

  /// Loading failed; see [DocumentController.error].
  error,
}

/// Observes and drives a `DocumentViewer`: loading state, page navigation,
/// zoom and text search.
///
/// Create it in a `State`, pass it to the viewer and dispose it with the
/// state. Page indices are zero-based.
///
/// ```dart
/// final controller = DocumentController();
///
/// DocumentViewer.file(path: '/documents/report.pdf', controller: controller);
///
/// // Later, for example from a toolbar:
/// await controller.nextPage();
/// await controller.zoomIn();
///
/// // Highlight every match and scroll to the first one:
/// final count = await controller.search('invoice');
/// await controller.nextMatch();
/// ```
///
/// A controller drives one viewer at a time.
class DocumentController extends ChangeNotifier {
  /// Creates a controller.
  DocumentController();

  DocumentLoadState _state = DocumentLoadState.idle;
  DocumentInfo? _info;
  DocumentException? _error;
  int _pageIndex = 0;
  double? _zoom;
  bool _disposed = false;

  OpenedDocument? _opened;
  ViewerDelegate? _delegate;
  int? _pendingPage;
  CancellationToken? _loading;
  int _generation = 0;

  /// The viewer that loaded the current document, so that only it releases
  /// the controller when it goes away.
  Object? _owner;
  DocumentSource? _source;
  String? _password;
  RenderingEngine? _engine;

  List<DocumentSearchMatch> _matches = const [];
  int? _currentMatch;
  String? _searchQuery;
  bool _isSearching = false;
  CancellationToken? _searching;
  int _searchGeneration = 0;

  /// The current loading state.
  DocumentLoadState get state => _state;

  /// Whether the document is open.
  bool get isReady => _state == DocumentLoadState.ready;

  /// Facts about the open document, or `null` before it is ready.
  DocumentInfo? get info => _info;

  /// Why loading failed, when [state] is [DocumentLoadState.error].
  DocumentException? get error => _error;

  /// The zero-based index of the page in view.
  int get pageIndex => _pageIndex;

  /// The number of pages, or `null` before the document is ready or for
  /// formats without fixed pages.
  int? get pageCount => _info?.pageCount;

  /// The current zoom level reported by the viewer (1.0 shows one PDF point
  /// per logical pixel), or `null` before the viewer is laid out.
  double? get zoom => _zoom;

  /// Whether [goToPage] can move further.
  bool get hasNextPage => pageCount != null && _pageIndex < pageCount! - 1;

  /// Whether [previousPage] can move back.
  bool get hasPreviousPage => pageCount != null && _pageIndex > 0;

  /// The matches of the last [search], in page order.
  List<DocumentSearchMatch> get searchMatches => _matches;

  /// The index in [searchMatches] of the highlighted match, or `null`.
  int? get currentMatchIndex => _currentMatch;

  /// The query of the last [search], or `null` when there is none.
  String? get searchQuery => _searchQuery;

  /// Whether a [search] is running.
  bool get isSearching => _isSearching;

  /// Finds [query] in the document, highlights every match and scrolls to
  /// the first match on or after the current page. Returns the number of
  /// matches.
  ///
  /// A blank query clears the search. A search replaced by a newer one, or
  /// by [clearSearch], completes with 0. Throws a [StateError] before the
  /// document is ready and a [DocumentException] when the document's text
  /// cannot be read or the format has no text.
  ///
  /// ```dart
  /// final count = await controller.search('total due');
  /// if (count == 0) {
  ///   // Tell the user nothing was found.
  /// }
  /// ```
  Future<int> search(String query, {bool caseSensitive = false}) async {
    final opened = _requireText();
    if (query.trim().isEmpty) {
      clearSearch();
      return 0;
    }
    final generation = ++_searchGeneration;
    _searching?.cancel();
    final token = _searching = CancellationToken();
    _searchQuery = query;
    _isSearching = true;
    notifyListeners();
    final List<DocumentSearchMatch> matches;
    try {
      matches = await opened.search(
        query,
        caseSensitive: caseSensitive,
        cancellation: token,
      );
    } on DocumentException {
      if (_disposed || generation != _searchGeneration) {
        return 0;
      }
      _isSearching = false;
      _matches = const [];
      _currentMatch = null;
      notifyListeners();
      rethrow;
    } finally {
      if (identical(_searching, token)) {
        _searching = null;
      }
    }
    if (_disposed || generation != _searchGeneration) {
      return 0;
    }
    _isSearching = false;
    _matches = List.unmodifiable(matches);
    _currentMatch = null;
    if (matches.isEmpty) {
      _delegate?.showSearchMatches(const [], null);
      notifyListeners();
      return 0;
    }
    final next = matches.indexWhere((match) => match.pageIndex >= _pageIndex);
    await goToMatch(next < 0 ? 0 : next);
    return matches.length;
  }

  /// The text of each page of the open document.
  ///
  /// Throws a [StateError] before the document is ready.
  Future<DocumentText> extractText() async =>
      DocumentText(await _requireText().extractText());

  /// Summarises the open document on the device: the [maxSentences] most
  /// representative sentences in reading order, with pages and keywords.
  ///
  /// Throws a [DocumentException] with [DocumentErrorCode.noText] when the
  /// document has no text layer, and a [StateError] before it is ready.
  ///
  /// ```dart
  /// final summary = await controller.summarize(maxSentences: 3);
  /// await controller.goToPage(summary.sentences.first.pageIndex!);
  /// ```
  Future<DocumentSummary> summarize({
    int maxSentences = DocumentSummarizer.defaultMaxSentences,
    DocumentSummarizer summarizer = const DocumentSummarizer(),
  }) async {
    final text = await extractText();
    if (!text.hasText) {
      throw const DocumentException(
        DocumentErrorCode.noText,
        'The document has no extractable text.',
      );
    }
    return summarizer.summarizePages(text.pages, maxSentences: maxSentences);
  }

  OpenedDocument _requireText() {
    final opened = _opened;
    if (!isReady || opened == null) {
      throw StateError('The document is not ready; check isReady first.');
    }
    if (!opened.info.capabilities.text) {
      throw const DocumentException(
        DocumentErrorCode.unsupportedFormat,
        'This format does not support text yet.',
      );
    }
    return opened;
  }

  /// Highlights the match at [index] in [searchMatches] and scrolls to it.
  ///
  /// Throws a [RangeError] for an index outside [searchMatches].
  Future<void> goToMatch(int index) async {
    RangeError.checkValidIndex(index, _matches, 'index');
    _currentMatch = index;
    notifyListeners();
    final delegate = _delegate;
    if (delegate == null) {
      // Applied when the viewer attaches.
      return;
    }
    delegate.showSearchMatches(_matches, index);
    await delegate.goToMatch(_matches[index]);
  }

  /// Moves to the next match, wrapping to the first. Does nothing without
  /// matches.
  Future<void> nextMatch() async {
    if (_matches.isEmpty) {
      return;
    }
    final current = _currentMatch;
    await goToMatch(current == null ? 0 : (current + 1) % _matches.length);
  }

  /// Moves to the previous match, wrapping to the last. Does nothing without
  /// matches.
  Future<void> previousMatch() async {
    if (_matches.isEmpty) {
      return;
    }
    final current = _currentMatch ?? 0;
    await goToMatch((current - 1) % _matches.length);
  }

  /// Removes the highlights and forgets the last search.
  void clearSearch() {
    final hadSearch = _searchQuery != null || _isSearching;
    _resetSearch();
    _delegate?.showSearchMatches(const [], null);
    if (hadSearch) {
      notifyListeners();
    }
  }

  void _resetSearch() {
    _searchGeneration++;
    _searching?.cancel();
    _searching = null;
    _matches = const [];
    _currentMatch = null;
    _searchQuery = null;
    _isSearching = false;
  }

  /// Scrolls to the zero-based [pageIndex].
  ///
  /// Throws a [StateError] before the document is ready or for formats
  /// without pages, and a [RangeError] for an index outside the document.
  Future<void> goToPage(int pageIndex) async {
    final count = _requirePages();
    RangeError.checkValueInInterval(pageIndex, 0, count - 1, 'pageIndex');
    final delegate = _delegate;
    if (delegate == null) {
      // The viewer is not laid out yet; apply when it attaches.
      _pendingPage = pageIndex;
      return;
    }
    await delegate.goToPage(pageIndex);
  }

  /// Moves to the next page, if there is one.
  Future<void> nextPage() async {
    if (hasNextPage) {
      await goToPage(_pageIndex + 1);
    }
  }

  /// Moves to the previous page, if there is one.
  Future<void> previousPage() async {
    if (hasPreviousPage) {
      await goToPage(_pageIndex - 1);
    }
  }

  /// Sets the zoom level. Does nothing until the viewer is laid out.
  Future<void> setZoom(double zoom) async {
    if (zoom <= 0 || !zoom.isFinite) {
      throw ArgumentError.value(zoom, 'zoom', 'must be a positive number');
    }
    await _delegate?.setZoom(zoom);
  }

  /// Zooms in one step. Does nothing until the viewer is laid out.
  Future<void> zoomIn() async => _delegate?.zoomIn();

  /// Zooms out one step. Does nothing until the viewer is laid out.
  Future<void> zoomOut() async => _delegate?.zoomOut();

  /// Loads the document again, for example after a network failure, or with
  /// a [password] after [DocumentErrorCode.passwordRequired].
  ///
  /// Does nothing when no viewer has attached a document.
  Future<void> reload({String? password}) async {
    final source = _source;
    final engine = _engine;
    if (source == null || engine == null) {
      return;
    }
    await _load(engine, source, password ?? _password);
  }

  int _requirePages() {
    final count = pageCount;
    if (!isReady || count == null) {
      throw StateError(
        'The document is not ready or has no pages; check isReady and '
        'pageCount first.',
      );
    }
    return count;
  }

  /// Loads [source]. Listeners hear about the loading state at once, or,
  /// with [deferNotify], when it runs the callback it is given: a viewer
  /// that loads while widgets are building passes one that waits for the
  /// end of the frame, since a listener may not rebuild during a build.
  Future<void> _load(
    RenderingEngine engine,
    DocumentSource source,
    String? password, {
    void Function(VoidCallback notify)? deferNotify,
  }) async {
    _assertNotDisposed();
    _engine = engine;
    _source = source;
    _password = password;
    final generation = ++_generation;
    _loading?.cancel();
    final token = _loading = CancellationToken();
    _closeDocument();
    _state = DocumentLoadState.loading;
    _info = null;
    _error = null;
    _zoom = null;
    if (deferNotify == null) {
      notifyListeners();
    } else {
      deferNotify(() {
        // Skip it if the load has finished, failed or been replaced since:
        // that change notified listeners already.
        if (!_disposed &&
            generation == _generation &&
            _state == DocumentLoadState.loading) {
          notifyListeners();
        }
      });
    }
    try {
      final opened = await engine.open(
        source,
        password: password,
        cancellation: token,
      );
      if (_disposed || generation != _generation) {
        await opened.dispose();
        return;
      }
      _opened = opened;
      _info = opened.info;
      _state = DocumentLoadState.ready;
      final count = opened.info.pageCount;
      if (count != null && _pageIndex >= count) {
        _pageIndex = count - 1;
      }
    } on DocumentException catch (error) {
      if (_disposed || generation != _generation) {
        return;
      }
      _error = error;
      _state = DocumentLoadState.error;
    } finally {
      if (identical(_loading, token)) {
        _loading = null;
      }
    }
    notifyListeners();
  }

  void _closeDocument() {
    final opened = _opened;
    if (opened == null) {
      return;
    }
    _opened = null;
    _delegate = null;
    _resetSearch();
    // The viewer may still show this document until the next frame, so close
    // it only after the frame that removes the viewer.
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) => unawaited(opened.dispose()));
    binding.scheduleFrame();
  }

  void _attach(ViewerDelegate delegate) {
    if (_disposed) {
      return;
    }
    _delegate = delegate;
    final pending = _pendingPage;
    _pendingPage = null;
    if (pending != null) {
      unawaited(delegate.goToPage(pending));
    }
    final current = _currentMatch;
    if (_matches.isNotEmpty) {
      delegate.showSearchMatches(_matches, current);
      if (current != null && pending == null) {
        unawaited(delegate.goToMatch(_matches[current]));
      }
    }
  }

  void _detach(ViewerDelegate delegate) {
    if (identical(_delegate, delegate)) {
      _delegate = null;
    }
  }

  void _setPage(int pageIndex) {
    if (_disposed || pageIndex == _pageIndex) {
      return;
    }
    _pageIndex = pageIndex;
    notifyListeners();
  }

  void _setZoom(double zoom) {
    if (_disposed || zoom == _zoom) {
      return;
    }
    _zoom = zoom;
    notifyListeners();
  }

  void _release() {
    _owner = null;
    _generation++;
    _loading?.cancel();
    _loading = null;
    _source = null;
    _engine = null;
    _closeDocument();
    if (_disposed) {
      return;
    }
    _state = DocumentLoadState.idle;
    _info = null;
    _error = null;
    _zoom = null;
    _pageIndex = 0;
  }

  void _assertNotDisposed() {
    if (_disposed) {
      throw StateError('A DocumentController was used after being disposed.');
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _release();
    super.dispose();
  }
}

// Internal hooks for DocumentViewer. Not exported from the package library.

/// Starts loading [source] into [controller], starting at [initialPageIndex],
/// on behalf of [owner] (the viewer). See [DocumentController._load] for
/// [deferNotify].
Future<void> controllerLoad(
  DocumentController controller,
  DocumentSource source, {
  String? password,
  int initialPageIndex = 0,
  RenderingEngine? engine,
  Object? owner,
  void Function(VoidCallback notify)? deferNotify,
}) {
  controller
    .._pageIndex = initialPageIndex
    .._owner = owner;
  return controller._load(
    engine ?? RenderingEngine.instance,
    source,
    password,
    deferNotify: deferNotify,
  );
}

/// Closes the document and returns [controller] to idle without notifying.
///
/// With an [owner], does nothing unless that viewer loaded the current
/// document: a viewer leaving the tree must not close the document a newer
/// viewer has since loaded into the same controller.
void controllerRelease(DocumentController controller, {Object? owner}) {
  if (owner != null && controller._owner != owner) {
    return;
  }
  controller._release();
}

/// The open document of [controller], or `null`.
OpenedDocument? controllerDocument(DocumentController controller) =>
    controller._opened;

/// Creates the binding a viewer uses to report to [controller].
ViewerBinding controllerBinding(
  DocumentController controller, {
  Color? backgroundColor,
  Color? searchHighlightColor,
  Color? activeSearchHighlightColor,
  DocumentPageOverlayBuilder? pageOverlayBuilder,
  void Function(Uri uri)? onLinkTap,
  double? minZoom,
  double? maxZoom,
}) => ViewerBinding(
  initialPageIndex: controller._pageIndex,
  onAttach: controller._attach,
  onDetach: controller._detach,
  onPageChanged: controller._setPage,
  onZoomChanged: controller._setZoom,
  backgroundColor: backgroundColor,
  searchHighlightColor:
      searchHighlightColor ?? ViewerBinding.defaultSearchHighlightColor,
  activeSearchHighlightColor:
      activeSearchHighlightColor ??
      ViewerBinding.defaultActiveSearchHighlightColor,
  pageOverlayBuilder: pageOverlayBuilder,
  onLinkTap: onLinkTap,
  minZoom: minZoom,
  maxZoom: maxZoom,
);
