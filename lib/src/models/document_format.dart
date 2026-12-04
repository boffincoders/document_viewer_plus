import 'dart:typed_data';

/// The file formats that document_viewer_plus can recognise.
///
/// Recognising a format does not mean it can be rendered: check
/// `DocumentRenderer.isSupported` or [DocumentInfo.capabilities].
enum DocumentFormat {
  /// Portable Document Format (`.pdf`).
  pdf,

  /// Office Open XML word processing document (`.docx`).
  ///
  /// Rendered in a local page without network access (WebView on Android
  /// and iOS, iframe on the web); layout fidelity depends on the document.
  docx,

  /// A format the package does not recognise.
  unknown;

  /// The number of leading bytes [detect] needs to recognise a format.
  static const int headerLength = _pdfSearchWindow;

  /// Detects the format from the first bytes of a document and, as a
  /// fallback, from the extension of [name] (a file name, path or URL).
  ///
  /// Content wins over the extension, so a PDF saved as `report.bin` is
  /// still a PDF.
  ///
  /// ```dart
  /// final format = DocumentFormat.detect(header: bytes, name: 'report.pdf');
  /// ```
  static DocumentFormat detect({Uint8List? header, String? name}) {
    final extension = _extensionOf(name);
    if (header != null && header.isNotEmpty) {
      if (_isPdf(header)) {
        return DocumentFormat.pdf;
      }
      if (_startsWith(header, _zipMagic)) {
        // DOCX is a ZIP container; other ZIP-based formats share the magic.
        return extension == 'docx' || _contains(header, _wordPartName)
            ? DocumentFormat.docx
            : DocumentFormat.unknown;
      }
      // Content was provided and did not match a known signature.
      return DocumentFormat.unknown;
    }
    return switch (extension) {
      'pdf' => DocumentFormat.pdf,
      'docx' => DocumentFormat.docx,
      _ => DocumentFormat.unknown,
    };
  }
}

/// PDF readers accept the `%PDF-` marker anywhere in the first 1024 bytes.
const int _pdfSearchWindow = 1024;
const List<int> _pdfMagic = [0x25, 0x50, 0x44, 0x46, 0x2D]; // %PDF-
const List<int> _zipMagic = [0x50, 0x4B, 0x03, 0x04]; // PK\x03\x04
const List<int> _wordPartName = [
  // word/
  0x77, 0x6F, 0x72, 0x64, 0x2F,
];

bool _isPdf(Uint8List bytes) {
  final limit = bytes.length < _pdfSearchWindow
      ? bytes.length
      : _pdfSearchWindow;
  return _indexOf(bytes, _pdfMagic, limit) >= 0;
}

bool _startsWith(Uint8List bytes, List<int> prefix) {
  if (bytes.length < prefix.length) {
    return false;
  }
  for (var i = 0; i < prefix.length; i++) {
    if (bytes[i] != prefix[i]) {
      return false;
    }
  }
  return true;
}

bool _contains(Uint8List bytes, List<int> needle) =>
    _indexOf(bytes, needle, bytes.length) >= 0;

int _indexOf(Uint8List bytes, List<int> needle, int limit) {
  final last = limit - needle.length;
  outer:
  for (var i = 0; i <= last; i++) {
    for (var j = 0; j < needle.length; j++) {
      if (bytes[i + j] != needle[j]) {
        continue outer;
      }
    }
    return i;
  }
  return -1;
}

String? _extensionOf(String? name) {
  if (name == null) {
    return null;
  }
  var path = name;
  // Strip URL query strings and fragments.
  final cut = path.indexOf(RegExp('[?#]'));
  if (cut >= 0) {
    path = path.substring(0, cut);
  }
  final slash = path.lastIndexOf(RegExp(r'[/\\]'));
  final base = slash >= 0 ? path.substring(slash + 1) : path;
  final dot = base.lastIndexOf('.');
  if (dot <= 0 || dot == base.length - 1) {
    return null;
  }
  return base.substring(dot + 1).toLowerCase();
}
