import 'dart:math';
import 'dart:ui';

import 'package:document_viewer_plus/src/models/document_format.dart';
import 'package:document_viewer_plus/src/rendering/doc/doc_adapter.dart';
import 'package:document_viewer_plus/src/rendering/docx/docx_page_adapter.dart';
import 'package:document_viewer_plus/src/rendering/source_loader.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers.dart';

/// The share of pixels that may differ. The same page on Linux and macOS
/// differs by about 0.003, and two different pages by 0.03 or more.
const double _tolerance = 0.01;

/// How far a color channel may be from the colors around it.
const int _slack = 40;

/// The share of pixels of [image] with a color that [other] does not have at
/// that place or right beside it.
///
/// Systems round and smooth edges differently, by up to one pixel.
double _unmatched(Uint8List image, Uint8List other, int width, int height) {
  const channels = 4;
  var unmatched = 0;
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      for (var channel = 0; channel < channels; channel++) {
        var low = 255;
        var high = 0;
        for (var v = max(y - 1, 0); v <= min(y + 1, height - 1); v++) {
          for (var u = max(x - 1, 0); u <= min(x + 1, width - 1); u++) {
            final value = other[(v * width + u) * channels + channel];
            low = min(low, value);
            high = max(high, value);
          }
        }
        final value = image[(y * width + x) * channels + channel];
        if (value < low - _slack || value > high + _slack) {
          unmatched++;
          break;
        }
      }
    }
  }
  return unmatched / (width * height);
}

/// The share of pixels that differ between two PNG images, or 1 when their
/// sizes do.
Future<double> _difference(List<int> first, List<int> second) async {
  Future<(Uint8List, int, int)> decode(List<int> png) async {
    final codec = await instantiateImageCodec(Uint8List.fromList(png));
    final image = (await codec.getNextFrame()).image;
    final data = await image.toByteData();
    final size = (data!.buffer.asUint8List(), image.width, image.height);
    image.dispose();
    codec.dispose();
    return size;
  }

  final (a, width, height) = await decode(first);
  final (b, otherWidth, otherHeight) = await decode(second);
  return width != otherWidth || height != otherHeight
      ? 1
      : max(_unmatched(a, b, width, height), _unmatched(b, a, width, height));
}

/// Compares page images with the approved ones next to this file.
///
/// After a change that is meant to look different, look at the new images and
/// approve them with `flutter test --update-goldens test/golden`.
class _Comparator extends LocalFileComparator {
  _Comparator(super.testFile);

  @override
  Future<bool> compare(Uint8List imageBytes, Uri golden) async {
    final approved = await getGoldenBytes(golden);
    if (await _difference(imageBytes, approved) <= _tolerance) {
      return true;
    }
    final result = await GoldenFileComparator.compareLists(
      imageBytes,
      approved,
    );
    final error = await generateFailureOutput(result, golden, basedir);
    result.dispose();
    throw TestFailure(error);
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
  for (final (name, format) in [
    ('sample', DocumentFormat.docx),
    ('colorful', DocumentFormat.docx),
    ('features', DocumentFormat.docx),
    ('report', DocumentFormat.docx),
    ('drawings', DocumentFormat.doc),
  ]) {
    final file = '$name.${format.name}';
    testWidgets('the pages of $file look as approved', (tester) async {
      await binding.runAsync(() async {
        final adapter = format == DocumentFormat.doc
            ? const DocRendererAdapter()
            : const DocxPageAdapter();
        final opened = await adapter.open(
          LoadedBytes(
            bytes: fixtureBytes(file),
            format: format,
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
