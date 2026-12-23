import 'dart:typed_data';

/// The character of byte [code] in Windows-1252, the text older documents
/// store one byte a character.
int ansiCharacter(int code) {
  final byte = code & 0xFF;
  final index = byte - _firstChanged;
  return index >= 0 && index < _changed.length ? _changed[index] : byte;
}

/// The [length] characters of Windows-1252 text at [at] in [bytes].
///
/// ```dart
/// ansiText(Uint8List.fromList([0x80, 0x31]), 0, 2); // €1
/// ```
String ansiText(Uint8List bytes, int at, int length) => String.fromCharCodes([
  for (var i = 0; i < length; i++) ansiCharacter(bytes[at + i]),
]);

const int _firstChanged = 0x80;

/// Bytes 0x80 to 0x9F, the only ones that differ from Latin-1. Undefined
/// bytes stay as the Latin-1 character.
const List<int> _changed = [
  0x20AC, 0x81, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, // 80
  0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x8D, 0x017D, 0x8F,
  0x90, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, // 90
  0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x9D, 0x017E, 0x0178,
];
