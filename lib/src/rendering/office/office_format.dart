import 'dart:typed_data';

import '../../models/document_exception.dart';
import '../../models/document_format.dart';
import '../ooxml/zip_package.dart';
import 'compound_file.dart';

/// Recognises an Office document from its full contents.
///
/// Returns null when [bytes] is not an Office package. A ZIP that contains
/// more than one of a Word document, a presentation and a workbook is not
/// given a format. The central directory wins over the file name.
DocumentFormat? identifyOffice(Uint8List bytes) {
  try {
    if (bytes.length >= 2 && bytes[0] == 0x50 && bytes[1] == 0x4B) {
      final listing = listZip(bytes, maxExpandedBytes: null);
      if (listing == null) {
        return null;
      }
      return _formatFromParts(listing.names);
    }
    if (looksLikeOle(bytes)) {
      final file = CompoundFile(bytes);
      if (file.hasStream('WordDocument')) {
        return DocumentFormat.doc;
      }
      if (file.hasStream('Workbook') || file.hasStream('Book')) {
        return DocumentFormat.xls;
      }
      if (file.hasStream('PowerPoint Document')) {
        return DocumentFormat.ppt;
      }
    }
  } on Object {
    return null;
  }
  return null;
}

/// Throws when [bytes] is not a ZIP package.
///
/// An OLE container with an encrypted package fails with
/// [DocumentErrorCode.passwordRequired]. [label] is a format name such as
/// "Excel workbook", used only in the error text.
void requireOfficeZip(Uint8List bytes, String label) {
  if (bytes.length >= 2 && bytes[0] == 0x50 && bytes[1] == 0x4B) {
    return;
  }
  if (looksLikeOle(bytes)) {
    try {
      final file = CompoundFile(bytes);
      if (file.hasStream('EncryptedPackage')) {
        throw DocumentException(
          DocumentErrorCode.passwordRequired,
          'The $label is password protected.',
        );
      }
    } on DocumentException {
      rethrow;
    } on Object {
      // A damaged container is reported as an invalid file below.
    }
  }
  throw DocumentException(
    DocumentErrorCode.invalidFile,
    'The file is not a valid $label or is damaged.',
  );
}

DocumentFormat? _formatFromParts(List<String> names) {
  final lower = names.map((name) => name.toLowerCase()).toSet();
  final found = <DocumentFormat>[
    if (lower.contains('word/document.xml')) DocumentFormat.docx,
    if (lower.contains('ppt/presentation.xml')) DocumentFormat.pptx,
    if (lower.contains('xl/workbook.xml')) DocumentFormat.xlsx,
  ];
  if (found.length == 1) {
    return found.single;
  }
  return null;
}
