import 'package:material_ui/material_ui.dart';

/// Provides default Material localizations when the app has none of the
/// kind this package's widgets use, for example in apps built with
/// package:flutter/material.dart.
Widget materialScope(BuildContext context, Widget child) {
  if (Localizations.of<MaterialLocalizations>(context, MaterialLocalizations) !=
      null) {
    return child;
  }
  return Localizations(
    locale: Localizations.maybeLocaleOf(context) ?? const Locale('en'),
    delegates: const [
      DefaultMaterialLocalizations.delegate,
      DefaultWidgetsLocalizations.delegate,
    ],
    child: child,
  );
}
