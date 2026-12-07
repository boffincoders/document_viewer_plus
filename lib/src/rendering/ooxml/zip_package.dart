import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../../models/document_exception.dart';

/// The most an Office Open XML package may expand to: 256 MiB.
const int officeMaxExpandedBytes = 256 * 1024 * 1024;

/// The most parts an Office Open XML package may contain.
const int officeMaxEntries = 10000;

const int _endOfCentralDirectory = 0x06054b50;
const int _centralDirectoryEntry = 0x02014b50;
const int _endRecordLength = 22;
const int _maxCommentLength = 0xFFFF;
const int _entryHeaderLength = 46;
const int _zip64Marker = 0xFFFFFFFF;

/// Names and declared sizes in a ZIP central directory.
///
/// The directory is read without inflating anything, so a ZIP bomb is
/// rejected before its contents are expanded.
class ZipListing {
  /// Creates a listing.
  const ZipListing({
    required this.names,
    required this.expandedBytes,
    required this.tooLarge,
  });

  /// Part names, with backslashes normalised and a leading slash removed.
  /// Comparison is case-sensitive, as stored.
  final List<String> names;

  /// The sum of the declared uncompressed sizes.
  final int expandedBytes;

  /// Whether [expandedBytes] exceeds the limit passed to [listZip].
  final bool tooLarge;
}

/// Reads the central directory of [bytes].
///
/// Returns `null` when [bytes] is not a ZIP archive. Throws
/// [DocumentErrorCode.tooLarge] when the archive has more than
/// [officeMaxEntries] parts. A package whose declared size exceeds
/// [maxExpandedBytes] is still listed, with [ZipListing.tooLarge] set, so
/// the format can be recognised before it is refused.
ZipListing? listZip(
  Uint8List bytes, {
  int? maxExpandedBytes = officeMaxExpandedBytes,
}) {
  if (bytes.length < _endRecordLength || bytes[0] != 0x50 || bytes[1] != 0x4B) {
    return null;
  }
  final data = ByteData.sublistView(bytes);
  final end = _findEndRecord(data);
  if (end < 0) {
    return null;
  }
  final entries = data.getUint16(end + 10, Endian.little);
  final directorySize = data.getUint32(end + 12, Endian.little);
  final directoryOffset = data.getUint32(end + 16, Endian.little);
  if (entries > officeMaxEntries) {
    throw const DocumentException(
      DocumentErrorCode.tooLarge,
      'The document archive contains too many files.',
    );
  }
  if (directoryOffset > bytes.length ||
      directorySize > bytes.length - directoryOffset) {
    return null;
  }
  var offset = directoryOffset;
  var total = 0;
  var tooLarge = false;
  final names = <String>[];
  for (var i = 0; i < entries; i++) {
    if (offset < 0 ||
        offset + _entryHeaderLength > bytes.length ||
        data.getUint32(offset, Endian.little) != _centralDirectoryEntry) {
      return null;
    }
    final expanded = data.getUint32(offset + 24, Endian.little);
    final nameLength = data.getUint16(offset + 28, Endian.little);
    final extraLength = data.getUint16(offset + 30, Endian.little);
    final commentLength = data.getUint16(offset + 32, Endian.little);
    final nameStart = offset + _entryHeaderLength;
    if (nameStart + nameLength > bytes.length) {
      return null;
    }
    if (expanded == _zip64Marker) {
      tooLarge = true;
    } else {
      total += expanded;
      if (maxExpandedBytes != null && total > maxExpandedBytes) {
        tooLarge = true;
      }
    }
    names.add(_normalise(bytes, nameStart, nameLength));
    offset = nameStart + nameLength + extraLength + commentLength;
  }
  return ZipListing(names: names, expandedBytes: total, tooLarge: tooLarge);
}

/// Inflates the parts of a package that has already passed [listZip].
///
/// Throws [DocumentErrorCode.passwordRequired] for an encrypted package and
/// [DocumentErrorCode.invalidFile] when the archive cannot be read.
Map<String, Uint8List> readZipParts(Uint8List bytes, String label) {
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes);
  } on ArchivePasswordException {
    throw DocumentException(
      DocumentErrorCode.passwordRequired,
      'The $label is password protected.',
    );
  } on Object catch (error) {
    throw DocumentException(
      DocumentErrorCode.invalidFile,
      'The file is not a valid $label or is damaged.',
      cause: error,
    );
  }
  final parts = <String, Uint8List>{};
  for (final file in archive) {
    if (!file.isFile) {
      continue;
    }
    final content = file.readBytes();
    if (content == null) {
      continue;
    }
    parts[_normaliseName(file.name)] = content;
  }
  return parts;
}

/// The part named [name], or `null`. Names are matched without case.
Uint8List? zipPart(Map<String, Uint8List> parts, String name) {
  final wanted = _normaliseName(name);
  for (final entry in parts.entries) {
    if (entry.key.toLowerCase() == wanted.toLowerCase()) {
      return entry.value;
    }
  }
  return null;
}

/// Whether [parts] contains [name], ignoring case.
bool zipHas(Map<String, Uint8List> parts, String name) =>
    zipPart(parts, name) != null;

/// Resolves [target] against the directory of [basePart].
///
/// Absolute package paths (`/xl/...`) and relative paths (`../media/a.png`)
/// are both accepted. An external target (containing `://`) is returned as
/// it stands.
String resolveZipTarget(String basePart, String target) {
  final trimmed = target.trim();
  if (trimmed.contains('://')) {
    return trimmed;
  }
  if (trimmed.startsWith('/')) {
    return _normaliseName(trimmed);
  }
  final slash = basePart.lastIndexOf('/');
  final directory = slash < 0 ? '' : basePart.substring(0, slash + 1);
  final parts = <String>[];
  for (final piece in '$directory$trimmed'.split('/')) {
    if (piece.isEmpty || piece == '.') {
      continue;
    }
    if (piece == '..') {
      if (parts.isNotEmpty) {
        parts.removeLast();
      }
      continue;
    }
    parts.add(piece);
  }
  return parts.join('/');
}

String _normalise(Uint8List bytes, int start, int length) =>
    _normaliseName(String.fromCharCodes(bytes, start, start + length));

String _normaliseName(String name) {
  var value = name.replaceAll('\\', '/');
  while (value.startsWith('/')) {
    value = value.substring(1);
  }
  return value;
}

int _findEndRecord(ByteData data) {
  final last = data.lengthInBytes - _endRecordLength;
  final first = last - _maxCommentLength;
  for (var offset = last; offset >= 0 && offset >= first; offset--) {
    if (data.getUint32(offset, Endian.little) == _endOfCentralDirectory) {
      return offset;
    }
  }
  return -1;
}
