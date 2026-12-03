import 'package:flutter/foundation.dart';

import 'document_format.dart';

/// What a renderer can do with a document format.
///
/// Formats differ: PDF has fixed pages, while flow formats such as DOCX may
/// only offer a first-preview thumbnail. Check capabilities instead of
/// assuming every format behaves like PDF.
@immutable
class DocumentCapabilities {
  /// Creates a capability set.
  const DocumentCapabilities({
    required this.pagination,
    required this.zoom,
    required this.thumbnails,
    required this.anyPageThumbnail,
    this.text = false,
  });

  /// No capabilities, used for unsupported formats.
  static const DocumentCapabilities none = DocumentCapabilities(
    pagination: false,
    zoom: false,
    thumbnails: false,
    anyPageThumbnail: false,
  );

  /// Whether text can be extracted, searched and summarised.
  final bool text;

  /// Whether the document has a page count and supports page navigation.
  final bool pagination;

  /// Whether the viewer supports zooming.
  final bool zoom;

  /// Whether thumbnails can be generated.
  final bool thumbnails;

  /// Whether thumbnails can be generated for any page, rather than only the
  /// first preview.
  final bool anyPageThumbnail;

  @override
  bool operator ==(Object other) =>
      other is DocumentCapabilities &&
      other.pagination == pagination &&
      other.zoom == zoom &&
      other.thumbnails == thumbnails &&
      other.anyPageThumbnail == anyPageThumbnail &&
      other.text == text;

  @override
  int get hashCode =>
      Object.hash(pagination, zoom, thumbnails, anyPageThumbnail, text);

  @override
  String toString() =>
      'DocumentCapabilities(pagination: $pagination, zoom: $zoom, '
      'thumbnails: $thumbnails, anyPageThumbnail: $anyPageThumbnail, '
      'text: $text)';
}

/// Facts about an opened document.
///
/// ```dart
/// final info = await DocumentRenderer.inspect(DocumentSource.file(path));
/// print('${info.format.name}, ${info.pageCount} pages');
/// ```
@immutable
class DocumentInfo {
  /// Creates document information.
  const DocumentInfo({
    required this.format,
    required this.capabilities,
    this.pageCount,
    this.isEncrypted = false,
  });

  /// The detected format.
  final DocumentFormat format;

  /// The number of pages, or `null` when the format has no fixed pages.
  final int? pageCount;

  /// Whether the document was password protected.
  final bool isEncrypted;

  /// What the renderer supports for this document.
  final DocumentCapabilities capabilities;

  @override
  bool operator ==(Object other) =>
      other is DocumentInfo &&
      other.format == format &&
      other.pageCount == pageCount &&
      other.isEncrypted == isEncrypted &&
      other.capabilities == capabilities;

  @override
  int get hashCode => Object.hash(format, pageCount, isEncrypted, capabilities);

  @override
  String toString() =>
      'DocumentInfo(format: ${format.name}, pageCount: $pageCount, '
      'isEncrypted: $isEncrypted)';
}
