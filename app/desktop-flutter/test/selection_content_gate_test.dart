import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:homecinema_desktop/catalog/interaction_pause_controller.dart';
import 'package:homecinema_desktop/catalog/library_ui_scheduler.dart';
import 'package:homecinema_desktop/catalog/library_user_priority_gate.dart';
import 'package:homecinema_desktop/catalog/selection_content_gate.dart';

void main() {
  tearDown(() {
    LibraryUiScheduler.instance.dispose();
    LibraryUserPriorityGate.instance.dispose();
    while (InteractionPauseController.instance.isPaused) {
      InteractionPauseController.instance.resume();
    }
  });

  group('SelectionContentGate', () {
    test('first select binds content immediately', () {
      final gate = SelectionContentGate<int>(pauseWhileGated: false);
      gate.select(3);
      expect(gate.selected, 3);
      expect(gate.content, 3);
      expect(gate.isGated, isFalse);
      gate.dispose();
    });

    test('later select lags content until transition', () async {
      final gate = SelectionContentGate<int>(
        initial: 1,
        transition: const Duration(milliseconds: 40),
        pauseWhileGated: true,
      );

      expect(gate.selected, 1);
      expect(gate.content, 1);

      gate.select(2);
      expect(gate.selected, 2);
      expect(gate.content, 1);
      expect(gate.isGated, isTrue);
      expect(InteractionPauseController.instance.isPaused, isTrue);

      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(gate.content, 2);
      expect(gate.isGated, isFalse);
      expect(InteractionPauseController.instance.isPaused, isFalse);
      gate.dispose();
    });

    test('bindNow skips the gate wait', () {
      final gate = SelectionContentGate<String>(
        initial: 'a',
        transition: const Duration(milliseconds: 40),
        pauseWhileGated: false,
      );
      gate.select('b');
      expect(gate.content, 'a');
      gate.bindNow();
      expect(gate.content, 'b');
      gate.dispose();
    });
  });

  group('LibraryUiScheduler paint/idle helpers', () {
    test('afterSelectionTransition waits for motion', () async {
      var ran = false;
      final cancel = LibraryUiScheduler.instance.afterSelectionTransition(
        () => ran = true,
        duration: const Duration(milliseconds: 40),
      );
      expect(ran, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(ran, isTrue);
      cancel();
    });

    test('yieldToMain completes', () async {
      await LibraryUiScheduler.instance.yieldToMain(
        timeout: const Duration(milliseconds: 10),
      );
    });
  });
}
