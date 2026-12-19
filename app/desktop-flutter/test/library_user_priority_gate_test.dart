import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/catalog/interaction_pause_controller.dart';
import 'package:homecinema_desktop/catalog/library_ui_scheduler.dart';
import 'package:homecinema_desktop/catalog/library_user_priority_gate.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    final pause = InteractionPauseController.instance;
    while (pause.isPaused) {
      pause.resume();
    }
    LibraryUserPriorityGate.instance.dispose();
    LibraryUiScheduler.instance.dispose();
  });

  test('background work waits until user idle', () async {
    final gate = LibraryUserPriorityGate.instance;
    gate.armInitialIdle();
    expect(gate.canRunHeavyBackgroundWork, isFalse);

    gate.bumpInteraction();
    var ran = false;
    gate.whenIdle(() => ran = true);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(ran, isFalse);

    await Future<void>.delayed(LibraryUserPriorityGate.idleDelay);
    expect(gate.canRunHeavyBackgroundWork, isTrue);
    expect(ran, isTrue);
  });

  test('continuous interaction bumps keep heavy work gated', () async {
    final gate = LibraryUserPriorityGate.instance;
    gate.armInitialIdle();
    gate.bumpInteraction();
    var ran = false;
    gate.whenIdle(() => ran = true);

    // Simulate a long fling: re-arm idle every ~400ms for > idleDelay.
    for (var i = 0; i < 8; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 400));
      gate.bumpInteraction();
      expect(gate.canRunHeavyBackgroundWork, isFalse);
    }
    expect(ran, isFalse);

    await Future<void>.delayed(LibraryUserPriorityGate.idleDelay);
    expect(gate.canRunHeavyBackgroundWork, isTrue);
    expect(ran, isTrue);
  });

  test('user busy blocks idle background work', () async {
    final gate = LibraryUserPriorityGate.instance;
    gate.armInitialIdle();
    await Future<void>.delayed(LibraryUserPriorityGate.idleDelay);
    var ran = false;
    unawaited(
      gate.runWithUserBusy(() async {
        await Future<void>.delayed(const Duration(milliseconds: 80));
      }),
    );
    gate.whenIdle(() => ran = true);
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(gate.canRunHeavyBackgroundWork, isFalse);
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(gate.isUserBusy, isFalse);
    await Future<void>.delayed(LibraryUserPriorityGate.idleDelay);
    expect(ran, isTrue);
  });

  test('interaction pause blocks idle background work', () async {
    final gate = LibraryUserPriorityGate.instance;
    final pause = InteractionPauseController.instance;
    gate.armInitialIdle();
    await Future<void>.delayed(LibraryUserPriorityGate.idleDelay);
    pause.pause(InteractionKind.tab);
    expect(gate.isUserIdle, isTrue);
    expect(gate.canRunHeavyBackgroundWork, isFalse);
    pause.resume();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(gate.canRunHeavyBackgroundWork, isTrue);
  });

  test('scroll-style user pause blocks heavy work until resumed', () async {
    final gate = LibraryUserPriorityGate.instance;
    final pause = InteractionPauseController.instance;
    gate.armInitialIdle();
    await Future<void>.delayed(LibraryUserPriorityGate.idleDelay);
    expect(gate.canRunHeavyBackgroundWork, isTrue);

    pause.pause(InteractionKind.user);
    expect(gate.canRunHeavyBackgroundWork, isFalse);

    await Future<void>.delayed(LibraryUserPriorityGate.idleDelay);
    // Still paused for scroll — idle alone must not allow heavy work.
    expect(gate.canRunHeavyBackgroundWork, isFalse);

    pause.resume();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(gate.canRunHeavyBackgroundWork, isTrue);
  });

  test('afterPaintThenIdle does not force-run before user idle', () async {
    final gate = LibraryUserPriorityGate.instance;
    final scheduler = LibraryUiScheduler.instance;
    gate.armInitialIdle();
    gate.bumpInteraction();

    var ran = false;
    final binding = SchedulerBinding.instance;
    scheduler.afterPaintThenIdle(
      () => ran = true,
      idleTimeout: const Duration(milliseconds: 200),
    );
    binding.handleBeginFrame(Duration.zero);
    binding.handleDrawFrame();
    binding.handleBeginFrame(const Duration(milliseconds: 16));
    binding.handleDrawFrame();

    await Future<void>.delayed(const Duration(milliseconds: 250));
    expect(ran, isFalse);
    expect(gate.canRunHeavyBackgroundWork, isFalse);

    await Future<void>.delayed(LibraryUserPriorityGate.idleDelay);
    expect(gate.canRunHeavyBackgroundWork, isTrue);
    expect(ran, isTrue);
  });

  test('afterPaintThenIdle runs immediately when already idle', () async {
    final gate = LibraryUserPriorityGate.instance;
    final scheduler = LibraryUiScheduler.instance;
    gate.armInitialIdle();
    await Future<void>.delayed(LibraryUserPriorityGate.idleDelay);
    expect(gate.canRunHeavyBackgroundWork, isTrue);

    var ran = false;
    final binding = SchedulerBinding.instance;
    scheduler.afterPaintThenIdle(() => ran = true);
    binding.handleBeginFrame(Duration.zero);
    binding.handleDrawFrame();
    binding.handleBeginFrame(const Duration(milliseconds: 16));
    binding.handleDrawFrame();
    expect(ran, isTrue);
  });
}
