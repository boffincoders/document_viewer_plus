/// Why a document could not be loaded or rendered.
enum DocumentErrorCode {
  /// The format is not recognised, or recognised but not supported yet
  /// (for example DOCX in 0.1.x).
  unsupportedFormat,

  /// The file does not exist or cannot be read.
  fileNotFound,

  /// The content is damaged or is not a valid document of its format.
  invalidFile,

  /// The document is encrypted and no password, or a wrong one, was given.
  passwordRequired,

  /// Downloading a network source failed, timed out or returned an error
  /// status.
  network,

  /// The document is larger than the configured size limit.
  tooLarge,

  /// A page index outside the document was requested.
  pageOutOfRange,

  /// The renderer failed to produce an image.
  renderFailed,

  /// The document has no extractable text, for example a scanned PDF
  /// without a text layer. Summaries need text; OCR is not included.
  noText,

  /// The request was cancelled before it finished.
  cancelled,
}

/// A typed error raised by document_viewer_plus.
///
/// Every failure the package reports, from widgets, `DocumentController` or
/// `DocumentRenderer`, is a [DocumentException]. Switch on [code] to show a
/// suitable message:
///
/// ```dart
/// try {
///   await DocumentRenderer.thumbnail(source: source);
/// } on DocumentException catch (error) {
///   if (error.code == DocumentErrorCode.passwordRequired) {
///     // Ask the user for a password.
///   }
/// }
/// ```
///
/// Messages never contain document contents.
class DocumentException implements Exception {
  /// Creates an exception with a [code] and a developer-facing [message].
  const DocumentException(this.code, this.message, {this.cause});

  /// The kind of failure.
  final DocumentErrorCode code;

  /// A short developer-facing description. Not localised; do not show it to
  /// end users as is.
  final String message;

  /// The underlying error, when there is one.
  final Object? cause;

  @override
  String toString() => 'DocumentException(${code.name}): $message';
}
