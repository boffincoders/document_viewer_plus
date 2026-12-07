import 'package:flutter/foundation.dart';

/// Where a document comes from: a local file, bytes in memory or a URL.
///
/// ```dart
/// const local = DocumentSource.file('/documents/report.pdf');
/// final memory = DocumentSource.bytes(pdfBytes, name: 'report.pdf');
/// final remote = DocumentSource.network(
///   Uri.parse('https://example.com/report.pdf'),
/// );
/// ```
///
/// File and byte sources work offline. Network sources need connectivity and
/// are downloaded into memory, up to `DocumentLoadOptions.maxBytes`.
@immutable
sealed class DocumentSource {
  const DocumentSource._();

  /// A document stored in a local file at [path].
  ///
  /// The web has no local files. There, [path] may be a `blob:` URL, such
  /// as the `XFile.path` of a file picked with `file_selector` or
  /// `image_picker`; it is read like [DocumentSource.network]. Other paths
  /// fail with [DocumentErrorCode.fileNotFound].
  const factory DocumentSource.file(String path) = FileDocumentSource;

  /// A document already in memory.
  ///
  /// [name] is an optional file name used to detect the format when the
  /// content is not recognised and to label the document. [id] is an
  /// optional stable identifier for caching; without it, thumbnails are
  /// cached by a hash of [bytes].
  const factory DocumentSource.bytes(
    Uint8List bytes, {
    String? name,
    String? id,
  }) = BytesDocumentSource;

  /// A document downloaded from [uri] with optional HTTP [headers].
  ///
  /// `http` and `https` URLs are accepted, and on the web also `blob:` URLs
  /// (for example a picked file's `XFile.path`).
  const factory DocumentSource.network(Uri uri, {Map<String, String> headers}) =
      NetworkDocumentSource;

  /// A name for the document (file name or URL), used for format detection
  /// and labels. Never contains document contents.
  String? get name;
}

/// A [DocumentSource] that reads a local file.
final class FileDocumentSource extends DocumentSource {
  /// Creates a source for the file at [path].
  const FileDocumentSource(this.path) : super._();

  /// The file system path.
  final String path;

  @override
  String get name => path;

  @override
  bool operator ==(Object other) =>
      other is FileDocumentSource && other.path == path;

  @override
  int get hashCode => path.hashCode;

  @override
  String toString() => 'DocumentSource.file($path)';
}

/// A [DocumentSource] backed by bytes in memory.
final class BytesDocumentSource extends DocumentSource {
  /// Creates a source for [bytes].
  const BytesDocumentSource(this.bytes, {this.name, this.id}) : super._();

  /// The document content.
  final Uint8List bytes;

  @override
  final String? name;

  /// An optional stable identifier used as the cache key.
  final String? id;

  @override
  bool operator ==(Object other) =>
      other is BytesDocumentSource &&
      identical(other.bytes, bytes) &&
      other.name == name &&
      other.id == id;

  @override
  int get hashCode => Object.hash(identityHashCode(bytes), name, id);

  @override
  String toString() =>
      'DocumentSource.bytes(${bytes.length} bytes, name: $name, id: $id)';
}

/// A [DocumentSource] downloaded over HTTP(S).
final class NetworkDocumentSource extends DocumentSource {
  /// Creates a source for [uri].
  const NetworkDocumentSource(this.uri, {this.headers = const {}}) : super._();

  /// The document URL.
  final Uri uri;

  /// Extra request headers, for example an `Authorization` header.
  ///
  /// Header values are never logged. They are part of the cache key only as
  /// a one-way hash, so different credentials never share cached thumbnails.
  final Map<String, String> headers;

  @override
  String get name => uri.path;

  @override
  bool operator ==(Object other) =>
      other is NetworkDocumentSource &&
      other.uri == uri &&
      mapEquals(other.headers, headers);

  @override
  int get hashCode =>
      Object.hash(uri, Object.hashAllUnordered(headers.entries.map(_entry)));

  @override
  // Query strings can carry tokens, so they are left out.
  String toString() =>
      'DocumentSource.network(${uri.scheme}://${uri.host}${uri.path})';
}

Object _entry(MapEntry<String, String> entry) =>
    Object.hash(entry.key, entry.value);
