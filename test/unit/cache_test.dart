import 'dart:io';
import 'dart:typed_data';

import 'package:document_viewer_plus/src/cache/disk_cache.dart';
import 'package:document_viewer_plus/src/cache/memory_cache.dart';
import 'package:document_viewer_plus/src/cache/thumbnail_store.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _bytes(int length, [int fill = 1]) =>
    Uint8List.fromList(List.filled(length, fill));

void main() {
  group('MemoryLruCache', () {
    test('evicts the least recently used entries beyond the budget', () {
      final cache = MemoryLruCache(10)
        ..put('a', _bytes(4))
        ..put('b', _bytes(4));
      expect(cache.get('a'), isNotNull); // a is now most recent
      cache.put('c', _bytes(4));
      expect(cache.get('b'), isNull);
      expect(cache.get('a'), isNotNull);
      expect(cache.get('c'), isNotNull);
      expect(cache.sizeInBytes, 8);
      expect(cache.length, 2);
    });

    test('replacing a key updates the size', () {
      final cache = MemoryLruCache(10)
        ..put('a', _bytes(4))
        ..put('a', _bytes(6));
      expect(cache.sizeInBytes, 6);
    });

    test('skips values larger than the cache', () {
      final cache = MemoryLruCache(3)..put('a', _bytes(4));
      expect(cache.length, 0);
    });

    test('lowering maxBytes evicts and clear empties', () {
      final cache = MemoryLruCache(10)
        ..put('a', _bytes(4))
        ..put('b', _bytes(4));
      cache.maxBytes = 5;
      expect(cache.maxBytes, 5);
      expect(cache.get('a'), isNull);
      expect(cache.get('b'), isNotNull);
      cache.clear();
      expect(cache.length, 0);
      expect(cache.sizeInBytes, 0);
    });
  });

  group('DiskCache', () {
    late Directory dir;

    setUp(() => dir = Directory.systemTemp.createTempSync('dvp_disk_'));
    tearDown(() {
      if (dir.existsSync()) {
        dir.deleteSync(recursive: true);
      }
    });

    test('round-trips values under hashed file names', () async {
      final cache = DiskCache(directory: () async => dir, maxBytes: 100);
      await cache.put('/secret/path.pdf|0', _bytes(5, 7));
      expect(await cache.get('/secret/path.pdf|0'), _bytes(5, 7));
      expect(await cache.get('missing'), isNull);
      final names = dir.listSync().map((e) => e.path).join();
      expect(names, isNot(contains('secret')));
    });

    test('evicts the oldest files beyond the budget', () async {
      final cache = DiskCache(directory: () async => dir, maxBytes: 10);
      await cache.put('a', _bytes(4));
      final aFile = dir.listSync().single as File;
      await aFile.setLastModified(DateTime(2000));
      await cache.put('b', _bytes(4));
      await cache.put('c', _bytes(4));
      expect(await cache.get('a'), isNull);
      expect(await cache.get('b'), isNotNull);
      expect(await cache.get('c'), isNotNull);
    });

    test('skips oversized values and clears', () async {
      final cache = DiskCache(directory: () async => dir, maxBytes: 3);
      await cache.put('big', _bytes(4));
      expect(await cache.get('big'), isNull);
      cache.maxBytes = 100;
      await cache.put('a', _bytes(4));
      await cache.clear();
      expect(await cache.get('a'), isNull);
    });

    test('creates a missing directory', () async {
      final nested = Directory('${dir.path}/x/y');
      final cache = DiskCache(directory: () async => nested, maxBytes: 100);
      await cache.put('a', _bytes(2));
      expect(nested.existsSync(), isTrue);
    });

    test('treats file system failures as misses', () async {
      final file = File('${dir.path}/not_a_dir')..writeAsStringSync('x');
      final cache = DiskCache(
        directory: () async => file.parent.childAsDir(file),
        maxBytes: 100,
      );
      await cache.put('a', _bytes(2));
      expect(await cache.get('a'), isNull);
      await cache.clear();
    });
  });

  test('NoThumbnailStore stores nothing', () async {
    final store = NoThumbnailStore(maxBytes: 10);
    await store.put('k', Uint8List.fromList([1]));
    expect(await store.get('k'), isNull);
    await store.clear();
    store.maxBytes = 20;
    expect(store.maxBytes, 20);
  });
}

extension on Directory {
  /// A directory path that is actually a file, so every operation fails.
  Directory childAsDir(File file) => Directory(file.path);
}
