import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../models/document_exception.dart';
import '../models/document_format.dart';
import '../models/document_renderer_config.dart';
import '../models/document_source.dart';
import 'cancellation.dart';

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
/// Files are not read into memory beyond their header. Network sources are
/// downloaded into memory, bounded by [DocumentRendererConfig.maxDocumentBytes].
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
      FileDocumentSource(:final path) => _fileKey(path, await _stat(path)),
      BytesDocumentSource() => _bytesKey(source),
      NetworkDocumentSource() => _networkKey(source),
    };
  }

  Future<LoadedDocument> _loadFile(
    FileDocumentSource source,
    CancellationToken? cancellation,
  ) async {
    final path = source.path;
    final stat = await _stat(path);
    cancellation?.throwIfCancelled();
    if (stat.size > config.maxDocumentBytes) {
      throw _tooLarge(stat.size);
    }
    final header = await _readHeader(path);
    cancellation?.throwIfCancelled();
    return LoadedFile(
      path: path,
      name: path,
      format: DocumentFormat.detect(header: header, name: path),
      cacheKey: _fileKey(path, stat),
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
      format: DocumentFormat.detect(header: _header(bytes), name: source.name),
      cacheKey: _bytesKey(source),
    );
  }

  Future<LoadedDocument> _loadNetwork(
    NetworkDocumentSource source,
    CancellationToken? cancellation,
  ) async {
    final uri = source.uri;
    if (uri.scheme != 'http' && uri.scheme != 'https') {
      throw DocumentException(
        DocumentErrorCode.network,
        'Only http and https URLs are supported, got "${uri.scheme}".',
      );
    }
    final client = HttpClient()..connectionTimeout = config.connectTimeout;
    final cancelSubscription = cancellation?.whenCancelled.asStream().listen(
      (_) => client.close(force: true),
    );
    try {
      final bytes = await _download(client, source).timeout(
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
        format: DocumentFormat.detect(header: _header(bytes), name: uri.path),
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
      client.close(force: true);
    }
  }

  Future<Uint8List> _download(
    HttpClient client,
    NetworkDocumentSource source,
  ) async {
    final request = await client.getUrl(source.uri);
    source.headers.forEach(request.headers.set);
    final response = await request.close();
    if (response.statusCode < HttpStatus.ok ||
        response.statusCode >= HttpStatus.multipleChoices) {
      await response.drain<void>();
      throw DocumentException(
        DocumentErrorCode.network,
        'The server responded with HTTP ${response.statusCode}.',
      );
    }
    final limit = config.maxDocumentBytes;
    if (response.contentLength > limit) {
      await response.drain<void>().catchError((Object _) {});
      throw _tooLarge(response.contentLength);
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response) {
      builder.add(chunk);
      if (builder.length > limit) {
        throw _tooLarge(builder.length);
      }
    }
    return builder.takeBytes();
  }

  DocumentException _tooLarge(int size) => DocumentException(
    DocumentErrorCode.tooLarge,
    'The document is $size bytes; the limit is ${config.maxDocumentBytes}.',
  );
}

Future<FileStat> _stat(String path) async {
  final stat = await FileStat.stat(path);
  if (stat.type != FileSystemEntityType.file) {
    throw const DocumentException(
      DocumentErrorCode.fileNotFound,
      'The file does not exist or is not a regular file.',
    );
  }
  return stat;
}

Future<Uint8List> _readHeader(String path) async {
  RandomAccessFile? file;
  try {
    file = await File(path).open();
    return await file.read(DocumentFormat.headerLength);
  } on FileSystemException catch (error) {
    throw DocumentException(
      DocumentErrorCode.fileNotFound,
      'The file cannot be read.',
      cause: error,
    );
  } finally {
    await file?.close();
  }
}

Uint8List _header(Uint8List bytes) =>
    bytes.length <= DocumentFormat.headerLength
    ? bytes
    : Uint8List.sublistView(bytes, 0, DocumentFormat.headerLength);

String _fileKey(String path, FileStat stat) =>
    'file:$path:${stat.size}:${stat.modified.microsecondsSinceEpoch}';

String _bytesKey(BytesDocumentSource source) => source.id != null
    ? 'id:${source.id}'
    : 'sha256:${sha256.convert(source.bytes)}';

String _networkKey(NetworkDocumentSource source) {
  final headers = source.headers.entries.toList()
    ..sort((a, b) => a.key.compareTo(b.key));
  final digest = sha256.convert(
    utf8.encode(headers.map((e) => '${e.key}:${e.value}').join('\n')),
  );
  return 'url:${source.uri}:$digest';
}
