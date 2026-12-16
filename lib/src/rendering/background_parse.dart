import 'dart:async';
import 'dart:typed_data';

import '../platform/platform.dart';
import 'source_loader.dart';

/// Runs [parse] on the contents of [document] away from the main thread, so
/// a large file does not freeze the app while it opens.
///
/// A file is read there too, which saves copying it. [parse] must be a
/// top-level or static function, and its result plain data: both cross to
/// another isolate. Browsers have no isolates; see [runInBackground].
Future<T> parseInBackground<T>(
  LoadedDocument document,
  T Function(Uint8List bytes) parse,
) => switch (document) {
  LoadedBytes(:final bytes) => _parseBytes(bytes, parse),
  LoadedFile(:final path) => _parseFile(path, parse),
};

// The closures live in functions of their own so that they carry only what
// they use to the other isolate.
Future<T> _parseBytes<T>(Uint8List bytes, T Function(Uint8List) parse) =>
    runInBackground(() => parse(bytes));

Future<T> _parseFile<T>(String path, T Function(Uint8List) parse) =>
    runInBackground(() async => parse(await readFileBytes(path)));
