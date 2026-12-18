@TestOn('browser')
library;

import 'package:document_viewer_plus/src/rendering/xlsx/xls_records.dart';
import 'package:flutter_test/flutter_test.dart';

// Run with: flutter test --platform chrome test/web
void main() {
  test('packed numbers keep their sign in a browser', () {
    expect(xlsCompactNumber(0xFFFFFFF6), -3);
    expect(xlsCompactNumber(0xFFFFF4AF), -7.25);
    expect(xlsCompactNumber(0x80000002), -536870912);
    expect(xlsCompactNumber(0x7FFFFFFE), 536870911);
    expect(xlsCompactNumber(725 * 4 + 3), 7.25);
    expect(xlsCompactNumber(0x40290000), 12.5);
    expect(xlsCompactNumber(0xC0290000), -12.5);
  });
}
