import 'package:flutter/material.dart';

/// Bottom-edge watch progress overlay for poster thumbnails.
class WatchProgressBar extends StatelessWidget {
  const WatchProgressBar({
    super.key,
    required this.value,
    this.color,
    this.height = 3,
  });

  final double value;
  final Color? color;
  final double height;

  @override
  Widget build(BuildContext context) {
    final accent = color ?? Theme.of(context).colorScheme.primary;
    final v = value.isFinite ? value.clamp(0.0, 1.0) : 0.0;
    return Align(
      alignment: Alignment.bottomCenter,
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.45),
          ),
          child: FractionallySizedBox(
            alignment: Alignment.centerLeft,
            widthFactor: v,
            child: DecoratedBox(
              decoration: BoxDecoration(color: accent),
            ),
          ),
        ),
      ),
    );
  }
}
