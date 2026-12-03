import 'package:document_viewer_plus/document_viewer_plus.dart';
import 'package:document_viewer_plus/src/rendering/rendering_engine.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => RenderingEngine.instance = testEngine());
  tearDown(() => RenderingEngine.instance = null);

  final sample = DocumentSource.file(fixturePath('sample.pdf'));

  test('thumbnail and inspect use the shared engine', () async {
    final png = await DocumentRenderer.thumbnail(
      source: sample,
      maxWidth: 60,
      maxHeight: 80,
    );
    expect(png.sublist(0, 4), [137, 80, 78, 71]);
    final info = await DocumentRenderer.inspect(sample);
    expect(info.pageCount, 3);
    expect(info.format, DocumentFormat.pdf);
  });

  test('extractText, search and summarize use the shared engine', () async {
    final article = DocumentSource.file(fixturePath('article.pdf'));
    final text = await DocumentRenderer.extractText(article);
    expect(text.pages, hasLength(3));
    final matches = await DocumentRenderer.search(
      article,
      'pilot town',
      maxMatches: 2,
    );
    expect(matches, hasLength(2));
    expect(matches.first.context, contains('pilot town'));
    final summary = await DocumentRenderer.summarize(
      article,
      maxSentences: 2,
      summarizer: const DocumentSummarizer(keywordCount: 3),
    );
    expect(summary.sentences, hasLength(2));
    expect(summary.keywords, hasLength(3));
  });

  test('reports supported formats and capabilities', () {
    expect(DocumentRenderer.isSupported(DocumentFormat.pdf), isTrue);
    expect(DocumentRenderer.isSupported(DocumentFormat.docx), isFalse);
    expect(DocumentRenderer.capabilitiesOf(DocumentFormat.pdf).zoom, isTrue);
    expect(
      DocumentRenderer.capabilitiesOf(DocumentFormat.docx),
      DocumentCapabilities.none,
    );
  });

  test('configure and clearCache', () async {
    const config = DocumentRendererConfig(memoryCacheBytes: 1024);
    DocumentRenderer.configure(config);
    expect(DocumentRenderer.config, config);
    expect(RenderingEngine.instance.memoryCache.maxBytes, 1024);
    await DocumentRenderer.thumbnail(source: sample, maxWidth: 8, maxHeight: 8);
    await DocumentRenderer.clearCache();
    expect(RenderingEngine.instance.memoryCache.length, 0);
  });
}
