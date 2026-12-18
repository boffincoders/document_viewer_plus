import 'dart:typed_data';

import 'xls_records.dart';

/// A picture of an Excel 97-2003 workbook, with a file name.
typedef XlsPicture = ({String name, Uint8List bytes});

/// A link of a cell: a web [address], or a [place] in the workbook.
typedef XlsLink = ({int row, int column, String? address, String? place});

/// The bytes of the head of an item in a drawing.
const int _headBytes = 8;

/// Item numbers in a drawing.
const int _pictureStore = 0xF001;
const int _pictureEntry = 0xF007;
const int _shape = 0xF004;
const int _properties = 0xF00B;
const int _anchor = 0xF010;
const int _jpeg = 0xF01D;
const int _png = 0xF01E;
const int _jpegCmyk = 0xF02A;

/// The version that marks an item holding other items.
const int _holder = 0x0F;

/// The bytes of a picture's entry before its name, and where the length of
/// that name stands.
const int _entryBytes = 36;
const int _entryNameAt = 33;

/// The bytes of a picture's checksum.
const int _checksumBytes = 16;

/// The property that names a shape's picture.
const int _pictureProperty = 0x0104;

/// Anchors are in 1/1024 of a column and 1/256 of a row.
const double _columnParts = 1024;
const double _rowParts = 256;

/// Units of an XLSX drawing in a pixel and in a point.
const double _emuPerPixel = 9525;
const double _emuPerPoint = 12700;

typedef _Item = ({int type, int instance, Uint8List data});

/// Every item in [data], those inside other items after the item itself.
Iterable<_Item> _items(Uint8List data) sync* {
  final view = ByteData.sublistView(data);
  var at = 0;
  while (at + _headBytes <= data.length) {
    final head = view.getUint16(at, Endian.little);
    final type = view.getUint16(at + 2, Endian.little);
    final stated = view.getUint32(at + 4, Endian.little);
    final start = at + _headBytes;
    final end = stated > data.length - start ? data.length : start + stated;
    final body = Uint8List.sublistView(data, start, end);
    yield (type: type, instance: head >> 4, data: body);
    if (head & 0x0F == _holder && type != _shape && type != _pictureStore) {
      yield* _items(body);
    }
    at = end;
  }
}

/// The PNG and JPEG pictures in the drawing data of a workbook, by the number
/// shapes use for them, which starts at 1.
Map<int, XlsPicture> xlsPictures(Uint8List data) {
  final pictures = <int, XlsPicture>{};
  for (final store in _items(
    data,
  ).where((item) => item.type == _pictureStore)) {
    var number = 0;
    for (final entry in _items(store.data)) {
      number++;
      final picture = entry.type == _pictureEntry
          ? entry.data.length < _entryBytes
                ? null
                : _items(
                    Uint8List.sublistView(
                      entry.data,
                      (_entryBytes + entry.data[_entryNameAt]).clamp(
                        0,
                        entry.data.length,
                      ),
                    ),
                  ).firstOrNull
          : entry;
      if (picture == null ||
          !const {_jpeg, _png, _jpegCmyk}.contains(picture.type)) {
        continue;
      }
      // An odd number means a second checksum; one more byte follows.
      final skip = _checksumBytes * (picture.instance.isOdd ? 2 : 1) + 1;
      if (picture.data.length <= skip) {
        continue;
      }
      pictures[number] = (
        name: 'image$number.${picture.type == _png ? 'png' : 'jpeg'}',
        bytes: Uint8List.sublistView(picture.data, skip),
      );
    }
  }
  return pictures;
}

/// The XLSX drawing of the pictures a sheet shows, or null when it has none.
///
/// [columnWidth] is in pixels and [rowHeight] in points.
String? xlsDrawing(
  Uint8List data,
  Map<int, XlsPicture> pictures, {
  required double Function(int column) columnWidth,
  required double Function(int row) rowHeight,
}) {
  final xml = StringBuffer();
  for (final shape in _items(data).where((item) => item.type == _shape)) {
    int? picture;
    ByteData? anchor;
    for (final item in _items(shape.data)) {
      final view = ByteData.sublistView(item.data);
      if (item.type == _properties) {
        const size = 6;
        for (
          var at = 0;
          at < item.instance * size && at + size <= item.data.length;
          at += size
        ) {
          // The two highest bits say how the value is stored.
          if (view.getUint16(at, Endian.little) & 0x3FFF == _pictureProperty) {
            picture = view.getUint32(at + 2, Endian.little);
          }
        }
      } else if (item.type == _anchor && item.data.length >= 18) {
        anchor = view;
      }
    }
    if (picture == null || anchor == null || !pictures.containsKey(picture)) {
      continue;
    }
    String corner(String name, int at) {
      int read(int index) => anchor!.getUint16(at + index * 2, Endian.little);
      final (column, row) = (read(0), read(2));
      final x = read(1) / _columnParts * columnWidth(column) * _emuPerPixel;
      final y = read(3) / _rowParts * rowHeight(row) * _emuPerPoint;
      return '<$name><col>$column</col><colOff>${x.round()}</colOff>'
          '<row>$row</row><rowOff>${y.round()}</rowOff></$name>';
    }

    xml.write(
      '<twoCellAnchor>${corner('from', 2)}${corner('to', 10)}<pic><blipFill>'
      '<blip r:embed="p$picture"/><stretch><fillRect/></stretch></blipFill>'
      '<spPr><prstGeom prst="rect"/></spPr></pic></twoCellAnchor>',
    );
  }
  return xml.isEmpty ? null : '<wsDr>$xml</wsDr>';
}

/// Flags of a link.
const int _hasAddress = 0x01;
const int _hasPlace = 0x08;
const int _hasLabel = 0x10;
const int _hasFrame = 0x80;
const int _addressAsText = 0x100;

/// The first bytes of the number that marks a web address.
const List<int> _webAddress = [0xE0, 0xC9, 0xEA, 0x79];

/// Reads the link in [data], or null when it opens a file or is damaged.
XlsLink? xlsLink(Uint8List data) {
  try {
    final read = XlsCursor([data]);
    final row = read.u16();
    read.skip(2);
    final column = read.u16();
    // The last column, the number of the link class and its version.
    read.skip(2 + 16 + 4);
    final flags = read.u32();
    String text(int length) =>
        String.fromCharCodes([for (var i = 0; i < length; i++) read.u16()])
            .split('\u0000')
            .first;
    String counted() => text(read.u32());
    if (flags & _hasLabel != 0) {
      counted();
    }
    if (flags & _hasFrame != 0) {
      counted();
    }
    String? address;
    if (flags & _addressAsText != 0) {
      address = counted();
    } else if (flags & _hasAddress != 0) {
      final kind = [for (var i = 0; i < 16; i++) read.u8()];
      for (var i = 0; i < _webAddress.length; i++) {
        if (kind[i] != _webAddress[i]) {
          return null;
        }
      }
      address = text(read.u32() ~/ 2);
    }
    final place = flags & _hasPlace != 0 ? counted() : null;
    return (
      row: row,
      column: column,
      address: address == null || place == null ? address : '$address#$place',
      place: place,
    );
  } on RangeError {
    return null;
  }
}
