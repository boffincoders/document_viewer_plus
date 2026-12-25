import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../exchange/document_file.dart';
import '../models/document_exception.dart';
import '../models/document_highlight.dart';
import '../models/document_info.dart';
import '../models/document_outline.dart';
import '../models/document_overlay.dart';
import '../models/document_page_size.dart';
import '../models/document_position.dart';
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
  Axis? _scrollDirection;
  DocumentPageSize? _pageSize;
  bool _readingMode = false;
  bool _caseSensitive = false;
  int _rotation = 0;
  List<DocumentHighlight> _highlights = const [];

  OpenedDocument? _opened;
  ViewerDelegate? _delegate;
  int? _pendingPage;
  DocumentPosition? _pendingPosition;
  void Function()? _onMoved;
  String _selectedText = '';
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
  List<DocumentOutlineEntry> _outline = const [];

  /// The current loading state.
  DocumentLoadState get state => _state;

  /// Whether the document is open.
  bool get isReady => _state == DocumentLoadState.ready;

  /// Facts about the open document, or `null` before it is ready.
  DocumentInfo? get info => _info;

  /// The outline of the open document.
  ///
  /// Empty until the document is ready, and still empty for a document
  /// that has no outline. PDF bookmarks, Word and Markdown headings, slide
  /// titles and sheet names make an outline. The list arrives after the
  /// document is ready; listen to the controller to hear about it.
  ///
  /// ```dart
  /// for (final entry in controller.outline) {
  ///   await controller.goToOutline(entry);
  /// }
  /// ```
  List<DocumentOutlineEntry> get outline => _outline;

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

  /// Where the user is in the document, to store and come back to, or
  /// `null` before the viewer is laid out and for formats without pages.
  ///
  /// The page index belongs to the current [pageSize]: with another paper
  /// size the same text can be on another page. In [readingMode] the offset
  /// and the zoom belong to the column of text, so store that choice too.
  ///
  /// ```dart
  /// final position = controller.position;
  /// if (position != null) {
  ///   await preferences.setString('place', jsonEncode(position.toJson()));
  /// }
  /// ```
  DocumentPosition? get position {
    final delegate = _delegate;
    return delegate == null || !isReady || pageCount == null
        ? null
        : DocumentPosition(
            pageIndex: _pageIndex,
            pageOffset: delegate.pageOffset,
            zoom: _zoom,
            rotation: _info?.capabilities.rotation ?? false ? _rotation : null,
          );
  }

  /// Returns to [position]. A page the document no longer has becomes its
  /// last page. The pages turn when [DocumentPosition.rotation] is set.
  ///
  /// Throws a [StateError] before the document is ready or for formats
  /// without pages.
  ///
  /// ```dart
  /// await controller.goToPosition(saved);
  /// ```
  Future<void> goToPosition(DocumentPosition position) async {
    final count = _requirePages();
    if (position.rotation case final rotation?) {
      await setRotation(rotation);
    }
    final delegate = _delegate;
    if (delegate == null) {
      // The viewer is not laid out yet; apply when it attaches.
      _pendingPosition = position;
      return;
    }
    await delegate.restore(
      position.pageIndex.clamp(0, count - 1),
      position.pageOffset,
      position.zoom,
    );
  }

  /// The text the user has selected, or an empty string.
  ///
  /// Listeners are told when it changes. For a PDF that does not allow
  /// copying, it stays empty.
  String get selectedText => _selectedText;

  /// Copies [selectedText] to the clipboard. Returns false when nothing is
  /// selected.
  ///
  /// ```dart
  /// if (await controller.copySelection()) {
  ///   // Tell the user the text was copied.
  /// }
  /// ```
  Future<bool> copySelection() async {
    if (_selectedText.isEmpty) {
      return false;
    }
    await Clipboard.setData(ClipboardData(text: _selectedText));
    return true;
  }

  void _setSelectedText(String text) {
    if (!_disposed && text != _selectedText) {
      _selectedText = text;
      notifyListeners();
    }
  }

  /// The direction pages follow each other in: the one set with
  /// [setScrollDirection] or `DocumentViewer.scrollDirection`, else the
  /// open format's default ([DocumentCapabilities.scrollDirection]):
  /// vertical for PDF and Word, horizontal, one page at a time, for
  /// PowerPoint and Excel.
  Axis get scrollDirection =>
      _scrollDirection ?? _info?.capabilities.scrollDirection ?? Axis.vertical;

  /// Makes pages follow each other in [direction], keeping the current page
  /// in view. The choice stays for later documents opened with this
  /// controller.
  ///
  /// ```dart
  /// controller.setScrollDirection(Axis.horizontal);
  /// ```
  void setScrollDirection(Axis direction) {
    _assertNotDisposed();
    final before = scrollDirection;
    _scrollDirection = direction;
    if (direction != before) {
      notifyListeners();
    }
  }

  /// How far the pages are turned, in clockwise quarter turns from 0 to 3.
  int get rotation => _rotation;

  /// Turns every page to [quarterTurns] clockwise quarter turns from how
  /// the file shows it, keeping the user's place. Other numbers wrap around:
  /// 4 is upright and -1 is a turn to the left.
  ///
  /// Only the view turns, never the file. Search, text selection and page
  /// overlays follow the pages. Another document starts upright.
  ///
  /// Does nothing before the document is ready and for formats that cannot
  /// turn; see [DocumentCapabilities.rotation].
  ///
  /// ```dart
  /// await controller.setRotation(2); // Upside down.
  /// ```
  Future<void> setRotation(int quarterTurns) async {
    _assertNotDisposed();
    final turns = quarterTurns % _fullTurn;
    final opened = _opened;
    if (turns == _rotation || opened is! RotatableDocument) {
      return;
    }
    _rotation = turns;
    final delegate = _delegate;
    final Future<void>? turned;
    if (delegate is RotatingViewer) {
      turned = (delegate as RotatingViewer).rotate(turns);
    } else {
      (opened as RotatableDocument).quarterTurns = turns;
      turned = null;
    }
    notifyListeners();
    await turned;
  }

  /// Turns every page a quarter turn to the right. See [setRotation].
  ///
  /// ```dart
  /// IconButton(
  ///   icon: const Icon(Icons.rotate_right),
  ///   onPressed: controller.rotateClockwise,
  /// );
  /// ```
  Future<void> rotateClockwise() => setRotation(_rotation + 1);

  /// Turns every page a quarter turn to the left. See [setRotation].
  Future<void> rotateCounterclockwise() => setRotation(_rotation - 1);

  static const int _fullTurn = 4;

  /// The highlights of the open document, in the order they were made.
  List<DocumentHighlight> get highlights => _highlights;

  /// Shows [highlights] instead of the current ones. Empty highlights are
  /// left out. Formats without highlights keep the list but draw nothing;
  /// see [DocumentCapabilities.highlights].
  ///
  /// ```dart
  /// controller.setHighlights([
  ///   for (final match in controller.searchMatches)
  ///     DocumentHighlight(
  ///       pageIndex: match.pageIndex,
  ///       start: match.start,
  ///       end: match.end,
  ///       text: match.text,
  ///     ),
  /// ]);
  /// ```
  void setHighlights(Iterable<DocumentHighlight> highlights) {
    _assertNotDisposed();
    final next = _withoutEmpty(highlights);
    if (listEquals(next, _highlights)) {
      return;
    }
    _highlights = next;
    _showHighlights();
    notifyListeners();
  }

  /// Highlights the selected text in [color] and clears the selection.
  /// Returns the new highlights, one for each page with selected text, or an
  /// empty list when nothing is selected.
  ///
  /// Marking the same text again only changes its color.
  ///
  /// ```dart
  /// await controller.highlightSelection(DocumentHighlight.yellow);
  /// ```
  Future<List<DocumentHighlight>> highlightSelection(Color color) async {
    _assertNotDisposed();
    final delegate = _delegate;
    if (delegate is! HighlightingViewer) {
      return const [];
    }
    final viewer = delegate as HighlightingViewer;
    final opened = _opened;
    final added = _withoutEmpty(await viewer.highlightsOfSelection(color));
    // The document may have closed or changed while its text was read.
    if (_disposed || !identical(opened, _opened) || added.isEmpty) {
      return const [];
    }
    setHighlights([
      for (final old in _highlights)
        if (!added.any((highlight) => _sameText(highlight, old))) old,
      ...added,
    ]);
    await viewer.clearSelection();
    return added;
  }

  /// Gives [highlight] another [color]. Does nothing when it is not one of
  /// [highlights].
  void recolorHighlight(DocumentHighlight highlight, Color color) =>
      setHighlights([
        for (final old in _highlights)
          old == highlight ? old.withColor(color) : old,
      ]);

  /// Removes [highlight]. Does nothing when it is not one of [highlights].
  void removeHighlight(DocumentHighlight highlight) => setHighlights([
    for (final old in _highlights)
      if (old != highlight) old,
  ]);

  void _showHighlights() {
    if (_delegate case final HighlightingViewer viewer) {
      viewer.showHighlights(_highlights);
    }
  }

  static List<DocumentHighlight> _withoutEmpty(
    Iterable<DocumentHighlight> highlights,
  ) => List.unmodifiable(highlights.where((highlight) => !highlight.isEmpty));

  static bool _sameText(DocumentHighlight a, DocumentHighlight b) =>
      a.pageIndex == b.pageIndex && a.start == b.start && a.end == b.end;

  /// The paper size of the pages of formats the viewer lays out itself, or
  /// `null` for their screen layout. See [DocumentPageSize] and
  /// [DocumentCapabilities.pageSize].
  DocumentPageSize? get pageSize => _pageSize;

  /// Lays the pages out on [pageSize] paper, or back to the screen layout
  /// when it is `null`. The choice stays for later documents opened with
  /// this controller.
  ///
  /// Excel and CSV documents are laid out again: the page count
  /// changes, the viewer moves to the page with the same share of the
  /// document, and a [search] runs again, highlighting its matches without
  /// moving. Other formats keep their pages.
  ///
  /// ```dart
  /// await controller.setPageSize(DocumentPageSize.a4);
  /// ```
  Future<void> setPageSize(DocumentPageSize? pageSize) async {
    _assertNotDisposed();
    if (pageSize == _pageSize) {
      return;
    }
    _pageSize = pageSize;
    final query = _applyPageSize();
    notifyListeners();
    if (query != null) {
      await _searchAgain(query);
    }
  }

  /// Lays the open document out for [_pageSize]. Returns the search query
  /// to run again when the pages changed, or null.
  String? _applyPageSize() {
    final opened = _opened;
    if (opened == null) {
      return null;
    }
    final next = opened.withPageSize(_pageSize);
    return identical(next, opened) ? null : _replace(opened, next);
  }

  /// Shows [next], another layout of [opened]. Returns the search query to
  /// run again, or null.
  String? _replace(OpenedDocument opened, OpenedDocument next) {
    final before = opened.info.pageCount ?? 1;
    final after = next.info.pageCount ?? 1;
    _opened = next;
    _info = next.info;
    _pageIndex = (_pageIndex * after ~/ before).clamp(0, after - 1);
    _pendingPage = null;
    _delegate = null;
    _selectedText = '';
    final query = _searchQuery;
    _resetSearch();
    return query;
  }

  /// Whether documents are shown in reading mode: one column of text that
  /// fits the screen instead of pages. See [setReadingMode].
  bool get readingMode => _readingMode;

  /// Turns reading mode on or off, keeping the user's place.
  ///
  /// In reading mode the text of a Word document wraps at the width of the
  /// screen, zooming changes the size of the text, and page headers, footers
  /// and margins are left out. Pages keep their numbers: a page begins where
  /// its text does. The choice stays for later documents opened with this
  /// controller. Other formats keep their pages; see
  /// [DocumentCapabilities.readingMode].
  ///
  /// Throws a [DocumentException] when the document cannot be shown this
  /// way. It then stays on its pages.
  ///
  /// ```dart
  /// await controller.setReadingMode(true);
  /// ```
  Future<void> setReadingMode(bool enabled) async {
    _assertNotDisposed();
    if (enabled == _readingMode) {
      return;
    }
    _readingMode = enabled;
    notifyListeners();
    await _applyReadingMode();
  }

  /// Shows the open document as [_readingMode] asks for.
  Future<void> _applyReadingMode() async {
    final opened = _opened;
    if (opened == null || !isReady) {
      // A document that is loading looks at the choice when it is open.
      return;
    }
    final OpenedDocument next;
    try {
      next = await _inReadingMode(opened);
    } on DocumentException {
      if (!_disposed && identical(opened, _opened) && _readingMode) {
        _readingMode = false;
        notifyListeners();
      }
      rethrow;
    }
    // The document or the choice may have changed in the meantime. What was
    // prepared shares its resources with the open document, so that nothing
    // has to be closed.
    if (_disposed ||
        !identical(opened, _opened) ||
        identical(opened, next) ||
        _readingMode != (next is ReadingDocument)) {
      return;
    }
    final offset = _delegate?.pageOffset;
    final query = _replace(opened, next);
    if (offset != null) {
      _pendingPosition = DocumentPosition(
        pageIndex: _pageIndex,
        pageOffset: offset,
      );
    }
    unawaited(_loadOutline(_generation, next));
    notifyListeners();
    if (query != null) {
      await _searchAgain(query);
    }
  }

  /// [opened] in reading mode or on its pages, as [_readingMode] asks for.
  Future<OpenedDocument> _inReadingMode(OpenedDocument opened) async {
    try {
      return switch (opened) {
        final ReadingDocument document when !_readingMode => document.paged,
        final ReflowableDocument document when _readingMode =>
          await document.reading(),
        _ => opened,
      };
    } on DocumentException {
      rethrow;
    } on Object catch (error) {
      throw DocumentException(
        DocumentErrorCode.renderFailed,
        'The document could not be shown in reading mode.',
        cause: error,
      );
    }
  }

  void _notifyUnlessDisposed() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  Future<void> _searchAgain(String query) async {
    try {
      await _search(query, caseSensitive: _caseSensitive, navigate: false);
    } on DocumentException {
      // The search failed before; the toolbar shows no matches.
    } on StateError {
      // The document closed in the meantime.
    }
  }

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
  Future<int> search(String query, {bool caseSensitive = false}) =>
      _search(query, caseSensitive: caseSensitive, navigate: true);

  /// Runs [search]; scrolls to a match only when [navigate].
  Future<int> _search(
    String query, {
    required bool caseSensitive,
    required bool navigate,
  }) async {
    final opened = _requireText();
    if (query.trim().isEmpty) {
      clearSearch();
      return 0;
    }
    final generation = ++_searchGeneration;
    _searching?.cancel();
    final token = _searching = CancellationToken();
    _searchQuery = query;
    _caseSensitive = caseSensitive;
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
    if (matches.isEmpty || !navigate) {
      _delegate?.showSearchMatches(_matches, null);
      notifyListeners();
      return matches.length;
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
      _pendingPosition = null;
      return;
    }
    await delegate.goToPage(pageIndex);
  }

  /// Scrolls to the page of [entry].
  ///
  /// Does nothing when [DocumentOutlineEntry.pageIndex] is null. Throws the
  /// same errors as [goToPage] when the page is outside the open document.
  ///
  /// ```dart
  /// await controller.goToOutline(controller.outline.first);
  /// ```
  Future<void> goToOutline(DocumentOutlineEntry entry) async {
    final pageIndex = entry.pageIndex;
    if (pageIndex == null) {
      return;
    }
    if (_delegate case final OutlineViewer viewer
        when viewer.goToEntry(entry)) {
      return;
    }
    await goToPage(pageIndex);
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
      final file = await engine.open(
        source,
        password: password,
        cancellation: token,
      );
      var opened = file;
      try {
        opened = await _inReadingMode(file);
      } on DocumentException {
        // The pages are still there to read.
        _readingMode = false;
      }
      if (_disposed || generation != _generation) {
        await opened.dispose();
        return;
      }
      _opened = opened;
      _info = opened.info;
      _state = DocumentLoadState.ready;
      if (_pageSize != null) {
        _applyPageSize();
      }
      if (opened case final RotatableDocument document) {
        document.quarterTurns = _rotation;
      } else {
        _rotation = 0;
      }
      final count = opened.info.pageCount;
      if (count != null && _pageIndex >= count) {
        _pageIndex = count - 1;
      }
      final shown = _opened;
      if (shown != null) {
        unawaited(_loadOutline(generation, shown));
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
    if (isReady) {
      // The choice may have changed while the document was opening.
      _applyReadingMode().ignore();
    }
  }

  /// Loads the outline after the document is ready, so opening is not held
  /// up by it. A later document, or a closed one, drops the result.
  Future<void> _loadOutline(int generation, OpenedDocument opened) async {
    try {
      final outline = await opened.loadOutline();
      if (_disposed ||
          generation != _generation ||
          !identical(_opened, opened)) {
        return;
      }
      if (outline.isEmpty) {
        return;
      }
      _outline = outline;
      notifyListeners();
    } on Object {
      // An outline is optional. A failure leaves the list empty.
    }
  }

  void _closeDocument() {
    _outline = const [];
    final opened = _opened;
    if (opened == null) {
      return;
    }
    _opened = null;
    _delegate = null;
    _selectedText = '';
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
    if (_highlights.isNotEmpty) {
      _showHighlights();
    }
    final position = _pendingPosition;
    _pendingPosition = null;
    final pending = _pendingPage;
    _pendingPage = null;
    if (position != null) {
      unawaited(goToPosition(position));
    } else if (pending != null) {
      unawaited(delegate.goToPage(pending));
    }
    final current = _currentMatch;
    if (_matches.isNotEmpty) {
      delegate.showSearchMatches(_matches, current);
      if (current != null && pending == null && position == null) {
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
    _rotation = 0;
    _highlights = const [];
    _pendingPosition = null;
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
  DocumentPosition? initialPosition,
  List<DocumentHighlight> initialHighlights = const [],
  RenderingEngine? engine,
  Object? owner,
  void Function(VoidCallback notify)? deferNotify,
}) {
  controller
    .._pageIndex = initialPosition?.pageIndex ?? initialPageIndex
    .._pendingPosition = initialPosition
    .._rotation = initialPosition?.rotation ?? 0
    .._highlights = DocumentController._withoutEmpty(initialHighlights)
    .._owner = owner;
  return controller._load(
    engine ?? RenderingEngine.instance,
    source,
    password,
    deferNotify: deferNotify,
  );
}

/// Sets the scroll direction a viewer asks for, without notifying
/// listeners: the viewer calls it while building.
void controllerSetScrollDirection(
  DocumentController controller,
  Axis? scrollDirection,
) => controller._scrollDirection = scrollDirection;

/// Sets the page size a viewer asks for, without notifying listeners: the
/// viewer calls it while building. A document already open is laid out
/// again, and a search runs again after the frame.
void controllerSetPageSize(
  DocumentController controller,
  DocumentPageSize? pageSize,
) {
  controller._pageSize = pageSize;
  final query = controller._applyPageSize();
  if (query != null) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!controller._disposed) {
        unawaited(controller._searchAgain(query));
      }
    });
  }
}

