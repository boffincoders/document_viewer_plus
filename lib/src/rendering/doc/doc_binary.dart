import 'dart:math' as math;
import 'dart:typed_data';

import '../../models/document_exception.dart';
import '../office/ansi_text.dart';
import '../office/compound_file.dart';
import 'doc_document.dart';

/// The records of a Word 97-2003 file that its formatting is read from.
///
/// Positions in the text are character positions (CP); positions of the
/// stored characters are file positions (FC), which formatting refers to.
final class DocBinary {
  DocBinary._(this.word, this.table, this.data);

  /// Reads the streams of [bytes]. Password-protected documents fail with
  /// [DocumentErrorCode.passwordRequired] and older ones with
  /// [DocumentErrorCode.invalidFile].
  factory DocBinary(Uint8List bytes) {
    final file = CompoundFile(bytes);
    final word = file.stream('WordDocument');
    if (word == null || word.length < _fibBase) {
      throw docInvalid;
    }
    final view = ByteData.sublistView(word);
    if (view.getUint16(0, Endian.little) != _wordIdent) {
      throw docInvalid;
    }
    if (view.getUint16(2, Endian.little) < _word97) {
      throw const DocumentException(
        DocumentErrorCode.invalidFile,
        'Word documents older than Word 97 are not supported.',
      );
    }
    final flags = view.getUint16(0x0A, Endian.little);
    if (flags & (_encrypted | _obfuscated) != 0) {
      throw const DocumentException(
        DocumentErrorCode.passwordRequired,
        'The Word document is password protected.',
      );
    }
    final table = file.stream(flags & _whichTable != 0 ? '1Table' : '0Table');
    if (table == null) {
      throw docInvalid;
    }
    return DocBinary._(word, table, file.stream('Data'))
      .._readHeader()
      .._readText();
  }

  /// The main stream.
  final Uint8List word;

  /// The stream of tables: styles, lists, formatting.
  final Uint8List table;

  /// The stream of pictures, if there is one.
  final Uint8List? data;

  /// The characters of each part of the document: the main text, notes,
  /// headers, comments, endnotes and text boxes.
  final List<int> lengths = [];
  final List<({int fc, int size})> _places = [];

  /// Every character, by CP.
  final List<int> characters = [];

  /// The FC of each character, by CP.
  final List<int> _fcs = [];

  /// The piece formatting each character has, by CP: an index into
  /// [_pieceFormats], or -1.
  final List<int> _pieceOf = [];
  final List<Uint8List> _pieceFormats = [];
  final List<Uint8List> _blocks = [];

  /// Where the part [index] of [lengths] starts.
  int start(int index) {
    var at = 0;
    for (var i = 0; i < index && i < lengths.length; i++) {
      at += lengths[i];
    }
    return at;
  }

  /// The FC of the character at [cp], or -1.
  int fc(int cp) => cp >= 0 && cp < _fcs.length ? _fcs[cp] : -1;

  /// The formatting of the piece that holds [cp], which counts after the
  /// stored formatting.
  Uint8List? pieceFormat(int cp) {
    final index = cp >= 0 && cp < _pieceOf.length ? _pieceOf[cp] : -1;
    return index < 0 ? null : _pieceFormats[index];
  }

  /// The table stream bytes of pair [index] of the file header, or empty.
  Uint8List slice(int index) {
    final place = index < _places.length ? _places[index] : null;
    if (place == null ||
        place.size <= 0 ||
        place.fc < 0 ||
        place.fc + place.size > table.length) {
      return Uint8List(0);
    }
    return Uint8List.sublistView(table, place.fc, place.fc + place.size);
  }

  /// The table stream from where pair [index] of the file header starts
  /// to the end, for tables followed by more than their stated length.
  Uint8List from(int index) {
    final place = index < _places.length ? _places[index] : null;
    if (place == null || place.size <= 0 || place.fc >= table.length) {
      return Uint8List(0);
    }
    return Uint8List.sublistView(table, place.fc);
  }

