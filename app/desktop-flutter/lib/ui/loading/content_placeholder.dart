import 'package:flutter/material.dart';

import 'home_cinema_loader.dart';

/// Static placeholder for posters, stills, and photos while content loads.
class ContentPlaceholder extends StatelessWidget {
  const ContentPlaceholder({
    super.key,
    this.icon = Icons.image_outlined,
    this.iconSize = 40,
    this.showLoader = false,
    this.color,
  });

  final IconData icon;
  final double iconSize;
  final bool showLoader;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = color ?? cs.surfaceContainerLow;
    return ColoredBox(
      color: bg,
      child: Center(
        child: showLoader
            ? const HomeCinemaLoader(size: HomeCinemaLoaderSize.small)
            : Icon(
                icon,
                size: iconSize,
                color: cs.onSurfaceVariant.withValues(alpha: 0.45),
              ),
      ),
    );
  }
}
