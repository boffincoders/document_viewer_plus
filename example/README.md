# document_viewer_plus examples

Open PDF, Word, Excel, PowerPoint, CSV, text and Markdown files in a Flutter
app. [Try it in the browser](https://boffincoders.github.io/document_viewer_plus/demo/).

## The shortest example

```dart
import 'package:document_viewer_plus/document_viewer_plus.dart';
import 'package:material_ui/material_ui.dart';

void main() => runApp(
  MaterialApp(
    home: Scaffold(
      body: DocumentViewer.network(
        uri: Uri.parse('https://example.com/report.pdf'),
        toolbar: const DocumentToolbarOptions(title: 'report.pdf'),
      ),
    ),
  ),
);
```

Use `DocumentViewer.file(path: path)` for a file on the device and
`DocumentViewer.bytes(bytes: bytes)` for a document in memory.

## Apps to copy

Each app is one file in `lib/apps` and runs on its own:

```bash
flutter run -t lib/apps/chat_app.dart
```

| File | Shows how to |
| --- | --- |
| `library_app.dart` | Show covers and progress, and reopen a document where the reader left it |
| `chat_app.dart` | Preview a document in a message and open it on tap |
| `search_app.dart` | Search every document at once and open a result at its match |
| `review_app.dart` | Pin notes and put stamps on a page, drag them, and change their color, style and size |

## The full gallery

`flutter run` opens a gallery of thumbnails with a full viewer: page
navigation, zoom, search, summary, overlays, passwords, error states, and
opening a file or a URL. The grid button at the top lists the apps above.

The documents in `assets/documents/` are made by
`scripts/generate_fixtures.py` in the package repository. The password of
`encrypted.pdf` is `secret`.
