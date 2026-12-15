import 'dart:math' as math;

/// The format code of Excel's built-in number format [id], or null when
/// the id is not built in (custom formats start at 164).
///
/// The built-in dates and times use the United States order that Excel
/// shows with an English (United States) locale.
///
/// ```dart
/// xlsxBuiltInFormat(10); // '0.00%'
/// ```
String? xlsxBuiltInFormat(int id) => _builtIn[id];

const Map<int, String> _builtIn = {
  0: 'General',
  1: '0',
  2: '0.00',
  3: '#,##0',
  4: '#,##0.00',
  5: r'$#,##0_);($#,##0)',
  6: r'$#,##0_);[Red]($#,##0)',
  7: r'$#,##0.00_);($#,##0.00)',
  8: r'$#,##0.00_);[Red]($#,##0.00)',
  9: '0%',
  10: '0.00%',
  11: '0.00E+00',
  12: '# ?/?',
  13: '# ??/??',
  14: 'm/d/yyyy',
  15: 'd-mmm-yy',
  16: 'd-mmm',
  17: 'mmm-yy',
  18: 'h:mm AM/PM',
  19: 'h:mm:ss AM/PM',
  20: 'h:mm',
  21: 'h:mm:ss',
  22: 'm/d/yyyy h:mm',
  37: '#,##0 ;(#,##0)',
  38: '#,##0 ;[Red](#,##0)',
  39: '#,##0.00;(#,##0.00)',
  40: '#,##0.00;[Red](#,##0.00)',
  41: r'_(* #,##0_);_(* \(#,##0\);_(* "-"_);_(@_)',
  42: r'_("$"* #,##0_);_("$"* \(#,##0\);_("$"* "-"_);_(@_)',
  43: r'_(* #,##0.00_);_(* \(#,##0.00\);_(* "-"??_);_(@_)',
  44: r'_("$"* #,##0.00_);_("$"* \(#,##0.00\);_("$"* "-"??_);_(@_)',
  45: 'mm:ss',
  46: '[h]:mm:ss',
  47: 'mm:ss.0',
  48: '##0.0E+0',
  49: '@',
};

const int _millisecondsPerSecond = 1000;
const int _millisecondsPerMinute = 60 * _millisecondsPerSecond;
const int _millisecondsPerHour = 60 * _millisecondsPerMinute;
const int _millisecondsPerDay = 24 * _millisecondsPerHour;
const int _hoursPerHalfDay = 12;
const int _percent = 100;
const int _thousand = 1000;
const int _thousandsGroup = 3;
const int _twoDigitYear = 100;
const int _shortName = 3;
const int _longName = 4;
const int _firstLetter = 5;

/// Excel's 1900 date system counts a 29 February 1900 that never existed:
/// serial 60. Later serials count from 30 December 1899, earlier ones
/// from 31 December 1899.
const int _fakeLeapDay = 60;

/// [value] shown with the Excel number format [code], as Excel shows it
/// with an English (United States) locale, or null when [code] is General,
/// text (`@`) or a format this function does not handle, such as
/// fractions. Callers then show the plain number.
///
/// Dates and times count days from 1900, or from 1904 when [date1904] is
/// true, as the workbook says.
///
/// ```dart
/// xlsxFormatNumber(42736, 'mm/dd/yy'); // '01/01/17'
/// xlsxFormatNumber(1234.5, '"€"#,##0.00'); // '€1,234.50'
/// xlsxFormatNumber(0.1, '0.00%'); // '10.00%'
/// ```
String? xlsxFormatNumber(num value, String code, {bool date1904 = false}) {
  if (!value.isFinite) {
    return null;
  }
  final sections = _sections(code);
  final hasNegative = sections.length > 1;
  final section = switch (value) {
    < 0 when hasNegative => sections[1],
    0 when sections.length > 2 => sections[2],
    _ => sections[0],
  };
  final tokens = _tokens(section);
  if (tokens.any((token) => token is _General || token is _Text)) {
    return null;
  }
  if (tokens.any((token) => token is _DatePart)) {
    if (value < 0) {
      return null;
    }
    return _date(value, tokens, date1904);
  }
  final numberIndex = tokens.indexWhere((token) => token is _Digits);
  if (numberIndex < 0) {
    // Only literals, such as "-" for zero in accounting formats.
    return tokens.map((token) => (token as _Literal).text).join();
  }
  final digits = tokens[numberIndex] as _Digits;
  if (digits.pattern.contains('/')) {
    return null;
  }
  final percents = tokens
      .where((token) => token is _Literal && token.text == '%')
      .length;
  final number = _digits(
    value.abs() * math.pow(_percent, percents),
    digits.pattern,
  );
  final sign = value < 0 && !hasNegative ? '-' : '';
  final buffer = StringBuffer(sign);
  for (final token in tokens) {
    buffer.write(token is _Digits ? number : (token as _Literal).text);
  }
  return buffer.toString();
}

