import 'dart:typed_data';

import '../../models/document_exception.dart';

/// The OLE compound-file header signature.
const List<int> oleSignature = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1];

const int _endOfChain = 0xFFFFFFFE;
const int _freeSector = 0xFFFFFFFF;
const int _maxDirectoryEntries = 10000;
const int _directoryEntryBytes = 128;
const int _headerDifatEntries = 109;

/// An OLE compound file (the container used by Word 97-2003 documents).
///
/// Streams are read into memory. A sector chain that loops, or a stream
/// that runs past the file, is rejected as a damaged file.
class CompoundFile {
  /// Opens [bytes]. Throws [DocumentException] when the container is damaged.
  factory CompoundFile(Uint8List bytes) {
    if (bytes.length < 512 || !_startsWith(bytes)) {
      throw _invalid;
    }
    final data = ByteData.sublistView(bytes);
    final sectorShift = data.getUint16(0x1E, Endian.little);
    final miniShift = data.getUint16(0x20, Endian.little);
    if ((sectorShift != 9 && sectorShift != 12) || miniShift > 16) {
      throw _invalid;
    }
    final sectorSize = 1 << sectorShift;
    final miniSize = 1 << miniShift;
    final fatCount = data.getUint32(0x2C, Endian.little);
    final firstDirectory = data.getUint32(0x30, Endian.little);
    final miniCutoff = data.getUint32(0x38, Endian.little);
    final firstMiniFat = data.getUint32(0x3C, Endian.little);
    final miniFatCount = data.getUint32(0x40, Endian.little);
    final firstDifat = data.getUint32(0x44, Endian.little);
    final difatCount = data.getUint32(0x48, Endian.little);
    final fat = _readFat(
      bytes,
      data,
      sectorSize: sectorSize,
      fatCount: fatCount,
      firstDifat: firstDifat,
      difatCount: difatCount,
    );
    final directory = _readChain(
      bytes,
      fat,
      firstDirectory,
      sectorSize,
      maxBytes: sectorSize * _maxDirectoryEntries,
    );
    final entries = _entries(directory);
    final streams = <String, _StreamLocation>{};
    _StreamLocation? root;
    final own = _ownStreams(entries);
    for (final entry in own.isEmpty ? entries : own) {
      if (entry.type == _streamType && entry.name.isNotEmpty) {
        streams[entry.name] = entry.location;
      }
    }
    for (final entry in entries) {
      if (entry.type == _rootType) {
        root = entry.location;
      }
    }
    Uint8List miniBytes = Uint8List(0);
    List<int> miniFat = const [];
    if (root != null && root.size > 0 && root.start != _endOfChain) {
      miniBytes = _readChain(
        bytes,
        fat,
        root.start,
        sectorSize,
        maxBytes: root.size,
        exactSize: root.size,
      );
      if (miniFatCount > 0 && firstMiniFat != _endOfChain) {
        final tableBytes = miniFatCount * sectorSize;
        final table = _readChain(
          bytes,
          fat,
          firstMiniFat,
          sectorSize,
          maxBytes: tableBytes,
          exactSize: tableBytes,
        );
        miniFat = _fatEntries(table);
      }
    }
    return CompoundFile._(
      streams: streams,
      miniBytes: miniBytes,
      miniFat: miniFat,
      miniSize: miniSize,
      miniCutoff: miniCutoff,
      fat: fat,
      sectorSize: sectorSize,
      bytes: bytes,
    );
  }

  CompoundFile._({
    required this._streams,
    required this._miniBytes,
    required this._miniFat,
    required this._miniSize,
    required this._miniCutoff,
    required this._fat,
    required this._sectorSize,
    required this._bytes,
  });

  final Map<String, _StreamLocation> _streams;
  final Uint8List _miniBytes;
  final List<int> _miniFat;
  final int _miniSize;
  final int _miniCutoff;
  final List<int> _fat;
  final int _sectorSize;
  final Uint8List _bytes;

  /// The stream names stored in the directory.
  Iterable<String> get names => _streams.keys;

  /// Whether a stream named [name] exists. The comparison ignores case.
  bool hasStream(String name) => _location(name) != null;

  /// The bytes of the stream named [name], or `null` when it is absent.
  Uint8List? stream(String name) {
    final location = _location(name);
    if (location == null) {
      return null;
    }
    if (location.size == 0) {
      return Uint8List(0);
    }
    if (location.size < _miniCutoff) {
      return _readMini(location);
    }
    return _readChain(
      _bytes,
      _fat,
      location.start,
      _sectorSize,
      maxBytes: location.size,
      exactSize: location.size,
    );
  }

