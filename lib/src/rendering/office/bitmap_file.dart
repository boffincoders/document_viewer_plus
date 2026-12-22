import 'dart:typed_data';

/// A bitmap file around [bitmap], a device-independent bitmap as documents
/// and drawings hold it: without the header of a file.
///
/// ```dart
/// final picture = bitmapFile(dib); // starts with "BM"
/// ```
Uint8List bitmapFile(Uint8List bitmap) {
  final head = ByteData(_fileHeader)
    ..setUint8(0, 0x42)
    ..setUint8(1, 0x4D)
    ..setUint32(2, _fileHeader + bitmap.length, Endian.little)
    ..setUint32(10, _fileHeader + bitmapPixelsAt(bitmap), Endian.little);
  return (BytesBuilder(copy: false)
        ..add(head.buffer.asUint8List())
        ..add(bitmap))
      .takeBytes();
}

/// The picture file in [bitmap]: the PNG or JPEG picture that stands in place
/// of its pixels, or else a bitmap file.
Uint8List bitmapPicture(Uint8List bitmap) {
  final view = ByteData.sublistView(bitmap);
  if (view.getUint32(0, Endian.little) != _coreHeader) {
    final compression = view.getUint32(_bitsAt + 2, Endian.little);
    if (compression == _jpeg || compression == _png) {
      return Uint8List.sublistView(bitmap, bitmapPixelsAt(bitmap));
    }
  }
  return bitmapFile(bitmap);
}

/// Where the pixels of [bitmap] start: after its header, color masks and
/// palette.
int bitmapPixelsAt(Uint8List bitmap) {
  final view = ByteData.sublistView(bitmap);
  final header = view.getUint32(0, Endian.little);
  if (header == _coreHeader) {
    final bits = view.getUint16(_coreBitsAt, Endian.little);
    return header + (bits <= _palettedBits ? (1 << bits) * 3 : 0);
  }
  final bits = view.getUint16(_bitsAt, Endian.little);
  final compression = view.getUint32(_bitsAt + 2, Endian.little);
  var colors = view.getUint32(_bitsAt + 18, Endian.little);
  if (colors == 0 && bits <= _palettedBits) {
    colors = 1 << bits;
  }
  final masks = compression == _bitFields && header == _infoHeader
      ? _maskBytes
      : 0;
  return header + masks + colors * 4;
}

/// The width and height of [bitmap] in pixels.
({int width, int height}) bitmapSize(Uint8List bitmap) {
  final view = ByteData.sublistView(bitmap);
  return view.getUint32(0, Endian.little) == _coreHeader
      ? (
          width: view.getUint16(4, Endian.little),
          height: view.getUint16(6, Endian.little),
        )
      : (
          width: view.getInt32(4, Endian.little).abs(),
          // Negative when the top row comes first.
          height: view.getInt32(8, Endian.little).abs(),
        );
}

const int _fileHeader = 14;
const int _coreHeader = 12;
const int _coreBitsAt = 10;
const int _infoHeader = 40;
const int _bitsAt = 14;
const int _palettedBits = 8;
const int _bitFields = 3;
const int _jpeg = 4;
const int _png = 5;
const int _maskBytes = 12;
