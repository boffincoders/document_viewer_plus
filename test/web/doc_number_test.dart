@TestOn('browser')
library;

import 'dart:typed_data';

import 'package:document_viewer_plus/src/rendering/doc/doc_binary.dart';
import 'package:document_viewer_plus/src/rendering/office/office_bytes.dart';
import 'package:flutter_test/flutter_test.dart';

// Run with: flutter test --platform chrome test/web
void main() {
  test('numbers of Word files keep their size and sign in a browser', () {
    final bytes = Uint8List.fromList([0x77, 0xFF, 0xFF, 0xFF, 0x00, 0x80]);
    // List ids above 2^31, as Word writes them.
    expect(leUint32(bytes, 0), 4294967159);
    expect(leInt16(bytes, 2), -1);
    expect(leInt16(bytes, 4), -32768);
    final sprms = Uint8List.fromList([0x0F, 0x84, 0x30, 0xF8]);
    expect(docSprms(sprms).single.code, 0x840F);
    expect(leInt16(docSprms(sprms).single.operand, 0), -2000);
  });
}
