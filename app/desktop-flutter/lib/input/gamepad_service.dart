import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:gamepads/gamepads.dart';

import 'home_cinema_intents.dart';

/// Maps normalized gamepad events to [Intent]s for [HomeCinemaInputHost].
class GamepadService {
  GamepadService({
    this.stickDeadzone = 0.45,
    this.stickRepeatInitial = const Duration(milliseconds: 280),
    this.stickRepeatPeriod = const Duration(milliseconds: 140),
  });

  final double stickDeadzone;
  final Duration stickRepeatInitial;
  final Duration stickRepeatPeriod;

  StreamSubscription<NormalizedGamepadEvent>? _sub;
  final _intentController = StreamController<Intent>.broadcast();

  Stream<Intent> get intents => _intentController.stream;

  bool _started = false;
  Timer? _stickRepeatTimer;
  GridMoveDirection? _stickHoldDir;
  double _stickX = 0;
  double _stickY = 0;

  void start() {
    if (_started || kIsWeb) return;
    _started = true;
    try {
      _sub = Gamepads.normalizedEvents.listen(
        _onNormalized,
        onError: (Object e, StackTrace st) {
          _debugLog('stream error: $e');
        },
      );
      _debugLog('listening to Gamepads.normalizedEvents');
    } catch (e) {
      _started = false;
      _debugLog('start failed: $e');
    }
  }

  void stop() {
    _sub?.cancel();
    _sub = null;
    _cancelStickRepeat();
    _started = false;
  }

  void dispose() {
    stop();
    _intentController.close();
  }

  void _onNormalized(NormalizedGamepadEvent event) {
    if (event.button != null) {
      if (event.value <= 0.5) return;
      final intent = intentForGamepadButton(event.button!);
      if (intent != null) _emit(intent);
      return;
    }
    if (event.axis != null) {
      _onAxis(event.axis!, event.value);
    }
  }

  void _onAxis(GamepadAxis axis, double value) {
    switch (axis) {
      case GamepadAxis.leftStickX:
        _stickX = value;
        break;
      case GamepadAxis.leftStickY:
        _stickY = value;
        break;
      case GamepadAxis.rightStickX:
      case GamepadAxis.rightStickY:
      case GamepadAxis.leftTrigger:
      case GamepadAxis.rightTrigger:
        return;
    }
    _updateStickHold();
  }

  void _updateStickHold() {
    final dir = stickDirectionFromAxes(
      _stickX,
      _stickY,
      deadzone: stickDeadzone,
    );
    if (dir == null) {
      _cancelStickRepeat();
      return;
    }
    if (dir == _stickHoldDir) return;
    _cancelStickRepeat();
    _stickHoldDir = dir;
    _emit(GridMoveIntent(dir));
    _stickRepeatTimer = Timer(stickRepeatInitial, () {
      _stickRepeatTimer = Timer.periodic(stickRepeatPeriod, (_) {
        final held = _stickHoldDir;
        if (held == null) {
          _cancelStickRepeat();
          return;
        }
        _emit(GridMoveIntent(held));
      });
    });
  }

  void _cancelStickRepeat() {
    _stickRepeatTimer?.cancel();
    _stickRepeatTimer = null;
    _stickHoldDir = null;
  }

  void _emit(Intent intent) {
    if (_intentController.isClosed) return;
    _debugLog('intent $intent');
    _intentController.add(intent);
  }

  void _debugLog(String msg) {
    if (!_gamepadDebugEnabled) return;
    debugPrint('[HomeCinema gamepad] $msg');
  }
}

bool get _gamepadDebugEnabled {
  if (kIsWeb) return false;
  try {
    final v = (Platform.environment['HOMECINEMA_DEBUG_GAMEPAD'] ?? '')
        .trim()
        .toLowerCase();
    return v == '1' || v == 'true' || v == 'yes';
  } catch (_) {
    return false;
  }
}

/// Pure mapping for tests and [GamepadService].
Intent? intentForGamepadButton(GamepadButton button) {
  switch (button) {
    case GamepadButton.a:
      return const ActivateIntent();
    case GamepadButton.b:
    case GamepadButton.back:
      return const BackIntent();
    case GamepadButton.leftBumper:
      return const TabPrevIntent();
    case GamepadButton.rightBumper:
      return const TabNextIntent();
    case GamepadButton.dpadUp:
      return const GridMoveIntent(GridMoveDirection.up);
    case GamepadButton.dpadDown:
      return const GridMoveIntent(GridMoveDirection.down);
    case GamepadButton.dpadLeft:
      return const GridMoveIntent(GridMoveDirection.left);
    case GamepadButton.dpadRight:
      return const GridMoveIntent(GridMoveDirection.right);
    case GamepadButton.start:
      return const PlayerPlayPauseIntent();
    case GamepadButton.x:
    case GamepadButton.y:
    case GamepadButton.leftTrigger:
    case GamepadButton.rightTrigger:
    case GamepadButton.home:
    case GamepadButton.leftStick:
    case GamepadButton.rightStick:
    case GamepadButton.touchpad:
      return null;
  }
}

/// Dominant stick direction outside [deadzone], or null when centered.
GridMoveDirection? stickDirectionFromAxes(
  double x,
  double y, {
  double deadzone = 0.45,
}) {
  final ax = x.abs();
  final ay = y.abs();
  if (ax < deadzone && ay < deadzone) return null;
  if (ax >= ay) {
    return x < 0 ? GridMoveDirection.left : GridMoveDirection.right;
  }
  // leftStickY: -1 down, +1 up (gamepads package convention)
  return y < 0 ? GridMoveDirection.down : GridMoveDirection.up;
}

/// Global singleton for app lifetime.
final gamepadService = GamepadService();
