import 'dart:async';

import 'package:flutter/foundation.dart';

import 'interaction_pause_controller.dart';

/// User-first gate: defer server/background work until the user has been idle.
///
/// Interaction (pointer, scroll, tab change, shortcuts) bumps the idle clock.
/// Heavy work (catalog sync, portrait prefetch, incremental pulls) runs only
/// when [canRunHeavyBackgroundWork] is true.
class LibraryUserPriorityGate {
  LibraryUserPriorityGate._();
  static final LibraryUserPriorityGate instance = LibraryUserPriorityGate._();

  static const Duration idleDelay = Duration(seconds: 2);

  final ValueNotifier<bool> idleReady = ValueNotifier(false);

  VoidCallback? onUserInteraction;
  VoidCallback? onUserIdle;

  DateTime _lastInteraction = DateTime.now();
  Timer? _idleTimer;
  bool _idle = false;
  final List<VoidCallback> _idleQueue = [];
  int _userBusyDepth = 0;

  /// True while a modal menu, dialog, or other direct user action is in flight.
  bool get isUserBusy => _userBusyDepth > 0;

  bool get canRunHeavyBackgroundWork =>
      _idle &&
      !InteractionPauseController.instance.isPaused &&
      _userBusyDepth == 0;

  void armInitialIdle() {
    _ensureIdleTimer();
  }

  bool get isUserIdle => _idle;

  /// Blocks background work until [action] completes (nested-safe).
  Future<T> runWithUserBusy<T>(Future<T> Function() action) async {
    _userBusyDepth++;
    bumpInteraction();
    try {
      return await action();
    } finally {
      if (_userBusyDepth > 0) _userBusyDepth--;
      bumpInteraction();
    }
  }

  void bumpInteraction() {
    _lastInteraction = DateTime.now();
    if (_idle) {
      _idle = false;
      idleReady.value = false;
      onUserInteraction?.call();
    }
    _idleTimer?.cancel();
    _idleTimer = Timer(idleDelay, _tryMarkIdle);
  }

  void whenIdle(void Function() action) {
    if (canRunHeavyBackgroundWork) {
      action();
      return;
    }
    _idleQueue.add(action);
    _ensureIdleTimer();
  }

  void _ensureIdleTimer() {
    if (_idleTimer != null) return;
    final elapsed = DateTime.now().difference(_lastInteraction);
    final wait = elapsed >= idleDelay
        ? Duration.zero
        : idleDelay - elapsed;
    _idleTimer = Timer(wait, _tryMarkIdle);
  }

  void _tryMarkIdle() {
    _idleTimer = null;
    if (DateTime.now().difference(_lastInteraction) < idleDelay) {
      _ensureIdleTimer();
      return;
    }
    if (InteractionPauseController.instance.isPaused) {
      _idleTimer = Timer(const Duration(milliseconds: 250), _tryMarkIdle);
      return;
    }
    _idle = true;
    idleReady.value = true;
    onUserIdle?.call();
    final pending = List<VoidCallback>.from(_idleQueue);
    _idleQueue.clear();
    for (final cb in pending) {
      cb();
    }
  }

  void dispose() {
    _idleTimer?.cancel();
    _idleTimer = null;
    _idleQueue.clear();
    _idle = false;
    idleReady.value = false;
    _userBusyDepth = 0;
    _lastInteraction = DateTime.now();
  }
}
