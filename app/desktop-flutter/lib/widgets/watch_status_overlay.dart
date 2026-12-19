import 'package:flutter/material.dart';

import '../catalog/playback_watch_status.dart';
import 'watch_progress_bar.dart';

/// Small checkmark for fully watched titles (episode / season / movie / show).
class WatchedCheckmarkBadge extends StatelessWidget {
  const WatchedCheckmarkBadge({
    super.key,
    this.size = 26,
  });

  final double size;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.72),
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
      ),
      child: SizedBox.square(
        dimension: size,
        child: Icon(
          Icons.check_rounded,
          size: size * 0.62,
          color: Colors.white,
        ),
      ),
    );
  }
}

/// `3 / 24` chip for show-level collection posters.
class WatchEpisodeCountChip extends StatelessWidget {
  const WatchEpisodeCountChip({
    super.key,
    required this.label,
    this.fontSize = 11,
  });

  final String label;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.78),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        child: Text(
          label,
          style: TextStyle(
            color: Colors.white,
            fontSize: fontSize,
            fontWeight: FontWeight.w700,
            height: 1,
            letterSpacing: 0.2,
          ),
        ),
      ),
    );
  }
}

/// Reusable poster overlay: watched checkmark, in-progress scrub bar, optional count chip.
class WatchStatusThumbnailOverlay extends StatelessWidget {
  const WatchStatusThumbnailOverlay({
    super.key,
    required this.state,
    this.accentColor,
    this.progressBarHeight = 4,
    this.showCountOnWatched = false,
  });

  final WatchDisplayState state;
  final Color? accentColor;
  final double progressBarHeight;
  /// When true, still show `completed / total` on fully watched shows.
  final bool showCountOnWatched;

  @override
  Widget build(BuildContext context) {
    if (!state.showOverlay) return const SizedBox.shrink();

    final accent = accentColor ?? Theme.of(context).colorScheme.primary;
    final count = state.countLabel;
    final showCount = count != null &&
        (state.kind != WatchDisplayKind.watched || showCountOnWatched);

    return Stack(
      fit: StackFit.expand,
      children: [
        if (state.kind == WatchDisplayKind.inProgress)
          WatchProgressBar(
            value: state.progress,
            color: accent,
            height: progressBarHeight,
          ),
        if (state.kind == WatchDisplayKind.watched)
          Positioned(
            top: 6,
            right: 6,
            child: const WatchedCheckmarkBadge(),
          ),
        if (showCount)
          Positioned(
            left: 6,
            bottom: state.kind == WatchDisplayKind.inProgress
                ? progressBarHeight + 6
                : 6,
            child: WatchEpisodeCountChip(label: count!),
          ),
      ],
    );
  }
}
