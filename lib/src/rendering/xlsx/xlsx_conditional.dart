import 'dart:math' as math;
import 'dart:ui';

import '../drawing/drawing_color.dart';
import '../ooxml/xml_tree.dart';
import 'xlsx_formula.dart';
import 'xlsx_model.dart';
import 'xlsx_reference.dart';
import 'xlsx_styles.dart';

/// The most cells one rule of a conditional format is applied to.
const int _maxCells = 50000;

/// How much of a cell Excel 2007's data bars cover at least and at most.
const double _shortestBar = 10;
const double _longestBar = 90;

const Color _negativeBar = Color(0xFFFF0000);

const Color _red = Color(0xFFD65532);
const Color _yellow = Color(0xFFEAC282);
const Color _green = Color(0xFF68A490);
const Color _gray = Color(0xFF808080);
const Color _blue = Color(0xFF4472C4);

/// What conditional formatting changes about a cell.
typedef XlsxConditional = ({XlsxCellStyle style, XlsxExtras extras});

/// Applies the conditional formats of a worksheet.
///
/// Rules that depend on today's date are left out, because the file was
/// formatted on another day.
final class XlsxConditionalFormats {
  /// Reads the rules under [sheet], the root of a worksheet of [rowCount]
  /// rows and [columnCount] columns, whose cells [valueAt] reads.
  XlsxConditionalFormats(
    XmlNode sheet,
    this._styles,
    this._valueAt, {
    required this.rowCount,
    required this.columnCount,
  }) {
    // Newer details of a data bar are stored apart from its rule.
    final newer = {
      for (final rule in sheet.descendants('cfRule'))
        if (rule['id'] != null && rule.child('dataBar') != null)
          rule['id']: rule.child('dataBar')!,
    };
    final rules = <(int, List<XlsxRange>, XmlNode)>[
      for (final format in sheet.all('conditionalFormatting'))
        for (final rule in format.all('cfRule'))
          (
            int.tryParse(rule['priority'] ?? '') ?? 0,
            xlsxRanges(format['sqref']),
            rule,
          ),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    for (final (_, ranges, rule) in rules) {
      _apply(ranges, rule, newer);
    }
  }

  final XlsxStyles _styles;
  final XlsxValueAt _valueAt;

  /// The number of rows with cells.
  final int rowCount;

  /// The number of columns with cells.
  final int columnCount;

  final Map<(int, int), XlsxConditional> _cells = {};
  final Set<(int, int)> _stopped = {};

  /// What the rules change about the cell at [row] and [column], or null.
  XlsxConditional? at(int row, int column) => _cells[(row, column)];

  void _apply(
    List<XlsxRange> ranges,
    XmlNode rule,
    Map<String?, XmlNode> newer,
  ) {
    final cells = <(int, int)>[
      for (final range in ranges)
        for (var r = range.top; r <= math.min(range.bottom, rowCount - 1); r++)
          for (
            var c = range.left;
            c <= math.min(range.right, columnCount - 1);
            c++
          )
            (r, c),
    ];
    if (cells.isEmpty || cells.length > _maxCells) {
      return;
    }
    final scale = rule.child('colorScale');
    final bar = rule.child('dataBar');
    final icons = rule.child('iconSet');
    if (scale != null) {
      _colorScale(cells, scale);
    } else if (bar != null) {
      _dataBar(cells, bar, newer[rule.descendants('id').firstOrNull?.text]);
    } else if (icons != null) {
      _iconSet(cells, icons);
    } else {
      _highlight(ranges.first, cells, rule);
    }
  }

  /// Adds [style] and [extras] below what earlier rules, which have the
  /// higher priority, already set.
  void _add((int, int) cell, {XlsxCellStyle? style, XlsxExtras? extras}) {
    if (_stopped.contains(cell)) {
      return;
    }
    final before = _cells[cell];
    _cells[cell] = (
      style: before == null
          ? style ?? XlsxCellStyle.plain
          : (style ?? XlsxCellStyle.plain).over(before.style),
      extras: before == null
          ? extras ?? XlsxExtras.none
          : before.extras.copyWith(
              bar: before.extras.bar ?? extras?.bar,
              icon: before.extras.icon ?? extras?.icon,
              hideText: before.extras.hideText || (extras?.hideText ?? false),
            ),
    );
  }

  void _highlight(XlsxRange first, List<(int, int)> cells, XmlNode rule) {
    final index = int.tryParse(rule['dxfId'] ?? '') ?? -1;
    final style = index >= 0 && index < _styles.differences.length
        ? _styles.differences[index]
        : XlsxCellStyle.plain;
    final test = _test(first, cells, rule);
    if (test == null) {
      return;
    }
    for (final cell in cells) {
      if (test(cell)) {
        _add(cell, style: style);
        if (rule['stopIfTrue'] == '1') {
          _stopped.add(cell);
        }
      }
    }
  }

  bool Function((int, int) cell)? _test(
    XlsxRange first,
    List<(int, int)> cells,
    XmlNode rule,
  ) {
    final formulas = [for (final node in rule.all('formula')) node.text];
    Object? value((int, int) cell) => _valueAt(null, cell.$1, cell.$2);
    Object? formula(int index, (int, int) cell) => index >= formulas.length
        ? null
        : xlsxEvaluate(
            formulas[index],
            _valueAt,
            rows: cell.$1 - first.top,
            columns: cell.$2 - first.left,
            row: cell.$1,
            column: cell.$2,
          );
    String text((int, int) cell) => switch (value(cell)) {
      null => '',
      final double number when number == number.roundToDouble() =>
        number.toStringAsFixed(0),
      final other => '$other'.toLowerCase(),
    };
    final words = (rule['text'] ?? '').toLowerCase();
    bool blank((int, int) cell) => text(cell).trim().isEmpty;
    bool compare((int, int) cell, bool Function(int order) test) {
      final found = value(cell);
      final other = formula(0, cell);
      return found != null && other != null && test(xlsxCompare(found, other));
    }

    bool between((int, int) cell) {
      final (found, low, high) = (
        value(cell),
        formula(0, cell),
        formula(1, cell),
      );
      return found != null &&
          low != null &&
          high != null &&
          xlsxCompare(found, low) >= 0 &&
          xlsxCompare(found, high) <= 0;
    }

    switch (rule['type']) {
      case 'cellIs':
        return switch (rule['operator']) {
          'lessThan' => (cell) => compare(cell, (order) => order < 0),
          'lessThanOrEqual' => (cell) => compare(cell, (order) => order <= 0),
          'greaterThan' => (cell) => compare(cell, (order) => order > 0),
          'greaterThanOrEqual' => (cell) => compare(
            cell,
            (order) => order >= 0,
          ),
          'notEqual' => (cell) => compare(cell, (order) => order != 0),
          'between' => between,
          'notBetween' => (cell) => value(cell) != null && !between(cell),
          _ => (cell) => compare(cell, (order) => order == 0),
        };
      case 'containsText':
        return (cell) => words.isNotEmpty && text(cell).contains(words);
      case 'notContainsText':
        return (cell) => !text(cell).contains(words);
      case 'beginsWith':
        return (cell) => words.isNotEmpty && text(cell).startsWith(words);
      case 'endsWith':
        return (cell) => words.isNotEmpty && text(cell).endsWith(words);
      case 'containsBlanks':
        return blank;
      case 'notContainsBlanks':
        return (cell) => !blank(cell);
      case 'containsErrors':
        return (cell) => xlsxIsError(value(cell));
      case 'notContainsErrors':
        return (cell) => !xlsxIsError(value(cell));
      case 'expression':
        return (cell) => switch (formula(0, cell)) {
          final bool on => on,
          final double number => number != 0,
          _ => false,
        };
      case 'duplicateValues' || 'uniqueValues':
        final counts = <String, int>{};
        for (final cell in cells) {
          counts.update(text(cell), (count) => count + 1, ifAbsent: () => 1);
        }
        final repeated = rule['type'] == 'duplicateValues';
        return (cell) => !blank(cell) && (counts[text(cell)]! > 1) == repeated;
      case 'top10':
        final numbers = _numbers(cells);
        if (numbers.isEmpty) {
          return null;
        }
        final rank = int.tryParse(rule['rank'] ?? '') ?? 10;
        final count = rule['percent'] == '1'
            ? numbers.length * rank ~/ 100
            : rank;
        final at = count.clamp(1, numbers.length);
        final lowest = rule['bottom'] == '1';
        final limit = lowest ? numbers[at - 1] : numbers[numbers.length - at];
        return (cell) => switch (value(cell)) {
          final double number => lowest ? number <= limit : number >= limit,
          _ => false,
        };
      case 'aboveAverage':
        final numbers = _numbers(cells);
        if (numbers.isEmpty) {
          return null;
        }
        final mean = numbers.reduce((a, b) => a + b) / numbers.length;
        final above = rule['aboveAverage'] != '0';
        final equal = rule['equalAverage'] == '1';
        return (cell) => switch (value(cell)) {
          final double number =>
            (above ? number > mean : number < mean) ||
                (equal && number == mean),
          _ => false,
        };
      default:
        return null;
    }
  }

  /// The numbers in [cells], lowest first.
  List<double> _numbers(List<(int, int)> cells) => [
    for (final (row, column) in cells)
      if (_valueAt(null, row, column) case final double number) number,
  ]..sort();

  /// The number a `cfvo` element stands for among the sorted [numbers].
  double _limit(XmlNode node, List<double> numbers, double fallback) {
    final value = node['val'] ?? node.child('f')?.text ?? '';
    final number =
        double.tryParse(value) ??
        switch (xlsxEvaluate(value, _valueAt)) {
          final double found => found,
          _ => null,
        };
    final (low, high) = (numbers.first, numbers.last);
    switch (node['type']) {
      case 'min' || 'autoMin':
        return node['type'] == 'min' ? low : math.min(0, low);
      case 'max' || 'autoMax':
        return node['type'] == 'max' ? high : math.max(0, high);
      case 'percent' when number != null:
        return low + (high - low) * number / 100;
      case 'percentile' when number != null:
        final at = (numbers.length - 1) * (number / 100).clamp(0, 1);
        final floor = at.floor();
        final next = math.min(floor + 1, numbers.length - 1);
        return numbers[floor] + (numbers[next] - numbers[floor]) * (at - floor);
      default:
        return number ?? fallback;
    }
  }

  void _colorScale(List<(int, int)> cells, XmlNode scale) {
    final numbers = _numbers(cells);
    final nodes = scale.all('cfvo').toList();
    final colors = [
      for (final node in scale.all('color'))
        _styles.color(node) ?? const Color(0xFFFFFFFF),
    ];
    if (numbers.isEmpty || nodes.length < 2 || colors.length < nodes.length) {
      return;
    }
    final limits = [
      for (final node in nodes) _limit(node, numbers, numbers.first),
    ];
    for (final cell in cells) {
      final value = _valueAt(null, cell.$1, cell.$2);
      if (value is! double) {
        continue;
      }
      var at = 0;
      while (at + 2 < limits.length && value > limits[at + 1]) {
        at++;
      }
      final span = limits[at + 1] - limits[at];
      final share = span <= 0
          ? (value > limits[at] ? 1.0 : 0.0)
          : ((value - limits[at]) / span).clamp(0.0, 1.0);
      _add(
        cell,
        style: XlsxCellStyle(
          fill: Color.lerp(colors[at], colors[at + 1], share),
        ),
      );
    }
  }

  void _dataBar(List<(int, int)> cells, XmlNode bar, XmlNode? newer) {
    final numbers = _numbers(cells);
    final nodes = bar.all('cfvo').toList();
    final color = _styles.color(bar.child('color'));
    if (numbers.isEmpty || nodes.length < 2 || color == null) {
      return;
    }
    final later = newer?.all('cfvo').toList() ?? const <XmlNode>[];
    final limits = later.length == 2 ? later : nodes;
    final low = _limit(limits[0], numbers, numbers.first);
    final high = _limit(limits[1], numbers, numbers.last);
    double length(String name, double fallback) =>
        (double.tryParse(newer?[name] ?? bar[name] ?? '') ?? fallback) / 100;
    final shortest = length('minLength', _shortestBar);
    final longest = length('maxLength', _longestBar);
    final negative =
        _styles.color(newer?.child('negativeFillColor')) ?? _negativeBar;
    final soft = newer?['gradient'] != '0';
    Color shown(Color color) => soft ? softColor(color, 0.6) : color;
    for (final cell in cells) {
      final value = _valueAt(null, cell.$1, cell.$2);
      if (value is! double) {
        continue;
      }
      final double from;
      final double to;
      if (low < 0 && high > 0) {
        // Bars on both sides of zero.
        from = -low / (high - low);
        to = ((value - low) / (high - low)).clamp(0.0, 1.0);
      } else {
        final share = high <= low
            ? 1.0
            : ((value - low) / (high - low)).clamp(0.0, 1.0);
        from = 0;
        to = shortest + (longest - shortest) * share;
      }
      _add(
        cell,
        extras: XlsxExtras(
          bar: (
            from: math.min(from, to),
            to: math.max(from, to),
            color: shown(value < 0 && from > 0 ? negative : color),
          ),
          hideText: bar['showValue'] == '0',
        ),
      );
    }
  }

  void _iconSet(List<(int, int)> cells, XmlNode icons) {
    final numbers = _numbers(cells);
    final nodes = icons.all('cfvo').toList();
    final (kind, plain) = _iconKind(icons['iconSet'] ?? '3TrafficLights1');
    if (numbers.isEmpty || nodes.length < 2) {
      return;
    }
    final limits = [
      for (final node in nodes) _limit(node, numbers, numbers.first),
    ];
    for (final cell in cells) {
      final value = _valueAt(null, cell.$1, cell.$2);
      if (value is! double) {
        continue;
      }
      var at = 0;
      for (var i = 1; i < limits.length; i++) {
        if (nodes[i]['gte'] == '0' ? value > limits[i] : value >= limits[i]) {
          at = i;
        }
      }
      if (icons['reverse'] == '1') {
        at = limits.length - 1 - at;
      }
      final level = at / (limits.length - 1);
      _add(
        cell,
        extras: XlsxExtras(
          icon: (
            kind: kind,
            level: level,
            color:
                plain ??
                (level < 0.34
                    ? _red
                    : level > 0.66
                    ? _green
                    : _yellow),
          ),
          hideText: icons['showValue'] == '0',
        ),
      );
    }
  }
}

/// The pictures of the icon set [name], and their color when all share one.
(XlsxIconKind, Color?) _iconKind(String name) {
  final kind = name.contains('Arrows')
      ? XlsxIconKind.arrow
      : name.contains('Flags')
      ? XlsxIconKind.flag
      : name.contains('Symbols')
      ? XlsxIconKind.symbol
      : name.contains('Rating') || name.contains('Boxes')
      ? XlsxIconKind.rating
      : name.contains('Quarters') || name.contains('Stars')
      ? XlsxIconKind.quarter
      : name.contains('Triangles')
      ? XlsxIconKind.triangle
      : XlsxIconKind.circle;
  return (
    kind,
    name.endsWith('Gray') || kind == XlsxIconKind.quarter
        ? _gray
        : kind == XlsxIconKind.rating
        ? _blue
        : null,
  );
}
