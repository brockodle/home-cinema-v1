import 'package:flutter_test/flutter_test.dart';

import 'package:homecinema_desktop/catalog/library_catalog_sync_controller.dart';

void main() {
  test('applyCatalogPayload notifies listeners with merged items', () {
    final sync = LibraryCatalogSyncController();
    var notifications = 0;
    sync.addListener(() => notifications++);

    sync.applyCatalogPayload(
      nextItems: [
        {'title': 'Movie A', 'category': 'movie'},
      ],
      revision: 42,
      generated: '2026-01-01T00:00:00Z',
      warnings: const ['scan warning'],
    );

    expect(sync.items, hasLength(1));
    expect(sync.catalogRevision, 42);
    expect(sync.scanWarnings, ['scan warning']);
    expect(notifications, 1);

    sync.setLoading(false);
    expect(notifications, 2);
    sync.dispose();
  });

  test('setLoading skips duplicate values', () {
    final sync = LibraryCatalogSyncController();
    var notifications = 0;
    sync.addListener(() => notifications++);
    sync.setLoading(true);
    sync.setLoading(true);
    expect(notifications, 0);
    sync.dispose();
  });
}
