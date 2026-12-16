/// A chat with document attachments: a preview in the bubble, and the whole
/// document on tap.
///
/// Run it on its own with `flutter run -t lib/apps/chat_app.dart`.
library;

import 'package:document_viewer_plus/document_viewer_plus.dart';
import 'package:material_ui/material_ui.dart';

import 'sample_documents.dart';

void main() => runApp(
  MaterialApp(
    title: 'Chat with attachments',
    theme: ThemeData(colorSchemeSeed: const Color(0xFF1565C0)),
    home: const ChatPage(),
  ),
);

/// One message: text, or a document.
typedef _Message = ({bool mine, String? text, SampleDocument? document});

/// A conversation.
class ChatPage extends StatefulWidget {
  /// Creates the page.
  const ChatPage({super.key});

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final TextEditingController _text = TextEditingController();
  final List<_Message> _messages = [
    (mine: false, text: 'Can you send me the latest files?', document: null),
  ];
  List<SampleDocument> _documents = const [];
  int _next = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final documents = await loadSampleDocuments();
    if (mounted) {
      setState(() => _documents = documents);
      _attach();
    }
  }

  void _add(_Message message) => setState(() => _messages.add(message));

  /// Sends the next sample. An app would open a file picker here and make a
  /// `DocumentSource.file` from the chosen path.
  void _attach() => _add((
    mine: true,
    text: null,
    document: _documents[_next++ % _documents.length],
  ));

  void _send() {
    final text = _text.text.trim();
    if (text.isNotEmpty) {
      _add((mine: true, text: text, document: null));
      _text.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Project team')),
      body: Column(
        children: [
          Expanded(
            child: ListView.builder(
              reverse: true,
              padding: const EdgeInsets.all(12),
              itemCount: _messages.length,
              itemBuilder: (context, index) =>
                  _Bubble(message: _messages[_messages.length - 1 - index]),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Attach a document',
                    icon: const Icon(Icons.attach_file),
                    onPressed: _documents.isEmpty ? null : _attach,
                  ),
                  Expanded(
                    child: TextField(
                      controller: _text,
                      decoration: const InputDecoration(hintText: 'Message'),
                      onSubmitted: (_) => _send(),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Send',
                    icon: const Icon(Icons.send),
                    onPressed: _send,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.message});

  final _Message message;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final document = message.document;
    return Align(
      alignment: message.mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Card(
        color: message.mine
            ? colors.primaryContainer
            : colors.surfaceContainerHighest,
        clipBehavior: Clip.antiAlias,
        child: document != null
            ? _Attachment(document: document)
            : Padding(
                padding: const EdgeInsets.all(12),
                child: Text(message.text!),
              ),
      ),
    );
  }
}

class _Attachment extends StatelessWidget {
  const _Attachment({required this.document});

  final SampleDocument document;

  static const double _width = 240;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      key: ValueKey('attachment-${document.title}'),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            body: DocumentViewer(
              source: document.source,
              toolbar: DocumentToolbarOptions(title: document.title),
            ),
          ),
        ),
      ),
      child: SizedBox(
        width: _width,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: DocumentThumbnail(
                source: document.source,
                width: _width,
                height: 180,
                semanticLabel: 'First page of ${document.title}',
              ),
            ),
            ListTile(
              dense: true,
              title: Text(
                document.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: FutureBuilder(
                future: DocumentRenderer.inspect(document.source),
                builder: (context, snapshot) => Text(switch (snapshot.data) {
                  null => 'Document',
                  DocumentInfo(pageCount: 1) => '1 page',
                  DocumentInfo(:final pageCount) => '$pageCount pages',
                }),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
