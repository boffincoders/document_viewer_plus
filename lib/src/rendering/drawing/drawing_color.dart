import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/painting.dart' show HSLColor;

import '../ooxml/xml_tree.dart';

/// DrawingML gives percentages in thousandths of a percent.
const double drawingPercent = 100000;

/// DrawingML gives angles in 60,000ths of a degree.
const double drawingDegree = 60000;

const int _opaque = 0xFF000000;

/// The color of [holder], an element such as `solidFill` that contains one
/// color element, or null. Theme names are looked up in [palette] and the
/// changes the file makes to the color (tints, shades, transparency) are
/// applied.
///
/// ```dart
/// final color = drawingColor(shape.at(['spPr', 'solidFill']), palette);
/// ```
Color? drawingColor(XmlNode? holder, Map<String, Color> palette) {
  if (holder == null) {
    return null;
  }
  for (final node in holder.children) {
    final base = switch (node.name) {
      'srgbClr' => hexColor(node['val']),
      'sysClr' => hexColor(node['lastClr']),
      'schemeClr' => palette[node['val']],
      'prstClr' => _presetColors[node['val']],
      _ => null,
    };
    if (base != null) {
      return _modified(base, node);
    }
  }
  return null;
}

/// The opaque color written as six hexadecimal digits, or as eight with the
/// opacity first, which Excel ignores too, or null.
Color? hexColor(String? hex) {
  if (hex == null || (hex.length != 6 && hex.length != 8)) {
    return null;
  }
  final value = int.tryParse(hex, radix: 16);
  return value == null ? null : Color(_opaque | value);
}

/// [color] made lighter (a positive [tint] up to 1) or darker (down to -1),
/// as spreadsheets store it.
Color tintedColor(Color color, double tint) {
  if (tint == 0) {
    return color;
  }
  final hsl = HSLColor.fromColor(color);
  final light = tint < 0
      ? hsl.lightness * (1 + tint)
      : hsl.lightness * (1 - tint) + tint;
  return hsl.withLightness(light.clamp(0, 1)).toColor();
}

/// [color] drawn over white at [amount] of its strength, from 0 to 1.
Color softColor(Color color, double amount) =>
    Color.lerp(const Color(0xFFFFFFFF), color, amount)!;

Color _modified(Color base, XmlNode node) {
  var color = base;
  for (final change in node.children) {
    final raw = double.tryParse(change['val'] ?? '');
    if (raw == null) {
      continue;
    }
    final amount = raw / drawingPercent;
    final hsl = HSLColor.fromColor(color);
    color = switch (change.name) {
      'alpha' => color.withValues(alpha: amount.clamp(0, 1)),
      'lumMod' =>
        hsl.withLightness((hsl.lightness * amount).clamp(0, 1)).toColor(),
      'lumOff' =>
        hsl.withLightness((hsl.lightness + amount).clamp(0, 1)).toColor(),
      'satMod' =>
        hsl.withSaturation((hsl.saturation * amount).clamp(0, 1)).toColor(),
      // A tint keeps the stated share of the color and fills up with white;
      // a shade fills up with black.
      'tint' => _mixed(color, const Color(0xFFFFFFFF), 1 - amount),
      'shade' => _mixed(color, const Color(0xFF000000), 1 - amount),
      _ => color,
    };
  }
  return color;
}

Color _mixed(Color color, Color other, double share) => Color.lerp(
  color,
  other.withValues(alpha: color.a),
  math.min(1, math.max(0, share)),
)!;

const Map<String, Color> _presetColors = {
  'black': Color(0xFF000000),
  'white': Color(0xFFFFFFFF),
  'red': Color(0xFFFF0000),
  'green': Color(0xFF008000),
  'blue': Color(0xFF0000FF),
  'yellow': Color(0xFFFFFF00),
  'orange': Color(0xFFFFA500),
  'gray': Color(0xFF808080),
  'grey': Color(0xFF808080),
};

/// The names other parts use for the first four theme colors, unless a
/// slide master maps them differently.
const Map<String, String> _colorMap = {
  'bg1': 'lt1',
  'tx1': 'dk1',
  'bg2': 'lt2',
  'tx2': 'dk2',
};

/// The colors of the theme part [theme], under their own names and under the
/// names [aliases] gives them.
Map<String, Color> themeColors(
  XmlNode? theme, [
  Map<String, String> aliases = const {},
]) {
  final scheme = theme?.at(['themeElements', 'clrScheme']);
  final colors = <String, Color>{
    for (final slot in scheme?.children ?? const <XmlNode>[])
      slot.name: ?drawingColor(slot, const {}),
  };
  final own = colors.keys.toSet();
  for (final MapEntry(:key, :value) in {..._colorMap, ...aliases}.entries) {
    final color = colors[value];
    if (color != null && !own.contains(key)) {
      colors[key] = color;
    }
  }
  return colors;
}
