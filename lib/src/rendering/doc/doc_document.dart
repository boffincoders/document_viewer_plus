import 'dart:convert';
import 'dart:typed_data';

import '../../models/document_exception.dart';
import '../office/ansi_text.dart';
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
  for (var i = 0; i < count; i++) ansiCharacter(bytes[offset + i]),
];

const DocumentException _invalid = DocumentException(
  DocumentErrorCode.invalidFile,
  'The file is not a valid Word document or is damaged.',
);
