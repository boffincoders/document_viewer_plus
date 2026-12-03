import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'thumbnail_store.dart';

/// A size-bounded cache of byte arrays in a private directory.
///
/// File names are SHA-256 hashes of the keys, so paths and URLs never appear
/// on disk. When the total size exceeds [maxBytes], the least recently used
/// files (by modification time, refreshed on read) are deleted.
class DiskCache implements ThumbnailStore {
  /// Creates a cache in the directory returned by [directory].
  DiskCache({
    required Future<Directory> Function() directory,
    required this.maxBytes,
  }) : _directoryProvider = directory;

  final Future<Directory> Function() _directoryProvider;
  Future<Directory>? _directory;

  @override
  int maxBytes;

  static const String _extension = '.png';

  Future<Directory> _dir() => _directory ??= () async {
    final dir = await _directoryProvider();
    await dir.create(recursive: true);
    return dir;
  }();

  File _fileFor(Directory dir, String key) => File(
    '${dir.path}${Platform.pathSeparator}'
    '${sha256.convert(utf8.encode(key))}$_extension',
  );

  /// Returns the cached value for [key], or `null`. Failures read as misses.
  @override
  Future<Uint8List?> get(String key) async {
    try {
      final file = _fileFor(await _dir(), key);
      if (!file.existsSync()) {
        return null;
      }
      final bytes = await file.readAsBytes();
      await file.setLastModified(DateTime.now());
      return bytes;
    } on FileSystemException {
      return null;
    }
  }

  /// Stores [value] under [key] and evicts old entries. Failures are ignored:
  /// the cache is an optimisation, never a requirement.
  @override
  Future<void> put(String key, Uint8List value) async {
    if (value.length > maxBytes) {
      return;
    }
    try {
      final dir = await _dir();
      final file = _fileFor(dir, key);
      // Write to a temporary name first so readers never see partial files.
      final temp = File('${file.path}.tmp');
      await temp.writeAsBytes(value, flush: true);
      await temp.rename(file.path);
      await _evict(dir);
    } on FileSystemException {
      return;
    }
  }

  /// Deletes every cached file.
  @override
  Future<void> clear() async {
    try {
      final dir = await _dir();
      await for (final entity in dir.list()) {
        if (entity is File) {
          await entity.delete();
        }
      }
    } on FileSystemException {
      return;
    }
  }

  Future<void> _evict(Directory dir) async {
    final files = <(File, FileStat)>[];
    var total = 0;
    await for (final entity in dir.list()) {
      if (entity is File && entity.path.endsWith(_extension)) {
        final stat = await entity.stat();
        files.add((entity, stat));
        total += stat.size;
      }
    }
    if (total <= maxBytes) {
      return;
    }
    files.sort((a, b) => a.$2.modified.compareTo(b.$2.modified));
    for (final (file, stat) in files) {
      if (total <= maxBytes) {
        break;
      }
      try {
        await file.delete();
        total -= stat.size;
      } on FileSystemException {
        continue;
      }
    }
  }
}
