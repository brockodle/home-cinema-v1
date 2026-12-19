import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/catalog/category_refresh_controller.dart';
import 'package:homecinema_desktop/catalog/library_activity_controller.dart';

void main() {
  group('buildLibraryActivityItems', () {
    test('shows collection refresh chip with radial progress data', () {
      final coordinator = CategoryRefreshCoordinator();
      final tv = coordinator.forKind('tv');
      tv.start(message: 'Refreshing TV…');
      tv.finishKickoff();

      final items = buildLibraryActivityItems(
        LibraryActivityInputs(
          coordinator: coordinator,
          catalogStatus: {
            'running': true,
            'refreshCategory': 'tv',
            'enrichedCount': 5,
            'totalToEnrich': 10,
          },
        ),
      );

      expect(items, hasLength(1));
      expect(items.single.id, 'refresh_tv');
      expect(items.single.progress, closeTo(0.5, 0.001));
      expect(items.single.active, isTrue);
    });

    test('shows passive catalog index chip when idle', () {
      final items = buildLibraryActivityItems(
        LibraryActivityInputs(
          coordinator: CategoryRefreshCoordinator(),
          catalogIndexLabel: '42 titles · index 2026-06-23',
        ),
      );

      expect(items, hasLength(1));
      expect(items.single.id, 'catalog_index');
      expect(items.single.active, isFalse);
    });
    test('omits detail when it equals label', () {
      final items = buildLibraryActivityItems(
        LibraryActivityInputs(
          coordinator: CategoryRefreshCoordinator(),
          catalogProgressVisible: true,
          catalogProgressLabel: 'Probing video resolution…',
          catalogStatus: {
            'running': true,
            'refreshStepDetail': 'Probing video resolution…',
          },
        ),
      );

      expect(items, hasLength(1));
      expect(items.single.detail, isNull);
    });

    test('ignores stale cancelled status during TV refresh kickoff', () {
      final coordinator = CategoryRefreshCoordinator();
      final tv = coordinator.forKind('tv');
      tv.start(message: 'Refreshing TV collection…');
      tv.finishKickoff();

      final items = buildLibraryActivityItems(
        LibraryActivityInputs(
          coordinator: coordinator,
          catalogStatus: {
            'running': false,
            'phase': 'cancelled',
            'statusDetail': 'Cancelled',
          },
        ),
      );

      expect(items, hasLength(1));
      expect(items.single.label, 'Refreshing TV collection…');
      expect(items.single.onStop, isNull);
    });
  });
}
