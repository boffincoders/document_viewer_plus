@TestOn('browser')
library;

import 'dart:typed_data';
import 'dart:ui';

import 'package:document_viewer_plus/src/rendering/drawing/metafile_picture.dart';
import 'package:flutter_test/flutter_test.dart';

// Run with: flutter test --platform chrome test/web
void main() {
  testWidgets('stock objects and drawings are read in a browser', (
    tester,
  ) async {
    final bytes = ByteData(200);
    void put(int at, List<int> values) {
      for (final (i, value) in values.indexed) {
        bytes.setUint32(at + i * 4, value, Endian.little);
      }
    }

    // Ten by ten pixels, a black brush named above 2^31, and a rectangle.
    put(0, [1, 88, 0, 0, 9, 9, 0, 0, 250, 250, 0x464D4520, 0x10000]);
    put(72, [1280, 1024, 320, 256]);
    put(88, [37, 12, 0x80000004]);
    put(100, [37, 12, 0x80000008]);
    put(112, [43, 24, 0, 0, 10, 10]);
    put(136, [14, 20, 0, 16, 20]);
    await tester.runAsync(() async {
      final picture = MetafilePicture.parse(bytes.buffer.asUint8List())!;
      final image = await picture.toImage(10, 10);
      final data = (await image.toByteData(format: ImageByteFormat.rawRgba))!;
      expect(data.getUint32(4 * 55), 0x000000FF);
      image.dispose();
      picture.dispose();
    });
  });
}
