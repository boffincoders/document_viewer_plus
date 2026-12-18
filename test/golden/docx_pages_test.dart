import 'package:document_viewer_plus/src/models/document_format.dart';
import 'package:document_viewer_plus/src/rendering/docx/docx_page_adapter.dart';
import 'package:document_viewer_plus/src/rendering/source_loader.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers.dart';

/// The share of pixels that may differ, as edges are drawn slightly
/// differently by each system.
const double _tolerance = 0.01;

/// Compares page images with the approved ones next to this file.
///
/// After a change that is meant to look different, look at the new images and
/// approve them with `flutter test --update-goldens test/golden`.
class _Comparator extends LocalFileComparator {
  _Comparator(super.testFile);

  @override
  Future<bool> compare(Uint8List imageBytes, Uri golden) async {
    final result = await GoldenFileComparator.compareLists(
      imageBytes,
      await getGoldenBytes(golden),
    );
    if (result.passed || result.diffPercent <= _tolerance) {
      result.dispose();
      return true;
    }
    final error = await generateFailureOutput(result, golden, basedir);
    result.dispose();
    throw FlutterError(error);
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late GoldenFileComparator before;

  setUpAll(() {
    before = goldenFileComparator;
    final folder = (before as LocalFileComparator).basedir;
    goldenFileComparator = _Comparator(folder.resolve('docx_pages_test.dart'));
  });
  tearDownAll(() => goldenFileComparator = before);

  // The text is drawn in the square letters of the test font, so the images
  // do not depend on the fonts of the computer.
  for (final name in ['sample', 'colorful', 'features', 'report']) {
    testWidgets('the pages of $name.docx look as approved', (tester) async {
      await binding.runAsync(() async {
        final opened = await const DocxPageAdapter().open(
          LoadedBytes(
            bytes: fixtureBytes('$name.docx'),
            format: DocumentFormat.docx,
            cacheKey: name,
          ),
        );
        final different = <String?>[];
        for (var page = 0; page < opened.info.pageCount!; page++) {
          final png = await opened.renderThumbnail(
            pageIndex: page,
            maxWidth: 480,
            maxHeight: 480,
          );
          try {
            await expectLater(png, matchesGoldenFile('images/$name-$page.png'));
          } on TestFailure catch (failure) {
            // Goes on, so that one run shows every page that differs.
            different.add(failure.message);
          }
        }
        expect(different, isEmpty);
        await opened.dispose();
      });
    });
  }
}
