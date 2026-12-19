import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gamepads/gamepads.dart';
import 'package:homecinema_desktop/input/controller_nav_mode.dart';
import 'package:homecinema_desktop/input/gamepad_service.dart';
import 'package:homecinema_desktop/input/home_cinema_intents.dart';

void main() {
  group('intentForGamepadButton', () {
    test('maps face and dpad buttons', () {
      expect(intentForGamepadButton(GamepadButton.a), isA<ActivateIntent>());
      expect(intentForGamepadButton(GamepadButton.b), isA<BackIntent>());
      expect(intentForGamepadButton(GamepadButton.back), isA<BackIntent>());
      expect(
        intentForGamepadButton(GamepadButton.leftBumper),
        isA<TabPrevIntent>(),
      );
      expect(
        intentForGamepadButton(GamepadButton.rightBumper),
        isA<TabNextIntent>(),
      );
      expect(
        intentForGamepadButton(GamepadButton.dpadUp),
        isA<GridMoveIntent>(),
      );
      expect(
        (intentForGamepadButton(GamepadButton.dpadLeft) as GridMoveIntent)
            .direction,
        GridMoveDirection.left,
      );
      expect(
        intentForGamepadButton(GamepadButton.start),
        isA<PlayerPlayPauseIntent>(),
      );
      expect(intentForGamepadButton(GamepadButton.x), isNull);
    });
  });

  group('stickDirectionFromAxes', () {
    test('respects deadzone and dominant axis', () {
      expect(stickDirectionFromAxes(0.1, 0.1), isNull);
      expect(
        stickDirectionFromAxes(0.9, 0.2),
        GridMoveDirection.right,
      );
      expect(
        stickDirectionFromAxes(-0.9, 0.2),
        GridMoveDirection.left,
      );
      expect(
        stickDirectionFromAxes(0.1, 0.9),
        GridMoveDirection.up,
      );
      expect(
        stickDirectionFromAxes(0.1, -0.9),
        GridMoveDirection.down,
      );
    });
  });

  group('ControllerNavMode', () {
    test('engages after pointer idle + gamepad; exits on pointer', () {
      final mode = ControllerNavMode(
        pointerIdleBeforeEngage: const Duration(seconds: 2),
      );
      expect(mode.enabled, isFalse);
      mode.notePointerActivity();
      mode.noteGamepadActivity();
      expect(mode.enabled, isFalse);
      mode.setLastPointerAtForTest(
        DateTime.now().subtract(const Duration(seconds: 3)),
      );
      mode.noteGamepadActivity();
      expect(mode.enabled, isTrue);
      mode.notePointerActivity();
      expect(mode.enabled, isFalse);
    });

    test('engages when never seen pointer', () {
      final mode = ControllerNavMode();
      mode.noteGamepadActivity();
      expect(mode.enabled, isTrue);
      mode.notePointerActivity();
      expect(mode.enabled, isFalse);
    });
  });
}
