import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'stop_words.dart';

/// One sentence chosen for a [DocumentSummary].
@immutable
class SummarySentence {
  /// Creates a summary sentence.
  const SummarySentence({
    required this.text,
    required this.position,
    required this.score,
    this.pageIndex,
  });

  /// The sentence as it appears in the document, on one line.
  final String text;

  /// The zero-based page the sentence starts on, when known.
  final int? pageIndex;

  /// The sentence's zero-based position among all sentences of the text.
  final int position;

  /// How representative the sentence is; higher is more representative.
  /// Only meaningful relative to other sentences of the same summary.
  final double score;

  @override
  bool operator ==(Object other) =>
      other is SummarySentence &&
      other.text == text &&
      other.pageIndex == pageIndex &&
      other.position == position &&
      other.score == score;

  @override
  int get hashCode => Object.hash(text, pageIndex, position, score);

  @override
  String toString() => 'SummarySentence(page: $pageIndex, "$text")';
}

/// An extractive summary: the most representative sentences of a text, in
/// reading order, plus its keywords.
@immutable
class DocumentSummary {
  /// Creates a summary.
  DocumentSummary({
    required List<SummarySentence> sentences,
    required List<String> keywords,
    required this.sentenceCount,
  }) : sentences = List.unmodifiable(sentences),
       keywords = List.unmodifiable(keywords);

  /// The chosen sentences in the order they appear in the document.
  final List<SummarySentence> sentences;

  /// The most important words, most important first, in lower case.
  final List<String> keywords;

  /// How many sentences the source text had.
  final int sentenceCount;

  /// The chosen sentences joined with spaces.
  String get text => sentences.map((s) => s.text).join(' ');

  /// Whether no sentence was chosen (the text had no usable sentences).
  bool get isEmpty => sentences.isEmpty;

  @override
  String toString() =>
      'DocumentSummary(${sentences.length} of $sentenceCount sentences)';
}

/// Summarises text by picking its most representative sentences.
///
/// The summarizer is extractive: it never rewrites text, it selects whole
/// sentences. It runs offline in pure Dart and is deterministic: the same
/// text always gives the same summary.
///
/// ```dart
/// const summarizer = DocumentSummarizer();
/// final summary = summarizer.summarize(longText, maxSentences: 3);
/// print(summary.text);
/// print(summary.keywords);
/// ```
///
/// Each word is weighted by how often it occurs, discounted when it appears
/// in most sentences. A sentence scores the sum of its distinct words'
/// weights, normalised for length, with a small bonus for opening sentences.
/// Sentences that repeat an already chosen sentence are skipped.
///
/// Stop words default to English. For other languages pass your own list;
/// sentence splitting understands `.`, `!`, `?` and their full-width forms.
class DocumentSummarizer {
  /// Creates a summarizer.
  const DocumentSummarizer({
    this.stopWords = englishStopWords,
    this.minSentenceWords = defaultMinSentenceWords,
    this.maxSentenceWords = defaultMaxSentenceWords,
    this.keywordCount = defaultKeywordCount,
  }) : assert(minSentenceWords > 0, 'minSentenceWords must be positive'),
       assert(
         maxSentenceWords >= minSentenceWords,
         'maxSentenceWords must be at least minSentenceWords',
       );

  /// Default [minSentenceWords].
  static const int defaultMinSentenceWords = 5;

  /// Default [maxSentenceWords].
  static const int defaultMaxSentenceWords = 80;

  /// Default [keywordCount].
  static const int defaultKeywordCount = 8;

  /// The default number of sentences in a summary.
  static const int defaultMaxSentences = 5;

  /// Words ignored when weighing sentences, in lower case.
  final Set<String> stopWords;

  /// Sentences with fewer words (such as headings) are never chosen.
  final int minSentenceWords;

  /// Sentences with more words (usually extraction noise) are never chosen.
  final int maxSentenceWords;

  /// How many keywords to return.
  final int keywordCount;

  /// Summarises [text] in at most [maxSentences] sentences.
  DocumentSummary summarize(
    String text, {
    int maxSentences = defaultMaxSentences,
  }) => summarizePages([text], maxSentences: maxSentences, trackPages: false);

