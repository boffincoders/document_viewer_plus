/// One search box for every document: PDF, Word, PowerPoint, Excel and text.
/// A result opens its document with the match highlighted.
///
/// Run it on its own with `flutter run -t lib/apps/search_app.dart`.
library;

import 'dart:async';

import 'package:document_viewer_plus/document_viewer_plus.dart';
import 'package:material_ui/material_ui.dart';

import 'sample_documents.dart';

void main() => runApp(
  MaterialApp(
    title: 'Search every document',
    theme: ThemeData(colorSchemeSeed: const Color(0xFF6A1B9A)),
    home: const SearchPage(),
  ),
);

/// A match, its document and its place among that document's matches.
typedef _Result = ({
  SampleDocument document,
  DocumentSearchMatch match,
  int index,
});

/// Searches all documents at once.
class SearchPage extends StatefulWidget {
  /// Creates the page.
  const SearchPage({super.key});

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  /// How long to wait after the last key before searching.
  static const Duration _pause = Duration(milliseconds: 300);

  final Future<List<SampleDocument>> _documents = loadSampleDocuments();
  Timer? _timer;
  String _query = '';
  List<_Result>? _results;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _onChanged(String text) {
    _timer?.cancel();
    _timer = Timer(_pause, () => _search(text.trim()));
  }

  Future<void> _search(String query) async {
    setState(() {
      _query = query;
      _results = null;
    });
    if (query.isEmpty) {
      return;
    }
    final found = <_Result>[];
    for (final document in await _documents) {
      final List<DocumentSearchMatch> matches;
      try {
        // Reads the document without showing it.
        matches = await DocumentRenderer.search(document.source, query);
      } on DocumentException {
        continue; // Skip a damaged or locked document.
      }
      if (!mounted || query != _query) {
        return; // The user typed something else.
      }
      found.addAll([
        for (final (index, match) in matches.indexed)
          (document: document, match: match, index: index),
      ]);
      setState(() => _results = List.of(found));
    }
  }

  @override
  Widget build(BuildContext context) {
    final results = _results;
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          key: const ValueKey('search-all'),
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'Search all documents',
            border: InputBorder.none,
          ),
          onChanged: _onChanged,
        ),
      ),
      body: _query.isEmpty
          ? const Center(child: Text('Try "water", "guide" or "total"'))
          : results == null
          ? const Center(child: CircularProgressIndicator())
          : results.isEmpty
          ? const Center(child: Text('Nothing found'))
          : ListView.builder(
              itemCount: results.length,
              itemBuilder: (context, index) =>
                  _ResultTile(result: results[index], query: _query),
            ),
    );
  }
}

class _ResultTile extends StatelessWidget {
  const _ResultTile({required this.result, required this.query});

  final _Result result;
  final String query;

  @override
  Widget build(BuildContext context) {
    final (:document, :match, :index) = result;
    return ListTile(
      leading: SizedBox.square(
        dimension: 48,
        child: DocumentThumbnail(
          source: document.source,
          pageIndex: match.pageIndex,
          width: 48,
          height: 48,
        ),
      ),
      title: Text(
        match.context.replaceAll(RegExp(r'\s+'), ' ').trim(),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text('${document.title} · page ${match.pageIndex + 1}'),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) =>
              _MatchPage(document: document, query: query, match: index),
        ),
      ),
    );
  }
}

/// Opens a document at one match.
class _MatchPage extends StatefulWidget {
  const _MatchPage({
    required this.document,
    required this.query,
    required this.match,
  });

  final SampleDocument document;
  final String query;
  final int match;

  @override
  State<_MatchPage> createState() => _MatchPageState();
}

class _MatchPageState extends State<_MatchPage> {
  final DocumentController _controller = DocumentController();

  @override
  void initState() {
    super.initState();
    _controller.addListener(_searchOnceReady);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _searchOnceReady() async {
    if (!_controller.isReady) {
      return;
    }
    _controller.removeListener(_searchOnceReady);
    final count = await _controller.search(widget.query);
    if (mounted && widget.match < count) {
      await _controller.goToMatch(widget.match);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: DocumentViewer(
        source: widget.document.source,
        controller: _controller,
        toolbar: DocumentToolbarOptions(title: widget.document.title),
      ),
    );
  }
}
