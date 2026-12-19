import 'dart:async';

import 'package:flutter/material.dart';

import 'home_cinema_loader.dart';
import 'progressive_fade.dart';

/// Masks [child] with a loader until [prepare] completes, then fades in once.
class MaskedContentHost extends StatefulWidget {
  const MaskedContentHost({
    super.key,
    required this.child,
    this.prepare,
    this.maskVisible = false,
    this.fadeDuration = kProgressiveFadeInDuration,
  });

  final Widget child;
  final Future<void> Function()? prepare;
  final bool maskVisible;
  final Duration fadeDuration;

  @override
  State<MaskedContentHost> createState() => _MaskedContentHostState();
}

class _MaskedContentHostState extends State<MaskedContentHost> {
  bool _preparing = false;
  bool _revealed = true;
  int _prepareGeneration = 0;

  @override
  void initState() {
    super.initState();
    _kickPrepare();
  }

  @override
  void didUpdateWidget(covariant MaskedContentHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.prepare != widget.prepare ||
        oldWidget.maskVisible != widget.maskVisible) {
      _kickPrepare();
    }
  }

  void _kickPrepare() {
    final prep = widget.prepare;
    final forceMask = widget.maskVisible;
    if (prep == null && !forceMask) {
      if (!_revealed || _preparing) {
        setState(() {
          _preparing = false;
          _revealed = true;
        });
      }
      return;
    }
    final gen = ++_prepareGeneration;
    setState(() {
      _preparing = true;
      _revealed = false;
    });
    Future<void> run() async {
      try {
        if (prep != null) await prep();
      } catch (_) {
        /* best-effort */
      }
      if (!mounted || gen != _prepareGeneration) return;
      setState(() {
        _preparing = false;
        _revealed = true;
      });
    }

    if (forceMask || prep != null) {
      unawaited(run());
    }
  }

  bool get _showMask =>
      widget.maskVisible || _preparing || (!_revealed && widget.prepare != null);

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        // Keep content painted under the mask so selection chrome isn't torn down.
        IgnorePointer(
          ignoring: _showMask,
          child: widget.child,
        ),
        if (_showMask)
          Positioned.fill(
            child: ColoredBox(
              color: const Color(0xFF0A0C12).withValues(alpha: 0.72),
              child: const Center(
                child: HomeCinemaLoader(size: HomeCinemaLoaderSize.small),
              ),
            ),
          ),
      ],
    );
  }
}