  /// Summarises a document given as page texts, recording the page of each
  /// chosen sentence.
  DocumentSummary summarizePages(
    List<String> pages, {
    int maxSentences = defaultMaxSentences,
    @visibleForTesting bool trackPages = true,
  }) {
    if (maxSentences < 1) {
      throw ArgumentError.value(maxSentences, 'maxSentences', 'must be >= 1');
    }
    final sentences = <_Sentence>[];
    for (var page = 0; page < pages.length; page++) {
      for (final text in splitSentences(pages[page])) {
        sentences.add(
          _Sentence(
            text: text,
            pageIndex: trackPages ? page : null,
            position: sentences.length,
            tokens: tokenize(text, stopWords),
            wordCount: _wordCount(text),
          ),
        );
      }
    }
    final candidates = sentences
        .where(
          (s) =>
              s.wordCount >= minSentenceWords &&
              s.wordCount <= maxSentenceWords &&
              s.tokens.isNotEmpty,
        )
        .toList();
    if (candidates.isEmpty) {
      return DocumentSummary(
        sentences: const [],
        keywords: const [],
        sentenceCount: sentences.length,
      );
    }

    final weights = _wordWeights(candidates);
    for (final sentence in candidates) {
      sentence.score = _score(sentence, weights, candidates.length);
    }

    final ranked = [...candidates]
      ..sort((a, b) {
        final byScore = b.score.compareTo(a.score);
        return byScore != 0 ? byScore : a.position.compareTo(b.position);
      });
    final chosen = <_Sentence>[];
    for (final sentence in ranked) {
      if (chosen.length >= maxSentences) {
        break;
      }
      final repeats = chosen.any(
        (other) => _overlap(sentence.tokens, other.tokens) > _maxOverlap,
      );
      if (!repeats) {
        chosen.add(sentence);
      }
    }
    chosen.sort((a, b) => a.position.compareTo(b.position));

    final keywords = weights.keys.toList()
      ..sort((a, b) {
        final byWeight = weights[b]!.compareTo(weights[a]!);
        return byWeight != 0 ? byWeight : a.compareTo(b);
      });
    return DocumentSummary(
      sentences: [
        for (final s in chosen)
          SummarySentence(
            text: s.text,
            pageIndex: s.pageIndex,
            position: s.position,
            score: s.score,
          ),
      ],
      keywords: keywords.take(keywordCount).toList(),
      sentenceCount: sentences.length,
    );
  }

  /// Opening sentences usually state the topic; they get this bonus.
  static const double _leadBonus = 0.15;

  /// The share of sentences that counts as the opening.
  static const double _leadShare = 0.1;

  /// Sentences sharing more than this share of words are repeats.
  static const double _maxOverlap = 0.6;

  /// Term frequency, normalised to the most frequent word, times an
  /// inverse sentence frequency.
  Map<String, double> _wordWeights(List<_Sentence> sentences) {
    final counts = <String, int>{};
    final sentenceFrequency = <String, int>{};
    for (final sentence in sentences) {
      for (final token in sentence.tokens) {
        counts[token] = (counts[token] ?? 0) + 1;
      }
      for (final token in sentence.tokens.toSet()) {
        sentenceFrequency[token] = (sentenceFrequency[token] ?? 0) + 1;
      }
    }
    final maxCount = counts.values.reduce(math.max);
    final total = sentences.length;
    return {
      for (final entry in counts.entries)
        entry.key:
            (entry.value / maxCount) *
            math.log(1 + total / sentenceFrequency[entry.key]!),
    };
  }

  double _score(
    _Sentence sentence,
    Map<String, double> weights,
    int candidateCount,
  ) {
    final distinct = sentence.tokens.toSet();
    final sum = distinct.fold<double>(0, (total, t) => total + weights[t]!);
    final lengthNormalised = sum / math.sqrt(sentence.tokens.length);
    final leadCutoff = math.max(1, (candidateCount * _leadShare).ceil());
    final isLead = sentence.position < leadCutoff;
    return lengthNormalised * (isLead ? 1 + _leadBonus : 1);
  }
}

class _Sentence {
  _Sentence({
    required this.text,
    required this.pageIndex,
    required this.position,
    required this.tokens,
    required this.wordCount,
  });

  final String text;
  final int? pageIndex;
  final int position;
  final List<String> tokens;
  final int wordCount;
  double score = 0;
}

double _overlap(List<String> a, List<String> b) {
  final setA = a.toSet();
  final setB = b.toSet();
  final union = setA.union(setB).length;
  return union == 0 ? 0 : setA.intersection(setB).length / union;
}

final RegExp _wordPattern = RegExp(
  r"[\p{L}\p{N}][\p{L}\p{N}'’-]*",
  unicode: true,
);

int _wordCount(String text) => _wordPattern.allMatches(text).length;

/// Lower-cased content words of [text] with simple plural folding, without
/// [stopWords], numbers and one-letter words.
List<String> tokenize(String text, Set<String> stopWords) {
  final tokens = <String>[];
  for (final match in _wordPattern.allMatches(text.toLowerCase())) {
    var word = match.group(0)!.replaceAll(RegExp("['’]s\$"), '');
    word = word.replaceAll(RegExp("['’-]+\$"), '');
    if (word.length < 2 ||
        stopWords.contains(word) ||
        RegExp(r'^\p{N}+$', unicode: true).hasMatch(word)) {
      continue;
    }
    tokens.add(_fold(word));
  }
  return tokens;
}