/// The sections of [code], split at semicolons outside quotes.
List<String> _sections(String code) {
  final sections = <String>[];
  final current = StringBuffer();
  var quoted = false;
  for (var i = 0; i < code.length; i++) {
    final char = code[i];
    if (char == '"') {
      quoted = !quoted;
    } else if (char == r'\' && !quoted && i + 1 < code.length) {
      current
        ..write(char)
        ..write(code[++i]);
      continue;
    } else if (char == ';' && !quoted) {
      sections.add(current.toString());
      current.clear();
      continue;
    }
    current.write(char);
  }
  sections.add(current.toString());
  return sections;
}

sealed class _Token {
  const _Token();
}

final class _Literal extends _Token {
  const _Literal(this.text);
  final String text;
}

final class _Digits extends _Token {
  _Digits();
  final StringBuffer _pattern = StringBuffer();
  String get pattern => _pattern.toString();
}

final class _General extends _Token {
  const _General();
}

final class _Text extends _Token {
  const _Text();
}

final class _DatePart extends _Token {
  _DatePart(this.kind, this.length);

  /// One of y, m, d, h, s, n (minutes), H, M, S (elapsed), a (AM/PM),
  /// p (A/P) or f (fractions of a second).
  String kind;
  final int length;
}

const String _digitChars = '0#?';

/// The tokens of one format section.
List<_Token> _tokens(String section) {
  final tokens = <_Token>[];
  _Digits? digits;
  var i = 0;
  final lower = section.toLowerCase();
  bool startsWith(String text) => lower.startsWith(text, i);

  void literal(String text) {
    if (text.isNotEmpty) {
      tokens.add(_Literal(text));
    }
  }

  while (i < section.length) {
    final char = section[i];
    if (char == '"') {
      final end = section.indexOf('"', i + 1);
      final stop = end < 0 ? section.length : end;
      literal(section.substring(i + 1, stop));
      i = stop + 1;
    } else if (char == r'\' && i + 1 < section.length) {
      literal(section[i + 1]);
      i += 2;
    } else if (char == '_' && i + 1 < section.length) {
      // Space as wide as the next character.
      literal(' ');
      i += 2;
    } else if (char == '*' && i + 1 < section.length) {
      // Repeat the next character to fill the cell: nothing to fill here.
      i += 2;
    } else if (char == '[') {
      final end = section.indexOf(']', i);
      final stop = end < 0 ? section.length : end;
      final inside = section.substring(i + 1, stop);
      final elapsed = RegExp(r'^(h+|m+|s+)$', caseSensitive: false);
      if (inside.startsWith(r'$')) {
        // [$€-407]: a currency symbol and a locale.
        final dash = inside.indexOf('-');
        literal(inside.substring(1, dash < 0 ? inside.length : dash));
      } else if (elapsed.hasMatch(inside)) {
        tokens.add(_DatePart(inside[0].toUpperCase(), inside.length));
      }
      // Colors and conditions change nothing in the text.
      i = stop + 1;
    } else if (startsWith('general')) {
      tokens.add(const _General());
      i += 'general'.length;
    } else if (char == '@') {
      tokens.add(const _Text());
      i++;
    } else if (startsWith('am/pm')) {
      tokens.add(_DatePart('a', 0));
      i += 'am/pm'.length;
    } else if (startsWith('a/p')) {
      tokens.add(_DatePart('p', 0));
      i += 'a/p'.length;
    } else if ('ymdhs'.contains(lower[i])) {
      var end = i;
      while (end < section.length && lower[end] == lower[i]) {
        end++;
      }
      tokens.add(_DatePart(lower[i], end - i));
      i = end;
    } else if (char == '.' &&
        i + 1 < section.length &&
        section[i + 1] == '0' &&
        tokens.isNotEmpty &&
        tokens.last is _DatePart) {
      var end = i + 1;
      while (end < section.length && section[end] == '0') {
        end++;
      }
      tokens.add(_DatePart('f', end - i - 1));
      i = end;
    } else if (_digitChars.contains(char) ||
        (digits != null && (char == ',' || char == '.' || char == '/')) ||
        (char == '.' &&
            i + 1 < section.length &&
            _digitChars.contains(section[i + 1]))) {
      if (digits == null) {
        digits = _Digits();
        tokens.add(digits);
      }
      digits._pattern.write(char);
      i++;
    } else if ((char == 'E' || char == 'e') &&
        digits != null &&
        i + 1 < section.length &&
        (section[i + 1] == '+' || section[i + 1] == '-')) {
      digits._pattern
        ..write('E')
        ..write(section[i + 1]);
      i += 2;
      while (i < section.length && _digitChars.contains(section[i])) {
        digits._pattern.write(section[i]);
        i++;
      }
    } else {
      literal(char);
      i++;
    }
  }
  _resolveMinutes(tokens);
  return tokens;
}

