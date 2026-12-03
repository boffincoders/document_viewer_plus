import 'dart:collection';
import 'dart:typed_data';

/// A least-recently-used cache of byte arrays bounded by their total size.
class MemoryLruCache {
  /// Creates a cache that holds at most [maxBytes] bytes.
  MemoryLruCache(this._maxBytes);

  int _maxBytes;
  int _size = 0;

  // LinkedHashMap keeps insertion order; re-inserting on access makes the
  // first entry the least recently used one.
  final LinkedHashMap<String, Uint8List> _entries =
      LinkedHashMap<String, Uint8List>();

  /// The total size of the cached values in bytes.
  int get sizeInBytes => _size;

  /// The number of cached values.
  int get length => _entries.length;

  /// The size limit in bytes. Lowering it evicts entries immediately.
  int get maxBytes => _maxBytes;
  set maxBytes(int value) {
    _maxBytes = value;
    _evict();
  }

  /// Returns the value for [key] and marks it as recently used.
  Uint8List? get(String key) {
    final value = _entries.remove(key);
    if (value != null) {
      _entries[key] = value;
    }
    return value;
  }

  /// Stores [value] under [key]. Values larger than the whole cache are not
  /// stored.
  void put(String key, Uint8List value) {
    final previous = _entries.remove(key);
    if (previous != null) {
      _size -= previous.length;
    }
    if (value.length > _maxBytes) {
      return;
    }
    _entries[key] = value;
    _size += value.length;
    _evict();
  }

  /// Removes every entry.
  void clear() {
    _entries.clear();
    _size = 0;
  }

  void _evict() {
    while (_size > _maxBytes && _entries.isNotEmpty) {
      final oldest = _entries.keys.first;
      _size -= _entries.remove(oldest)!.length;
    }
  }
}
