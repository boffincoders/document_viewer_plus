import 'dart:typed_data';

/// A little-endian 16-bit number at [at] of [bytes], or 0.
int leUint16(Uint8List bytes, int at) =>
    at >= 0 && at + 2 <= bytes.length ? bytes[at] | bytes[at + 1] << 8 : 0;

/// A little-endian 16-bit number with a sign at [at] of [bytes], or 0.
int leInt16(Uint8List bytes, int at) => leUint16(bytes, at).toSigned(16);

/// A little-endian 32-bit number at [at] of [bytes], or 0.
int leUint32(Uint8List bytes, int at) =>
    leUint16(bytes, at) + leUint16(bytes, at + 2) * 0x10000;

/// Text of [count] UTF-16 code units at [at] of [bytes].
String leUtf16(Uint8List bytes, int at, int count) => String.fromCharCodes([
  for (var i = 0; i < count && at + i * 2 + 2 <= bytes.length; i++)
    leUint16(bytes, at + i * 2),
]);
