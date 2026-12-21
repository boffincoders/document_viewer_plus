import 'dart:convert';
import 'dart:typed_data';

import '../../models/document_exception.dart';
import '../office/compound_file.dart';

/// Lines of text on one reading page when a Word document has no page break,
/// or when a page break still leaves a very long page.
const int docLinesPerPage = 40;

/// The most characters read from a Word 97-2003 document.
const int docMaxCharacters = 2000000;

const int _wordIdent = 0xA5EC;
const int _word97 = 0x00C1;
const int _encrypted = 0x0100;
const int _whichTable = 0x0200;
const int _obfuscated = 0x8000;
const int _clxField = 33;
const int _compressedBit = 0x40000000;

/// Text of a Word 97-2003 document, split into reading pages.
class DocText {
  /// Creates the extracted text. [sections] defaults to [pages].
  const DocText(this.pages, {List<String>? sections})
    : sections = sections ?? pages;

  /// One string per page, in reading order.
  final List<String> pages;

  /// The text between the page breaks stored in the file, without the
  /// splits of long pages, for laying the text out on paper.
  final List<String> sections;
}

/// Reads the main text of a Word 97-2003 document in [bytes].
///
/// Layout, images and tables are not reproduced. Pages follow the page
/// breaks stored in the file; a page longer than [docLinesPerPage] lines is
/// split. Password-protected documents fail with
/// [DocumentErrorCode.passwordRequired].
DocText readDocText(Uint8List bytes) {
  final CompoundFile file;
  try {
    file = CompoundFile(bytes);
  } on DocumentException {
    rethrow;
  } on Object catch (error) {
    throw DocumentException(
      DocumentErrorCode.invalidFile,
      'The file is not a valid Word document or is damaged.',
      cause: error,
    );
  }
  final word = file.stream('WordDocument');
  if (word == null || word.length < 32) {
    throw _invalid;
  }
  final data = ByteData.sublistView(word);
  if (data.getUint16(0, Endian.little) != _wordIdent) {
    throw _invalid;
  }
  if (data.getUint16(2, Endian.little) < _word97) {
    throw const DocumentException(
      DocumentErrorCode.invalidFile,
      'Word documents older than Word 97 are not supported.',
    );
  }
  final flags = data.getUint16(0x0A, Endian.little);
  if (flags & _encrypted != 0 || flags & _obfuscated != 0) {
    throw const DocumentException(
      DocumentErrorCode.passwordRequired,
      'The Word document is password protected.',
    );
  }
  final table = file.stream(flags & _whichTable != 0 ? '1Table' : '0Table');
  if (table == null) {
    throw _invalid;
  }
  final fib = _fib(word, data);
  if (fib.ccpText > docMaxCharacters) {
    throw const DocumentException(
      DocumentErrorCode.tooLarge,
      'The Word document has too much text.',
    );
  }
  if (fib.ccpText == 0) {
    return const DocText(['']);
  }
  final pieces = _pieces(_slice(table, fib.fcClx, fib.lcbClx));
  final text = _text(word, pieces, fib.ccpText);
  final pages = _pages(text);
  return DocText(
    pages.isEmpty ? const [''] : pages,
    sections: text.split('\f'),
  );
}

final class _Fib {
  const _Fib(this.ccpText, this.fcClx, this.lcbClx);

  final int ccpText;
  final int fcClx;
  final int lcbClx;
}

_Fib _fib(Uint8List word, ByteData data) {
  var offset = 32;
  if (offset + 2 > word.length) {
    throw _invalid;
  }
  final csw = data.getUint16(offset, Endian.little);
  offset += 2 + csw * 2;
  if (offset + 2 > word.length) {
    throw _invalid;
  }
  final cslw = data.getUint16(offset, Endian.little);
  offset += 2;
  if (cslw < 4 || offset + 16 > word.length) {
    throw _invalid;
  }
  final ccpText = data.getInt32(offset + 12, Endian.little);
  offset += cslw * 4;
  if (ccpText < 0 || offset + 2 > word.length) {
    throw _invalid;
  }
  final pairs = data.getUint16(offset, Endian.little);
  offset += 2;
  final clxOffset = offset + _clxField * 8;
  if (pairs <= _clxField || clxOffset + 8 > word.length) {
    throw _invalid;
  }
  return _Fib(
    ccpText,
    data.getUint32(clxOffset, Endian.little),
    data.getUint32(clxOffset + 4, Endian.little),
  );
}

