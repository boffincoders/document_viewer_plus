import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../models/document_exception.dart';
import '../models/document_format.dart';
import '../models/document_renderer_config.dart';
import '../models/document_source.dart';
import '../platform/download.dart';
import '../platform/platform.dart';
import 'cancellation.dart';
import 'office/office_format.dart';

/// A document whose content is reachable locally and whose format is known.
sealed class LoadedDocument {
  const LoadedDocument({
    required this.format,
    required this.cacheKey,
    this.name,
  });

  /// The detected format.
  final DocumentFormat format;

  /// A stable key that changes when the content changes.
  final String cacheKey;

  /// A label for the document (file name or URL path).
  final String? name;
}

/// A document read directly from a local file by the renderer.
final class LoadedFile extends LoadedDocument {
  /// Creates a loaded file.
  const LoadedFile({
    required this.path,
    required super.format,
    required super.cacheKey,
    super.name,
  });

  /// The file system path.
  final String path;
}

/// A document held in memory.
final class LoadedBytes extends LoadedDocument {
  /// Creates loaded bytes.
  const LoadedBytes({
    required this.bytes,
    required super.format,
    required super.cacheKey,
    super.name,
  });

  /// The content.
  final Uint8List bytes;
}

/// Resolves a [DocumentSource] to a [LoadedDocument].
///
/// PDF files are not read beyond their header. ZIP and OLE files are read
/// in full, still bounded by [DocumentRendererConfig.maxDocumentBytes], so a
/// mislabelled presentation, workbook or Word document is recognised from
/// its contents. Network sources are downloaded into memory with the same
/// bound.
class SourceLoader {
  /// Creates a loader with the given limits.
  SourceLoader(this.config);

  /// The active limits.
  DocumentRendererConfig config;

  /// Loads [source]. Throws [DocumentException] on failure.
  Future<LoadedDocument> load(
    DocumentSource source, {
    CancellationToken? cancellation,
  }) {
    return switch (source) {
      FileDocumentSource(:final path) when _isBlobUrl(path) => _loadNetwork(
        NetworkDocumentSource(Uri.parse(path)),
        cancellation,
      ),
      FileDocumentSource() => _loadFile(source, cancellation),
      BytesDocumentSource() => Future.sync(() => _loadBytes(source)),
      NetworkDocumentSource() => _loadNetwork(source, cancellation),
    };
  }

  /// Computes the cache key of [source] without loading its full content.
  ///
  /// Used to answer thumbnail requests from the cache before any I/O-heavy
  /// work; file keys include size and modification time, so edited files are
  /// re-rendered.
  Future<String> cacheKeyOf(DocumentSource source) async {
    return switch (source) {
      FileDocumentSource(:final path) when _isBlobUrl(path) => _networkKey(
        NetworkDocumentSource(Uri.parse(path)),
      ),
      FileDocumentSource(:final path) => (await statFile(path)).cacheKey,
      BytesDocumentSource() => _bytesKey(source),
      NetworkDocumentSource() => _networkKey(source),
    };
  }

  Future<LoadedDocument> _loadFile(
    FileDocumentSource source,
    CancellationToken? cancellation,
  ) async {
    final path = source.path;
    final stat = await statFile(path);
    cancellation?.throwIfCancelled();
    if (stat.size > config.maxDocumentBytes) {
      throw _tooLarge(stat.size);
    }
    final header = await readFileHeader(path, DocumentFormat.headerLength);
    cancellation?.throwIfCancelled();
    final format = _needsPackageRead(header)
        ? _detectInMemory(await readFileBytes(path), path)
        : DocumentFormat.detect(header: header, name: path);
    cancellation?.throwIfCancelled();
    return LoadedFile(
      path: path,
      name: path,
      format: format,
      cacheKey: stat.cacheKey,
    );
  }

