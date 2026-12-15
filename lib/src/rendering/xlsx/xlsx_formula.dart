import 'xlsx_reference.dart';

/// Reads a cell: its number, text or true and false, or null when empty.
typedef XlsxValueAt = Object? Function(String? sheet, int row, int column);

/// The most cells one range in a formula may read.
const int _maxRange = 20000;

final RegExp _token = RegExp(
  r'\s*(?:("(?:[^"]|"")*")|'
  r"((?:'[^']+'|[A-Za-z_][\w.]*)!)?(\$?[A-Za-z]{1,3}\$?\d+(?::\$?[A-Za-z]{1,3}\$?\d+)?)(?![\w(])|"
  r'(\d+\.?\d*(?:[eE][+-]?\d+)?|\.\d+)|([A-Za-z][\w.]*)|(<>|<=|>=|[-+*/^&=<>(),%]))',
);

/// The result of the simple formula [formula], such as the condition of a
/// conditional format, or null when it uses something this reader does not
/// know. The formula was written for the top-left cell of its range;
/// relative references move by [rows] and [columns] from there.
///
/// ```dart
/// xlsxEvaluate('AND(A1>2,B1="yes")', cells, rows: 3); // reads A4 and B4
/// ```
Object? xlsxEvaluate(
  String formula,
  XlsxValueAt valueAt, {
  int rows = 0,
  int columns = 0,
  int row = 0,
  int column = 0,
}) {
  try {
    final reader = _Formula(_split(formula), valueAt, rows, columns, (
      row,
      column,
    ));
    final value = reader._comparison();
    return reader._at == reader._tokens.length ? _single(value) : null;
  } on FormatException {
    return null;
  }
}

List<Match> _split(String formula) {
  final tokens = <Match>[];
  final text = formula.trim();
  var at = text.startsWith('=') ? 1 : 0;
  while (at < text.length) {
    final match = _token.matchAsPrefix(text, at);
    if (match == null) {
      throw const FormatException();
    }
    tokens.add(match);
    at = match.end;
  }
  return tokens;
}

Object? _single(Object? value) =>
    value is List<Object?> ? value.firstOrNull : value;

double _number(Object? value) => switch (_single(value)) {
  final double number => number,
  final bool on => on ? 1 : 0,
  null => 0,
  final other => double.parse('$other'),
};

bool _truth(Object? value) => switch (_single(value)) {
  final bool on => on,
  final double number => number != 0,
  null => false,
  _ => throw const FormatException(),
};

String _words(Object? value) => switch (_single(value)) {
  null => '',
  final bool on => on ? 'TRUE' : 'FALSE',
  final double number when number == number.roundToDouble() =>
    number.toStringAsFixed(0),
  final other => '$other',
};

/// Orders two values as Excel does: numbers, then text, then true and
/// false. Text ignores case, and an empty cell equals 0 and empty text.
int xlsxCompare(Object? left, Object? right) {
  int rank(Object value) => value is double
      ? 0
      : value is bool
      ? 2
      : 1;
  Object filled(Object? value, Object? other) =>
      value ?? (other is String ? '' : 0.0);
  final a = filled(left, right);
  final b = filled(right, left);
  if (rank(a) != rank(b)) {
    return rank(a).compareTo(rank(b));
  }
  return switch (a) {
    final double number => number.compareTo(b as double),
    final bool on => (on ? 1 : 0) - ((b as bool) ? 1 : 0),
    _ => '$a'.toLowerCase().compareTo('$b'.toLowerCase()),
  };
}

final class _Formula {
  _Formula(this._tokens, this._valueAt, this._rows, this._columns, this._cell);

  final List<Match> _tokens;
  final XlsxValueAt _valueAt;
  final int _rows;
  final int _columns;
  final (int, int) _cell;
  int _at = 0;

  String? get _operator => _at < _tokens.length ? _tokens[_at].group(6) : null;

  bool _take(String operator) {
    if (_operator != operator) {
      return false;
    }
    _at++;
    return true;
  }

  Object? _comparison() {
    var left = _joined();
    while (const {'=', '<>', '<', '>', '<=', '>='}.contains(_operator)) {
      final operator = _operator;
      _at++;
      final order = xlsxCompare(_single(left), _single(_joined()));
      left = switch (operator) {
        '=' => order == 0,
        '<>' => order != 0,
        '<' => order < 0,
        '>' => order > 0,
        '<=' => order <= 0,
        _ => order >= 0,
      };
    }
    return left;
  }

  Object? _joined() {
    var left = _sum();
    while (_take('&')) {
      left = _words(left) + _words(_sum());
    }
    return left;
  }

  Object? _sum() {
    var left = _product();
    while (_operator == '+' || _operator == '-') {
      final sign = _take('+') ? 1 : -1;
      if (sign < 0) {
        _at++;
      }
      left = _number(left) + sign * _number(_product());
    }
    return left;
  }

  Object? _product() {
    var left = _signed();
    while (_operator == '*' || _operator == '/') {
      final times = _take('*');
      if (!times) {
        _at++;
      }
      final right = _number(_signed());
      if (!times && right == 0) {
        throw const FormatException();
      }
      left = times ? _number(left) * right : _number(left) / right;
    }
    return left;
  }

  Object? _signed() {
    if (_take('-')) {
      return -_number(_signed());
    }
    if (_take('+')) {
      return _signed();
    }
    final value = _value();
    return _take('%') ? _number(value) / 100 : value;
  }