/// Folds simple English plurals so "tanks" and "tank" count as one word.
String _fold(String word) {
  if (word.length > 4 && word.endsWith('ies')) {
    return '${word.substring(0, word.length - 3)}y';
  }
  if (word.length > 3 &&
      word.endsWith('s') &&
      !word.endsWith('ss') &&
      !word.endsWith('us') &&
      !word.endsWith('is')) {
    return word.substring(0, word.length - 1);
  }
  return word;
}

/// Common abbreviations that end with a period but not a sentence.
const Set<String> _abbreviations = {
  'mr',
  'mrs',
  'ms',
  'dr',
  'prof',
  'sr',
  'jr',
  'st',
  'vs',
  'etc',
  'e.g',
  'i.e',
  'fig',
  'no',
  'vol',
  'pp',
  'inc',
  'ltd',
  'co',
  'corp',
  'approx',
  'jan',
  'feb',
  'mar',
  'apr',
  'jun',
  'jul',
  'aug',
  'sep',
  'sept',
  'oct',
  'nov',
  'dec',
};

/// Lines with at most this many words and no final punctuation are treated
/// as headings, not as the start of the next sentence.
const int _headingMaxWords = 8;

final RegExp _endPunctuation = RegExp(r'[.!?:;,。！？]$');
final RegExp _startsLowerCase = RegExp(r'^\p{Ll}', unicode: true);

/// Splits text extracted from a document into sentences.
///
/// Joins words hyphenated across line breaks, treats short unpunctuated
/// lines as headings, and avoids splitting after common abbreviations,
/// initials and decimal numbers.
List<String> splitSentences(String text) {
  final normalized = text
      .replaceAll('\r\n', '\n')
      .replaceAllMapped(
        RegExp(r'(\p{Ll})-\n(\p{Ll})', unicode: true),
        (match) => '${match[1]}${match[2]}',
      );
  final blocks = <String>[];
  final buffer = StringBuffer();
  void flush() {
    final block = buffer.toString().trim();
    if (block.isNotEmpty) {
      blocks.add(block);
    }
    buffer.clear();
  }

  final lines = [for (final line in normalized.split('\n')) line.trim()];
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (line.isEmpty) {
      flush();
      continue;
    }
    final next = i + 1 < lines.length ? lines[i + 1] : '';
    // A heading is a short, unpunctuated first line followed by a new
    // sentence; a short line followed by lower case is a wrapped sentence.
    final isHeading =
        buffer.isEmpty &&
        _wordCount(line) <= _headingMaxWords &&
        !_endPunctuation.hasMatch(line) &&
        !_startsLowerCase.hasMatch(next);
    buffer
      ..write(buffer.isEmpty ? '' : ' ')
      ..write(line);
    if (isHeading) {
      flush();
    }
  }
  flush();

  final sentences = <String>[];
  for (final block in blocks) {
    sentences.addAll(_splitBlock(block.replaceAll(RegExp(r'\s+'), ' ')));
  }
  return sentences;
}

final RegExp _boundary = RegExp(r'''([.!?。！？]+["'”’)\]]*)\s+''');

List<String> _splitBlock(String block) {
  final sentences = <String>[];
  var start = 0;
  for (final match in _boundary.allMatches(block)) {
    final end = match.end;
    final before = block.substring(start, match.start);
    final next = end < block.length ? block[end] : '';
    if (match.group(1)!.startsWith('.') && !_endsSentence(before, next)) {
      continue;
    }
    final sentence = block.substring(start, end).trim();
    if (sentence.isNotEmpty) {
      sentences.add(sentence);
    }
    start = end;
  }
  final rest = block.substring(start).trim();
  if (rest.isNotEmpty) {
    sentences.add(rest);
  }
  return sentences;
}

bool _endsSentence(String before, String next) {
  final lastWord = RegExp(r'(\S+)$').firstMatch(before)?.group(1) ?? '';
  final bare = lastWord.toLowerCase().replaceAll(RegExp(r'^[("“‘]+'), '');
  if (_abbreviations.contains(bare)) {
    return false;
  }
  // Initials such as "J." or "U.S." and lowercase continuations.
  if (RegExp(
        r'^(\p{L}\.)*\p{Lu}$',
        unicode: true,
      ).hasMatch(bare.toUpperCase()) &&
      lastWord.length <= 3) {
    return false;
  }
  return next.isEmpty || !RegExp(r'\p{Ll}', unicode: true).hasMatch(next);
}
