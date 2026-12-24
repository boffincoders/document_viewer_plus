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
  /// Drawn by Flutter on Windows and Linux, and elsewhere in a local page
  /// without network access (WebView on Android, iOS and macOS, iframe on the
  /// web) unless `DocumentRendererConfig.docxWithoutWebView` is set. Layout
  /// fidelity depends on the document.
  docx,

  /// Office Open XML presentation (`.pptx`).
  ///
  /// One slide is one page. The viewer draws formatted text, shapes,
  /// pictures, tables, charts and links. Animations, video and sound are
  /// omitted.
  pptx,

  /// Office Open XML workbook (`.xlsx`).
  ///
  /// One worksheet is one page. Formulas show the cached value stored in
  /// the file.
  xlsx,

  /// Excel 97-2003 workbook (`.xls`).
  ///
  /// Shown like [xlsx]. Charts, shapes and conditional formats are left out.
  xls,

  /// PowerPoint 97-2003 presentation (`.ppt`, `.pps`).
  ///
  /// Shown like [pptx], also without animations, video and sound. Dates that
  /// update themselves are left out.
  ppt,

  /// Word 97-2003 document (`.doc`).
  ///
  /// Shown like [docx] without a WebView. When the formatting cannot be read,
  /// pages are reading pages of the text.
  doc,

  /// Comma-, semicolon- or tab-separated values (`.csv`, `.tsv`).
  ///
  /// Shown as one sheet. The separator is found from the contents.
  csv,

  /// Plain text (`.txt`, `.text`, `.log`).
  ///
  /// Long files are split into pages that follow each other.
  txt,

  /// Markdown (`.md`, `.markdown`).
  ///
  /// Shown with its formatting. HTML tags are left out and pictures appear
  /// as their description.
  markdown,

  /// A format the package does not recognise.
  unknown;

  /// The number of leading bytes [detect] needs to recognise a format.
  static const int headerLength = _pdfSearchWindow;

  /// Detects the format from the first bytes of a document and, as a
  /// fallback, from the extension of [name] (a file name, path or URL).
  ///
  /// PDF content wins over the extension, so a PDF saved as `report.bin`
  /// is still a PDF. A ZIP is a Word document, a presentation or a workbook
  /// when this header contains that package's main part, and otherwise when
  /// the extension is `.docx`, `.pptx` or `.xlsx`. An OLE compound file is a
  /// Word 97-2003 document when the header contains `WordDocument` or the
  /// extension is `.doc`. It is an Excel 97-2003 workbook when the extension
  /// is `.xls`, and a PowerPoint 97-2003 presentation when it is `.ppt` or
  /// `.pps`. Text formats have no signature, so the extension decides between
  /// CSV, text and Markdown. When the whole file is available, the loader
  /// prefers the ZIP central directory or the compound-file streams over
  /// the extension.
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
        final fromParts = _zipFormat(header);
        if (fromParts != null) {
          return fromParts;
        }
        return _fromOfficeExtension(extension) ?? DocumentFormat.unknown;
      }
      if (_startsWith(header, _oleMagic)) {
        if (_contains(header, _wordDocumentName)) {
          return DocumentFormat.doc;
        }
        return _fromOleExtension(extension) ?? DocumentFormat.unknown;
      }
      // Text has no signature: its extension says what it is, as long as
      // the content can be text.
      final text = _fromTextExtension(extension);
      return text != null && _looksLikeText(header)
          ? text
          : DocumentFormat.unknown;
    }
    return _fromExtension(extension);
  }
}

/// PDF readers accept the `%PDF-` marker anywhere in the first 1024 bytes.
const int _pdfSearchWindow = 1024;
const List<int> _pdfMagic = [0x25, 0x50, 0x44, 0x46, 0x2D]; // %PDF-
const List<int> _zipMagic = [0x50, 0x4B, 0x03, 0x04]; // PK\x03\x04
const List<int> _oleMagic = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1];
const List<int> _wordPartName = [
  // word/document.xml
  0x77, 0x6F, 0x72, 0x64, 0x2F, 0x64, 0x6F, 0x63, 0x75, 0x6D, 0x65, 0x6E, //
  0x74, 0x2E, 0x78, 0x6D, 0x6C,
];
const List<int> _presentationPartName = [
  // ppt/presentation.xml
  0x70, 0x70, 0x74, 0x2F, 0x70, 0x72, 0x65, 0x73, 0x65, 0x6E, 0x74, 0x61, //
  0x74, 0x69, 0x6F, 0x6E, 0x2E, 0x78, 0x6D, 0x6C,
];
const List<int> _workbookPartName = [
  // xl/workbook.xml
  0x78, 0x6C, 0x2F, 0x77, 0x6F, 0x72, 0x6B, 0x62, 0x6F, 0x6F, 0x6B, 0x2E, //
  0x78, 0x6D, 0x6C,
];
const List<int> _wordDocumentName = [
  // WordDocument
  0x57, 0x6F, 0x72, 0x64, 0x44, 0x6F, 0x63, 0x75, 0x6D, 0x65, 0x6E, 0x74,
];

DocumentFormat? _zipFormat(Uint8List header) {
  final found = <DocumentFormat>[
    if (_contains(header, _wordPartName)) DocumentFormat.docx,
    if (_contains(header, _presentationPartName)) DocumentFormat.pptx,
    if (_contains(header, _workbookPartName)) DocumentFormat.xlsx,
  ];
  if (found.length == 1) {
    return found.single;
  }
  return null;
}

DocumentFormat _fromExtension(String? extension) => switch (extension) {
  'pdf' => DocumentFormat.pdf,
  'docx' => DocumentFormat.docx,
  'pptx' => DocumentFormat.pptx,
  'xlsx' => DocumentFormat.xlsx,
  'xls' => DocumentFormat.xls,
  'ppt' || 'pps' => DocumentFormat.ppt,
  'doc' => DocumentFormat.doc,
  _ => _fromTextExtension(extension) ?? DocumentFormat.unknown,
};

/// The extension of a text format, or null.
DocumentFormat? _fromTextExtension(String? extension) => switch (extension) {
  'csv' || 'tsv' => DocumentFormat.csv,
  'txt' || 'text' || 'log' => DocumentFormat.txt,
  'md' || 'markdown' => DocumentFormat.markdown,
  _ => null,
};

/// Whether [bytes] can be text: UTF-16 with a byte order mark, or anything
/// without a zero byte.
bool _looksLikeText(Uint8List bytes) =>
    _startsWith(bytes, const [0xFF, 0xFE]) ||
    _startsWith(bytes, const [0xFE, 0xFF]) ||
    !bytes.contains(0);

/// A ZIP extension, or null when [extension] is not an Office Open XML name.
DocumentFormat? _fromOfficeExtension(String? extension) => switch (extension) {
  'docx' => DocumentFormat.docx,
  'pptx' => DocumentFormat.pptx,
  'xlsx' => DocumentFormat.xlsx,
  _ => null,
};

/// An extension that may name an OLE package, including an encrypted one.
DocumentFormat? _fromOleExtension(String? extension) => switch (extension) {
  'doc' => DocumentFormat.doc,
  'xls' => DocumentFormat.xls,
  'ppt' || 'pps' => DocumentFormat.ppt,
  'docx' => DocumentFormat.docx,
  'pptx' => DocumentFormat.pptx,
  'xlsx' => DocumentFormat.xlsx,
  _ => null,
};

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