  LoadedDocument _loadBytes(BytesDocumentSource source) {
    final bytes = source.bytes;
    if (bytes.isEmpty) {
      throw const DocumentException(
        DocumentErrorCode.invalidFile,
        'The document is empty.',
      );
    }
    if (bytes.length > config.maxDocumentBytes) {
      throw _tooLarge(bytes.length);
    }
    return LoadedBytes(
      bytes: bytes,
      name: source.name,
      format: _detectInMemory(bytes, source.name),
      cacheKey: _bytesKey(source),
    );
  }

  Future<LoadedDocument> _loadNetwork(
    NetworkDocumentSource source,
    CancellationToken? cancellation,
  ) async {
    final uri = source.uri;
    if (uri.scheme != 'http' &&
        uri.scheme != 'https' &&
        !_isBlobUrl(uri.toString())) {
      throw DocumentException(
        DocumentErrorCode.network,
        'Only http and https URLs (and blob: URLs on the web) are supported, '
        'got "${uri.scheme}".',
      );
    }
    final stop = Completer<void>();
    final cancelSubscription = cancellation?.whenCancelled.asStream().listen(
      (_) => _complete(stop),
    );
    try {
      final bytes =
          await downloadBytes(
            uri,
            source.headers,
            DownloadLimits(
              maxBytes: config.maxDocumentBytes,
              connectTimeout: config.connectTimeout,
              stop: stop.future,
              tooLarge: _tooLarge,
            ),
          ).timeout(
            config.downloadTimeout,
            onTimeout: () => throw const DocumentException(
              DocumentErrorCode.network,
              'The download timed out.',
            ),
          );
      cancellation?.throwIfCancelled();
      if (bytes.isEmpty) {
        throw const DocumentException(
          DocumentErrorCode.invalidFile,
          'The server returned an empty document.',
        );
      }
      return LoadedBytes(
        bytes: bytes,
        name: uri.path,
        format: _detectInMemory(bytes, uri.path),
        cacheKey: _networkKey(source),
      );
    } on DocumentException {
      cancellation?.throwIfCancelled();
      rethrow;
    } on Object catch (error) {
      cancellation?.throwIfCancelled();
      throw DocumentException(
        DocumentErrorCode.network,
        'The download failed.',
        cause: error,
      );
    } finally {
      await cancelSubscription?.cancel();
      _complete(stop);
    }
  }

  static void _complete(Completer<void> stop) {
    if (!stop.isCompleted) {
      stop.complete();
    }
  }

  DocumentException _tooLarge(int size) => DocumentException(
    DocumentErrorCode.tooLarge,
    'The document is $size bytes; the limit is ${config.maxDocumentBytes}.',
  );
}

/// Detects the format of a document held in memory.
///
/// The ZIP central directory or the OLE streams win over [name]. When those
/// do not name a single format, [DocumentFormat.detect] uses the header and
/// the extension. A short or damaged ZIP named `Letter.DOCX` therefore stays
/// a DOCX.
DocumentFormat _detectInMemory(Uint8List bytes, String? name) {
  final office = identifyOffice(bytes);
  if (office != null) {
    return office;
  }
  return DocumentFormat.detect(header: _header(bytes), name: name);
}

bool _needsPackageRead(Uint8List header) =>
    _startsWith(header, const [0x50, 0x4B, 0x03, 0x04]) ||
    _startsWith(header, const [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]);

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

Uint8List _header(Uint8List bytes) =>
    bytes.length <= DocumentFormat.headerLength
    ? bytes
    : Uint8List.sublistView(bytes, 0, DocumentFormat.headerLength);

String _bytesKey(BytesDocumentSource source) => source.id != null
    ? 'id:${source.id}'
    : 'sha256:${sha256.convert(source.bytes)}';

/// Whether [path] is a `blob:` URL this platform can read. On the web, a
/// picked file's path is one, so it is fetched instead of read from disk.
bool _isBlobUrl(String path) => supportsBlobUrls && path.startsWith('blob:');

String _networkKey(NetworkDocumentSource source) {
  final headers = source.headers.entries.toList()
    ..sort((a, b) => a.key.compareTo(b.key));
  final digest = sha256.convert(
    utf8.encode(headers.map((e) => '${e.key}:${e.value}').join('\n')),
  );
  return 'url:${source.uri}:$digest';
}
