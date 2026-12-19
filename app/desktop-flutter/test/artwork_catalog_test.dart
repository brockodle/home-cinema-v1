import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/api/homecinema_client.dart';
import 'package:homecinema_desktop/catalog/artwork_catalog.dart';
import 'package:homecinema_desktop/catalog/library_browse_grouping.dart';

void main() {
  final client = HomeCinemaClient(base: 'http://127.0.0.1:8787');

  test('dedupes poster key and same-origin URL', () {
    final jobs = ArtworkCatalog.enumerateMovieTvJobs(
      client: client,
      catalogItems: [
        {
          'category': 'movie',
          'posterLocalKey': 'a' * 64 + '.jpg',
          'posterUrl': 'https://image.tmdb.org/t/p/w500/x.jpg',
        },
      ],
      movieBrowseRows: const [],
      tvBrowseRows: const [],
    );
    final keyJobs = jobs.where((j) => j.isKeyJob).length;
    expect(keyJobs, 1);
    expect(jobs.length, greaterThanOrEqualTo(1));
  });

  test('splash grid jobs only include browse posters', () {
    final movieBrowseRows = groupMovieCatalogRows([
      {
        'category': 'movie',
        'posterLocalKey': 'a' * 64 + '.jpg',
        'posterUrl': 'https://image.tmdb.org/t/p/w500/x.jpg',
        'backdropUrl': 'https://image.tmdb.org/t/p/w1280/bg.jpg',
      },
    ]);
    final jobs = ArtworkCatalog.enumerateSplashGridJobs(
      client: client,
      movieBrowseRows: movieBrowseRows,
      tvBrowseRows: const [],
    );
    expect(jobs.length, lessThanOrEqualTo(3));
    expect(jobs.every((j) => j.targetMaxPx == ArtworkTier.movieGridPoster), isTrue);
  });

  test('includes nested TV hub episodes', () {
    final tvBrowseRows = groupTvShowCatalogRows([
      {
        'root': 1,
        'path': 'TV Shows/Bar/S01E01.mkv',
        'title': 'Bar',
        'category': 'tv',
        'season': 1,
        'episode': 1,
        'episodeStillLocalKey': 'b' * 64 + '.jpg',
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
    final jobs = ArtworkCatalog.enumerateMovieTvJobs(
      client: client,
      catalogItems: const [],
      movieBrowseRows: const [],
      tvBrowseRows: tvBrowseRows,
    );
    expect(jobs.any((j) => j.localKey?.contains('bbbb') == true), isTrue);
  });
}
