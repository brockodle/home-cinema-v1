import 'package:flutter/material.dart';

import '../../widgets/library/radial_activity_indicator.dart';

/// Standard Home Cinema loading indicator sizes.
enum HomeCinemaLoaderSize {
  /// Navigation gate / inline tile (28px).
  small,

  /// Default inline (44px).
  medium,

  /// Splash / full-screen wait (56px).
  large,
}

double _sizeFor(HomeCinemaLoaderSize size) {
  switch (size) {
    case HomeCinemaLoaderSize.small:
      return 28;
    case HomeCinemaLoaderSize.medium:
      return 44;
    case HomeCinemaLoaderSize.large:
      return 56;
  }
}

double _strokeFor(HomeCinemaLoaderSize size) {
  switch (size) {
    case HomeCinemaLoaderSize.small:
      return 2;
    case HomeCinemaLoaderSize.medium:
      return 3;
    case HomeCinemaLoaderSize.large:
      return 3.5;
  }
}

/// Unified loader used across splash, gate routes, grids, and overlays.
class HomeCinemaLoader extends StatelessWidget {
  const HomeCinemaLoader({
    super.key,
    this.size = HomeCinemaLoaderSize.medium,
    this.progress,
    this.color,
  });

  final HomeCinemaLoaderSize size;
  final double? progress;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final accent = color ?? Theme.of(context).colorScheme.primary;
    final dim = _sizeFor(size);
    return RadialActivityIndicator(
      progress: progress,
      color: accent,
      size: dim,
      strokeWidth: _strokeFor(size),
    );
  }
}

/// Centered loader for full-area placeholders.
class HomeCinemaLoaderCenter extends StatelessWidget {
  const HomeCinemaLoaderCenter({
    super.key,
    this.size = HomeCinemaLoaderSize.medium,
    this.progress,
    this.minHeight = 120,
  });

  final HomeCinemaLoaderSize size;
  final double? progress;
  final double minHeight;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: minHeight,
      child: Center(
        child: HomeCinemaLoader(
          size: size,
          progress: progress,
        ),
      ),
    );
  }
}
