import 'package:flutter/material.dart';

import 'app_typography.dart';
import 'section_accent.dart';

/// Dark charcoal base; section accents come from [LibrarySectionTheme], not global orange.
ThemeData homeCinemaTheme() {
  const onSurface = Color(0xFFE8EAEF);
  const onSurfaceVariant = Color(0xFF8B92A8);
  const surface = Color(0xFF0A0C10);
  const surface2 = Color(0xFF141820);
  const surface3 = Color(0xFF1C2230);
  const border = Color(0xFF2A3140);
  const neutralPrimary = Color(0xFFC8CDD8);

  final textTheme = homeCinemaTextTheme(onSurface, onSurfaceVariant);

  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    visualDensity: const VisualDensity(horizontal: 0.5, vertical: 0.5),
    colorScheme: ColorScheme.dark(
      primary: neutralPrimary,
      onPrimary: Color(0xFF0A0C10),
      secondary: onSurfaceVariant,
      onSecondary: surface,
      surface: surface,
      onSurface: onSurface,
      onSurfaceVariant: onSurfaceVariant,
      outline: border,
      surfaceContainerHighest: surface3,
      surfaceContainerHigh: surface2,
    ),
    textTheme: textTheme,
    scaffoldBackgroundColor: Colors.transparent,
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      foregroundColor: onSurface,
      elevation: 0,
      scrolledUnderElevation: 0,
      shadowColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      toolbarHeight: 44,
      iconTheme: const IconThemeData(size: 20, color: onSurfaceVariant),
      actionsIconTheme: const IconThemeData(size: 20, color: onSurfaceVariant),
      titleTextStyle: homeCinemaDisplayStyle(
        fontSize: 16,
        fontWeight: FontWeight.w600,
        color: onSurface,
      ),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: surface2,
      selectedIconTheme: const IconThemeData(color: neutralPrimary),
      selectedLabelTextStyle: const TextStyle(color: neutralPrimary),
      unselectedIconTheme: const IconThemeData(color: onSurfaceVariant),
      unselectedLabelTextStyle: const TextStyle(color: onSurfaceVariant),
    ),
    cardTheme: CardThemeData(
      color: surface2.withValues(alpha: 0.85),
      margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: border),
      ),
      elevation: 2,
      shadowColor: Colors.black54,
    ),
    dialogTheme: const DialogThemeData(
      insetPadding: EdgeInsets.symmetric(horizontal: 40, vertical: 28),
    ),
    listTileTheme: const ListTileThemeData(
      contentPadding: EdgeInsets.symmetric(horizontal: 18, vertical: 6),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: surface3,
        foregroundColor: onSurface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: surface2.withValues(alpha: 0.9),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(24),
        borderSide: const BorderSide(color: border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(24),
        borderSide: const BorderSide(color: border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(24),
        borderSide: BorderSide(color: neutralPrimary.withValues(alpha: 0.5)),
      ),
    ),
    tabBarTheme: const TabBarThemeData(
      indicatorSize: TabBarIndicatorSize.label,
      dividerColor: Colors.transparent,
    ),
    extensions: const [
      LibrarySectionTheme(section: LibrarySection.home),
    ],
  );
}
