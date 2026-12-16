import 'dart:async';

import 'package:url_launcher/url_launcher.dart';

import '../models/link_policy.dart';

/// Handles a tap on a link in a document.
///
/// ```dart
/// DocumentViewer(
///   source: source,
///   onLinkTap: (uri) => debugPrint('Tapped $uri'),
/// )
/// ```
typedef DocumentLinkHandler = FutureOr<void> Function(Uri uri);

/// Opens [uri] in the default browser, mail or phone app.
///
/// Failures are ignored: a link that cannot be opened does nothing.
Future<void> openDocumentLink(Uri uri) async {
  if (!isOpenableLink(uri)) {
    return;
  }
  try {
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  } on Object {
    // No app can open the link; nothing else to do.
  }
}
