import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/painting.dart' show Color, Rect;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../cache/disk_cache.dart';
import '../cache/thumbnail_store.dart';
import '../models/document_exception.dart';
import 'docx_surface.dart';
import 'docx_surface_webview.dart';
import 'download.dart';

/// The name of the thumbnail folder inside the app's cache directory.
const String thumbnailCacheFolder = 'document_viewer_plus_thumbnails';

/// Whether local file paths can be read on this platform.
const bool supportsLocalFiles = true;

/// Whether `blob:` URLs can be read; they exist only in a browser.
const bool supportsBlobUrls = false;

/// The size of the regular file at [path] and a cache key that changes when
/// the file changes (path, size and modification time).
Future<({int size, String cacheKey})> statFile(String path) async {
  final stat = await FileStat.stat(path);
  if (stat.type != FileSystemEntityType.file) {
    throw const DocumentException(
      DocumentErrorCode.fileNotFound,
      'The file does not exist or is not a regular file.',
    );
  }
  return (
    size: stat.size,
    cacheKey: 'file:$path:${stat.size}:${stat.modified.microsecondsSinceEpoch}',
  );
}

/// The first [length] bytes of the file at [path].
Future<Uint8List> readFileHeader(String path, int length) async {
  RandomAccessFile? file;
  try {
    file = await File(path).open();
    return await file.read(length);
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

/// Downloads [uri] with [headers] into memory within [limits].
Future<Uint8List> downloadBytes(
  Uri uri,
  Map<String, String> headers,
  DownloadLimits limits,
) async {
  final client = HttpClient()..connectionTimeout = limits.connectTimeout;
  unawaited(limits.stop.then((_) => client.close(force: true)));
  try {
    final request = await client.getUrl(uri);
    headers.forEach(request.headers.set);
    final response = await request.close();
    try {
      checkHttpStatus(response.statusCode);
      if (response.contentLength > limits.maxBytes) {
        throw limits.tooLarge(response.contentLength);
      }
    } on DocumentException {
      await response.drain<void>().catchError((Object _) {});
      rethrow;
    }
    final builder = LimitedBytesBuilder(limits);
    await for (final chunk in response) {
      builder.add(chunk);
    }
    return builder.takeBytes();
  } finally {
    client.close(force: true);
  }
}

/// Whether [error] is a file system failure.
bool isFileSystemError(Object error) => error is FileSystemException;

/// The default persistent thumbnail store: files in the app's cache
/// directory.
ThumbnailStore defaultThumbnailStore(int maxBytes) => DiskCache(
  directory: () async {
    final base = await getApplicationCacheDirectory();
    return Directory(
      '${base.path}${Platform.pathSeparator}$thumbnailCacheFolder',
    );
  },
  maxBytes: maxBytes,
);

/// All bytes of the file at [path].
Future<Uint8List> readFileBytes(String path) async {
  try {
    return await File(path).readAsBytes();
  } on FileSystemException catch (error) {
    throw DocumentException(
      DocumentErrorCode.fileNotFound,
      'The file cannot be read.',
      cause: error,
    );
  }
}

/// Whether [createDocxSurface] works on this platform.
bool get hasDocxSurface => hasWebView;

/// A page that runs the DOCX viewer; [visible] says whether it will be shown.
DocxSurface createDocxSurface({
  required Color background,
  required bool visible,
}) => WebViewDocxSurface(background: background, visible: visible);

/// Whether [shareDocumentBytes] saves a copy, as Linux has no share sheet.
bool get sharingSavesCopy => defaultTargetPlatform == TargetPlatform.linux;

/// Shares [bytes] as a file named [name] of type [mimeType].
///
/// Returns null, or the folder and name of the copy, such as
/// `Downloads/Report.pdf`, where [sharingSavesCopy].
///
/// [origin] is the rectangle the iPad share sheet points at. Contents are
/// not logged. A closed sheet and a plugin failure both complete this future
/// the way `share_plus` does: a closed sheet succeeds, a plugin failure throws.
Future<String?> shareDocumentBytes({
  required Uint8List bytes,
  required String name,
  required String mimeType,
  Rect? origin,
}) async {
  if (sharingSavesCopy) {
    final folder =
        await getDownloadsDirectory() ??
        await getApplicationDocumentsDirectory();
    final copy = await saveDocumentCopy(bytes, name, folder);
    return '${folder.uri.pathSegments.lastWhere((part) => part.isNotEmpty)}/$copy';
  }
  await SharePlus.instance.share(
    ShareParams(
      files: [XFile.fromData(bytes, name: name, mimeType: mimeType)],
      fileNameOverrides: [name],
      title: name,
      sharePositionOrigin: origin,
    ),
  );
  return null;
}

/// Writes [bytes] to a new file in [folder] and returns its name: [name], or
/// with a number such as `Report (1).pdf` when that is taken.
Future<String> saveDocumentCopy(
  Uint8List bytes,
  String name,
  Directory folder,
) async {
  await folder.create(recursive: true);
  final dot = name.lastIndexOf('.');
  final stem = dot > 0 ? name.substring(0, dot) : name;
  final extension = dot > 0 ? name.substring(dot) : '';
  for (var copy = 0; ; copy++) {
    final free = copy == 0 ? name : '$stem ($copy)$extension';
    final file = File('${folder.path}${Platform.pathSeparator}$free');
    if (await FileSystemEntity.type(file.path) !=
        FileSystemEntityType.notFound) {
      continue;
    }
    await file.writeAsBytes(bytes, flush: true);
    return free;
  }
}

/// Runs [work] in another isolate and returns its result.
///
/// [work], the result and any error must be plain data, as they cross from
/// one isolate to the other.
Future<T> runInBackground<T>(FutureOr<T> Function() work) => Isolate.run(work);
