import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'docx_surface.dart';

/// The name of the JavaScript channel the viewer page posts to.
const String _channelName = 'DvpChannel';

/// A [DocxSurface] backed by a platform WebView (Android and iOS).
///
/// It works without being shown, so thumbnails need no visible widget.
class WebViewDocxSurface implements DocxSurface {
  /// Creates a surface that paints [background] behind the pages.
  /// [visible] is ignored: a WebView works shown or not.
  WebViewDocxSurface({required Color background, bool visible = true}) {
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(background)
      ..addJavaScriptChannel(
        _channelName,
        onMessageReceived: (message) {
          if (!_messages.isClosed) {
            _messages.add(message.message);
          }
        },
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          // Only the viewer page itself may load; document links never
          // navigate.
          onNavigationRequest: (request) => isDocxViewerUrl(request.url)
              ? NavigationDecision.navigate
              : NavigationDecision.prevent,
        ),
      );
    unawaited(_controller.enableZoom(false).catchError((Object _) {}));
  }

  late final WebViewController _controller;
  final StreamController<String> _messages = StreamController.broadcast();
  bool _disposed = false;

  @override
  Stream<String> get messages => _messages.stream;

  @override
  Future<void> load() => _controller.loadFlutterAsset(docxViewerAsset);

  @override
  Future<void> send(String json) {
    if (_disposed) {
      return Future.value();
    }
    // JSON is a valid JavaScript expression; passing it as a string literal
    // keeps the page in charge of parsing.
    return _controller.runJavaScript('dvpCall(${jsStringLiteral(json)})');
  }

  @override
  Widget buildView() => WebViewWidget(controller: _controller);

  // Flutter draws routes over the WebView and sends their taps to them.
  @override
  set interactive(bool value) {}

  @override
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    await _messages.close();
    // Drop the rendered document; the WebView itself goes with its widget.
    await _controller
        .runJavaScript("document.getElementById('body').innerHTML = ''")
        .catchError((Object _) {});
  }
}

/// Whether the WebView may load [url]: only the bundled viewer page, never
/// a document link or any other page.
bool isDocxViewerUrl(String url) {
  final uri = Uri.tryParse(url);
  return uri != null &&
      uri.scheme == 'file' &&
      !uri.hasQuery &&
      !uri.hasFragment &&
      uri.path.endsWith('/$docxViewerAsset');
}

/// [value] as a JavaScript string literal.
String jsStringLiteral(String value) {
  final buffer = StringBuffer("'");
  for (final unit in value.codeUnits) {
    switch (unit) {
      case 0x27: // '
        buffer.write(r"\'");
      case 0x5C: // \
        buffer.write(r'\\');
      case 0x0A:
        buffer.write(r'\n');
      case 0x0D:
        buffer.write(r'\r');
      case 0x2028:
        buffer.write(r' ');
      case 0x2029:
        buffer.write(r' ');
      default:
        if (unit < 0x20) {
          buffer.write('\\u${unit.toRadixString(16).padLeft(4, '0')}');
        } else {
          buffer.writeCharCode(unit);
        }
    }
  }
  buffer.write("'");
  return buffer.toString();
}
