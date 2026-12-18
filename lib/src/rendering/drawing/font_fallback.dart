/// A generic name that only Android and the web know.
const String _monospace = 'monospace';

const List<String> _monospaceFonts = [
  'Menlo',
  'Consolas',
  'Courier New',
  'Liberation Mono',
  _monospace,
];

const List<String> _serifFonts = [
  'Times New Roman',
  'Liberation Serif',
  'Noto Serif',
  'serif',
];

const List<String> _sansFonts = [
  'Carlito',
  'Helvetica Neue',
  'Arial',
  'Roboto',
  'Liberation Sans',
];

final RegExp _fixedWidth = RegExp(
  'courier|consolas|mono|lucida console|menlo',
  caseSensitive: false,
);

final RegExp _serifed = RegExp(
  'times|cambria|georgia|garamond|palatino|antiqua|bookman|century|serif|'
  'roman|song|mincho',
  caseSensitive: false,
);

/// The fonts to try when the device does not have [font], of the same kind:
/// fixed width, serif or plain. Null for the viewer's own font.
///
/// ```dart
/// fontFallback('Cambria'); // Times New Roman and others like it
/// ```
List<String>? fontFallback(String? font) {
  if (font == null) {
    return null;
  }
  if (_fixedWidth.hasMatch(font)) {
    return _monospaceFonts;
  }
  return _serifed.hasMatch(font) && !font.toLowerCase().contains('sans')
      ? _serifFonts
      : _sansFonts;
}
