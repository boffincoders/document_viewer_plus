import 'dart:convert';

import 'package:document_viewer_plus/document_viewer_plus.dart';
import 'package:document_viewer_plus/src/platform/docx_surface.dart';
import 'package:document_viewer_plus/src/platform/docx_surface_webview.dart';
import 'package:document_viewer_plus/src/platform/platform.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers.dart';

void main() {
  group('isDocxViewerUrl', () {
    test('allows only the bundled viewer page', () {
      for (final url in [
        'file:///android_asset/flutter_assets/$docxViewerAsset',
        'file:///private/var/containers/App.app/Frameworks/App.framework/'
            'flutter_assets/$docxViewerAsset',
      ]) {
        expect(isDocxViewerUrl(url), isTrue, reason: url);
      }
      for (final url in [
        'https://example.com/',
        'https://evil.example/$docxViewerAsset',
        'file:///android_asset/flutter_assets/$docxViewerAsset?x=1',
        'file:///android_asset/flutter_assets/$docxViewerAsset#top',
        'file:///etc/hosts',
        'javascript:alert(1)',
        'about:blank',
        ':::',
      ]) {
        expect(isDocxViewerUrl(url), isFalse, reason: url);
      }
    });
  });

  group('jsStringLiteral', () {
    test('escapes quotes, backslashes, line breaks and controls', () {
      expect(jsStringLiteral('plain'), "'plain'");
      expect(jsStringLiteral("it's"), r"'it\'s'");
      expect(jsStringLiteral(r'a\b'), r"'a\\b'");
      expect(jsStringLiteral('a\nb\rc'), r"'a\nb\rc'");
      expect(jsStringLiteral('  '), r"'  '");
      expect(jsStringLiteral('\u0001'), r"'\u0001'");
    });

    test('round-trips JSON through the literal', () {
      const value = {'text': "line\nquote' back\\slash   </script>", 'n': 1};
      final literal = jsStringLiteral(jsonEncode(value));
      // A JSON string literal with the same escapes decodes to the same text.
      final asJson =
          '"${literal.substring(1, literal.length - 1).replaceAll(r"\'", "'").replaceAll('"', r'\"')}"';
      expect(jsonDecode(jsonDecode(asJson) as String), value);
    });
  });

  group('platform (dart:io)', () {
    test('reads whole files and maps missing files', () async {
      expect(await readFileBytes(fixturePath('sample.docx')), isNotEmpty);
      await expectLater(
        readFileBytes(fixturePath('missing.docx')),
        throwsA(
          isA<DocumentException>().having(
            (e) => e.code,
            'code',
            DocumentErrorCode.fileNotFound,
          ),
        ),
      );
    });
  });

  test('DocumentPageOverlay is a value type', () {
    const a = DocumentPageOverlay(pageIndex: 2, size: Size(10, 20));
    const b = DocumentPageOverlay(pageIndex: 2, size: Size(10, 20));
    const c = DocumentPageOverlay(pageIndex: 3, size: Size(10, 20));
    expect(a, b);
    expect(a.hashCode, b.hashCode);
    expect(a, isNot(c));
  });

  group('page background', () {
    test('cssColor writes rgba with 0-255 channels', () {
      expect(cssColor(const Color(0xFFE5E5E5)), 'rgba(229, 229, 229, 1.0)');
      expect(cssColor(const Color(0x00000000)), 'rgba(0, 0, 0, 0.0)');
    });

    test('paintBackgroundScript sets the root background', () {
      expect(
        paintBackgroundScript(const Color(0xFF102030)),
        "document.documentElement.style.background = 'rgba(16, 32, 48, 1.0)'",
      );
    });
  });
}
