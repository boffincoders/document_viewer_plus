import 'dart:async';

import 'package:flutter/widgets.dart';

import '../models/document_exception.dart';
import '../models/document_info.dart';
import '../models/document_source.dart';
import '../rendering/cancellation.dart';
import '../rendering/renderer_adapter.dart';
import '../rendering/rendering_engine.dart';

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

/// Observes and drives a `DocumentViewer`: loading state, page navigation
/// and zoom.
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
  DocumentSource? _source;
  String? _password;
  RenderingEngine? _engine;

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

  Future<void> _load(
    RenderingEngine engine,
    DocumentSource source,
    String? password,
  ) async {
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
    notifyListeners();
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

/// Starts loading [source] into [controller], starting at [initialPageIndex].
Future<void> controllerLoad(
  DocumentController controller,
  DocumentSource source, {
  String? password,
  int initialPageIndex = 0,
  RenderingEngine? engine,
}) {
  controller._pageIndex = initialPageIndex;
  return controller._load(engine ?? RenderingEngine.instance, source, password);
}

/// Closes the document and returns [controller] to idle without notifying.
void controllerRelease(DocumentController controller) => controller._release();

/// The open document of [controller], or `null`.
OpenedDocument? controllerDocument(DocumentController controller) =>
    controller._opened;

/// Creates the binding a viewer uses to report to [controller].
ViewerBinding controllerBinding(
  DocumentController controller, {
  Color? backgroundColor,
}) => ViewerBinding(
  initialPageIndex: controller._pageIndex,
  onAttach: controller._attach,
  onDetach: controller._detach,
  onPageChanged: controller._setPage,
  onZoomChanged: controller._setZoom,
  backgroundColor: backgroundColor,
);
