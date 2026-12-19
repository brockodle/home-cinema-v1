import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/catalog/catalog_movie_variants.dart';

void main() {
  test('findMovieVariants groups by tmdb id on same root', () {
    final items = [
      {
        'category': 'movie',
        'root': 0,
        'tmdbId': 99,
        'path': 'Movies/A.mkv',
        'title': 'Same',
      },
      {
        'category': 'movie',
        'root': 0,
        'tmdbId': 99,
        'path': 'Movies/B.mkv',
        'title': 'Same',
      },
      {
        'category': 'movie',
        'root': 0,
        'tmdbId': 100,
        'path': 'Movies/Other.mkv',
        'title': 'Other',
      },
    ];
    final v = findMovieVariants(
      catalogItems: items,
      item: items.first,
    );
    expect(v.length, 2);
    expect(v.map((e) => e['path']).toSet(), {'Movies/A.mkv', 'Movies/B.mkv'});
  });

  test('movieVariantDisplayLabel adds resolution hint', () {
    final label = movieVariantDisplayLabel({
      'fileName': 'Movie.1080p.BluRay.x264.mkv',
    });
    expect(label, contains('1080P'));
  });
}
