import 'package:document_viewer_plus/document_viewer_plus.dart';
import 'package:document_viewer_plus/src/summary/document_summarizer.dart';
import 'package:flutter_test/flutter_test.dart';

const String _solar = '''
Solar Panels at Home
Solar panels turn sunlight into electricity for the home. Panels on a south
facing roof produce the most electricity in most northern countries. Many
families install solar panels to lower their electricity bills each month.
The weather was pleasant on the day of the visit. Batteries store solar
electricity for use in the evening when panels produce nothing. Without a
battery, extra electricity from the panels flows back to the grid. Some
utilities pay families for the electricity their solar panels send to the grid.
''';

void main() {
  const summarizer = DocumentSummarizer();

  group('splitSentences', () {
    test('splits on sentence punctuation', () {
      expect(splitSentences('One two. Three four! Five six? Seven'), [
        'One two.',
        'Three four!',
        'Five six?',
        'Seven',
      ]);
    });

    test('keeps abbreviations, initials and numbers together', () {
      expect(
        splitSentences('Dr. Smith met J. R. Doe at 3.5 km, e.g. near town.'),
        hasLength(1),
      );
    });

    test('joins wrapped lines and hyphenated words', () {
      expect(splitSentences('A long sen-\ntence that\nwraps.'), [
        'A long sentence that wraps.',
      ]);
    });

    test('treats short unpunctuated lines as headings', () {
      expect(splitSentences('Costs and Savings\nPrices fell this year.'), [
        'Costs and Savings',
        'Prices fell this year.',
      ]);
    });

    test('handles full-width punctuation and blank text', () {
      expect(splitSentences('第一。 第二！ 第三'), hasLength(3));
      expect(splitSentences('  \n '), isEmpty);
    });
  });

  test('tokenize drops stop words and folds plurals', () {
    expect(
      tokenize('The batteries and the panels were charged', {
        'the',
        'and',
        'were',
      }),
      ['battery', 'panel', 'charged'],
    );
  });

  group('DocumentSummarizer', () {
    test('picks representative sentences in reading order', () {
      final summary = summarizer.summarize(_solar, maxSentences: 2);
      expect(summary.sentences, hasLength(2));
      expect(summary.sentenceCount, greaterThan(2));
      final positions = [for (final s in summary.sentences) s.position];
      expect(positions, orderedEquals([...positions]..sort()));
      expect(summary.text, isNot(contains('weather')));
      expect(summary.keywords, containsAll(['solar', 'electricity', 'panel']));
      expect(summary.keywords.length, lessThanOrEqualTo(8));
      expect(summary.sentences.first.pageIndex, isNull);
      expect(summary.isEmpty, isFalse);
    });

    test('is deterministic', () {
      expect(
        summarizer.summarize(_solar).sentences,
        summarizer.summarize(_solar).sentences,
      );
    });

    test('never picks headings or near-duplicates', () {
      const repeated =
          'Solar panels lower electricity bills for families. '
          'Solar panels lower electricity bills for many families. '
          'Batteries store solar electricity for the evening hours.';
      final summary = summarizer.summarize(
        'Solar Panels\n$repeated',
        maxSentences: 3,
      );
      expect(
        summary.sentences.map((s) => s.text),
        isNot(contains('Solar Panels')),
      );
      expect(
        summary.sentences.where((s) => s.text.contains('bills')),
        hasLength(1),
      );
    });

    test('records pages', () {
      final summary = summarizer.summarizePages([
        'Solar panels turn sunlight into electricity for homes.',
        'Batteries store solar electricity for the evening hours.',
      ]);
      expect(summary.sentences.map((s) => s.pageIndex), [0, 1]);
    });

    test('empty text gives an empty summary', () {
      final summary = summarizer.summarize('');
      expect(summary.isEmpty, isTrue);
      expect(summary.text, isEmpty);
      expect(summary.keywords, isEmpty);
      expect(summary.sentenceCount, 0);
    });

    test('custom stop words and limits apply', () {
      const custom = DocumentSummarizer(
        stopWords: {...englishStopWords, 'solar'},
        keywordCount: 2,
        minSentenceWords: 3,
        maxSentenceWords: 30,
      );
      final summary = custom.summarize(_solar);
      expect(summary.keywords, hasLength(2));
      expect(summary.keywords, isNot(contains('solar')));
    });

    test('rejects a non-positive maxSentences', () {
      expect(
        () => summarizer.summarize(_solar, maxSentences: 0),
        throwsArgumentError,
      );
    });

    test('values compare by content', () {
      final a = summarizer.summarize(_solar);
      final b = summarizer.summarize(_solar);
      expect(a.sentences.first, b.sentences.first);
      expect(a.sentences.first.hashCode, b.sentences.first.hashCode);
      expect(a.sentences.first.toString(), startsWith('SummarySentence('));
      expect(a.toString(), startsWith('DocumentSummary('));
    });
  });
}