/// Turns m into minutes when it follows hours or precedes seconds.
void _resolveMinutes(List<_Token> tokens) {
  final parts = tokens.whereType<_DatePart>().toList();
  for (var i = 0; i < parts.length; i++) {
    final part = parts[i];
    if (part.kind != 'm' || part.length > 2) {
      continue;
    }
    final before = i > 0 ? parts[i - 1].kind : null;
    final after = i + 1 < parts.length ? parts[i + 1].kind : null;
    if (before == 'h' || before == 'H' || after == 's' || after == 'S') {
      part.kind = 'n';
    }
  }
}

/// [value] laid out by the digit [pattern], such as `#,##0.00` or
/// `0.00E+00`.
String _digits(num value, String pattern) {
  final exponentAt = pattern.indexOf('E');
  var mantissa = exponentAt < 0 ? pattern : pattern.substring(0, exponentAt);
  // Commas after the last digit divide by a thousand each.
  var shown = value;
  while (mantissa.endsWith(',')) {
    mantissa = mantissa.substring(0, mantissa.length - 1);
    shown /= _thousand;
  }
  final point = mantissa.indexOf('.');
  final integer = point < 0 ? mantissa : mantissa.substring(0, point);
  final fraction = point < 0 ? '' : mantissa.substring(point + 1);
  final grouped = integer.contains(',');
  final minInteger = integer.split('').where((c) => c == '0').length;
  final maxDecimals = fraction.split('').where(_digitChars.contains).length;
  final minDecimals = fraction.split('').where((c) => c == '0').length;
  var exponent = 0;
  if (exponentAt >= 0) {
    if (shown != 0) {
      exponent = (math.log(shown) / math.ln10).floor();
      shown /= math.pow(10, exponent);
      // Rounding can carry the mantissa to 10, such as 9.99 to 10.0.
      if (double.parse(shown.toStringAsFixed(maxDecimals)) >= 10) {
        shown /= 10;
        exponent++;
      }
    }
  }
  final fixed = shown.toStringAsFixed(maxDecimals);
  final dot = fixed.indexOf('.');
  var whole = dot < 0 ? fixed : fixed.substring(0, dot);
  var decimals = dot < 0 ? '' : fixed.substring(dot + 1);
  while (decimals.length > minDecimals && decimals.endsWith('0')) {
    decimals = decimals.substring(0, decimals.length - 1);
  }
  if (whole == '0' && minInteger == 0) {
    whole = '';
  }
  whole = whole.padLeft(minInteger, '0');
  if (grouped) {
    whole = _group(whole);
  }
  final buffer = StringBuffer(whole);
  if (point >= 0) {
    buffer.write('.');
    buffer.write(decimals);
  }
  if (exponentAt >= 0) {
    final exponentPattern = pattern.substring(exponentAt + 2);
    final sign = exponent < 0
        ? '-'
        : pattern[exponentAt + 1] == '+'
        ? '+'
        : '';
    final minExponent = exponentPattern.split('').where((c) => c == '0').length;
    buffer
      ..write('E')
      ..write(sign)
      ..write(exponent.abs().toString().padLeft(minExponent, '0'));
  }
  return buffer.toString();
}

String _group(String digits) {
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % _thousandsGroup == 0) {
      buffer.write(',');
    }
    buffer.write(digits[i]);
  }
  return buffer.toString();
}

const List<String> _months = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

const List<String> _days = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

