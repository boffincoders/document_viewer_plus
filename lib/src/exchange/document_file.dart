import 'dart:typed_data';

import '../models/document_format.dart';
import '../models/document_source.dart';
import '../platform/platform.dart';
import '../rendering/rendering_engine.dart';
import '../rendering/source_loader.dart';

/// The file name used when sharing or printing [source].
///
/// The name is the last segment of [DocumentSource.name]. A missing name
/// becomes `document`, and a known [format] adds its extension when the
/// name has none. Query strings are never part of [DocumentSource.name].
String documentShareName(DocumentSource? source, DocumentFormat? format) {
  final base = _fileSegment(source?.name) ?? 'document';
  final extension = _extensionFor(format);
  if (extension == null ||
      base.contains('.') ||
      base.toLowerCase().endsWith('.$extension')) {
    return base;
  }
  return '$base.$extension';
}

/// The MIME type of [format], used when sharing the original bytes.
String documentMimeType(DocumentFormat? format) => switch (format) {
  DocumentFormat.pdf => 'application/pdf',
  DocumentFormat.docx =>
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  DocumentFormat.pptx =>
    'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  DocumentFormat.xlsx =>
    'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  DocumentFormat.xls => 'application/vnd.ms-excel',
  DocumentFormat.ppt => 'application/vnd.ms-powerpoint',
  DocumentFormat.doc => 'application/msword',
  DocumentFormat.csv => 'text/csv',
  DocumentFormat.txt => 'text/plain',
  DocumentFormat.markdown => 'text/markdown',
  DocumentFormat.unknown || null => 'application/octet-stream',
};

/// Whether the toolbar can print a document of [format].
///
/// Printing sends the original PDF bytes to the platform print dialog.
/// Other formats are shared, not printed.
bool documentCanPrint(DocumentFormat? format) => format == DocumentFormat.pdf;

/// Reads the original bytes of [source] again.
///
/// Byte sources return their buffer. File sources are read from disk, and
/// `blob:` URLs and network sources go through [engine]'s loader. Nothing
/// here is logged.
Future<Uint8List> readDocumentBytes(
  DocumentSource source,
  RenderingEngine engine,
) async {
  switch (source) {
    case BytesDocumentSource(:final bytes):
      return bytes;
    case FileDocumentSource(:final path) when path.startsWith('blob:'):
      return _loadedBytes(await engine.loader.load(source));
    case FileDocumentSource(:final path):
      return readFileBytes(path);
    case NetworkDocumentSource():
      return _loadedBytes(await engine.loader.load(source));
  }
}

Future<Uint8List> _loadedBytes(LoadedDocument loaded) => switch (loaded) {
  LoadedBytes(:final bytes) => Future.value(bytes),
  LoadedFile(:final path) => readFileBytes(path),
};

String? _extensionFor(DocumentFormat? format) => switch (format) {
  DocumentFormat.pdf => 'pdf',
  DocumentFormat.docx => 'docx',
  DocumentFormat.pptx => 'pptx',
  DocumentFormat.xlsx => 'xlsx',
  DocumentFormat.xls => 'xls',
  DocumentFormat.ppt => 'ppt',
  DocumentFormat.doc => 'doc',
  DocumentFormat.csv => 'csv',
  DocumentFormat.txt => 'txt',
  DocumentFormat.markdown => 'md',
  DocumentFormat.unknown || null => null,
};

/// The last path segment of [name], or null when it is not a file name.
String? _fileSegment(String? name) {
  if (name == null || name.isEmpty) {
    return null;
  }
  final slash = name.lastIndexOf('/');
  final backslash = name.lastIndexOf(r'\');
  final cut = slash > backslash ? slash : backslash;
  final segment = cut >= 0 ? name.substring(cut + 1) : name;
  if (segment.isEmpty || segment == '.' || segment == '..') {
    return null;
  }
  return segment;
}
