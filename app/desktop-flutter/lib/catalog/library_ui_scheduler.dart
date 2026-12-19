import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../navigation/library_motion.dart';
import 'library_user_priority_gate.dart';

/// Defers heavy work until after the current frame / microtask queue / animations.
///
/// Interaction-first: prefer these helpers over one-off [Timer] / [Future.delayed]
/// for selection waits, paint→idle, and yielding during heavy chunked work.
class LibraryUiScheduler {
  LibraryUiScheduler._();
  static final LibraryUiScheduler instance = LibraryUiScheduler._();

  static const Duration drawerSettleDelay = LibraryMotion.drawerSettle;
  static const Duration tabAnimationBuffer = Duration(milliseconds: 420);
  static const Duration selectionTransition = LibraryMotion.forward;
  static const Duration defaultIdleTimeout = Duration(milliseconds: 200);
  static const Duration defaultYieldTimeout = Duration(milliseconds: 48);

  Timer? _debounceTimer;
  Timer? _drawerSettleTimer;
  Timer? _tabAnimationTimer;
  Timer? _selectionTransitionTimer;
  VoidCallback? _tabAnimationListener;
  TabController? _tabAnimationController;

  /// Runs after the current microtask queue (tab taps, button handlers).
  void afterInteraction(void Function() action) {
    scheduleMicrotask(action);
  }

  /// Runs after the current frame is presented.
  void afterFrame(void Function() action) {
    SchedulerBinding.instance.addPostFrameCallback((_) => action());
  }

  /// Wait [duration] after selection chrome is committed (matches
  /// [LibraryMotion.forward] by default). Call after the setState that
  /// updates selection highlight — do not invent parallel timers.
  ///
  /// Returns a cancel callback.
  VoidCallback afterSelectionTransition(
    void Function() action, {
    Duration duration = selectionTransition,
  }) {
    var cancelled = false;
    _selectionTransitionTimer?.cancel();
    _selectionTransitionTimer = Timer(duration, () {
      _selectionTransitionTimer = null;
      if (!cancelled) action();
    });
    return () {
      cancelled = true;
      _selectionTransitionTimer?.cancel();
      _selectionTransitionTimer = null;
    };
  }

  /// After the next paint (double post-frame), run only when the user is idle.
  ///
  /// Uses [LibraryUserPriorityGate.whenIdle] — does **not** force-run after a
  /// short timeout (that bypassed interaction-first idle).
  ///
  /// [idleTimeout] is retained for call-site compatibility but ignored.
  ///
  /// Returns a cancel callback.
  VoidCallback afterPaintThenIdle(
    void Function() action, {
    Duration idleTimeout = defaultIdleTimeout,
  }) {
    var cancelled = false;
    afterFrame(() {
      afterFrame(() {
        if (cancelled) return;
        final gate = LibraryUserPriorityGate.instance;
        void run() {
          if (cancelled) return;
          action();
        }

        if (gate.canRunHeavyBackgroundWork) {
          run();
          return;
        }
        gate.whenIdle(run);
      });
    });
    // Keep signature stable for callers that pass idleTimeout.
    assert(idleTimeout >= Duration.zero);
    return () {
      cancelled = true;
    };
  }

  /// Yield the main isolate so interaction/paint can finish before heavy work.
  Future<void> yieldToMain({
    Duration timeout = defaultYieldTimeout,
  }) {
    final completer = Completer<void>();
    scheduleMicrotask(() {
      Timer(timeout, () {
        if (!completer.isCompleted) completer.complete();
      });
    });
    return completer.future;
  }

  /// Runs after drawer close animation + [drawerSettleDelay].
  void afterDrawerSettled(void Function() action, {bool drawerOpen = false}) {
    _drawerSettleTimer?.cancel();
    if (drawerOpen) {
      afterInteraction(action);
      return;
    }
    _drawerSettleTimer = Timer(drawerSettleDelay, action);
  }

  /// Runs after [TabController] index animation completes (+ small buffer).
  void afterTabAnimation(TabController controller, void Function() action) {
    _detachTabAnimationListener();
    _tabAnimationController = controller;
    void run() {
      _tabAnimationTimer?.cancel();
      _tabAnimationTimer = Timer(tabAnimationBuffer, () {
        _detachTabAnimationListener();
        action();
      });
    }

    if (!controller.indexIsChanging &&
        (controller.animation == null ||
            controller.animation!.value == controller.index.toDouble())) {
      run();
      return;
    }
    _tabAnimationListener = () {
      if (controller.indexIsChanging) return;
      final anim = controller.animation;
      if (anim != null && anim.value != anim.value.roundToDouble()) return;
      run();
    };
    controller.animation?.addListener(_tabAnimationListener!);
    // Fallback if animation is null.
    _tabAnimationTimer?.cancel();
    _tabAnimationTimer = Timer(const Duration(milliseconds: 450), () {
      if (_tabAnimationListener != null) run();
    });
  }

  void _detachTabAnimationListener() {
    final c = _tabAnimationController;
    final l = _tabAnimationListener;
    if (c != null && l != null) {
      c.animation?.removeListener(l);
    }
    _tabAnimationListener = null;
    _tabAnimationController = null;
  }

  void debounce(Duration delay, void Function() action) {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(delay, action);
  }

  void cancelDebounce() {
    _debounceTimer?.cancel();
    _debounceTimer = null;
  }

  void dispose() {
    cancelDebounce();
    _drawerSettleTimer?.cancel();
    _tabAnimationTimer?.cancel();
    _selectionTransitionTimer?.cancel();
    _detachTabAnimationListener();
  }
}

void deferLibraryAction(void Function() action) {
  LibraryUserPriorityGate.instance.bumpInteraction();
  LibraryUiScheduler.instance.afterInteraction(action);
}

void deferAfterDrawerSettled(void Function() action, {bool drawerOpen = false}) {
  LibraryUiScheduler.instance.afterDrawerSettled(action, drawerOpen: drawerOpen);
}

void deferAfterTabAnimation(TabController controller, void Function() action) {
  LibraryUiScheduler.instance.afterTabAnimation(controller, action);
}

/// Convenience: selection chrome wait via the shared scheduler.
VoidCallback deferAfterSelectionTransition(
  void Function() action, {
  Duration duration = LibraryUiScheduler.selectionTransition,
}) {
  return LibraryUiScheduler.instance.afterSelectionTransition(
    action,
    duration: duration,
  );
}

/// Convenience: paint then idle via the shared scheduler.
VoidCallback deferAfterPaintThenIdle(
  void Function() action, {
  Duration idleTimeout = LibraryUiScheduler.defaultIdleTimeout,
}) {
  return LibraryUiScheduler.instance.afterPaintThenIdle(
    action,
    idleTimeout: idleTimeout,
  );
}

/// Convenience: yield between heavy chunks.
Future<void> yieldToMain({
  Duration timeout = LibraryUiScheduler.defaultYieldTimeout,
}) {
  return LibraryUiScheduler.instance.yieldToMain(timeout: timeout);
}
