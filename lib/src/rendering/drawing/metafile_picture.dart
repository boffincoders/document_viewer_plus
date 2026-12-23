import 'dart:typed_data';
import 'dart:ui';

import 'emf_reader.dart';
import 'metafile_surface.dart';
import 'wmf_reader.dart';

/// Whether [bytes] look like a WMF or EMF picture, the drawings of Windows
/// programs.
bool looksLikeMetafile(Uint8List bytes) =>
    _looksLikeEmf(bytes) || _looksLikeWmf(bytes);

bool _looksLikeEmf(Uint8List bytes) {
  if (bytes.length < _emfHeader) {
    return false;
  }
  final view = ByteData.sublistView(bytes);
  return view.getUint32(0, Endian.little) == 1 &&
      view.getUint32(_emfNameAt, Endian.little) == _emfName;
}

bool _looksLikeWmf(Uint8List bytes) {
  if (bytes.length < _wmfHeader) {
    return false;
  }
  final view = ByteData.sublistView(bytes);
  if (view.getUint32(0, Endian.little) == _placeableKey) {
    return bytes.length > _placeableHead + _wmfHeader;
  }
  final kind = view.getUint16(0, Endian.little);
  final version = view.getUint16(4, Endian.little);
  return (kind == 1 || kind == 2) &&
      view.getUint16(2, Endian.little) * 2 == _wmfHeader &&
      (version == 0x0100 || version == 0x0300);
}

/// A WMF or EMF picture: lines, shapes, fills, text, clipping and pictures
/// inside it, sharp at any size.
final class MetafilePicture {
  MetafilePicture._(this._surface, this._area);

  /// Reads [bytes], or returns null when they hold nothing to draw.
  ///
  /// ```dart
  /// final picture = MetafilePicture.parse(bytes);
  /// picture?.paint(canvas, const Rect.fromLTWH(0, 0, 200, 100));
  /// picture?.dispose();
  /// ```
  static MetafilePicture? parse(Uint8List bytes) {
    final surface = MetafileSurface();
    final area = _looksLikeEmf(bytes)
        ? readEmf(bytes, surface)
        : _looksLikeWmf(bytes)
        ? readWmf(bytes, surface)
        : null;
    if (area == null || surface.isEmpty) {
      surface.dispose();
      return null;
    }
    return MetafilePicture._(surface, area);
  }

  final MetafileSurface _surface;
  final Rect _area;
  bool _disposed = false;

  /// Whether the picture has others inside it that [decode] prepares. Until
  /// then it is drawn without them.
  bool get needsDecoding =>
      _surface.bitmaps.any((bitmap) => bitmap.image == null);

  /// Decodes the pictures inside this one.
  Future<void> decode() async {
    for (final bitmap in _surface.bitmaps) {
      if (_disposed) {
        return;
      }
      await bitmap.decode();
    }
    if (_disposed) {
      _surface.dispose();
    }
  }

  /// Draws the picture in [rect].
  void paint(Canvas canvas, Rect rect) {
    if (_disposed || rect.isEmpty) {
      return;
    }
    canvas
      ..save()
      ..clipRect(rect)
      ..translate(rect.left, rect.top)
      ..scale(rect.width / _area.width, rect.height / _area.height)
      ..translate(-_area.left, -_area.top);
    _surface.paint(canvas);
    canvas.restore();
  }

  /// An image of the picture, [width] by [height] pixels.
  Future<Image> toImage(int width, int height) async {
    final recorder = PictureRecorder();
    paint(
      Canvas(recorder),
      Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    );
    final picture = recorder.endRecording();
    try {
      return await picture.toImage(width, height);
    } finally {
      picture.dispose();
    }
  }

  /// Frees the picture, which draws nothing afterwards.
  void dispose() {
    if (!_disposed) {
      _disposed = true;
      _surface.dispose();
    }
  }
}

const int _emfHeader = 88;
const int _emfNameAt = 40;
const int _emfName = 0x464D4520;
const int _wmfHeader = 18;
const int _placeableKey = 0x9AC6CDD7;
const int _placeableHead = 22;
