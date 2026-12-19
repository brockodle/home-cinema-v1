import 'package:flutter/material.dart';

import '../playback/music_playback_controller.dart';
import '../playback/music_queue.dart';

/// Shared transport row: shuffle · prev · play/pause · next · repeat.
class MusicPlayerTransportBar extends StatelessWidget {
  const MusicPlayerTransportBar({
    super.key,
    required this.snapshot,
    required this.onToggleShuffle,
    required this.onPrevious,
    required this.onTogglePlayPause,
    required this.onNext,
    required this.onCycleRepeat,
    this.iconSize = 28,
    this.playIconSize = 44,
    this.dense = false,
  });

  final MusicPlaybackSnapshot snapshot;
  final VoidCallback onToggleShuffle;
  final VoidCallback onPrevious;
  final VoidCallback onTogglePlayPause;
  final VoidCallback onNext;
  final VoidCallback onCycleRepeat;
  final double iconSize;
  final double playIconSize;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final inactive = cs.onSurfaceVariant.withValues(alpha: 0.55);
    final active = cs.primary;

    IconData repeatIcon() {
      switch (snapshot.repeatMode) {
        case MusicRepeatMode.one:
          return Icons.repeat_one_on;
        case MusicRepeatMode.all:
          return Icons.repeat_on;
        case MusicRepeatMode.off:
          return Icons.repeat;
      }
    }

    Color repeatColor() {
      return snapshot.repeatMode == MusicRepeatMode.off ? inactive : active;
    }

    final gap = dense ? 4.0 : 12.0;

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        IconButton(
          tooltip: snapshot.shuffleEnabled ? 'Shuffle on' : 'Shuffle off',
          onPressed: onToggleShuffle,
          icon: Icon(
            snapshot.shuffleEnabled ? Icons.shuffle_on : Icons.shuffle,
            size: iconSize,
            color: snapshot.shuffleEnabled ? active : inactive,
          ),
        ),
        SizedBox(width: gap),
        IconButton(
          tooltip: 'Previous',
          onPressed: snapshot.hasPrevious ? onPrevious : null,
          icon: Icon(Icons.skip_previous, size: iconSize + 4),
        ),
        IconButton(
          tooltip: snapshot.playing ? 'Pause' : 'Play',
          onPressed: onTogglePlayPause,
          icon: Icon(
            snapshot.playing ? Icons.pause_circle_filled : Icons.play_circle_filled,
            size: playIconSize,
            color: active,
          ),
        ),
        IconButton(
          tooltip: 'Next',
          onPressed: snapshot.hasNext ? onNext : null,
          icon: Icon(Icons.skip_next, size: iconSize + 4),
        ),
        SizedBox(width: gap),
        IconButton(
          tooltip: 'Repeat',
          onPressed: onCycleRepeat,
          icon: Icon(repeatIcon(), size: iconSize, color: repeatColor()),
        ),
      ],
    );
  }
}

/// Elapsed / remaining labels around a seek slider.
class MusicPlayerSeekBar extends StatelessWidget {
  const MusicPlayerSeekBar({
    super.key,
    required this.snapshot,
    required this.onSeekFraction,
    this.showRemaining = true,
  });

  final MusicPlaybackSnapshot snapshot;
  final ValueChanged<double> onSeekFraction;
  final bool showRemaining;

  static String _fmt(Duration x) {
    if (x.isNegative) x = Duration.zero;
    final total = x.inSeconds;
    final m = total ~/ 60;
    final s = total % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final label = Theme.of(context).textTheme.labelSmall?.copyWith(
          color: cs.onSurfaceVariant,
          fontFeatures: const [FontFeature.tabularFigures()],
        );
    final remaining = snapshot.duration - snapshot.position;
    final rem = remaining.isNegative ? Duration.zero : remaining;

    return Row(
      children: [
        SizedBox(
          width: 40,
          child: Text(_fmt(snapshot.position), style: label),
        ),
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 3,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
              overlayShape: SliderComponentShape.noOverlay,
            ),
            child: Slider(
              value: snapshot.progressFraction,
              onChanged: onSeekFraction,
            ),
          ),
        ),
        SizedBox(
          width: 40,
          child: Text(
            showRemaining ? '-${_fmt(rem)}' : _fmt(snapshot.duration),
            textAlign: TextAlign.right,
            style: label,
          ),
        ),
      ],
    );
  }
}

String musicQueuePositionLabel(MusicPlaybackSnapshot snap) {
  if (snap.queueLength <= 0) return '';
  return '${snap.queueIndex + 1} of ${snap.queueLength}';
}

/// Compact volume slider for music transport rows.
class MusicPlayerVolumeSlider extends StatelessWidget {
  const MusicPlayerVolumeSlider({
    super.key,
    required this.volume,
    required this.onChanged,
    this.sliderWidth = 88,
    this.iconSize = 16,
    this.trackHeight = 2.5,
    this.thumbRadius = 4.5,
  });

  final double volume;
  final ValueChanged<double> onChanged;
  /// Caps slider width (default is mini-player sized; pass null to expand).
  final double? sliderWidth;
  final double iconSize;
  final double trackHeight;
  final double thumbRadius;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final slider = SliderTheme(
      data: SliderTheme.of(context).copyWith(
        trackHeight: trackHeight,
        thumbShape: RoundSliderThumbShape(enabledThumbRadius: thumbRadius),
        overlayShape: SliderComponentShape.noOverlay,
      ),
      child: Slider(
        value: volume.clamp(0.0, 100.0),
        max: 100,
        onChanged: onChanged,
      ),
    );
    return Row(
      mainAxisSize: sliderWidth != null ? MainAxisSize.min : MainAxisSize.max,
      children: [
        Icon(
          volume <= 0.01 ? Icons.volume_off : Icons.volume_up,
          size: iconSize,
          color: cs.onSurfaceVariant,
        ),
        if (sliderWidth != null)
          SizedBox(width: sliderWidth, child: slider)
        else
          Expanded(child: slider),
      ],
    );
  }
}
