import 'package:flutter/material.dart';

import 'progressive_fade.dart';

/// Staggered opacity reveal for grid/list tiles (TV episode cascade pattern).
class CascadeReveal extends StatefulWidget {
  const CascadeReveal({
    super.key,
    required this.itemCount,
    required this.builder,
    this.enabled = true,
    this.onComplete,
  });

  final int itemCount;
  final Widget Function(BuildContext context, int index, double opacity) builder;
  final bool enabled;
  final VoidCallback? onComplete;

  @override
  State<CascadeReveal> createState() => CascadeRevealState();
}

class CascadeRevealState extends State<CascadeReveal> {
  int _visibleCount = 0;

  @override
  void initState() {
    super.initState();
    if (widget.enabled && widget.itemCount > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _beginCascade());
    } else {
      _visibleCount = widget.itemCount;
    }
  }

  @override
  void didUpdateWidget(covariant CascadeReveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.itemCount != oldWidget.itemCount && widget.enabled) {
      _visibleCount = 0;
      WidgetsBinding.instance.addPostFrameCallback((_) => _beginCascade());
    }
  }

  void restart() {
    if (!mounted) return;
    setState(() => _visibleCount = 0);
    _beginCascade();
  }

  Future<void> _beginCascade() async {
    final count = widget.itemCount;
    if (count <= 0) return;
    final stagger = progressiveCascadeStaggerForCount(count);
    for (var i = 1; i <= count; i++) {
      if (!mounted) return;
      setState(() => _visibleCount = i);
      if (i < count) await Future<void>.delayed(stagger);
    }
    widget.onComplete?.call();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(widget.itemCount, (index) {
        final opacity = widget.enabled
            ? progressiveCascadeOpacity(
                index: index,
                visibleCount: _visibleCount,
              )
            : 1.0;
        return widget.builder(context, index, opacity);
      }),
    );
  }
}

/// Single tile with animated opacity for cascade grids.
class CascadeRevealTile extends StatelessWidget {
  const CascadeRevealTile({
    super.key,
    required this.opacity,
    required this.child,
    this.animate = true,
  });

  final double opacity;
  final Widget child;
  /// When false, uses instant [Opacity] (TV episode row cascade).
  final bool animate;

  @override
  Widget build(BuildContext context) {
    final o = opacity.clamp(0.0, 1.0);
    if (!animate) {
      return Opacity(opacity: o, child: child);
    }
    return AnimatedOpacity(
      duration: kProgressiveFadeInDuration,
      curve: Curves.easeOut,
      opacity: o,
      child: child,
    );
  }
}
