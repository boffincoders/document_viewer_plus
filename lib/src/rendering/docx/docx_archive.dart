import 'dart:typed_data';

import '../../models/document_exception.dart';

/// The most a DOCX may expand to when unzipped: 256 MiB. Larger archives
/// (including ZIP bombs) fail with [DocumentErrorCode.tooLarge] before any
/// rendering.
const int docxMaxExpandedBytes = 256 * 1024 * 1024;

/// The most files a DOCX archive may contain.
const int docxMaxEntries = 10000;

/// The part every word processing document has.
const String docxMainPart = 'word/document.xml';

const int _endOfCentralDirectory = 0x06054b50;
const int _centralDirectoryEntry = 0x02014b50;
const int _endRecordLength = 22;
const int _maxCommentLength = 0xFFFF;
const int _entryHeaderLength = 46;
const int _zip64Marker = 0xFFFFFFFF;

/// Checks the ZIP central directory of [bytes] without unzipping it.
///
/// Throws [DocumentErrorCode.invalidFile] when [bytes] is not a ZIP archive
/// with a [docxMainPart], and [DocumentErrorCode.tooLarge] when it would
/// expand beyond [maxExpandedBytes] (`null` for no limit) or holds more than [docxMaxEntries]
/// files. Returns the total expanded size.
int checkDocxArchive(
  Uint8List bytes, {
  int? maxExpandedBytes = docxMaxExpandedBytes,
}) {
  if (bytes.length < _endRecordLength) {
    throw _invalid;
  }
  final data = ByteData.sublistView(bytes);
  final end = _findEndRecord(data);
  final entries = data.getUint16(end + 10, Endian.little);
  final directoryOffset = data.getUint32(end + 16, Endian.little);
  if (entries > docxMaxEntries) {
    throw const DocumentException(
      DocumentErrorCode.tooLarge,
      'The DOCX archive contains too many files.',
    );
  }
  var offset = directoryOffset;
  var total = 0;
  var hasMainPart = false;
  for (var i = 0; i < entries; i++) {
    if (offset + _entryHeaderLength > bytes.length ||
        data.getUint32(offset, Endian.little) != _centralDirectoryEntry) {
      throw _invalid;
    }
    final expanded = data.getUint32(offset + 24, Endian.little);
    final nameLength = data.getUint16(offset + 28, Endian.little);
    final extraLength = data.getUint16(offset + 30, Endian.little);
    final commentLength = data.getUint16(offset + 32, Endian.little);
    final nameStart = offset + _entryHeaderLength;
    if (nameStart + nameLength > bytes.length) {
      throw _invalid;
    }
    if (expanded == _zip64Marker) {
      throw _tooLarge;
    }
    total += expanded;
    if (maxExpandedBytes != null && total > maxExpandedBytes) {
      throw _tooLarge;
    }
    if (!hasMainPart && nameLength == docxMainPart.length) {
      hasMainPart =
          String.fromCharCodes(bytes, nameStart, nameStart + nameLength) ==
          docxMainPart;
    }
    offset = nameStart + nameLength + extraLength + commentLength;
  }
  if (!hasMainPart) {
    throw _invalid;
  }
  return total;
}

/// Whether [bytes] is a ZIP archive containing [docxMainPart], judged from
/// its central directory. Used when the first bytes are not enough.
bool isDocxArchive(Uint8List bytes) {
  try {
    checkDocxArchive(bytes, maxExpandedBytes: null);
    return true;
  } on DocumentException catch (error) {
    // Too large is still a DOCX; the size check fails it later.
    return error.code == DocumentErrorCode.tooLarge;
  }
}

int _findEndRecord(ByteData data) {
  final last = data.lengthInBytes - _endRecordLength;
  final first = last - _maxCommentLength;
  for (var offset = last; offset >= 0 && offset >= first; offset--) {
    if (data.getUint32(offset, Endian.little) == _endOfCentralDirectory) {
      return offset;
    }
  }
  throw _invalid;
}

const DocumentException _invalid = DocumentException(
  DocumentErrorCode.invalidFile,
  'The file is not a valid DOCX document or is damaged.',
);

const DocumentException _tooLarge = DocumentException(
  DocumentErrorCode.tooLarge,
  'The DOCX document expands beyond the size limit.',
);
