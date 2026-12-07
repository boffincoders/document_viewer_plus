import 'package:flutter/widgets.dart';

/// The package asset that hosts the DOCX viewer page.
const String docxViewerAsset =
    'packages/document_viewer_plus/assets/docx/viewer.html';

/// A local page that runs the bundled DOCX viewer: a WebView on Android and
/// iOS, an iframe on the web.
///
/// The page has no network access and cannot navigate. The host sends JSON
/// requests with [send] and receives JSON strings on [messages].
abstract class DocxSurface {
  /// JSON strings posted by the page.
  Stream<String> get messages;

  /// Starts loading the viewer page. The page posts `{"event":"loaded"}`
  /// once it is ready for requests.
  Future<void> load();

  /// Sends one JSON request to the page.
  Future<void> send(String json);

  /// The visible page. Build it at most once per surface.
  Widget buildView();

  /// Whether the visible page takes taps and scrolling. The viewer turns it
  /// off while a menu, dialog or sheet covers it: on the web the page is an
  /// iframe, which would otherwise take the taps meant for them.
  set interactive(bool value);

  /// Releases the page. Safe to call more than once.
  Future<void> dispose();
}
