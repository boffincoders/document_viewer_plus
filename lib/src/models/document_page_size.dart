import 'package:flutter/foundation.dart';

/// A paper size for formats whose pages the viewer lays out itself: Excel
/// workbooks and CSV files. A Word 97-2003 document whose formatting cannot
/// be read is shown as text, and uses it too.
///
/// Sizes are in points, 1/72 of an inch, portrait unless built otherwise.
/// Without a page size those formats keep their screen layout: each sheet
/// is one page as large as its cells, and text pages are as wide as the
/// viewer. With one, every page has this size: a sheet is split across as
/// many pages as its cells need, and text flows from page to page.
///
/// ```dart
/// DocumentViewer.file(path: path, pageSize: DocumentPageSize.a4);
///
/// // A custom size, 15 × 20 cm:
/// const custom = DocumentPageSize(425.2, 566.9, name: '15 × 20 cm');
///
/// // At runtime, for example from your own menu:
/// await controller.setPageSize(DocumentPageSize.letter.landscape);
/// ```
@immutable
class DocumentPageSize {
  /// Creates a page size of [width] × [height] points.
  const DocumentPageSize(this.width, this.height, {this.name})
    : assert(width > 0 && height > 0, 'A page size must be positive.');

  /// ISO A3, 297 × 420 mm.
  static const DocumentPageSize a3 = DocumentPageSize(842, 1191, name: 'A3');

  /// ISO A4, 210 × 297 mm.
  static const DocumentPageSize a4 = DocumentPageSize(595, 842, name: 'A4');

  /// ISO A5, 148 × 210 mm.
  static const DocumentPageSize a5 = DocumentPageSize(420, 595, name: 'A5');

  /// US Letter, 8.5 × 11 in.
  static const DocumentPageSize letter = DocumentPageSize(
    612,
    792,
    name: 'Letter',
  );

  /// US Legal, 8.5 × 14 in.
  static const DocumentPageSize legal = DocumentPageSize(
    612,
    1008,
    name: 'Legal',
  );

  /// The sizes the built-in toolbar offers, in menu order.
  static const List<DocumentPageSize> common = [a4, letter, legal, a3, a5];

  /// The width in points.
  final double width;

  /// The height in points.
  final double height;

  /// A label for menus, such as "A4". Not part of equality.
  final String? name;

  /// This size with its long side across. Already landscape sizes are
  /// returned unchanged.
  DocumentPageSize get landscape => width >= height
      ? this
      : DocumentPageSize(
          height,
          width,
          name: name == null ? null : '$name landscape',
        );

  /// Whether the page is wider than tall.
  bool get isLandscape => width > height;

  @override
  bool operator ==(Object other) =>
      other is DocumentPageSize &&
      other.width == width &&
      other.height == height;

  @override
  int get hashCode => Object.hash(width, height);

  @override
  String toString() =>
      'DocumentPageSize(${name ?? '$width × $height'}: '
      '$width × $height pt)';
}
