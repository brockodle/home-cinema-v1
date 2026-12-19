import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/catalog/movie_collection_order.dart';

void main() {
  test('movieCollectionRowSortKey prefers tmdb id', () {
    expect(
      movieCollectionRowSortKey({'tmdbId': 11, 'path': 'Movies/Star Wars.mkv'}),
      'tmdb:11',
    );
    expect(
      movieCollectionRowSortKey({'path': 'Movies/Foo.mkv', 'title': 'Foo'}),
      'path:Movies/Foo.mkv',
    );
  });

  test('defaultMovieCollectionReleaseOrder sorts by year', () {
    final rows = [
      {'tmdbId': 2, 'title': 'Two', 'year': 2002},
      {'tmdbId': 1, 'title': 'One', 'year': 1999},
    ];
    final sorted = defaultMovieCollectionReleaseOrder(rows);
    expect(sorted.first['tmdbId'], 1);
    expect(sorted.last['tmdbId'], 2);
  });

  test('applyMovieCollectionOrder respects manual keys and appends new rows', () {
    final rows = [
      {'tmdbId': 11, 'title': 'IV', 'year': 1977},
      {'tmdbId': 1893, 'title': 'I', 'year': 1999},
      {'tmdbId': 1891, 'title': 'V', 'year': 1980},
    ];
    final manual = ['tmdb:1893', 'tmdb:11', 'tmdb:1891'];
    final ordered = applyMovieCollectionOrder(rows, manual);
    expect(ordered.map((r) => r['tmdbId']).toList(), [1893, 11, 1891]);

    final withNew = [
      ...rows,
      {'tmdbId': 1892, 'title': 'VI', 'year': 1983},
    ];
    final extended = applyMovieCollectionOrder(withNew, manual);
    expect(extended.last['tmdbId'], 1892);
  });

  test('movieCollectionOrderKeysForRows prunes stale keys', () {
    final rows = [
      {'tmdbId': 11, 'title': 'IV', 'year': 1977},
    ];
    final keys = movieCollectionOrderKeysForRows(
      rows,
      ['tmdb:999', 'tmdb:11'],
    );
    expect(keys, ['tmdb:11']);
  });

  test('movieCollectionKeyForId maps null to uncollected', () {
    expect(movieCollectionKeyForId(null), movieCollectionUncollectedKey);
    expect(movieCollectionKeyForId(10), '10');
  });
}
