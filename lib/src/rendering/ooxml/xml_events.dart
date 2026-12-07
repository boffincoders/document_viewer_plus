// A small XML reader for Office Open XML. It reads elements, attributes and
// text, and skips comments, processing instructions and the document type.

/// One event from [parseXml].
sealed class XmlEvent {
  const XmlEvent();
}

/// A start tag. [closed] is true for an empty element (`<c/>`).
final class XmlStart extends XmlEvent {
  /// Creates a start tag.
  const XmlStart(this.name, this.attributes, {required this.closed});

  /// The local name, without a namespace prefix.
  final String name;

  /// Attributes keyed by local name. A prefixed name overwrites an earlier
  /// unprefixed one with the same local name.
  final Map<String, String> attributes;

  /// Whether the element ended in the same tag.
  final bool closed;
}

/// An end tag.
final class XmlEnd extends XmlEvent {
  /// Creates an end tag.
  const XmlEnd(this.name);

  /// The local name.
  final String name;
}

/// Text between tags, with XML character references decoded.
final class XmlText extends XmlEvent {
  /// Creates a text event.
  const XmlText(this.text);

  /// The decoded text.
  final String text;
}

/// The `Id` to `Target` map of a package relationships part.
///
/// [xml] may be null when the part is missing; the map is then empty.
Map<String, String> relationshipTargets(String? xml) {
  if (xml == null || xml.isEmpty) {
    return const {};
  }
  final targets = <String, String>{};
  for (final event in parseXml(xml)) {
    if (event is XmlStart && event.name == 'Relationship') {
      final id = event.attributes['Id'];
      final target = event.attributes['Target'];
      if (id != null && target != null) {
        targets[id] = target;
      }
    }
  }
  return targets;
}

/// Reads [source] into a sequence of events.
List<XmlEvent> parseXml(String source) {
  final events = <XmlEvent>[];
  var index = 0;
  while (index < source.length) {
    final next = source.indexOf('<', index);
    if (next < 0) {
      _addText(events, source.substring(index));
      break;
    }
    if (next > index) {
      _addText(events, source.substring(index, next));
    }
    if (next + 1 >= source.length) {
      break;
    }
    if (source.startsWith('<!--', next)) {
      final end = source.indexOf('-->', next + 4);
      index = end < 0 ? source.length : end + 3;
      continue;
    }
    if (source.startsWith('<![CDATA[', next)) {
      final end = source.indexOf(']]>', next + 9);
      final text = end < 0
          ? source.substring(next + 9)
          : source.substring(next + 9, end);
      if (text.isNotEmpty) {
        events.add(XmlText(text));
      }
      index = end < 0 ? source.length : end + 3;
      continue;
    }
    if (source.startsWith('<?', next) || source.startsWith('<!', next)) {
      final end = source.indexOf('>', next + 2);
      index = end < 0 ? source.length : end + 1;
      continue;
    }
    final end = _tagEnd(source, next + 1);
    if (end < 0) {
      break;
    }
    final body = source.substring(next + 1, end);
    index = end + 1;
    if (body.isEmpty) {
      continue;
    }
    final closing = body.startsWith('/');
    final selfClosing = body.endsWith('/');
    final inner = body.substring(
      closing ? 1 : 0,
      selfClosing ? body.length - 1 : body.length,
    );
    final name = _local(_firstToken(inner));
    if (name.isEmpty) {
      continue;
    }
    if (closing) {
      events.add(XmlEnd(name));
      continue;
    }
    events.add(XmlStart(name, _attributes(inner), closed: selfClosing));
  }
  return events;
}

/// Decodes the XML character references in [value].
String decodeXml(String value) {
  if (!value.contains('&')) {
    return value;
  }
  final buffer = StringBuffer();
  var index = 0;
  while (index < value.length) {
    final mark = value.indexOf('&', index);
    if (mark < 0) {
      buffer.write(value.substring(index));
      break;
    }
    buffer.write(value.substring(index, mark));
    final semi = value.indexOf(';', mark + 1);
    if (semi < 0) {
      buffer.write(value.substring(mark));
      break;
    }
    buffer.write(_reference(value.substring(mark + 1, semi)));
    index = semi + 1;
  }
  return buffer.toString();
}

void _addText(List<XmlEvent> events, String raw) {
  if (raw.isEmpty) {
    return;
  }
  final text = decodeXml(raw);
  if (text.isNotEmpty) {
    events.add(XmlText(text));
  }
}

int _tagEnd(String source, int from) {
  var quote = 0;
  for (var i = from; i < source.length; i++) {
    final code = source.codeUnitAt(i);
    if (quote != 0) {
      if (code == quote) {
        quote = 0;
      }
      continue;
    }
    if (code == 0x22 || code == 0x27) {
      quote = code;
      continue;
    }
    if (code == 0x3E) {
      return i;
    }
  }
  return -1;
}

String _firstToken(String body) {
  final end = body.indexOf(RegExp(r'\s'));
  return end < 0 ? body.trim() : body.substring(0, end);
}

String _local(String name) {
  final colon = name.indexOf(':');
  return colon < 0 ? name : name.substring(colon + 1);
}

Map<String, String> _attributes(String body) {
  final attributes = <String, String>{};
  var index = 0;
  while (index < body.length && !_isSpace(body.codeUnitAt(index))) {
    index++;
  }
  while (index < body.length) {
    while (index < body.length && _isSpace(body.codeUnitAt(index))) {
      index++;
    }
    if (index >= body.length) {
      break;
    }
    final nameStart = index;
    while (index < body.length &&
        !_isSpace(body.codeUnitAt(index)) &&
        body.codeUnitAt(index) != 0x3D) {
      index++;
    }
    final name = _local(body.substring(nameStart, index).trim());
    while (index < body.length && _isSpace(body.codeUnitAt(index))) {
      index++;
    }
    if (name.isEmpty ||
        index >= body.length ||
        body.codeUnitAt(index) != 0x3D) {
      break;
    }
    index++;
    while (index < body.length && _isSpace(body.codeUnitAt(index))) {
      index++;
    }
    if (index >= body.length) {
      break;
    }
    final quote = body.codeUnitAt(index);
    if (quote != 0x22 && quote != 0x27) {
      break;
    }
    final valueStart = ++index;
    while (index < body.length && body.codeUnitAt(index) != quote) {
      index++;
    }
    attributes[name] = decodeXml(body.substring(valueStart, index));
    if (index < body.length) {
      index++;
    }
  }
  return attributes;
}

bool _isSpace(int code) =>
    code == 0x20 || code == 0x09 || code == 0x0A || code == 0x0D;

String _reference(String body) => switch (body) {
  'amp' => '&',
  'lt' => '<',
  'gt' => '>',
  'quot' => '"',
  'apos' => "'",
  _ when body.startsWith('#x') || body.startsWith('#X') => _codePoint(
    int.tryParse(body.substring(2), radix: 16),
  ),
  _ when body.startsWith('#') => _codePoint(int.tryParse(body.substring(1))),
  _ => '&$body;',
};

String _codePoint(int? value) {
  if (value == null || value < 0 || value > 0x10FFFF) {
    return '';
  }
  return String.fromCharCode(value);
}
