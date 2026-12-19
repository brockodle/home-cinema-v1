import 'package:flutter/scheduler.dart';

import 'package:flutter/foundation.dart';

/// Pauses background library work during drawer/tab/route animations and user dialogs.
enum InteractionKind {
  drawer,
  tab,
  route,
  user,
}

/// Global gate for poster prefetch, catalog merge, and similar background tasks.
class InteractionPauseController {
  InteractionPauseController._();
  static final InteractionPauseController instance =
      InteractionPauseController._();

  final ValueNotifier<InteractionKind?> active = ValueNotifier(null);
  int _depth = 0;

  bool get isPaused => _depth > 0;

  void pause(InteractionKind kind) {
    _depth++;
    active.value = kind;
  }

  void resume() {
    if (_depth <= 0) return;
    _depth--;
    if (_depth <= 0) {
      _depth = 0;
      active.value = null;
    }
  }

  /// Run [action] while paused, then resume after settle frames.
  Future<T> runPaused<T>(
    InteractionKind kind,
    Future<T> Function() action, {
    Duration settle = const Duration(milliseconds: 100),
  }) async {
    pause(kind);
    try {
      return await action();
    } finally {
      SchedulerBinding.instance.scheduleFrameCallback((_) {
        Future<void>.delayed(settle, resume);
      });
    }
  }

  /// Pauses for [duration], then resumes once. Does not nest with an existing
  /// pause of the same interaction — use [runWhilePaused] for open/close pairs.
  void pauseUntilSettled(
    InteractionKind kind, {
    Duration duration = const Duration(milliseconds: 220),
  }) {
    pause(kind);
    Future<void>.delayed(duration, resume);
  }

  /// Pauses before [action], resumes after [action] completes (success or error).
  Future<T> runWhilePaused<T>(
    InteractionKind kind,
    Future<T> Function() action,
  ) async {
    pause(kind);
    try {
      return await action();
    } finally {
      resume();
    }
  }
}
