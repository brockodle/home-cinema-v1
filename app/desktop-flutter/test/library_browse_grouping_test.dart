import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/catalog/library_browse_grouping.dart';

void main() {
  group('groupMovieCatalogRows', () {
    test('merges same TMDB id on one root', () {
      final rows = groupMovieCatalogRows([
        {
          'root': 1,
          'path': 'Movies/Foo (2020).mkv',
          'title': 'Foo',
          'tmdbId': 42,
          'category': 'movie',
        },
        {
          'root': 1,
          'path': 'Movies/Foo (2020) 4k.mkv',
          'title': 'Foo',
          'tmdbId': 42,
          'category': 'movie',
        },
      ]);
      expect(rows, hasLength(1));
      expect(movieVariantsOf(rows.single), hasLength(2));
      expect(rows.single['gridSubtitle'], '2 versions');
    });
  });

  group('groupTvShowCatalogRows', () {
    test('groups episodes into hub rows', () {
      final rows = groupTvShowCatalogRows([
        {
          'root': 1,
          'path': 'TV Shows/Bar/S01E01.mkv',
          'title': 'Bar',
          'category': 'tv',
          'season': 1,
          'episode': 1,
        },
        {
          'root': 1,
          'path': 'TV Shows/Bar/S01E02.mkv',
          'title': 'Bar',
          'category': 'tv',
          'season': 1,
          'episode': 2,
        },
      ]);
      expect(rows, hasLength(1));
      expect(rows.single['title'], 'Bar');
      final eps = rows.single['_tvHubEpisodes'];
      expect(eps, isA<List>());
      expect((eps as List).length, 2);
    });
  });
}