  void _readHeader() {
    final view = ByteData.sublistView(word);
    var at = _fibBase;
    final shorts = view.getUint16(at, Endian.little);
    at += 2 + shorts * 2;
    final longs = view.getUint16(at, Endian.little);
    at += 2;
    if (longs < _longsNeeded || at + longs * 4 + 2 > word.length) {
      throw docInvalid;
    }
    for (var i = 0; i < _partCount; i++) {
      final count = view.getInt32(at + _firstLength + i * 4, Endian.little);
      lengths.add(count < 0 ? 0 : count);
    }
    if (lengths.first > docMaxCharacters) {
      throw const DocumentException(
        DocumentErrorCode.tooLarge,
        'The Word document has too much text.',
      );
    }
    at += longs * 4;
    final pairs = view.getUint16(at, Endian.little);
    at += 2;
    for (var i = 0; i < pairs && at + i * 8 + 8 <= word.length; i++) {
      _places.add((
        fc: view.getUint32(at + i * 8, Endian.little),
        size: view.getUint32(at + i * 8 + 4, Endian.little),
      ));
    }
    if (_places.length <= docClx) {
      throw docInvalid;
    }
  }

  void _readText() {
    final clx = slice(docClx);
    final view = ByteData.sublistView(clx);
    var at = 0;
    while (at < clx.length && clx[at] == 1) {
      final size = view.getUint16(at + 1, Endian.little);
      _blocks.add(Uint8List.sublistView(clx, at + 3, at + 3 + size));
      at += 3 + size;
    }
    if (at + 5 > clx.length || clx[at] != 2) {
      throw docInvalid;
    }
    final size = view.getUint32(at + 1, Endian.little);
    at += 5;
    final count = (size - 4) ~/ 12;
    if (count <= 0 || at + size > clx.length) {
      throw docInvalid;
    }
    var total = 0;
    for (final length in lengths) {
      total += length;
    }
    // Any part after the main text ends with one more paragraph mark.
    if (total > lengths.first) {
      total++;
    }
    final described = at + (count + 1) * 4;
    for (var i = 0; i < count && characters.length < total; i++) {
      final from = view.getInt32(at + i * 4, Endian.little);
      final to = view.getInt32(at + i * 4 + 4, Endian.little);
      final raw = view.getUint32(described + i * 8 + 2, Endian.little);
      final prm = view.getUint16(described + i * 8 + 6, Endian.little);
      final ansi = raw & _compressed != 0;
      final offset = ansi ? (raw & _fcMask) >> 1 : raw & _fcMask;
      final format = prm & 1 != 0 && prm >> 1 < _blocks.length
          ? _pieceFormats.length
          : -1;
      if (format >= 0) {
        _pieceFormats.add(_blocks[prm >> 1]);
      }
      if (from != characters.length || to < from) {
        throw docInvalid;
      }
      for (var cp = from; cp < to && characters.length < total; cp++) {
        final index = cp - from;
        final position = offset + index * (ansi ? 1 : 2);
        if (position + (ansi ? 1 : 2) > word.length) {
          throw docInvalid;
        }
        characters.add(
          ansi
              ? ansiCharacter(word[position])
              : word[position] | word[position + 1] << 8,
        );
        _fcs.add(position);
        _pieceOf.add(format);
      }
    }
  }

  late final List<DocRun> _characterRuns = _runs(docCharacterTable, false);
  late final List<DocRun> _paragraphRuns = _runs(docParagraphTable, true);

  /// The stored character formatting of the character at [cp].
  DocRun? characterRun(int cp) => _find(_characterRuns, fc(cp));

  /// The stored paragraph formatting of the paragraph whose mark is at
  /// [cp].
  DocRun? paragraphRun(int cp) => _find(_paragraphRuns, fc(cp));

  DocRun? _find(List<DocRun> runs, int at) {
    var low = 0;
    var high = runs.length - 1;
    while (low <= high) {
      final middle = (low + high) >> 1;
      final run = runs[middle];
      if (at < run.from) {
        high = middle - 1;
      } else if (at >= run.to) {
        low = middle + 1;
      } else {
        return run;
      }
    }
    return null;
  }

  List<DocRun> _runs(int index, bool paragraphs) {
    final plc = slice(index);
    final view = ByteData.sublistView(plc);
    final count = (plc.length - 4) ~/ 8;
    final runs = <DocRun>[];
    final pages = <int>{};
    for (var i = 0; i < count; i++) {
      final page =
          view.getUint32((count + 1) * 4 + i * 4, Endian.little) & _pageMask;
      if (!pages.add(page) || (page + 1) * _page > word.length) {
        continue;
      }
      _readPage(
        Uint8List.sublistView(word, page * _page, (page + 1) * _page),
        paragraphs,
        runs,
      );
    }
    runs.sort((a, b) => a.from.compareTo(b.from));
    return runs;
  }

