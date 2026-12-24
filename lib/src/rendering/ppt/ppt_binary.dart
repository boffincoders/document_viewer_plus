import 'dart:typed_data';

import '../../models/document_exception.dart';
import '../office/compound_file.dart';
import '../office/office_art.dart';
import '../office/office_bytes.dart';

/// The records in [bytes], of any type.
Iterable<ArtRecord> pptRecords(Uint8List bytes) => artRecords(bytes, first: 0);

/// The first record of [type] in [bytes], or null.
ArtRecord? pptRecord(Uint8List bytes, int type, {int? instance}) =>
    pptRecords(bytes)
        .where(
          (record) =>
              record.type == type &&
              (instance == null || record.instance == instance),
        )
        .firstOrNull;

/// The text of the string of [instance] in [bytes], or null.
String? pptString(Uint8List bytes, int instance) {
  final body = pptRecord(bytes, pptStringRecord, instance: instance)?.body;
  return body == null ? null : leUtf16(body, 0, body.length ~/ 2);
}

/// The type of a record with a string.
const int pptStringRecord = 0x0FBA;

/// The streams of a PowerPoint 97-2003 file and the objects in them.
///
/// Every save adds an edit to the file with the places of what changed, so
/// an object is where the last edit that names it says.
final class PptBinary {
  PptBinary._(this._stream, this.pictures);

  /// Reads the streams of [bytes]. Password-protected presentations fail with
  /// [DocumentErrorCode.passwordRequired].
  factory PptBinary(Uint8List bytes) {
    final file = CompoundFile(bytes);
    if (file.hasStream('EncryptedPackage')) {
      throw _locked;
    }
    final stream = file.stream('PowerPoint Document');
    if (stream == null) {
      throw pptInvalid;
    }
    final user = file.stream('Current User');
    if (user != null && leUint32(user, _tokenAt) == _encryptedToken) {
      throw _locked;
    }
    return PptBinary._(stream, file.stream('Pictures')).._readEdits(user);
  }

  final Uint8List _stream;

  /// The stream of pictures, if there is one.
  final Uint8List? pictures;

  final Map<int, int> _places = {};
  int _documentId = 0;

  /// The record with everything but the slides.
  ArtRecord get document {
    final found = object(_documentId);
    if (found == null || found.type != _documentRecord) {
      throw pptInvalid;
    }
    return found;
  }

  /// The object other records name [id], or null when it is missing.
  ArtRecord? object(int id) {
    final at = _places[id];
    return at == null || at >= _stream.length ? null : _recordAt(at);
  }

  ArtRecord? _recordAt(int at) =>
      pptRecords(Uint8List.sublistView(_stream, at)).firstOrNull;

  void _readEdits(Uint8List? user) {
    var at = user == null ? 0 : leUint32(user, _currentEditAt);
    if (at == 0) {
      at = _lastEdit();
    }
    final seen = <int>{};
    while (at > 0 && at < _stream.length && seen.add(at)) {
      final edit = _recordAt(at);
      if (edit == null || edit.type != _editRecord) {
        break;
      }
      final body = edit.body;
      if (leUint32(body, _editLockAt) != 0) {
        throw _locked;
      }
      // The newest edit comes first, and what it says counts.
      if (_documentId == 0) {
        _documentId = leUint32(body, _editDocumentAt);
      }
      final directory = leUint32(body, _editDirectoryAt);
      if (directory < _stream.length) {
        _readDirectory(_recordAt(directory));
      }
      at = leUint32(body, _editBeforeAt);
    }
    if (_places.isEmpty) {
      throw pptInvalid;
    }
  }

  /// The place of the last edit, for a file that does not state it.
  int _lastEdit() {
    var at = 0;
    var found = 0;
    for (final record in pptRecords(_stream)) {
      if (record.type == _editRecord) {
        found = at;
      }
      at = record.end;
    }
    return found;
  }

  void _readDirectory(ArtRecord? record) {
    if (record == null || record.type != _directoryRecord) {
      return;
    }
    final body = record.body;
    var at = 0;
    while (at + 4 <= body.length) {
      final head = leUint32(body, at);
      final first = head & 0xFFFFF;
      final count = head >> 20;
      at += 4;
      for (var i = 0; i < count && at + 4 <= body.length; i++, at += 4) {
        _places.putIfAbsent(first + i, () => leUint32(body, at));
      }
    }
  }
}

/// The error of a damaged PowerPoint file.
const DocumentException pptInvalid = DocumentException(
  DocumentErrorCode.invalidFile,
  'The file is not a valid PowerPoint presentation or is damaged.',
);

const DocumentException _locked = DocumentException(
  DocumentErrorCode.passwordRequired,
  'The PowerPoint presentation is password protected.',
);

// The stream that says where the last edit is, with its record's header.
const int _tokenAt = 12;
const int _currentEditAt = 16;
const int _encryptedToken = 0xF3D1C4DF;

const int _documentRecord = 0x03E8;
const int _editRecord = 0x0FF5;
const int _directoryRecord = 0x1772;
const int _editBeforeAt = 8;
const int _editDirectoryAt = 12;
const int _editDocumentAt = 16;
const int _editLockAt = 28;