String _date(num serial, List<_Token> tokens, bool date1904) {
  final fractionDigits = tokens
      .whereType<_DatePart>()
      .where((part) => part.kind == 'f')
      .fold<int>(0, (most, part) => math.max(most, part.length));
  // Round to the smallest unit shown, as Excel does.
  final unit = _millisecondsPerSecond ~/ math.pow(10, fractionDigits).toInt();
  final total = (serial * _millisecondsPerDay / unit).round() * unit;
  final days = total ~/ _millisecondsPerDay;
  final time = total % _millisecondsPerDay;
  final int year;
  final int month;
  final int day;
  final int weekday;
  if (!date1904 && days == _fakeLeapDay) {
    (year, month, day, weekday) = (1900, 2, 29, DateTime.wednesday);
  } else {
    final base = date1904
        ? DateTime.utc(1904)
        : days < _fakeLeapDay
        ? DateTime.utc(1899, 12, 31)
        : DateTime.utc(1899, 12, 30);
    final date = base.add(Duration(days: days));
    (year, month, day, weekday) = (
      date.year,
      date.month,
      date.day,
      date.weekday,
    );
  }
  final hours = time ~/ _millisecondsPerHour;
  final minutes = time % _millisecondsPerHour ~/ _millisecondsPerMinute;
  final seconds = time % _millisecondsPerMinute ~/ _millisecondsPerSecond;
  final milliseconds = time % _millisecondsPerSecond;
  final twelveHour = tokens.any(
    (token) => token is _DatePart && (token.kind == 'a' || token.kind == 'p'),
  );
  String two(int value, int length) =>
      length > 1 ? value.toString().padLeft(2, '0') : value.toString();

  final buffer = StringBuffer();
  for (final token in tokens) {
    switch (token) {
      case _Literal(:final text):
        buffer.write(text);
      case _DatePart(:final kind, :final length):
        buffer.write(switch (kind) {
          'y' =>
            length <= 2
                ? (year % _twoDigitYear).toString().padLeft(2, '0')
                : year.toString(),
          'm' => switch (length) {
            >= _firstLetter => _months[month - 1][0],
            _longName => _months[month - 1],
            _shortName => _months[month - 1].substring(0, _shortName),
            _ => two(month, length),
          },
          'd' => switch (length) {
            >= _longName => _days[weekday - 1],
            _shortName => _days[weekday - 1].substring(0, _shortName),
            _ => two(day, length),
          },
          'h' => two(
            twelveHour
                ? (hours % _hoursPerHalfDay == 0
                      ? _hoursPerHalfDay
                      : hours % _hoursPerHalfDay)
                : hours,
            length,
          ),
          'n' => two(minutes, length),
          's' => two(seconds, length),
          'H' => two(total ~/ _millisecondsPerHour, length),
          'M' => two(total ~/ _millisecondsPerMinute, length),
          'S' => two(total ~/ _millisecondsPerSecond, length),
          'a' => hours < _hoursPerHalfDay ? 'AM' : 'PM',
          'p' => hours < _hoursPerHalfDay ? 'A' : 'P',
          'f' =>
            (milliseconds / _millisecondsPerSecond)
                .toStringAsFixed(length)
                .substring(1),
          _ => '',
        });
      case _Digits() || _General() || _Text():
        break;
    }
  }
  return buffer.toString();
}

final RegExp _colorName = RegExp(
  r'\[(Black|Blue|Cyan|Green|Magenta|Red|White|Yellow)\]',
  caseSensitive: false,
);

const Map<String, int> _colors = {
  'black': 0xFF000000,
  'blue': 0xFF0000FF,
  'cyan': 0xFF00FFFF,
  'green': 0xFF00B050,
  'magenta': 0xFFFF00FF,
  'red': 0xFFFF0000,
  'white': 0xFFFFFFFF,
  'yellow': 0xFFFFFF00,
};

/// The ARGB color the number format [code] gives [value], such as red for a
/// negative number in `0;[Red]-0`, or null.
///
/// ```dart
/// xlsxFormatColor(-2, '0;[Red]-0'); // 0xFFFF0000
/// ```
int? xlsxFormatColor(num value, String code) {
  if (!code.contains('[')) {
    return null;
  }
  final sections = _sections(code);
  final section = value < 0 && sections.length > 1
      ? sections[1]
      : value == 0 && sections.length > 2
      ? sections[2]
      : sections.first;
  return _colors[_colorName.firstMatch(section)?.group(1)?.toLowerCase()];
}
