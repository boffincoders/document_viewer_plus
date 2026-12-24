/// Characters of the Symbol and Wingdings fonts, by their code in the font,
/// as the Unicode characters they look like.
const Map<int, String> _symbols = {
  0x2D: '–', 0x4A: '☺', 0x4C: '☹', 0x6C: '●', 0x6E: '■', //
  0x6F: '□', 0x71: '❑', 0x72: '❒', 0x75: '◆', 0x76: '❖', 0x77: '⬥', //
  0xA3: '≤', 0xA7: '▪', 0xA8: '□', 0xAE: '→', 0xB0: '°', 0xB3: '≥', //
  0xB4: '×', 0xB7: '•', 0xD8: '➢', 0xDF: '←', 0xE0: '→', 0xE1: '↑', //
  0xE2: '↓', 0xE8: '➔', 0xF3: '⇔', 0xFB: '✗', 0xFC: '✓', 0xFD: '☒', //
  0xFE: '☑',
};

/// Whether [font] has pictures in place of letters.
bool isSymbolFont(String? font) =>
    font != null && (font == 'Symbol' || font.startsWith('Wingdings'));

// Where programs keep the characters of such fonts.
const int _privateFirst = 0xF000;
const int _privateLast = 0xF0FF;
const int _space = 0x20;

/// [text] with the characters of symbol fonts replaced by ordinary ones. It
/// keeps its length.
String plainSymbols(String text, {required bool symbolFont}) {
  final result = StringBuffer();
  for (final code in text.codeUnits) {
    final private = code >= _privateFirst && code <= _privateLast;
    result.write(
      private || (symbolFont && code > _space)
          ? _symbols[private ? code - _privateFirst : code] ?? '•'
          : String.fromCharCode(code),
    );
  }
  return result.toString();
}
