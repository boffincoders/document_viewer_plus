import 'xml_events.dart';

/// The deepest nesting kept by [parseXmlTree]. Elements below it join the
/// deepest element kept, so a hostile file cannot exhaust the stack of code
/// that walks the tree.
const int xmlMaxDepth = 200;

/// An element of an Office Open XML part, for the small parts that are
/// easier to read as a tree than as events.
final class XmlNode {
  /// Creates an element.
  XmlNode(this.name, [this.attributes = const {}]);

  /// The local name, without a namespace prefix.
  final String name;

  /// Attributes keyed by local name.
  final Map<String, String> attributes;

  /// The child elements, in order.
  final List<XmlNode> children = [];

  final StringBuffer _text = StringBuffer();

  /// The text directly inside this element.
  String get text => _text.toString();

  /// The attribute [name], or null.
  String? operator [](String name) => attributes[name];

  /// The first child called [name], or null.
  XmlNode? child(String name) {
    for (final node in children) {
      if (node.name == name) {
        return node;
      }
    }
    return null;
  }

  /// The children called [name].
  Iterable<XmlNode> all(String name) =>
      children.where((node) => node.name == name);

  /// The element reached by following [names] from here, or null.
  ///
  /// ```dart
  /// final fill = shape.at(['spPr', 'solidFill']);
  /// ```
  XmlNode? at(List<String> names) {
    XmlNode? node = this;
    for (final name in names) {
      node = node?.child(name);
    }
    return node;
  }

  /// The `val` attribute of the first child called [name], or null.
  String? value(String name) => child(name)?['val'];

  /// Every element called [name] below this one, in document order.
  Iterable<XmlNode> descendants(String name) sync* {
    for (final node in children) {
      if (node.name == name) {
        yield node;
      }
      yield* node.descendants(name);
    }
  }
}

/// Reads [source] into a tree, or null when it has no element.
XmlNode? parseXmlTree(String? source) =>
    source == null ? null : xmlTree(parseXml(source));

/// Builds a tree from [events], leaving out the contents of [skip].
XmlNode? xmlTree(Iterable<XmlEvent> events, {Set<String> skip = const {}}) {
  XmlNode? root;
  final open = <XmlNode>[];
  // Elements open below the depth limit or inside a skipped element.
  var ignored = 0;
  String? skipping;
  for (final event in events) {
    if (skipping != null) {
      if (event is XmlEnd && event.name == skipping) {
        skipping = null;
      }
      continue;
    }
    switch (event) {
      case XmlStart(:final name, :final attributes, :final closed):
        if (skip.contains(name)) {
          skipping = closed ? null : name;
          continue;
        }
        if (open.length >= xmlMaxDepth) {
          ignored += closed ? 0 : 1;
          continue;
        }
        final node = XmlNode(name, attributes);
        if (open.isEmpty) {
          root ??= node;
        } else {
          open.last.children.add(node);
        }
        if (!closed) {
          open.add(node);
        }
      case XmlEnd(:final name):
        if (ignored > 0) {
          ignored--;
          continue;
        }
        final at = open.lastIndexWhere((node) => node.name == name);
        if (at >= 0) {
          open.removeRange(at, open.length);
        }
      case XmlText(:final text):
        if (open.isNotEmpty) {
          open.last._text.write(text);
        }
    }
  }
  return root;
}
