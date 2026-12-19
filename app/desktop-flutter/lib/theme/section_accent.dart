import 'package:flutter/material.dart';

/// Accent colors for library tabs (Kodi-inspired section theming).
enum LibrarySection {
  home,
  movies,
  tv,
  musicVideo,
  music,
  games,
  photos,
}

extension LibrarySectionIndex on LibrarySection {
  static LibrarySection fromTabIndex(int index) {
    switch (index) {
      case 1:
        return LibrarySection.movies;
      case 2:
        return LibrarySection.tv;
      case 3:
        return LibrarySection.musicVideo;
      case 4:
        return LibrarySection.music;
      case 5:
        return LibrarySection.games;
      case 6:
        return LibrarySection.photos;
      default:
        return LibrarySection.home;
    }
  }
}

extension LibrarySectionColors on LibrarySection {
  Color get accent {
    switch (this) {
      case LibrarySection.home:
        return const Color(0xFFE8A849);
      case LibrarySection.movies:
        return const Color(0xFF7C6BF0);
      case LibrarySection.tv:
        return const Color(0xFF2EBFA5);
      case LibrarySection.musicVideo:
        return const Color(0xFFE86B8A);
      case LibrarySection.music:
        return const Color(0xFF5CB85C);
      case LibrarySection.games:
        return const Color(0xFF4A9FE8);
      case LibrarySection.photos:
        return const Color(0xFFF0A050);
    }
  }

  Color get accentMuted => accent.withValues(alpha: 0.18);

  LinearGradient get navGradient => LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          accent.withValues(alpha: 0.22),
          accent.withValues(alpha: 0.04),
          Colors.transparent,
        ],
      );
}

/// Active library section passed down the widget tree.
class LibrarySectionTheme extends ThemeExtension<LibrarySectionTheme> {
  const LibrarySectionTheme({required this.section});

  final LibrarySection section;

  Color get accent => section.accent;
  Color get accentMuted => section.accentMuted;
  LinearGradient get navGradient => section.navGradient;

  @override
  LibrarySectionTheme copyWith({LibrarySection? section}) {
    return LibrarySectionTheme(section: section ?? this.section);
  }

  @override
  LibrarySectionTheme lerp(LibrarySectionTheme? other, double t) {
    if (other == null) return this;
    return t < 0.5 ? this : other;
  }

  static LibrarySectionTheme of(BuildContext context) {
    return Theme.of(context).extension<LibrarySectionTheme>() ??
        const LibrarySectionTheme(section: LibrarySection.home);
  }
}

/// Scoped accent for detail/hub screens derived from a poster dominant color.
ThemeData themeWithPosterAccent(ThemeData base, Color accent) {
  return base.copyWith(
    colorScheme: base.colorScheme.copyWith(
      primary: accent,
      secondary: accent.withValues(alpha: 0.85),
    ),
  );
}

ThemeData themeForLibrarySection(ThemeData base, LibrarySection section) {
  final accent = section.accent;
  final otherExtensions = base.extensions.values
      .where((e) => e is! LibrarySectionTheme)
      .toList();
  return base.copyWith(
    colorScheme: base.colorScheme.copyWith(
      primary: accent,
      secondary: accent.withValues(alpha: 0.85),
    ),
    extensions: [
      ...otherExtensions,
      LibrarySectionTheme(section: section),
    ],
  );
}