  Object? _value() {
    if (_take('(')) {
      final value = _comparison();
      _close();
      return value;
    }
    if (_at >= _tokens.length) {
      throw const FormatException();
    }
    final token = _tokens[_at++];
    final text = token.group(1);
    if (text != null) {
      return text.substring(1, text.length - 1).replaceAll('""', '"');
    }
    final reference = token.group(3);
    if (reference != null) {
      return _read(token.group(2), reference);
    }
    final number = token.group(4);
    if (number != null) {
      return double.parse(number);
    }
    final name = token.group(5)?.toUpperCase();
    if (name == 'TRUE' || name == 'FALSE') {
      if (_take('(')) {
        _close();
      }
      return name == 'TRUE';
    }
    if (name == null || !_take('(')) {
      throw const FormatException();
    }
    final arguments = <Object?>[];
    if (_operator != ')') {
      do {
        arguments.add(_comparison());
      } while (_take(','));
    }
    _close();
    return _call(name, arguments);
  }

  void _close() {
    if (!_take(')')) {
      throw const FormatException();
    }
  }

  Object? _read(String? prefix, String reference) {
    final moved = reference.split(':').map(_move).join(':');
    final found = xlsxReference('${prefix ?? ''}$moved');
    if (found == null) {
      throw const FormatException();
    }
    final (sheet: sheet, range: range) = found;
    if (range.top == range.bottom && range.left == range.right) {
      return _valueAt(sheet, range.top, range.left);
    }
    final count =
        (range.bottom - range.top + 1) * (range.right - range.left + 1);
    if (count > _maxRange) {
      throw const FormatException();
    }
    return <Object?>[
      for (var r = range.top; r <= range.bottom; r++)
        for (var c = range.left; c <= range.right; c++) _valueAt(sheet, r, c),
    ];
  }

  /// Moves the relative parts of a cell reference.
  String _move(String reference) {
    final cell = xlsxCellRef(reference);
    if (cell == null) {
      throw const FormatException();
    }
    final fixedColumn = reference.startsWith(r'$');
    final fixedRow = reference.lastIndexOf(r'$') > 0;
    final row = cell.row + (fixedRow ? 0 : _rows);
    final column = cell.column + (fixedColumn ? 0 : _columns);
    if (row < 0 || column < 0) {
      throw const FormatException();
    }
    return '${xlsxColumnName(column)}${row + 1}';
  }

  Object? _call(String name, List<Object?> arguments) {
    Object? at(int index) => index < arguments.length
        ? _single(arguments[index])
        : throw const FormatException();
    Iterable<Object?> all() =>
        arguments.expand((value) => value is List<Object?> ? value : [value]);
    Iterable<double> numbers() => all().whereType<double>();
    double part(
      Iterable<double> values,
      double Function(Iterable<double>) of,
    ) => values.isEmpty ? throw const FormatException() : of(values);
    return switch (name) {
      'AND' => all().every(_truth),
      'OR' => all().any(_truth),
      'NOT' => !_truth(at(0)),
      'IF' => _truth(at(0)) ? at(1) : (arguments.length > 2 ? at(2) : false),
      'ISBLANK' => at(0) == null,
      'ISNUMBER' => at(0) is double,
      'ISTEXT' => at(0) is String && !xlsxIsError(at(0)),
      'ISERROR' => xlsxIsError(at(0)),
      'ISEVEN' => _number(at(0)).truncate().isEven,
      'ISODD' => _number(at(0)).truncate().isOdd,
      'LEN' => _words(at(0)).length.toDouble(),
      'LEFT' => _cut(at(0), arguments.length > 1 ? at(1) : 1.0, end: false),
      'RIGHT' => _cut(at(0), arguments.length > 1 ? at(1) : 1.0, end: true),
      'UPPER' => _words(at(0)).toUpperCase(),
      'LOWER' => _words(at(0)).toLowerCase(),
      'TRIM' => _words(at(0)).trim(),
      'ABS' => _number(at(0)).abs(),
      'MOD' => _modulo(_number(at(0)), _number(at(1))),
      'ROW' =>
        (arguments.isEmpty ? _cell.$1 + 1 : throw const FormatException())
            .toDouble(),
      'COLUMN' =>
        (arguments.isEmpty ? _cell.$2 + 1 : throw const FormatException())
            .toDouble(),
      'SUM' => numbers().fold<double>(0, (sum, value) => sum + value),
      'COUNT' => numbers().length.toDouble(),
      'COUNTA' => all().nonNulls.length.toDouble(),
      'COUNTIF' when arguments.length == 2 =>
        _list(arguments[0])
            .where((value) => value != null && xlsxCompare(value, at(1)) == 0)
            .length
            .toDouble(),
      'MAX' => part(numbers(), (all) => all.reduce((a, b) => a > b ? a : b)),
      'MIN' => part(numbers(), (all) => all.reduce((a, b) => a < b ? a : b)),
      'AVERAGE' => part(
        numbers(),
        (all) => all.reduce((a, b) => a + b) / all.length,
      ),
      _ => throw const FormatException(),
    };
  }
}

List<Object?> _list(Object? value) => value is List<Object?> ? value : [value];

double _modulo(double value, double by) =>
    by == 0 ? throw const FormatException() : value - by * (value / by).floor();

String _cut(Object? value, Object? count, {required bool end}) {
  final text = _words(value);
  final length = _number(count).truncate().clamp(0, text.length);
  return end ? text.substring(text.length - length) : text.substring(0, length);
}

/// Whether [value] is an error such as `#N/A`.
bool xlsxIsError(Object? value) =>
    value is String && RegExp(r'^#[A-Z0-9/]+[!?]?$').hasMatch(value);

/// The letters of the zero-based [column].
///
/// ```dart
/// xlsxColumnName(26); // 'AA'
/// ```
String xlsxColumnName(int column) {
  var number = column + 1;
  final codes = <int>[];
  while (number > 0) {
    number--;
    codes.add(0x41 + number % 26);
    number ~/= 26;
  }
  return String.fromCharCodes(codes.reversed);
}
