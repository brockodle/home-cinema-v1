import 'package:flutter/material.dart';

/// Subtle scale hover for home hub tiles.
class HomeTileHoverScale extends StatelessWidget {
  const HomeTileHoverScale({
    super.key,
    required this.child,
    this.scale = 1.02,
    this.highlighted = false,
  });

  final Widget child;
  final double scale;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    return AnimatedScale(
      scale: highlighted ? scale : 1.0,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeInOut,
      child: child,
    );
  }
}