  _StreamLocation? _location(String name) {
    final direct = _streams[name];
    if (direct != null) {
      return direct;
    }
    final lower = name.toLowerCase();
    for (final entry in _streams.entries) {
      if (entry.key.toLowerCase() == lower) {
        return entry.value;
      }
    }
    return null;
  }

  Uint8List _readMini(_StreamLocation location) {
    if (_miniFat.isEmpty) {
      throw _invalid;
    }
    final out = BytesBuilder(copy: false);
    var sector = location.start;
    final seen = <int>{};
    var remaining = location.size;
    while (remaining > 0) {
      if (sector < 0 || sector >= _miniFat.length || !seen.add(sector)) {
        throw _invalid;
      }
      final offset = sector * _miniSize;
      if (offset >= _miniBytes.length) {
        throw _invalid;
      }
      final available = _miniBytes.length - offset;
      final take = remaining < _miniSize ? remaining : _miniSize;
      final count = take < available ? take : available;
      out.add(Uint8List.sublistView(_miniBytes, offset, offset + count));
      remaining -= count;
      if (remaining == 0) {
        break;
      }
      if (count < take) {
        throw _invalid;
      }
      sector = _miniFat[sector];
      if (_isSpecial(sector)) {
        throw _invalid;
      }
    }
    return out.toBytes();
  }
}

final class _StreamLocation {
  const _StreamLocation(this.start, this.size);

  final int start;
  final int size;
}

final class _DirectoryEntry {
  const _DirectoryEntry(
    this.name,
    this.type,
    this.location, {
    required this.left,
    required this.right,
    required this.child,
  });

  final String name;
  final int type;
  final _StreamLocation location;

  /// The entries before and after this one in its folder, and the first one
  /// inside it, by position in the directory.
  final int left;
  final int right;
  final int child;
}

/// The kinds of directory entries: none, a stream and the root.
const int _noType = 0;
const int _streamType = 2;
const int _rootType = 5;

/// The streams of the document itself, without those of documents embedded
/// in it, which may have the same names. Empty when the folders of the
/// directory are not linked.
List<_DirectoryEntry> _ownStreams(List<_DirectoryEntry> entries) {
  final root = entries.where((entry) => entry.type == _rootType).firstOrNull;
  final found = <_DirectoryEntry>[];
  final seen = <int>{};
  final open = [?root?.child];
  while (open.isNotEmpty) {
    final at = open.removeLast();
    if (at < entries.length && seen.add(at)) {
      final entry = entries[at];
      open.addAll([entry.left, entry.right]);
      if (entry.type == _streamType) {
        found.add(entry);
      }
    }
  }
  return found;
}

/// Whether [bytes] begin with the OLE compound-file signature.
bool looksLikeOle(Uint8List bytes) =>
    bytes.length >= oleSignature.length && _startsWith(bytes);

bool _startsWith(Uint8List bytes) {
  for (var i = 0; i < oleSignature.length; i++) {
    if (bytes[i] != oleSignature[i]) {
      return false;
    }
  }
  return true;
}

List<int> _readFat(
  Uint8List bytes,
  ByteData data, {
  required int sectorSize,
  required int fatCount,
  required int firstDifat,
  required int difatCount,
}) {
  if (fatCount <= 0 || fatCount > 100000) {
    throw _invalid;
  }
  final difat = <int>[];
  for (var i = 0; i < _headerDifatEntries && difat.length < fatCount; i++) {
    final sector = data.getUint32(0x4C + i * 4, Endian.little);
    if (sector == _freeSector) {
      break;
    }
    difat.add(sector);
  }
  var sector = firstDifat;
  var guard = 0;
  while (sector != _endOfChain &&
      sector != _freeSector &&
      difat.length < fatCount &&
      guard < difatCount &&
      guard < 10000) {
    guard++;
    final offset = (sector + 1) * sectorSize;
    if (offset < 0 || offset + sectorSize > bytes.length) {
      throw _invalid;
    }
    final view = ByteData.sublistView(bytes, offset, offset + sectorSize);
    final entries = sectorSize ~/ 4;
    for (var i = 0; i < entries - 1 && difat.length < fatCount; i++) {
      final next = view.getUint32(i * 4, Endian.little);
      if (next == _freeSector) {
        break;
      }
      difat.add(next);
    }
    sector = view.getUint32((entries - 1) * 4, Endian.little);
  }
  if (difat.length < fatCount) {
    throw _invalid;
  }
  final table = BytesBuilder(copy: false);
  for (var i = 0; i < fatCount; i++) {
    final offset = (difat[i] + 1) * sectorSize;
    if (difat[i] < 0 || offset + sectorSize > bytes.length) {
      throw _invalid;
    }
    table.add(Uint8List.sublistView(bytes, offset, offset + sectorSize));
  }
  return _fatEntries(table.toBytes());
}

