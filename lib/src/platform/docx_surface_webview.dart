import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../models/document_exception.dart';
import 'docx_surface.dart';

/// The name of the JavaScript channel the viewer page posts to.
const String _channelName = 'DvpChannel';

/// Whether the app has a WebView. `webview_flutter` registers one on Android,
/// iOS and macOS, and has none for Windows and Linux.
bool get hasWebView => WebViewPlatform.instance != null;

/// A [DocxSurface] backed by a platform WebView (Android, iOS and macOS).
///
/// It works without being shown, so thumbnails need no visible widget.
class WebViewDocxSurface implements DocxSurface {
  /// Creates a surface that paints [background] behind the pages.
  /// [visible] is ignored: a WebView works shown or not.
  ///
  /// On macOS `webview_flutter` has no background-color API for WKWebView
  /// (it throws [UnimplementedError]) and the view is opaque white, so the
  /// page paints [background] itself once it has loaded.
  ///
  /// Throws [DocumentErrorCode.unsupportedFormat] where the app has no
  /// WebView; see [hasWebView].
  WebViewDocxSurface({required Color background, bool visible = true}) {
    if (!hasWebView) {
      throw const DocumentException(
        DocumentErrorCode.unsupportedFormat,
        'DOCX files need a WebView, which this platform does not have.',
      );
    }
    final paintsOwnBackground = defaultTargetPlatform == TargetPlatform.macOS;
    final controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted);
    if (!paintsOwnBackground) {
      controller.setBackgroundColor(background);
    }
    _controller = controller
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
          onPageFinished: paintsOwnBackground
              ? (_) => _paintBackground(background)
              : null,
        ),
      );
    unawaited(_controller.enableZoom(false).catchError((Object _) {}));
  }

  late final WebViewController _controller;
  final StreamController<String> _messages = StreamController.broadcast();
  bool _disposed = false;

  @override
  Stream<String> get messages => _messages.stream;

  void _paintBackground(Color background) {
    if (_disposed) {
      return;
    }
    unawaited(
      _controller
          .runJavaScript(paintBackgroundScript(background))
          .catchError((Object _) {}),
    );
  }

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

/// The script that makes the viewer page paint [background] behind its
/// pages, for WebViews without a background-color API.
String paintBackgroundScript(Color background) =>
    'document.documentElement.style.background = '
    '${jsStringLiteral(cssColor(background))}';
