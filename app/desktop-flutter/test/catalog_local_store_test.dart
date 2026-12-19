import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/storage/catalog_local_store.dart';

void main() {
  test('mergeCatalogChangesIntoSnapshot applies add update remove', () {
    final snap = {
      'version': 3,
      'catalogRevision': 5,
      'generatedAt': 't0',
      'itemCount': 2,
      'items': [
        {'root': 0, 'path': 'Movies/A.mkv', 'title': 'A'},
        {'root': 0, 'path': 'Movies/B.mkv', 'title': 'B'},
      ],
    };
    final merged = mergeCatalogChangesIntoSnapshot(snap, {
      'catalogRevision': 6,
      'generatedAt': 't1',
      'itemCount': 2,
      'added': [
        {'root': 0, 'path': 'Movies/C.mkv', 'title': 'C'},
      ],
      'updated': [
        {'root': 0, 'path': 'Movies/B.mkv', 'title': 'B2'},
      ],
      'removed': [
        {'root': 0, 'path': 'Movies/A.mkv'},
      ],
    });
    final items = merged['items'] as List;
    expect(items.length, 2);
    expect(merged['catalogRevision'], 6);
    final titles = items
        .map((e) => (e as Map)['title'])
        .map((t) => '$t')
        .toSet();
    expect(titles, {'B2', 'C'});
  });

  test('mergeUpdatedCatalogItemsIntoSnapshot patches rows by path key', () {
    final snap = {
      'version': 3,
      'catalogRevision': 5,
      'items': [
        {'root': 0, 'path': 'Movies/A.mkv', 'title': 'A', 'tmdbId': null},
        {'root': 0, 'path': 'Movies/B.mkv', 'title': 'B'},
      ],
    };
    final merged = mergeUpdatedCatalogItemsIntoSnapshot(snap, [
      {'root': 0, 'path': 'Movies/A.mkv', 'title': 'Fight Club', 'tmdbId': 550},
    ], catalogRevision: 6);
    final items = merged['items'] as List;
    expect(items.length, 2);
    expect(merged['catalogRevision'], 6);
    final a = items.firstWhere(
      (e) => (e as Map)['path'] == 'Movies/A.mkv',
    ) as Map;
    expect(a['tmdbId'], 550);
    expect(a['title'], 'Fight Club');
  });

  test('mergeCatalogChangesIntoSnapshot clears scanWarnings when server sends empty list', () {
    final snap = {
      'version': 3,
      'catalogRevision': 5,
      'items': [
        {'root': 0, 'path': 'Movies/A.mkv', 'title': 'A'},
      ],
      'scanWarnings': ['vol1 › Movies (library root): ECONNREFUSED'],
    };
    final merged = mergeCatalogChangesIntoSnapshot(snap, {
      'catalogRevision': 6,
      'scanWarnings': <String>[],
    });
    expect(merged['scanWarnings'], isEmpty);
  });
}
