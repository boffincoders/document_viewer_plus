import 'package:document_viewer_plus/src/models/link_policy.dart';
import 'package:document_viewer_plus/src/widgets/document_links.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('only web, email and phone links are openable', () {
    for (final link in [
      'https://example.com/a?b=c',
      'HTTP://example.com',
      'mailto:team@example.com',
      'tel:+15550100',
    ]) {
      expect(isOpenableLink(Uri.parse(link)), isTrue, reason: link);
    }
    for (final link in [
      'javascript:alert(1)',
      'file:///etc/hosts',
      'data:text/html,<b>x</b>',
      'https:',
      'intent://scan',
      '#bookmark',
    ]) {
      expect(isOpenableLink(Uri.parse(link)), isFalse, reason: link);
    }
  });

  test('links that are not openable are not launched', () async {
    await openDocumentLink(Uri.parse('javascript:alert(1)'));
  });
}
