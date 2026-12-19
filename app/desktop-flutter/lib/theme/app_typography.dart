import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const _displayFamily = 'Oxanium';
const _bodyFamily = 'Exo2';

/// Decorative sci-fi display font for section headers and app title.
TextStyle homeCinemaDisplayStyle({
  double fontSize = 22,
  FontWeight fontWeight = FontWeight.w600,
  Color? color,
  double letterSpacing = 0.15,
}) {
  return TextStyle(
    fontFamily: _displayFamily,
    fontSize: fontSize,
    fontWeight: fontWeight,
    color: color,
    letterSpacing: letterSpacing,
    height: 1.15,
  );
}

/// Digital body font for metadata, buttons, and shelf labels.
TextStyle homeCinemaBodyStyle({
  double fontSize = 14,
  FontWeight fontWeight = FontWeight.w400,
  Color? color,
  double letterSpacing = 0.2,
}) {
  return TextStyle(
    fontFamily: _bodyFamily,
    fontSize: fontSize,
    fontWeight: fontWeight,
    color: color,
    letterSpacing: letterSpacing,
    height: 1.35,
  );
}

/// Jellyfin-like quiet shelf section header.
TextStyle homeCinemaShelfHeaderStyle(Color onSurface) {
  return TextStyle(
    fontFamily: _bodyFamily,
    fontSize: 18,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.3,
    color: onSurface.withValues(alpha: 0.9),
    height: 1.25,
  );
}

TextTheme homeCinemaTextTheme(Color onSurface, Color onSurfaceVariant) {
  return TextTheme(
    displayLarge: homeCinemaDisplayStyle(fontSize: 32, color: onSurface),
    displayMedium: homeCinemaDisplayStyle(fontSize: 26, color: onSurface),
    displaySmall: homeCinemaDisplayStyle(fontSize: 22, color: onSurface),
    headlineLarge: homeCinemaDisplayStyle(fontSize: 20, color: onSurface),
    headlineMedium: homeCinemaDisplayStyle(fontSize: 18, color: onSurface),
    headlineSmall: homeCinemaDisplayStyle(fontSize: 16, color: onSurface),
    titleLarge: homeCinemaShelfHeaderStyle(onSurface),
    titleMedium: homeCinemaBodyStyle(
      fontSize: 16,
      fontWeight: FontWeight.w600,
      color: onSurface,
    ),
    titleSmall: homeCinemaBodyStyle(
      fontSize: 14,
      fontWeight: FontWeight.w600,
      color: onSurface,
    ),
    bodyLarge: homeCinemaBodyStyle(fontSize: 16, color: onSurface),
    bodyMedium: homeCinemaBodyStyle(fontSize: 14, color: onSurface),
    bodySmall: homeCinemaBodyStyle(fontSize: 12, color: onSurfaceVariant),
    labelLarge: homeCinemaBodyStyle(
      fontSize: 14,
      fontWeight: FontWeight.w600,
      color: onSurface,
    ),
    labelMedium: homeCinemaBodyStyle(fontSize: 12, color: onSurfaceVariant),
    labelSmall: homeCinemaBodyStyle(fontSize: 11, color: onSurfaceVariant),
  );
}

/// Loads bundled variable fonts — implemented in [AppWarmup]; re-exported here.
Future<void> preloadHomeCinemaFonts() async {
  await Future.wait([
    _loadFontFamily(_displayFamily, 'assets/fonts/Oxanium-Variable.ttf'),
    _loadFontFamily(_bodyFamily, 'assets/fonts/Exo2-Variable.ttf'),
  ]);
}

Future<void> _loadFontFamily(String family, String assetPath) async {
  final loader = FontLoader(family);
  loader.addFont(rootBundle.load(assetPath));
  await loader.load();
}