/// Sets the reading mode a viewer asks for, without notifying listeners: the
/// viewer calls it while building. A document already open changes after the
/// frame.
void controllerSetReadingMode(DocumentController controller, bool enabled) {
  if (controller._readingMode == enabled) {
    return;
  }
  controller._readingMode = enabled;
  WidgetsBinding.instance.addPostFrameCallback((_) async {
    if (controller._disposed) {
      return;
    }
    try {
      await controller._applyReadingMode();
    } on DocumentException {
      // The document stays on its pages, and listeners know.
    }
  });
}

/// Tells [controller]'s listeners about changes made while building, after
/// the frame.
void controllerNotifyAfterFrame(DocumentController controller) {
  WidgetsBinding.instance.addPostFrameCallback(
    (_) => controller._notifyUnlessDisposed(),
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

/// The source [controller] last loaded, or `null`.
DocumentSource? controllerSource(DocumentController controller) =>
    controller._source;

/// The original bytes of the document open in [controller], or `null` when
/// nothing is open. Reads the source again; does not log the contents.
Future<Uint8List?> controllerDocumentBytes(
  DocumentController controller,
) async {
  final source = controller._source;
  final engine = controller._engine;
  if (source == null || engine == null) {
    return null;
  }
  return readDocumentBytes(source, engine);
}

/// Calls [onMoved] whenever the view moves over the document.
void controllerListenToMoves(
  DocumentController controller,
  void Function() onMoved,
) => controller._onMoved = onMoved;

/// Stops calling [onMoved], unless a newer viewer already listens instead.
void controllerStopListeningToMoves(
  DocumentController controller,
  void Function() onMoved,
) {
  if (controller._onMoved == onMoved) {
    controller._onMoved = null;
  }
}

/// Creates the binding a viewer uses to report to [controller].
ViewerBinding controllerBinding(
  DocumentController controller, {
  Color? backgroundColor,
  Color? searchHighlightColor,
  Color? activeSearchHighlightColor,
  DocumentPageOverlayBuilder? pageOverlayBuilder,
  void Function(Uri uri)? onLinkTap,
  void Function()? onHighlightSelection,
  void Function(DocumentHighlight highlight)? onHighlightTap,
  double? minZoom,
  double? maxZoom,
  bool enableTextSelection = true,
  bool darkMode = false,
}) => ViewerBinding(
  scrollDirection: controller.scrollDirection,
  initialPageIndex: controller._pageIndex,
  onAttach: controller._attach,
  onDetach: controller._detach,
  onPageChanged: controller._setPage,
  onZoomChanged: controller._setZoom,
  onScroll: () => controller._onMoved?.call(),
  onSelectionChanged: controller._setSelectedText,
  backgroundColor: backgroundColor,
  searchHighlightColor:
      searchHighlightColor ?? ViewerBinding.defaultSearchHighlightColor,
  activeSearchHighlightColor:
      activeSearchHighlightColor ??
      ViewerBinding.defaultActiveSearchHighlightColor,
  pageOverlayBuilder: pageOverlayBuilder,
  onLinkTap: onLinkTap,
  onHighlightSelection: onHighlightSelection,
  onHighlightTap: onHighlightTap,
  minZoom: minZoom,
  maxZoom: maxZoom,
  enableTextSelection: enableTextSelection,
  darkMode: darkMode,
);