  void _readPage(Uint8List page, bool paragraphs, List<DocRun> runs) {
    final view = ByteData.sublistView(page);
    final count = page[_page - 1];
    final entry = paragraphs ? _paragraphEntry : 1;
    if ((count + 1) * 4 + count * entry > _page - 1) {
      return;
    }
    for (var i = 0; i < count; i++) {
      final from = view.getUint32(i * 4, Endian.little);
      final to = view.getUint32(i * 4 + 4, Endian.little);
      final offset = page[(count + 1) * 4 + i * entry] * 2;
      var style = 0;
      var sprms = Uint8List(0);
      if (offset > 0 && offset < _page - 1) {
        if (paragraphs) {
          var size = page[offset];
          var begin = offset + 1;
          if (size == 0 && offset + 1 < _page) {
            size = page[offset + 1] * 2;
            begin = offset + 2;
          } else {
            size = size * 2 - 1;
          }
          final end = math.min(begin + size, _page - 1);
          if (end - begin >= 2) {
            style = view.getUint16(begin, Endian.little);
            sprms = _huge(Uint8List.sublistView(page, begin + 2, end));
          }
        } else {
          final end = (offset + 1 + page[offset]).clamp(offset + 1, _page - 1);
          sprms = Uint8List.sublistView(page, offset + 1, end);
        }
      }
      runs.add(DocRun(from, to, style, sprms));
    }
  }

  /// Paragraph formatting too large for its page, which stands in the
  /// stream of pictures instead.
  Uint8List _huge(Uint8List sprms) {
    final pictures = data;
    for (final sprm in docSprms(sprms)) {
      if (sprm.code == _hugeFormatting && pictures != null) {
        final at = docUint32(sprm.operand, 0);
        if (at + 2 <= pictures.length) {
          final size = pictures[at] | pictures[at + 1] << 8;
          if (at + 2 + size <= pictures.length) {
            return Uint8List.sublistView(pictures, at + 2, at + 2 + size);
          }
        }
      }
    }
    return sprms;
  }

  /// The CPs and the entries of a PLC in the table stream: [count] + 1
  /// positions followed by entries of [entry] bytes.
  ({List<int> cps, List<Uint8List> entries}) plc(int index, int entry) {
    final bytes = slice(index);
    if (bytes.length < 4 + entry) {
      return (cps: const <int>[], entries: const <Uint8List>[]);
    }
    final count = (bytes.length - 4) ~/ (4 + entry);
    final view = ByteData.sublistView(bytes);
    return (
      cps: [
        for (var i = 0; i <= count; i++) view.getInt32(i * 4, Endian.little),
      ],
      entries: [
        for (var i = 0; i < count; i++)
          Uint8List.sublistView(
            bytes,
            (count + 1) * 4 + i * entry,
            (count + 1) * 4 + (i + 1) * entry,
          ),
      ],
    );
  }

  /// The CPs of a PLC without entries.
  List<int> positions(int index) {
    final bytes = slice(index);
    final view = ByteData.sublistView(bytes);
    return [
      for (var i = 0; i + 4 <= bytes.length; i += 4)
        view.getInt32(i, Endian.little),
    ];
  }
}

/// Stored formatting of the characters from FC [from] to [to].
final class DocRun {
  /// Creates a run.
  const DocRun(this.from, this.to, this.style, this.sprms);

  /// The FC of the first character.
  final int from;

  /// The FC after the last character.
  final int to;

  /// The paragraph style, for paragraph formatting.
  final int style;

  /// The changes to the formatting.
  final Uint8List sprms;
}

/// One change to the formatting: what it changes, and how.
typedef DocSprm = ({int code, Uint8List operand});

