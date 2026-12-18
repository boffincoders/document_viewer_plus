import 'dart:math' as math;
import 'dart:typed_data';

/// The record that carries on the one before it.
const int _continue = 0x3C;

/// The bytes of a record's number and length.
const int _headBytes = 4;

/// One record of an Excel 97-2003 stream, with the records that carry it on.
final class XlsRecord {
  /// Creates a record.
  const XlsRecord(this.type, this.offset, this.chunks);

  /// What the record holds.
  final int type;

  /// Where the record starts in its stream.
  final int offset;

  /// The data of the record, then of every record that carries it on.
  final List<Uint8List> chunks;

  /// The data of the record itself.
  Uint8List get data => chunks.first;

  /// A cursor at the start of the data.
  XlsCursor get cursor => XlsCursor(chunks);

  /// All the data as one piece.
  Uint8List get joined {
    final all = BytesBuilder(copy: false);
    chunks.forEach(all.add);
    return all.takeBytes();
  }
}

/// Splits [stream] into records. A record cut off by the end is left out.
List<XlsRecord> xlsRecords(Uint8List stream) {
  final view = ByteData.sublistView(stream);
  final records = <XlsRecord>[];
  var at = 0;
  while (at + _headBytes <= stream.length) {
    final type = view.getUint16(at, Endian.little);
    final end = at + _headBytes + view.getUint16(at + 2, Endian.little);
    if (end > stream.length) {
      break;
    }
    final data = Uint8List.sublistView(stream, at + _headBytes, end);
    if (type == _continue && records.isNotEmpty) {
      records.last.chunks.add(data);
    } else {
      records.add(XlsRecord(type, at, [data]));
    }
    at = end;
  }
  return records;
}

/// Reads little-endian values from the chunks of a record.
///
/// Reading past the end throws a [RangeError].
final class XlsCursor {
  /// Creates a cursor at the start of [chunks].
  XlsCursor(this._chunks) : _view = ByteData.sublistView(_chunks.first);

  final List<Uint8List> _chunks;
  ByteData _view;
  int _chunk = 0;
  int _at = 0;

  /// Whether everything was read.
  bool get atEnd => _at >= _view.lengthInBytes && _chunk + 1 >= _chunks.length;

  bool _next() {
    if (_chunk + 1 >= _chunks.length) {
      return false;
    }
    _view = ByteData.sublistView(_chunks[++_chunk]);
    _at = 0;
    return true;
  }

  /// A byte, from the next chunk when this one is used up.
  int u8() {
    while (_at >= _view.lengthInBytes) {
      if (!_next()) {
        throw RangeError('The record is too short.');
      }
    }
    return _view.getUint8(_at++);
  }

  /// A 16-bit number.
  int u16() => u8() | u8() << 8;

  /// A 32-bit number.
  int u32() => u16() + u16() * 0x10000;

  /// Skips [count] bytes.
  void skip(int count) {
    var left = count;
    while (left > 0) {
      final here = math.min(left, _view.lengthInBytes - _at);
      _at += here;
      left -= here;
      if (left > 0 && !_next()) {
        throw RangeError('The record is too short.');
      }
    }
  }

  /// Text with its length in 8 bits ([short]) or 16 bits in front.
  String text({bool short = false}) {
    final length = short ? u8() : u16();
    return characters(length);
  }

  /// Text of [length] characters after its flags, without its formatting.
  String characters(int length) {
    final flags = u8();
    final runs = flags & _rich != 0 ? u16() : 0;
    final extra = flags & _extended != 0 ? u32() : 0;
    final text = _plain(length, flags & _wide != 0);
    skip(runs * _runBytes + extra);
    return text;
  }

  /// Text that may go on in the next chunk, which starts with its own flags.
  String _plain(int length, bool wide) {
    final units = <int>[];
    var double = wide;
    while (units.length < length) {
      if (_at >= _view.lengthInBytes) {
        if (!_next()) {
          throw RangeError('The text is too short.');
        }
        double = u8() & _wide != 0;
        continue;
      }
      units.add(double ? u16() : u8());
    }
    return String.fromCharCodes(units);
  }
}

/// The flags of a text: two bytes a character, more data, and formatting.
const int _wide = 0x01;
const int _extended = 0x04;
const int _rich = 0x08;

/// The bytes of one change of formatting in a text.
const int _runBytes = 4;

/// A number packed into 32 bits: a whole number or the first bits of a
/// fraction, either of them in hundredths.
double xlsCompactNumber(int packed) {
  final flags = packed & _compactFlags;
  final double value;
  if (flags & _compactWhole != 0) {
    // Divided, not shifted: in JavaScript a shift loses the sign.
    value = (packed.toSigned(32) - flags) / (_compactFlags + 1);
  } else {
    value = (ByteData(8)..setUint32(0, packed - flags)).getFloat64(0);
  }
  return flags & _compactHundredths != 0 ? value / 100 : value;
}

/// The two lowest bits of a packed number say how it is stored.
const int _compactFlags = 0x03;
const int _compactHundredths = 0x01;
const int _compactWhole = 0x02;
