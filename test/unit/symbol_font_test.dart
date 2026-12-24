import 'package:document_viewer_plus/src/rendering/office/symbol_font.dart';
import 'package:document_viewer_plus/src/rendering/ooxml/xml_tree.dart';
import 'package:document_viewer_plus/src/rendering/pptx/pptx_style.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('symbols keep the length of the text', () {
    expect(plainSymbols('a \uF0E0 b\uF0DF', symbolFont: false), 'a → b←');
    expect(plainSymbols('\u00FC J', symbolFont: true), '✓ ☺');
    expect(plainSymbols('\uF021', symbolFont: false), '•');
  });

  group('text on slides', () {
    String read(String properties, String text) {
      final reader = PptxTextReader(
        const {},
        const [],
        const Color(0xFF000000),
        fontScale: 1,
        lineCut: 0,
        link: (_) => null,
        fonts: const {},
      );
      final node = parseXmlTree(
        '<a:p><a:r><a:rPr>$properties</a:rPr><a:t>$text</a:t></a:r></a:p>',
      )!;
      return reader.paragraphs([node], 0).text;
    }

    test('in a symbol font is readable', () {
      expect(read('<a:latin typeface="Wingdings"/>', 'àü'), '→✓');
    });

    test('that is one symbol becomes an ordinary character', () {
      expect(read('<a:sym typeface="Wingdings"/>', 'à'), '→');
      expect(read('<a:sym typeface="Arial"/>', 'à'), 'à');
    });

    test('after a symbol stays as it is', () {
      expect(read('<a:sym typeface="Wingdings"/>', ' à Paris'), ' à Paris');
    });
  });
}
