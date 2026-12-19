import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Auto TV/controller navigation mode: on when a gamepad intent fires and the
/// pointer has been idle; off on any mouse/touch pointer move.
class ControllerNavMode extends ChangeNotifier {
  ControllerNavMode({
    this.pointerIdleBeforeEngage = const Duration(seconds: 2),
  });

  final Duration pointerIdleBeforeEngage;

  bool _enabled = false;
  DateTime? _lastPointerAt;

  bool get enabled => _enabled;

  void notePointerActivity() {
    _lastPointerAt = DateTime.now();
    if (!_enabled) return;
    _enabled = false;
    notifyListeners();
  }

  void noteGamepadActivity() {
    final last = _lastPointerAt;
    final idle = last == null ||
        DateTime.now().difference(last) >= pointerIdleBeforeEngage;
    if (!idle) return;
    if (_enabled) return;
    _enabled = true;
    notifyListeners();
  }

  /// Test / diagnostics helper.
  @visibleForTesting
  void setEnabledForTest(bool value) {
    if (_enabled == value) return;
    _enabled = value;
    notifyListeners();
  }

  /// Test helper: pretend the last pointer event was [at].
  @visibleForTesting
  void setLastPointerAtForTest(DateTime? at) {
    _lastPointerAt = at;
  }
}

final controllerNavMode = ControllerNavMode();

/// Listens for pointer moves app-wide and exits controller mode.
class ControllerNavPointerListener extends StatelessWidget {
  const ControllerNavPointerListener({
    super.key,
    required this.child,
    this.mode,
  });

  final Widget child;
  final ControllerNavMode? mode;

  @override
  Widget build(BuildContext context) {
    final m = mode ?? controllerNavMode;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerHover: (_) => m.notePointerActivity(),
      onPointerMove: (_) => m.notePointerActivity(),
      onPointerDown: (_) => m.notePointerActivity(),
      child: child,
    );
  }
}

/// Inherited access to [ControllerNavMode.enabled] for focus chrome.
class ControllerNavModeScope extends InheritedNotifier<ControllerNavMode> {
  const ControllerNavModeScope({
    super.key,
    required ControllerNavMode mode,
    required super.child,
  }) : super(notifier: mode);

  static bool enabledOf(BuildContext context) {
    final scope =
        context.dependOnInheritedWidgetOfExactType<ControllerNavModeScope>();
    return scope?.notifier?.enabled ?? false;
  }

  static ControllerNavMode? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<ControllerNavModeScope>()
        ?.notifier;
  }
}