/// The changes in [bytes]. A change cut off by the end is left out.
Iterable<DocSprm> docSprms(Uint8List bytes) sync* {
  var at = 0;
  while (at + 2 <= bytes.length) {
    final code = bytes[at] | bytes[at + 1] << 8;
    at += 2;
    int size;
    switch (code >> 13) {
      case 0 || 1:
        size = 1;
      case 2 || 4 || 5:
        size = 2;
      case 3:
        size = 4;
      case 7:
        size = 3;
      default:
        if (at >= bytes.length) {
          return;
        }
        if (code == _tableDefinition || code == _oldTableDefinition) {
          if (at + 2 > bytes.length) {
            return;
          }
          size = (bytes[at] | bytes[at + 1] << 8) - 1;
          at += 2;
        } else if (code == _tabs && bytes[at] == 0xFF) {
          // Removed and added tabs, each with its own count.
          final removed = at + 1 < bytes.length ? bytes[at + 1] : 0;
          final addedAt = at + 2 + removed * 4;
          size = addedAt < bytes.length
              ? 2 + removed * 4 + bytes[addedAt] * 3
              : bytes.length;
          at += 1;
        } else {
          size = bytes[at];
          at += 1;
        }
    }
    if (size < 0 || at + size > bytes.length) {
      return;
    }
    yield (code: code, operand: Uint8List.sublistView(bytes, at, at + size));
    at += size;
  }
}

/// A little-endian 16-bit number at [at] of [bytes], or 0.
int docUint16(Uint8List bytes, int at) =>
    at >= 0 && at + 2 <= bytes.length ? bytes[at] | bytes[at + 1] << 8 : 0;

/// A little-endian 16-bit number with a sign at [at] of [bytes], or 0.
int docInt16(Uint8List bytes, int at) => docUint16(bytes, at).toSigned(16);

/// A little-endian 32-bit number at [at] of [bytes], or 0.
int docUint32(Uint8List bytes, int at) =>
    docUint16(bytes, at) + docUint16(bytes, at + 2) * 0x10000;

/// Text of [count] UTF-16 code units at [at] of [bytes].
String docUtf16(Uint8List bytes, int at, int count) => String.fromCharCodes([
  for (var i = 0; i < count && at + i * 2 + 2 <= bytes.length; i++)
    docUint16(bytes, at + i * 2),
]);

/// The error of a damaged Word file.
const DocumentException docInvalid = DocumentException(
  DocumentErrorCode.invalidFile,
  'The file is not a valid Word document or is damaged.',
);

// Pairs of the file header: where each table stands in the table stream.

/// The styles.
const int docStyles = 1;

/// Where footnotes are referred to.
const int docNoteReferences = 2;

/// Where each footnote's text starts.
const int docNoteTexts = 3;

/// The sections.
const int docSections = 6;

/// Where each header and footer starts.
const int docHeaders = 11;

/// Where the character formatting is.
const int docCharacterTable = 12;

/// Where the paragraph formatting is.
const int docParagraphTable = 13;

/// The fonts.
const int docFonts = 15;

/// The pieces of the text.
const int docClx = 33;

/// Where drawings are anchored in the main text.
const int docMainAnchors = 40;

/// Where drawings are anchored in the headers.
const int docHeaderAnchors = 41;

/// Where endnotes are referred to.
const int docEndnoteReferences = 46;

/// Where each endnote's text starts.
const int docEndnoteTexts = 47;

/// The drawings and the pictures they share.
const int docDrawings = 50;

/// Where each text box's text starts.
const int docTextboxes = 56;

/// Where the text of each text box of the headers starts.
const int docHeaderTextboxes = 58;

/// The lists.
const int docLists = 73;

/// The lists that paragraphs refer to.
const int docListUses = 74;

// Parts of the text, in the order the file counts them.

/// The main text.
const int docMainText = 0;

/// The footnotes.
const int docNotes = 1;

/// The headers and footers.
const int docHeaderText = 2;

/// The endnotes.
const int docEndnotes = 5;

/// The text boxes.
const int docTextboxText = 6;

/// The text boxes of the headers.
const int docHeaderTextboxText = 7;

const int _fibBase = 32;
const int _wordIdent = 0xA5EC;
const int _word97 = 0x00C1;
const int _encrypted = 0x0100;
const int _whichTable = 0x0200;
const int _obfuscated = 0x8000;
const int _compressed = 0x40000000;
const int _fcMask = 0x3FFFFFFF;
const int _pageMask = 0x3FFFFF;
const int _page = 512;
const int _paragraphEntry = 13;
const int _longsNeeded = 11;

/// Where the length of the main text stands among the 32-bit numbers, and
/// how many parts follow it: notes, headers, a reserved one, comments,
/// endnotes, text boxes and text boxes of headers.
const int _firstLength = 12;
const int _partCount = 8;

const int _hugeFormatting = 0x6646;
const int _tableDefinition = 0xD608;
const int _oldTableDefinition = 0xD606;
const int _tabs = 0xC615;
