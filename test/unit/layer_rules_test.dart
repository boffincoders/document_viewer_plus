import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Code that turns bytes into plain models. It runs in a background isolate,
/// so nothing it reaches may draw, build widgets or call the platform.
const List<String> _parsers = [
  'rendering/doc/doc_binary.dart',
  'rendering/doc/doc_document.dart',
  'rendering/doc/doc_drawings.dart',
  'rendering/doc/doc_parts.dart',
  'rendering/docx/docx_archive.dart',
  'rendering/docx/docx_model.dart',
  'rendering/docx/docx_reader.dart',
  'rendering/docx/docx_styles.dart',
  'rendering/drawing/chart_data.dart',
  'rendering/drawing/drawing_color.dart',
  'rendering/drawing/shape_geometry.dart',
  'rendering/office/ansi_text.dart',
  'rendering/office/bitmap_file.dart',
  'rendering/office/compound_file.dart',
  'rendering/office/office_art.dart',
  'rendering/office/office_bytes.dart',
  'rendering/office/office_format.dart',
  'rendering/office/symbol_font.dart',
  'rendering/ooxml/xml_events.dart',
  'rendering/ooxml/xml_tree.dart',
  'rendering/ooxml/zip_package.dart',
  'rendering/ppt/ppt_binary.dart',
  'rendering/ppt/ppt_package.dart',
  'rendering/ppt/ppt_text.dart',
  'rendering/pptx/pptx_deck.dart',
  'rendering/pptx/pptx_model.dart',
  'rendering/pptx/pptx_style.dart',
  'rendering/text/csv_parser.dart',
  'rendering/text/flow_document.dart',
  'rendering/text/markdown_parser.dart',
  'rendering/text/text_decoding.dart',
  'rendering/xlsx/xls_drawing.dart',
  'rendering/xlsx/xls_reader.dart',
  'rendering/xlsx/xls_records.dart',
  'rendering/xlsx/xlsx_conditional.dart',
  'rendering/xlsx/xlsx_formula.dart',
  'rendering/xlsx/xlsx_model.dart',
  'rendering/xlsx/xlsx_number_format.dart',
  'rendering/xlsx/xlsx_reference.dart',
  'rendering/xlsx/xlsx_styles.dart',
  'rendering/xlsx/xlsx_workbook.dart',
];

/// The Flutter libraries a parser may use: annotations and value types.
const Set<String> _plainFlutter = {
  'package:flutter/foundation.dart',
  'package:flutter/painting.dart',
};

final RegExp _directive = RegExp(
  r'''^(?:import|export)\s+'([^']+)'(?:\s+if\s*\([^)]*\)\s*'([^']+)')?''',
  multiLine: true,
);

/// Every import and export of each file in lib/src, by path inside lib/src.
/// Paths inside the package are resolved; the rest are kept as written.
Map<String, Set<String>> _imports() {
  final root = Directory('lib/src').absolute.uri;
  return {
    for (final file in Directory(
      'lib/src',
    ).listSync(recursive: true).whereType<File>())
      if (file.path.endsWith('.dart'))
        file.absolute.uri.path.substring(root.path.length): {
          for (final match in _directive.allMatches(file.readAsStringSync()))
            for (final target in [match[1], match[2]].nonNulls)
              target.contains(':')
                  ? target
                  : file.absolute.uri
                        .resolve(target)
                        .path
                        .substring(root.path.length),
        },
  };
}

void main() {
  final imports = _imports();

  /// The files that import [library], other than those [allowed].
  Iterable<String> importers(
    bool Function(String target) library,
    bool Function(String file) allowed,
  ) => imports.entries
      .where((entry) => !allowed(entry.key) && entry.value.any(library))
      .map((entry) => entry.key);

  test('the imports were found', () {
    expect(imports.length, greaterThan(_parsers.length));
    expect(imports.keys, containsAll(_parsers));
    expect(imports['platform/platform.dart'], {
      'platform/platform_io.dart',
      'platform/platform_web.dart',
    });
  });

  test('parsers reach no widgets, drawing or platform code', () {
    for (final parser in _parsers) {
      final seen = <String>{};
      final queue = [parser];
      while (queue.isNotEmpty) {
        final file = queue.removeLast();
        if (!seen.add(file)) {
          continue;
        }
        for (final target in imports[file]!) {
          if (target.startsWith('package:flutter/')) {
            expect(_plainFlutter, contains(target), reason: '$parser → $file');
          } else if (target.startsWith('package:')) {
            expect(target, startsWith('package:archive/'), reason: file);
          } else if (!target.contains(':')) {
            expect(
              target.startsWith('platform/') || target.startsWith('widgets/'),
              isFalse,
              reason: '$parser → $file → $target',
            );
            queue.add(target);
          }
        }
      }
    }
  });

  test('only the PDF adapter uses pdfrx', () {
    expect(
      importers(
        (target) => target.startsWith('package:pdfrx'),
        (file) => file == 'rendering/pdf/pdf_adapter.dart',
      ),
      isEmpty,
    );
  });

  test('only platform code and the disk cache use dart:io or the web', () {
    expect(
      importers(
        (target) =>
            target == 'dart:io' ||
            target == 'dart:isolate' ||
            target.startsWith('dart:js') ||
            target == 'dart:ui_web' ||
            target.startsWith('package:web/') ||
            target.startsWith('package:webview_flutter'),
        (file) =>
            file.startsWith('platform/') || file == 'cache/disk_cache.dart',
      ),
      isEmpty,
    );
    // The web build must never reach the disk cache.
    expect(
      importers(
        (target) => target == 'cache/disk_cache.dart',
        (file) => file == 'platform/platform_io.dart',
      ),
      isEmpty,
    );
  });

  test('rendering does not depend on controllers or the viewer', () {
    expect(
      importers(
        (target) =>
            target.startsWith('controllers/') ||
            target.startsWith('widgets/') &&
                target != 'widgets/default_states.dart',
        (file) => !file.startsWith('rendering/'),
      ),
      isEmpty,
    );
  });
}
