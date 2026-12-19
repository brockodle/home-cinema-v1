import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'home_cinema_intents.dart';

/// Global keyboard bindings for library browse (not player-specific).
Map<ShortcutActivator, Intent> homeCinemaBrowseShortcuts() {
  return {
    const SingleActivator(LogicalKeyboardKey.arrowUp): const GridMoveIntent(
      GridMoveDirection.up,
    ),
    const SingleActivator(LogicalKeyboardKey.arrowDown): const GridMoveIntent(
      GridMoveDirection.down,
    ),
    const SingleActivator(LogicalKeyboardKey.arrowLeft): const GridMoveIntent(
      GridMoveDirection.left,
    ),
    const SingleActivator(LogicalKeyboardKey.arrowRight): const GridMoveIntent(
      GridMoveDirection.right,
    ),
    const SingleActivator(LogicalKeyboardKey.escape): const BackIntent(),
    const SingleActivator(LogicalKeyboardKey.browserBack): const BackIntent(),
    const SingleActivator(LogicalKeyboardKey.goBack): const BackIntent(),
    const SingleActivator(LogicalKeyboardKey.tab, control: true):
        const TabNextIntent(),
    const SingleActivator(LogicalKeyboardKey.tab, control: true, shift: true):
        const TabPrevIntent(),
    const SingleActivator(LogicalKeyboardKey.keyQ, alt: true):
        const TabPrevIntent(),
    const SingleActivator(LogicalKeyboardKey.keyE, alt: true):
        const TabNextIntent(),
    const SingleActivator(LogicalKeyboardKey.digit1): const SectionJumpIntent(0),
    const SingleActivator(LogicalKeyboardKey.digit2): const SectionJumpIntent(1),
    const SingleActivator(LogicalKeyboardKey.digit3): const SectionJumpIntent(2),
    const SingleActivator(LogicalKeyboardKey.digit4): const SectionJumpIntent(3),
    const SingleActivator(LogicalKeyboardKey.digit5): const SectionJumpIntent(4),
    const SingleActivator(LogicalKeyboardKey.digit6): const SectionJumpIntent(5),
    const SingleActivator(LogicalKeyboardKey.digit7): const SectionJumpIntent(6),
  };
}

/// Player theater shortcuts.
Map<ShortcutActivator, Intent> homeCinemaPlayerShortcuts() {
  return {
    const SingleActivator(LogicalKeyboardKey.space): const PlayerPlayPauseIntent(),
    const SingleActivator(LogicalKeyboardKey.keyK): const PlayerPlayPauseIntent(),
    const SingleActivator(LogicalKeyboardKey.arrowLeft):
        const PlayerSeekIntent(-10),
    const SingleActivator(LogicalKeyboardKey.arrowRight):
        const PlayerSeekIntent(10),
    const SingleActivator(LogicalKeyboardKey.arrowLeft, shift: true):
        const PlayerSeekIntent(-30),
    const SingleActivator(LogicalKeyboardKey.arrowRight, shift: true):
        const PlayerSeekIntent(30),
    const SingleActivator(LogicalKeyboardKey.arrowUp):
        const PlayerVolumeIntent(5),
    const SingleActivator(LogicalKeyboardKey.arrowDown):
        const PlayerVolumeIntent(-5),
    const SingleActivator(LogicalKeyboardKey.keyM): const PlayerMuteIntent(),
    const SingleActivator(LogicalKeyboardKey.keyF):
        const PlayerToggleTheaterIntent(),
    const SingleActivator(LogicalKeyboardKey.keyN): const PlayerSkipNextIntent(),
    const SingleActivator(LogicalKeyboardKey.escape): const BackIntent(),
    const SingleActivator(LogicalKeyboardKey.mediaPlayPause):
        const PlayerPlayPauseIntent(),
    const SingleActivator(LogicalKeyboardKey.mediaPlay):
        const PlayerPlayPauseIntent(),
    const SingleActivator(LogicalKeyboardKey.mediaPause):
        const PlayerPlayPauseIntent(),
    const SingleActivator(LogicalKeyboardKey.audioVolumeUp):
        const PlayerVolumeIntent(5),
    const SingleActivator(LogicalKeyboardKey.audioVolumeDown):
        const PlayerVolumeIntent(-5),
    const SingleActivator(LogicalKeyboardKey.mediaTrackNext):
        const PlayerSkipNextIntent(),
  };
}

class SectionJumpIntent extends Intent {
  const SectionJumpIntent(this.index);
  final int index;
}

int? sectionIndexFromIntent(Intent intent) {
  if (intent is SectionJumpIntent) return intent.index;
  return null;
}
