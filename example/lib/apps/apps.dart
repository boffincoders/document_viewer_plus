import 'package:material_ui/material_ui.dart';

import 'chat_app.dart';
import 'library_app.dart';
import 'review_app.dart';
import 'search_app.dart';

/// A small app that shows one use of the package.
typedef ExampleApp = ({
  String id,
  String title,
  String description,
  IconData icon,
  WidgetBuilder builder,
});

/// The example apps. Each is one file in lib/apps that also runs on its own.
final List<ExampleApp> exampleApps = [
  (
    id: 'library',
    title: 'Reading library',
    description: 'Covers, progress, and reopen where you left off',
    icon: Icons.local_library_outlined,
    builder: (_) => const LibraryPage(),
  ),
  (
    id: 'chat',
    title: 'Chat with attachments',
    description: 'Document previews in messages, full view on tap',
    icon: Icons.forum_outlined,
    builder: (_) => const ChatPage(),
  ),
  (
    id: 'search',
    title: 'Search every document',
    description: 'One search box for PDF, Word, slides, sheets and text',
    icon: Icons.manage_search,
    builder: (_) => const SearchPage(),
  ),
  (
    id: 'review',
    title: 'Review and approve',
    description: 'Pin notes, add stamps, then drag and style them',
    icon: Icons.approval_outlined,
    builder: (_) => const ReviewPage(),
  ),
];

/// Lists the example apps.
class ExampleAppsPage extends StatelessWidget {
  /// Creates the page.
  const ExampleAppsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Example apps')),
      body: ListView(
        children: [
          for (final app in exampleApps)
            ListTile(
              key: ValueKey('app-${app.id}'),
              leading: Icon(app.icon),
              title: Text(app.title),
              subtitle: Text(app.description),
              trailing: const Icon(Icons.chevron_right),
              onTap: () =>
                  Navigator.of(context)
                      .push(MaterialPageRoute<void>(builder: app.builder)),
            ),
        ],
      ),
    );
  }
}
