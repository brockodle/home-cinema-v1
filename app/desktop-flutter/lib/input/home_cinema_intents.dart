import 'package:flutter/material.dart';
import 'package:flutter/widgets.dart';

/// Pop route or dismiss overlay.
class BackIntent extends Intent {
  const BackIntent();
}

/// Next library section tab (R1 / Ctrl+Tab).
class TabNextIntent extends Intent {
  const TabNextIntent();
}

/// Previous library section tab (L1 / Ctrl+Shift+Tab).
class TabPrevIntent extends Intent {
  const TabPrevIntent();
}

/// Move grid/list selection.
enum GridMoveDirection { up, down, left, right }

class GridMoveIntent extends Intent {
  const GridMoveIntent(this.direction);
  final GridMoveDirection direction;
}

class PlayerPlayPauseIntent extends Intent {
  const PlayerPlayPauseIntent();
}

class PlayerSeekIntent extends Intent {
  const PlayerSeekIntent(this.deltaSeconds);
  final int deltaSeconds;
}

class PlayerVolumeIntent extends Intent {
  const PlayerVolumeIntent(this.delta);
  final double delta;
}

class PlayerMuteIntent extends Intent {
  const PlayerMuteIntent();
}

class PlayerSkipNextIntent extends Intent {
  const PlayerSkipNextIntent();
}

class PlayerToggleTheaterIntent extends Intent {
  const PlayerToggleTheaterIntent();
}
