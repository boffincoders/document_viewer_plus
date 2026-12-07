import 'dart:async';
import 'dart:js_interop';
import 'dart:ui_web' as ui_web;

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

import 'docx_surface.dart';

/// Size of the offscreen frame used for thumbnails and text, in CSS pixels.
const int _offscreenWidth = 1200;
const int _offscreenHeight = 1600;

/// Hidden frames live this far left of the page.
const int _offscreenLeft = -20000;

int _nextViewId = 0;

/// A [DocxSurface] backed by a same-origin iframe (web).
///
/// A [visible] surface loads once [buildView] is on screen; a hidden one
/// loads in an offscreen frame. Moving an iframe reloads it, so a surface is
/// one or the other for its whole life.
class IframeDocxSurface implements DocxSurface {
  /// Creates a surface; see the class documentation for [visible].
  IframeDocxSurface({required Color background, required this.visible})
    : _frame = web.HTMLIFrameElement() {
    _frame
      ..title = 'Document'
      ..style.border = '0'
      ..style.width = '100%'
      ..style.height = '100%'
      ..style.backgroundColor = _css(background);
    _listener = ((web.MessageEvent event) {
      final source = event.source;
      final data = event.data;
      if (source != null &&
          source == _frame.contentWindow &&
          data.isA<JSString>() &&
          !_messages.isClosed) {
        _messages.add((data! as JSString).toDart);
      }
    }).toJS;
    web.window.addEventListener('message', _listener);
  }

  /// Whether the frame is shown by [buildView] rather than kept offscreen.
  final bool visible;

  final web.HTMLIFrameElement _frame;
  late final JSFunction _listener;
  final StreamController<String> _messages = StreamController.broadcast();
  bool _disposed = false;

  String get _src => ui_web.assetManager.getAssetUrl(docxViewerAsset);

  @override
  Stream<String> get messages => _messages.stream;

  @override
  Future<void> load() async {
    _frame.src = _src;
    if (!visible) {
      _frame
        ..setAttribute('aria-hidden', 'true')
        ..tabIndex = -1
        ..style.position = 'fixed'
        ..style.left = '${_offscreenLeft}px'
        ..style.top = '0'
        ..style.width = '${_offscreenWidth}px'
        ..style.height = '${_offscreenHeight}px'
        ..style.pointerEvents = 'none';
      web.document.body?.append(_frame);
    }
  }

  @override
  Future<void> send(String json) async {
    if (_disposed) {
      return;
    }
    _frame.contentWindow?.postMessage(
      json.toJS,
      web.window.location.origin.toJS,
    );
  }

  @override
  set interactive(bool value) {
    if (visible) {
      _frame.style.pointerEvents = value ? 'auto' : 'none';
    }
  }

  @override
  Widget buildView() {
    final viewType = 'document_viewer_plus-docx-${_nextViewId++}';
    ui_web.platformViewRegistry.registerViewFactory(
      viewType,
      (int _) => _frame,
    );
    return HtmlElementView(viewType: viewType);
  }

  @override
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    web.window.removeEventListener('message', _listener);
    await _messages.close();
    _frame
      ..src = 'about:blank'
      ..remove();
  }
}

String _css(Color color) =>
    'rgba(${(color.r * 255).round()}, ${(color.g * 255).round()}, '
    '${(color.b * 255).round()}, ${color.a})';