List<int> _fatEntries(Uint8List table) {
  final data = ByteData.sublistView(table);
  return [
    for (var i = 0; i + 4 <= table.length; i += 4)
      data.getUint32(i, Endian.little),
  ];
}

Uint8List _readChain(
  Uint8List bytes,
  List<int> fat,
  int start,
  int sectorSize, {
  required int maxBytes,
  int? exactSize,
}) {
  if (maxBytes < 0 || (exactSize != null && exactSize < 0)) {
    throw _invalid;
  }
  if (maxBytes == 0 || exactSize == 0) {
    return Uint8List(0);
  }
  if (_isSpecial(start)) {
    throw _invalid;
  }
  final out = BytesBuilder(copy: false);
  var sector = start;
  final seen = <int>{};
  while (out.length < maxBytes) {
    if (sector < 0 || sector >= fat.length || !seen.add(sector)) {
      throw _invalid;
    }
    final offset = (sector + 1) * sectorSize;
    if (offset < 0 || offset >= bytes.length) {
      throw _invalid;
    }
    final available = bytes.length - offset;
    final room = maxBytes - out.length;
    final take = room < sectorSize ? room : sectorSize;
    final count = take < available ? take : available;
    if (count <= 0) {
      throw _invalid;
    }
    out.add(Uint8List.sublistView(bytes, offset, offset + count));
    if (count < take) {
      throw _invalid;
    }
    sector = fat[sector];
    if (_isSpecial(sector)) {
      break;
    }
  }
  if (!_isSpecial(sector) && out.length >= maxBytes && exactSize == null) {
    throw _tooLarge;
  }
  final read = out.toBytes();
  final expected = exactSize ?? read.length;
  if (read.length < expected) {
    throw _invalid;
  }
  return read.length == expected
      ? read
      : Uint8List.sublistView(read, 0, expected);
}

List<_DirectoryEntry> _entries(Uint8List directory) {
  final data = ByteData.sublistView(directory);
  final entries = <_DirectoryEntry>[];
  for (
    var offset = 0;
    offset + _directoryEntryBytes <= directory.length &&
        entries.length < _maxDirectoryEntries;
    offset += _directoryEntryBytes
  ) {
    final type = directory[offset + 0x42];
    final nameBytes = data.getUint16(offset + 0x40, Endian.little);
    final chars = nameBytes ~/ 2 - 1;
    final name = chars <= 0 || chars > 31
        ? ''
        : String.fromCharCodes(_utf16(directory, offset, chars));
    final start = data.getUint32(offset + 0x74, Endian.little);
    if (type != _noType && data.getUint32(offset + 0x7C, Endian.little) != 0) {
      throw _tooLarge;
    }
    final size = data.getUint32(offset + 0x78, Endian.little);
    entries.add(
      _DirectoryEntry(
        name,
        type,
        _StreamLocation(start, size),
        left: data.getUint32(offset + 0x44, Endian.little),
        right: data.getUint32(offset + 0x48, Endian.little),
        child: data.getUint32(offset + 0x4C, Endian.little),
      ),
    );
  }
  return entries;
}

List<int> _utf16(Uint8List bytes, int offset, int chars) {
  final data = ByteData.sublistView(bytes);
  return [
    for (var i = 0; i < chars; i++)
      data.getUint16(offset + i * 2, Endian.little),
  ];
}

bool _isSpecial(int sector) => sector >= 0xFFFFFFFA;

const DocumentException _invalid = DocumentException(
  DocumentErrorCode.invalidFile,
  'The file is not a valid document or is damaged.',
);

const DocumentException _tooLarge = DocumentException(
  DocumentErrorCode.tooLarge,
  'The document expands beyond the size limit.',
);
