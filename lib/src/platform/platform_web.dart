import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:flutter/painting.dart' show Color, Rect;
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

/// Whether [createDocxSurface] works on this platform.
bool get hasDocxSurface => true;

/// A page that runs the DOCX viewer; [visible] says whether it will be shown.
DocxSurface createDocxSurface({
  required Color background,
  required bool visible,
}) => IframeDocxSurface(background: background, visible: visible);

/// Whether [shareDocumentBytes] only saves a copy; browsers can share.
bool get sharingSavesCopy => false;

/// Shares [bytes] as a file named [name] of type [mimeType]. Returns null: it
/// reports no saved copy.
///
/// A browser that can share a file opens its share sheet. Any other outcome,
/// including a browser without that sheet, downloads the file. Dismissing the
/// sheet completes normally. [origin] anchors the sheet on iPad; the browser
/// sheet has no anchor, so this parameter is unused. Contents are not logged.
Future<String?> shareDocumentBytes({
  required Uint8List bytes,
  required String name,
  required String mimeType,
  Rect? origin,
}) async {
  if (!await _browserShare(bytes, name, mimeType)) {
    _downloadSharedFile(bytes, name);
  }
  return null;
}

/// True when the share sheet accepted the file or the user dismissed it.
Future<bool> _browserShare(
  Uint8List bytes,
  String name,
  String mimeType,
) async {
  final navigator = web.window.navigator;
  final data = web.ShareData(
    files: <web.File>[_sharedFile(bytes, name, mimeType)].toJS,
    title: name,
  );
  try {
    if (!navigator.canShare(data)) {
      return false;
    }
  } on Object {
    return false;
  }
  try {
    await navigator.share(data).toDart;
    return true;
  } on Object catch (error) {
    return _shareWasDismissed(error);
  }
}

web.File _sharedFile(Uint8List bytes, String name, String mimeType) {
  return web.File(
    <JSAny>[bytes.toJS].toJS,
    name,
    web.FilePropertyBag(type: mimeType),
  );
}

/// A dismissed share sheet is not a failure. Other errors fall back to a
/// download.
bool _shareWasDismissed(Object error) {
  try {
    final js = JSObject.fromInteropObject(error);
    if (!js.isA<web.DOMException>()) {
      return false;
    }
    return js.getProperty<JSString>('name'.toJS).toDart == 'AbortError';
  } on Object {
    return false;
  }
}

/// Downloads [bytes] under [name] through a blob URL, which, unlike a data
/// URL, handles large documents.
void _downloadSharedFile(Uint8List bytes, String name) {
  final body = web.document.body;
  if (body == null) {
    throw StateError('The page has no document body.');
  }
  final blob = web.Blob(<JSAny>[bytes.toJS].toJS);
  final url = web.URL.createObjectURL(blob);
  final anchor = web.HTMLAnchorElement()
    ..href = url
    ..style.display = 'none'
    ..download = name;
  body.append(anchor);
  try {
    anchor.click();
  } finally {
    anchor.remove();
    // Some browsers read the blob after click() returns, so the URL is
    // released later rather than at once.
    Timer(_blobUrlLifetime, () => web.URL.revokeObjectURL(url));
  }
}

/// How long a download's blob URL stays valid after the click.
const Duration _blobUrlLifetime = Duration(minutes: 1);

/// Runs [work] once the browser has had a chance to draw.
///
/// Browsers have no isolates, so [work] still holds up the page while it
/// runs. The pause first lets a loading indicator appear.
Future<T> runInBackground<T>(FutureOr<T> Function() work) =>
    Future.delayed(_frame, work);

/// How long one frame takes on a 60 Hz screen.
const Duration _frame = Duration(milliseconds: 16);
