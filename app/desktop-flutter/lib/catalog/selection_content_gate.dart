import 'package:flutter/foundation.dart';

import '../navigation/library_motion.dart';
import 'interaction_pause_controller.dart';
import 'library_ui_scheduler.dart';
import 'library_user_priority_gate.dart';

/// Splits immediate selection chrome from deferred content load.
///
/// [selected] updates on tap; [content] lags until after the selection
/// transition so fetch/paint does not hitch the highlight animation.
class SelectionContentGate<T> extends ChangeNotifier {
  SelectionContentGate({
    T? initial,
    this.transition = LibraryMotion.forward,
    this.pauseWhileGated = true,
  })  : _selected = initial,
        _content = initial,
        // Initial value is already bound — next select() must wait for chrome.
        _firstBind = initial == null;

  final Duration transition;
  final bool pauseWhileGated;

  T? _selected;
  T? _content;
  VoidCallback? _cancelGate;
  bool _pauseHeld = false;
  late bool _firstBind;

  T? get selected => _selected;
  T? get content => _content;

  /// True while [selected] and [content] differ (content lag / gate window).
  bool get isGated => _selected != _content;

  void select(T? next) {
    if (_selected == next) return;
    LibraryUserPriorityGate.instance.bumpInteraction();
    _selected = next;
    _cancelGate?.call();
    _cancelGate = null;

    if (_firstBind) {
      _firstBind = false;
      _bindContent(next);
      notifyListeners();
      return;
    }

    _ensurePaused(true);
    notifyListeners();

    if (next == null) {
      _bindContent(null);
      return;
    }

    _cancelGate = LibraryUiScheduler.instance.afterSelectionTransition(
      () {
        _cancelGate = null;
        if (_selected != next) return;
        _bindContent(next);
      },
      duration: transition,
    );
  }

  void _bindContent(T? next) {
    _content = next;
    _ensurePaused(false);
    notifyListeners();
  }

  void _ensurePaused(bool shouldPause) {
    if (!pauseWhileGated) return;
    if (shouldPause && !_pauseHeld) {
      InteractionPauseController.instance.pause(InteractionKind.user);
      _pauseHeld = true;
    } else if (!shouldPause && _pauseHeld) {
      InteractionPauseController.instance.resume();
      _pauseHeld = false;
    }
  }

  /// Force content to catch up immediately (e.g. route already settled).
  void bindNow([T? value]) {
    _cancelGate?.call();
    _cancelGate = null;
    final next = value ?? _selected;
    _selected = next;
    _bindContent(next);
  }

  @override
  void dispose() {
    _cancelGate?.call();
    _cancelGate = null;
    _ensurePaused(false);
    super.dispose();
  }
}
