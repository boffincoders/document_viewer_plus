import 'package:document_viewer_plus/src/models/document_text.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('DocumentText', () {
    test('joins pages and detects text', () {
      final text = DocumentText(['One', '', 'Three']);
      expect(text.fullText, 'One\n\n\n\nThree');
      expect(text.hasText, isTrue);
      expect(DocumentText([' ', '\n']).hasText, isFalse);
      expect(() => text.pages.add('x'), throwsUnsupportedError);
      expect(text, DocumentText(['One', '', 'Three']));
      expect(text.hashCode, DocumentText(['One', '', 'Three']).hashCode);
      expect(text, isNot(DocumentText(['One'])));
      expect(text.toString(), 'DocumentText(3 pages)');
    });
  });

  group('searchPattern', () {
    test('is null for blank queries', () {
      expect(searchPattern(''), isNull);
      expect(searchPattern('   '), isNull);
    });

    test('escapes special characters and joins words with whitespace', () {
      final pattern = searchPattern(r'a.b (c)?')!;
      expect(pattern.hasMatch('a.b (c)?'), isTrue);
      expect(pattern.hasMatch('axb (c)?'), isFalse);
      expect(pattern.hasMatch('a.b\n  (c)?'), isTrue);
      expect(pattern.isCaseSensitive, isFalse);
      expect(searchPattern('x', caseSensitive: true)!.isCaseSensitive, isTrue);
    });
  });

  group('findMatches', () {
    const pages = ['The cat sat.', 'No match here.', 'CAT and\ncat food'];

    test('finds matches across pages in order, ignoring case', () {
      final matches = findMatches(pages, 'cat');
      expect(
        [for (final m in matches) (m.pageIndex, m.start, m.text)],
        [(0, 4, 'cat'), (2, 0, 'CAT'), (2, 8, 'cat')],
      );
      expect(matches.first.end, 7);
    });

    test('respects case sensitivity and maxMatches', () {
      expect(findMatches(pages, 'CAT', caseSensitive: true), hasLength(1));
      expect(findMatches(pages, 'cat', maxMatches: 2), hasLength(2));
    });

    test('matches phrases across line breaks', () {
      final matches = findMatches(pages, 'and cat');
      expect(matches.single.text, 'and\ncat');
      expect(matches.single.context, 'CAT and cat food');
    });

    test('returns nothing for a blank query', () {
      expect(findMatches(pages, ' '), isEmpty);
    });

    test('matches are values', () {
      final a = findMatches(pages, 'cat').first;
      final b = findMatches(pages, 'cat').first;
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a.toString(), 'DocumentSearchMatch(page: 0, 4..7, "cat")');
    });
  });

  test('contextAround trims long text with ellipses', () {
    final text = '${'a' * 60} target ${'b' * 60}';
    final start = text.indexOf('target');
    final context = contextAround(text, start, start + 6);
    expect(context, startsWith('…'));
    expect(context, endsWith('…'));
    expect(context, contains('target'));
    expect(contextAround('short target', 6, 12), 'short target');
  });
}
