import 'dart:typed_data';

/// Persistent storage for rendered thumbnails, keyed by request.
///
/// On Android, iOS and macOS this is a file cache in the app's cache
/// directory; on the web there is no persistent store and only the memory
/// cache is used.
abstract interface class ThumbnailStore {
  /// The size limit in bytes.
  abstract int maxBytes;

  /// Returns the stored value for [key], or `null`. Failures read as misses.
  Future<Uint8List?> get(String key);

  /// Stores [value] under [key]. Failures are ignored.
  Future<void> put(String key, Uint8List value);

  /// Deletes every stored value.
  Future<void> clear();
}

/// A [ThumbnailStore] that stores nothing, for platforms without a file
/// system.
class NoThumbnailStore implements ThumbnailStore {
  /// Creates an empty store.
  NoThumbnailStore({this.maxBytes = 0});

  @override
  int maxBytes;

  @override
  Future<Uint8List?> get(String key) async => null;

  @override
  Future<void> put(String key, Uint8List value) async {}

  @override
  Future<void> clear() async {}
}
