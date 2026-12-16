/// The link schemes documents may open: web pages, email and phone numbers.
/// Every other scheme (such as `javascript:` or `file:`) is ignored.
const Set<String> openableLinkSchemes = {'http', 'https', 'mailto', 'tel'};

/// Whether [uri] is a link a document may open; see [openableLinkSchemes].
bool isOpenableLink(Uri uri) =>
    openableLinkSchemes.contains(uri.scheme.toLowerCase()) &&
    (uri.scheme.toLowerCase() == 'mailto' ||
        uri.scheme.toLowerCase() == 'tel' ||
        uri.host.isNotEmpty);
