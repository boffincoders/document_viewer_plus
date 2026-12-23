import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:document_viewer_plus/src/models/document_format.dart';
import 'package:document_viewer_plus/src/rendering/docx/docx_page_adapter.dart';
import 'package:document_viewer_plus/src/rendering/pptx/pptx_shape_view.dart';
import 'package:document_viewer_plus/src/rendering/source_loader.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers.dart';

const int _blueBar = 0xFF1F5499;
const int _tableHead = 0xFFE3ECF7;

/// The colors in the square of the picture in [image].
Future<Set<int>> _colors(ui.Image image) => paintedColors(
  Size(image.width.toDouble(), image.height.toDouble()),
  (canvas) => canvas.drawImage(image, Offset.zero, Paint()),
);

void main() {
  testWidgets('a metafile is drawn at once, again when ready, and changed', (
    tester,
  ) async {
    final key = GlobalKey();
    Future<Set<int>> show(Uint8List bytes) async {
      await tester.pumpWidget(
        Center(
          child: RepaintBoundary(
            key: key,
            child: SizedBox(
              width: 200,
              height: 120,
              child: pptxPicture(bytes, const Size(200, 120), 1),
            ),
          ),
        ),
      );
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      return (await tester.runAsync(() async {
        // The picture inside this one is decoded meanwhile.
        await Future<void>.delayed(const Duration(milliseconds: 100));
        final image = await boundary.toImage();
        final colors = await _colors(image);
        image.dispose();
        return colors;
      }))!;
    }

    final chart = fixtureBytes('chart.emf');
    final first = await show(chart);
    expect(first, contains(_blueBar));
    await tester.pump();
    final ready = await show(chart);
    expect(ready.length, greaterThan(first.length));
    final table = await show(fixtureBytes('table.wmf'));
    expect(table, contains(_tableHead));
    expect(table, isNot(contains(_blueBar)));
    // One that cannot be read leaves its place empty.
    expect(await show(chart.sublist(0, 100)), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a DOCX thumbnail shows its EMF picture', (tester) async {
    await tester.runAsync(() async {
      final file = wordFile(
        '<w:p><w:r><w:drawing><wp:inline><wp:extent cx="3810000" '
        'cy="2286000"/><a:graphic><a:graphicData><pic:pic><pic:blipFill>'
        '<a:blip r:embed="chart"/></pic:blipFill><pic:spPr/></pic:pic>'
        '</a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>',
        media: {'word/media/chart.emf': fixtureBytes('chart.emf')},
      );
      final document = await const DocxPageAdapter().open(
        LoadedBytes(bytes: file, format: DocumentFormat.docx, cacheKey: 'm'),
      );
      final png = await document.renderThumbnail(
        pageIndex: 0,
        maxWidth: 800,
        maxHeight: 1000,
      );
      final codec = await ui.instantiateImageCodec(png);
      final image = (await codec.getNextFrame()).image;
      expect(await _colors(image), contains(_blueBar));
      image.dispose();
      codec.dispose();
      await document.dispose();
    });
  });
}
