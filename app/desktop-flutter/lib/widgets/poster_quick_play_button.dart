import 'package:flutter/material.dart';

import 'library/library_home_style_poster_tile.dart';

/// Centered play affordance for poster/thumbnail stacks; isolated from parent [onTap].
class PosterQuickPlayButton extends StatelessWidget {
  const PosterQuickPlayButton({
    super.key,
    required this.onPressed,
    this.enabled = true,
    this.iconSize = 44,
    this.tooltip = 'Play',
    this.visibleOnHighlightOnly = true,
  });

  final VoidCallback? onPressed;
  final bool enabled;
  final double iconSize;
  final String tooltip;
  final bool visibleOnHighlightOnly;

  @override
  Widget build(BuildContext context) {
    if (!enabled || onPressed == null) return const SizedBox.shrink();
    if (visibleOnHighlightOnly &&
        !LibraryHomeStylePosterTileHighlight.highlightedOf(context)) {
      return const SizedBox.shrink();
    }
    final cs = Theme.of(context).colorScheme;
    return Positioned(
      right: 8,
      bottom: 8,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onPressed,
          customBorder: const CircleBorder(),
          child: Tooltip(
            message: tooltip,
            child: Container(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.black.withValues(alpha: 0.55),
              ),
              padding: EdgeInsets.all(iconSize * 0.08),
              child: Icon(
                Icons.play_circle_filled,
                size: iconSize,
                color: cs.onSurface.withValues(alpha: 0.95),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
