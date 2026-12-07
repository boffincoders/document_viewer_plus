import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:flutter/painting.dart' show Color;
import 'package:web/web.dart' as web;

import '../cache/thumbnail_store.dart';
import '../models/document_exception.dart';
import 'docx_surface.dart';
import 'docx_surface_web.dart';
import 'download.dart';

/// Whether local file paths can be read on this platform.
const bool supportsLocalFiles = false;

/// Whether `blob:` URLs can be read. A web file picker's path (such as
/// `XFile.path`) is one, and the browser can fetch it.
const bool supportsBlobUrls = true;

const DocumentException _noFiles = DocumentException(
  DocumentErrorCode.fileNotFound,
  'Local file paths are not available on the web; use '
  'DocumentSource.bytes, DocumentSource.network or a blob: URL.',
);

/// Local files cannot be read on the web.
Future<({int size, String cacheKey})> statFile(String path) async =>
    throw _noFiles;

/// Local files cannot be read on the web.
Future<Uint8List> readFileHeader(String path, int length) async =>
    throw _noFiles;

/// Local files are not available on the web.
Future<Uint8List> readFileBytes(String path) async => throw _noFiles;

/// Downloads [uri] with [headers] into memory within [limits], using the
/// browser's fetch API. The server must allow the page's origin (CORS).
Future<Uint8List> downloadBytes(
  Uri uri,
  Map<String, String> headers,
  DownloadLimits limits,
) async {
  final abort = web.AbortController();
  unawaited(limits.stop.then((_) => abort.abort()));
  final requestHeaders = web.Headers();
  // A closure: tear-offs of JS interop members do not compile.
  // ignore: unnecessary_lambdas
  headers.forEach((name, value) => requestHeaders.append(name, value));
  final response = await web.window
      .fetch(
        uri.toString().toJS,
        web.RequestInit(
          method: 'GET',
          headers: requestHeaders,
          signal: abort.signal,
        ),
      )
      .toDart;
  checkHttpStatus(response.status);
  final length = int.tryParse(response.headers.get('content-length') ?? '');
  if (length != null && length > limits.maxBytes) {
    abort.abort();
    throw limits.tooLarge(length);
  }
  final body = response.body;
  if (body == null) {
    return Uint8List(0);
  }
  final reader = body.getReader() as web.ReadableStreamDefaultReader;
  final builder = LimitedBytesBuilder(limits);
  try {
    while (true) {
      final result = await reader.read().toDart;
      if (result.done) {
        break;
      }
      builder.add((result.value! as JSUint8Array).toDart);
    }
  } on DocumentException {
    abort.abort();
    rethrow;
  }
  return builder.takeBytes();
}

/// There are no file system errors on the web.
bool isFileSystemError(Object error) => false;

/// The web has no persistent thumbnail store; the memory cache is used.
ThumbnailStore defaultThumbnailStore(int maxBytes) =>
    NoThumbnailStore(maxBytes: maxBytes);

/// A page that runs the DOCX viewer; [visible] says whether it will be shown.
DocxSurface createDocxSurface({
  required Color background,
  required bool visible,
}) => IframeDocxSurface(background: background, visible: visible);
