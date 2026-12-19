import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:homecinema_desktop/catalog/library_ui_scheduler.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('LibraryUiScheduler', () {
    late LibraryUiScheduler scheduler;

    setUp(() {
      scheduler = LibraryUiScheduler.instance;
      scheduler.dispose();
    });

    tearDown(() {
      scheduler.dispose();
    });

    test('afterInteraction runs on next microtask', () async {
      var ran = false;
      scheduler.afterInteraction(() => ran = true);
      expect(ran, isFalse);
      await Future<void>.delayed(Duration.zero);
      expect(ran, isTrue);
    });

    testWidgets('afterDrawerSettled waits when drawer closes', (tester) async {
      var ran = false;
      scheduler.afterDrawerSettled(() => ran = true, drawerOpen: false);
      expect(ran, isFalse);
      await tester.pump(LibraryUiScheduler.drawerSettleDelay);
      expect(ran, isTrue);
    });

    testWidgets('afterDrawerSettled runs immediately when drawer opens',
        (tester) async {
      var ran = false;
      scheduler.afterDrawerSettled(() => ran = true, drawerOpen: true);
      await tester.pump();
      expect(ran, isTrue);
    });

    testWidgets('afterTabAnimation runs after tab settles', (tester) async {
      final controller = TabController(length: 3, vsync: tester);
      addTearDown(controller.dispose);

      var ran = false;
      scheduler.afterTabAnimation(controller, () => ran = true);
      await tester.pump(LibraryUiScheduler.tabAnimationBuffer);
      expect(ran, isTrue);
    });
  });
}
