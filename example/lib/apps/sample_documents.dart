import 'package:document_viewer_plus/document_viewer_plus.dart';
import 'package:flutter/services.dart';

/// A document the example apps show: a name for people and its contents.
typedef SampleDocument = ({String title, DocumentSource source});

/// The sample files, with the names the example apps give them.
const Map<String, String> _files = {
  'article.pdf': 'Rainwater at home.pdf',
  'features.docx': 'Harbor guide.docx',
  'colorful.pptx': 'Color Studio.pptx',
  'features.xlsx': 'Sales 2026.xlsx',
  'sample.md': 'Garden guide.md',
  'sample.txt': 'Meadow notes.txt',
};

/// Loads the bundled sample files this platform can show.
///
/// Your app has its own documents instead, for example
/// `DocumentSource.file(path)` or `DocumentSource.network(uri)`.
Future<List<SampleDocument>> loadSampleDocuments() async => [
  for (final MapEntry(key: file, value: title) in _files.entries)
    if (DocumentRenderer.isSupported(DocumentFormat.docx) ||
        !file.endsWith('.docx'))
      (
        title: title,
        source: DocumentSource.bytes(
          (await rootBundle.load('assets/documents/$file')).buffer
              .asUint8List(),
          name: title,
          id: 'sample-$file',
        ),
      ),
];
