import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:navis/src/theme/navis_theme.dart';

/// Loads Inter and the icon font, so a golden shows real text and glyphs.
Future<void> loadGoldenFonts() async {
  for (final (family, asset) in const <(String, String)>[
    (navisFontFamily, 'assets/fonts/InterVariable.ttf'),
    ('MaterialIcons', 'fonts/MaterialIcons-Regular.otf'),
  ]) {
    await (FontLoader(family)..addFont(rootBundle.load(asset))).load();
  }
}
