import 'dart:async';

import 'package:url_launcher/url_launcher.dart';

/// Handles a tap on a link in a document.
///
/// ```dart
/// DocumentViewer(
///   source: source,
///   onLinkTap: (uri) => debugPrint('Tapped $uri'),
/// )
/// ```
typedef DocumentLinkHandler = FutureOr<void> Function(Uri uri);

/// The link schemes documents may open: web pages, email and phone numbers.
/// Every other scheme (such as `javascript:` or `file:`) is ignored.
const Set<String> openableLinkSchemes = {'http', 'https', 'mailto', 'tel'};

/// Whether [uri] is a link a document may open; see [openableLinkSchemes].
bool isOpenableLink(Uri uri) =>
    openableLinkSchemes.contains(uri.scheme.toLowerCase()) &&
    (uri.scheme.toLowerCase() == 'mailto' ||
        uri.scheme.toLowerCase() == 'tel' ||
        uri.host.isNotEmpty);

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
