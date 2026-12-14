@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:document_viewer_plus/src/platform/platform.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:web/web.dart' as web;

// Run with: flutter test --platform chrome test/web/share_test.dart
void main() {
  test('a browser that cannot share a file downloads it from a blob', () async {
    String? downloaded;
    String? href;
    void onClick(web.Event event) {
      final target = event.target;
      if (target == null || !target.isA<web.HTMLAnchorElement>()) {
        return;
      }
      final name = target.getProperty<JSString>('download'.toJS).toDart;
      if (name.isEmpty) {
        return;
      }
      downloaded = name;
      href = target.getProperty<JSString>('href'.toJS).toDart;
      event.preventDefault();
    }

    final listener = onClick.toJS;
    web.document.addEventListener('click', listener);
    addTearDown(() => web.document.removeEventListener('click', listener));

    await shareDocumentBytes(
      bytes: Uint8List.fromList(const [1, 2, 3]),
      name: 'notes.pdf',
      mimeType: 'application/pdf',
    );
    expect(downloaded, 'notes.pdf');
    expect(href, startsWith('blob:'));
  });
}
