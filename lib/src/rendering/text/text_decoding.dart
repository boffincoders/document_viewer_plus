import 'dart:convert';
import 'dart:typed_data';

/// The characters Windows-1252 puts at 0x80 to 0x9F, where Latin-1 has
/// control codes. Unused positions keep their code.
const List<int> _windows = [
  0x20AC, 0x81, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, 0x02C6, //
  0x2030, 0x0160, 0x2039, 0x0152, 0x8D, 0x017D, 0x8F, 0x90, 0x2018, 0x2019, //
  0x201C, 0x201D, 0x2022, 0x2013, 0x2014, 0x02DC, 0x2122, 0x0161, 0x203A, //
  0x0153, 0x9D, 0x017E, 0x0178,
];

/// Reads [bytes] as text: UTF-8, UTF-16 with a byte order mark, or
/// Windows-1252 when the bytes are not valid UTF-8. Line ends become `\n`.
///
/// ```dart
/// decodeText(Uint8List.fromList([0x63, 0x61, 0x66, 0xE9])); // 'café'
/// ```
String decodeText(Uint8List bytes) =>
    _decoded(bytes).replaceAll('\r\n', '\n').replaceAll('\r', '\n');

String _decoded(Uint8List bytes) {
  if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
    return _utf16(bytes, Endian.little);
  }
  if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
    return _utf16(bytes, Endian.big);
  }
  final marked =
      bytes.length >= 3 &&
      bytes[0] == 0xEF &&
      bytes[1] == 0xBB &&
      bytes[2] == 0xBF;
  try {
    return utf8.decode(marked ? Uint8List.sublistView(bytes, 3) : bytes);
  } on FormatException {
    return String.fromCharCodes([
      for (final byte in bytes)
        byte >= 0x80 && byte < 0xA0 ? _windows[byte - 0x80] : byte,
    ]);
  }
}

String _utf16(Uint8List bytes, Endian endian) {
  final data = ByteData.sublistView(bytes);
  return String.fromCharCodes([
    for (var i = 2; i + 1 < bytes.length; i += 2) data.getUint16(i, endian),
  ]);
}