final class _Piece {
  const _Piece(this.start, this.end, this.offset, this.ansi);

  final int start;
  final int end;
  final int offset;
  final bool ansi;
}

List<_Piece> _pieces(Uint8List clx) {
  final data = ByteData.sublistView(clx);
  var index = 0;
  while (index < clx.length) {
    final kind = clx[index++];
    if (kind == 1) {
      if (index + 2 > clx.length) {
        throw _invalid;
      }
      final size = data.getUint16(index, Endian.little);
      index += 2 + size;
      continue;
    }
    if (kind != 2) {
      throw _invalid;
    }
    if (index + 4 > clx.length) {
      throw _invalid;
    }
    final size = data.getUint32(index, Endian.little);
    index += 4;
    if (size < 4 || index + size > clx.length) {
      throw _invalid;
    }
    final count = (size - 4) ~/ 12;
    if (count <= 0 || 4 * (count + 1) + 8 * count != size) {
      throw _invalid;
    }
    final pieces = <_Piece>[];
    final pcd = index + 4 * (count + 1);
    for (var i = 0; i < count; i++) {
      final start = data.getInt32(index + i * 4, Endian.little);
      final end = data.getInt32(index + (i + 1) * 4, Endian.little);
      final fc = data.getUint32(pcd + i * 8 + 2, Endian.little);
      final ansi = fc & _compressedBit != 0;
      final raw = fc & 0x3FFFFFFF;
      pieces.add(_Piece(start, end, ansi ? raw >> 1 : raw, ansi));
    }
    return pieces;
  }
  throw _invalid;
}

String _text(Uint8List word, List<_Piece> pieces, int characters) {
  final codes = <int>[];
  var skippingField = false;
  for (final piece in pieces) {
    if (piece.end <= 0 || piece.start >= characters) {
      continue;
    }
    final from = piece.start < 0 ? 0 : piece.start;
    final to = piece.end > characters ? characters : piece.end;
    if (to <= from) {
      continue;
    }
    final byteStart =
        piece.offset + (from - piece.start) * (piece.ansi ? 1 : 2);
    final byteCount = (to - from) * (piece.ansi ? 1 : 2);
    if (byteStart < 0 || byteStart + byteCount > word.length) {
      throw _invalid;
    }
    final chars = piece.ansi
        ? _windows1252(word, byteStart, byteCount)
        : _utf16(word, byteStart, to - from);
    for (final code in chars) {
      if (code == 0x13) {
        skippingField = true;
        continue;
      }
      if (code == 0x14 || code == 0x15) {
        skippingField = false;
        continue;
      }
      if (skippingField) {
        continue;
      }
      final mapped = _map(code);
      if (mapped >= 0) {
        codes.add(mapped);
      }
    }
  }
  return String.fromCharCodes(codes);
}

int _map(int code) => switch (code) {
  0x0D || 0x0B || 0x0A => 0x0A,
  0x07 => 0x09,
  0x0C => 0x0C,
  0x09 => 0x09,
  _ when code < 0x20 || code == 0x7F => -1,
  _ => code,
};

List<String> _pages(String text) {
  final pages = <String>[];
  for (final block in text.split('\f')) {
    final lines = const LineSplitter().convert(block);
    if (lines.isEmpty) {
      pages.add('');
      continue;
    }
    for (var start = 0; start < lines.length; start += docLinesPerPage) {
      final end = start + docLinesPerPage < lines.length
          ? start + docLinesPerPage
          : lines.length;
      pages.add(lines.sublist(start, end).join('\n'));
    }
  }
  return pages;
}

Uint8List _slice(Uint8List bytes, int offset, int length) {
  if (offset < 0 || length < 0 || offset + length > bytes.length) {
    throw _invalid;
  }
  return Uint8List.sublistView(bytes, offset, offset + length);
}

List<int> _utf16(Uint8List bytes, int offset, int count) {
  final data = ByteData.sublistView(bytes);
  return [
    for (var i = 0; i < count; i++)
      data.getUint16(offset + i * 2, Endian.little),
  ];
}

