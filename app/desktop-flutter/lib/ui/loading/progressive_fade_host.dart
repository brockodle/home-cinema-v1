import 'dart:async';

import 'package:flutter/material.dart';

import 'cascade_reveal.dart';
import 'home_cinema_loader.dart';
import 'progressive_fade.dart';

/// Orchestrates fade-out → loader → optional prepare → cascade-in for content swaps.
class ProgressiveFadeHost extends StatefulWidget {
  const ProgressiveFadeHost({
    super.key,
    required this.contentKey,
    required this.child,
    this.prepare,
    this.itemCount = 0,
    this.enabled = true,
    this.loaderMinHeight = 120,
    this.loadingBuilder,
  });

  /// Change to trigger a new fade cycle (e.g. season tab id, tab index).
  final Object contentKey;
  final Widget child;
  final Future<void> Function()? prepare;
  final int itemCount;
  final bool enabled;
  final double loaderMinHeight;
  final Widget Function(BuildContext context)? loadingBuilder;

  @override
  State<ProgressiveFadeHost> createState() => ProgressiveFadeHostState();
}

class ProgressiveFadeHostState extends State<ProgressiveFadeHost> {
  ProgressiveFadePhase _phase = ProgressiveFadePhase.idle;
  int _visibleCascadeCount = 0;
  Object? _lastKey;

  @override
  void initState() {
    super.initState();
    _lastKey = widget.contentKey;
    if (widget.enabled && widget.itemCount > 0) {
      _visibleCascadeCount = widget.itemCount;
    }
  }

  @override
  void didUpdateWidget(covariant ProgressiveFadeHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.contentKey != _lastKey && widget.enabled) {
      _lastKey = widget.contentKey;
      unawaited(_runTransition());
    } else if (!widget.enabled) {
      setState(() {
        _phase = ProgressiveFadePhase.idle;
        _visibleCascadeCount = widget.itemCount;
      });
    }
  }

  Future<void> _runTransition() async {
    if (!mounted) return;
    setState(() {
      _phase = ProgressiveFadePhase.fadeOut;
      _visibleCascadeCount = 0;
    });
    await Future<void>.delayed(kProgressiveFadeOutDuration);
    if (!mounted) return;
    setState(() => _phase = ProgressiveFadePhase.loading);
    try {
      await (widget.prepare?.call() ?? Future<void>.value());
    } catch (_) {
      /* best-effort prepare */
    }
    if (!mounted) return;
    setState(() => _phase = ProgressiveFadePhase.cascadeIn);
    final count = widget.itemCount;
    if (count <= 0) {
      setState(() => _phase = ProgressiveFadePhase.idle);
      return;
    }
    final stagger = progressiveCascadeStaggerForCount(count);
    for (var i = 1; i <= count; i++) {
      if (!mounted) return;
      setState(() => _visibleCascadeCount = i);
      if (i < count) await Future<void>.delayed(stagger);
    }
    if (!mounted) return;
    setState(() => _phase = ProgressiveFadePhase.idle);
  }

  /// Restart cascade without fade-out (first paint).
  Future<void> runInitialCascade() async {
    if (!widget.enabled || widget.itemCount <= 0) return;
    setState(() {
      _phase = ProgressiveFadePhase.cascadeIn;
      _visibleCascadeCount = 0;
    });
    final count = widget.itemCount;
    final stagger = progressiveCascadeStaggerForCount(count);
    for (var i = 1; i <= count; i++) {
      if (!mounted) return;
      setState(() => _visibleCascadeCount = i);
      if (i < count) await Future<void>.delayed(stagger);
    }
    if (!mounted) return;
    setState(() => _phase = ProgressiveFadePhase.idle);
  }

  int get visibleCascadeCount => _visibleCascadeCount;
  ProgressiveFadePhase get phase => _phase;

  double opacityForIndex(int index) {
    if (!widget.enabled || _phase == ProgressiveFadePhase.idle) return 1.0;
    if (_phase == ProgressiveFadePhase.fadeOut) return 0.0;
    if (_phase == ProgressiveFadePhase.loading) return 0.0;
    return progressiveCascadeOpacity(
      index: index,
      visibleCount: _visibleCascadeCount,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;

    switch (_phase) {
      case ProgressiveFadePhase.loading:
        return widget.loadingBuilder?.call(context) ??
            HomeCinemaLoaderCenter(
              minHeight: widget.loaderMinHeight,
            );
      case ProgressiveFadePhase.fadeOut:
        return AnimatedOpacity(
          duration: kProgressiveFadeOutDuration,
          opacity: 0,
          child: widget.child,
        );
      case ProgressiveFadePhase.cascadeIn:
      case ProgressiveFadePhase.idle:
        return widget.child;
    }
  }
}

/// Wraps a single child with fade-out during [ProgressiveFadeHost] loading phases.
class ProgressiveFadeChild extends StatelessWidget {
  const ProgressiveFadeChild({
    super.key,
    required this.opacity,
    required this.child,
  });

  final double opacity;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return CascadeRevealTile(opacity: opacity, child: child);
  }
}