List<int> _windows1252(Uint8List bytes, int offset, int count) => [
  for (var i = 0; i < count; i++) _cp1252[bytes[offset + i]],
];

/// The character of byte [code] in Windows-1252, the text of pieces of a
/// Word file stored one byte a character.
int docAnsiCharacter(int code) => _cp1252[code & 0xFF];

const DocumentException _invalid = DocumentException(
  DocumentErrorCode.invalidFile,
  'The file is not a valid Word document or is damaged.',
);

/// Windows-1252 code points for bytes 0x00-0xFF. Bytes 0x80-0x9F differ
/// from Latin-1; undefined bytes stay as the Latin-1 character.
const List<int> _cp1252 = [
  0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, // 00
  0x08, 0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x0E, 0x0F,
  0x10, 0x11, 0x12, 0x13, 0x14, 0x15, 0x16, 0x17, // 10
  0x18, 0x19, 0x1A, 0x1B, 0x1C, 0x1D, 0x1E, 0x1F,
  0x20, 0x21, 0x22, 0x23, 0x24, 0x25, 0x26, 0x27, // 20
  0x28, 0x29, 0x2A, 0x2B, 0x2C, 0x2D, 0x2E, 0x2F,
  0x30, 0x31, 0x32, 0x33, 0x34, 0x35, 0x36, 0x37, // 30
  0x38, 0x39, 0x3A, 0x3B, 0x3C, 0x3D, 0x3E, 0x3F,
  0x40, 0x41, 0x42, 0x43, 0x44, 0x45, 0x46, 0x47, // 40
  0x48, 0x49, 0x4A, 0x4B, 0x4C, 0x4D, 0x4E, 0x4F,
  0x50, 0x51, 0x52, 0x53, 0x54, 0x55, 0x56, 0x57, // 50
  0x58, 0x59, 0x5A, 0x5B, 0x5C, 0x5D, 0x5E, 0x5F,
  0x60, 0x61, 0x62, 0x63, 0x64, 0x65, 0x66, 0x67, // 60
  0x68, 0x69, 0x6A, 0x6B, 0x6C, 0x6D, 0x6E, 0x6F,
  0x70, 0x71, 0x72, 0x73, 0x74, 0x75, 0x76, 0x77, // 70
  0x78, 0x79, 0x7A, 0x7B, 0x7C, 0x7D, 0x7E, 0x7F,
  0x20AC, 0x81, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, // 80
  0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x8D, 0x017D, 0x8F,
  0x90, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, // 90
  0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x9D, 0x017E, 0x0178,
  0xA0, 0xA1, 0xA2, 0xA3, 0xA4, 0xA5, 0xA6, 0xA7, // A0
  0xA8, 0xA9, 0xAA, 0xAB, 0xAC, 0xAD, 0xAE, 0xAF,
  0xB0, 0xB1, 0xB2, 0xB3, 0xB4, 0xB5, 0xB6, 0xB7, // B0
  0xB8, 0xB9, 0xBA, 0xBB, 0xBC, 0xBD, 0xBE, 0xBF,
  0xC0, 0xC1, 0xC2, 0xC3, 0xC4, 0xC5, 0xC6, 0xC7, // C0
  0xC8, 0xC9, 0xCA, 0xCB, 0xCC, 0xCD, 0xCE, 0xCF,
  0xD0, 0xD1, 0xD2, 0xD3, 0xD4, 0xD5, 0xD6, 0xD7, // D0
  0xD8, 0xD9, 0xDA, 0xDB, 0xDC, 0xDD, 0xDE, 0xDF,
  0xE0, 0xE1, 0xE2, 0xE3, 0xE4, 0xE5, 0xE6, 0xE7, // E0
  0xE8, 0xE9, 0xEA, 0xEB, 0xEC, 0xED, 0xEE, 0xEF,
  0xF0, 0xF1, 0xF2, 0xF3, 0xF4, 0xF5, 0xF6, 0xF7, // F0
  0xF8, 0xF9, 0xFA, 0xFB, 0xFC, 0xFD, 0xFE, 0xFF,
];
