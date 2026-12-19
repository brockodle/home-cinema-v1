import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/api/homecinema_client.dart';
import 'package:homecinema_desktop/storage/poster_disk_cache.dart';

void main() {
  group('effectivePosterPrefetchConcurrency', () {
    test('returns base when remote URLs dominate', () {
      expect(
        effectivePosterPrefetchConcurrency(
          baseConcurrency: 3,
          keyJobCount: 0,
          urlJobCount: 10,
          sameOriginPosterUrlCount: 2,
        ),
        3,
      );
    });

    test('bumps when keys and same-origin poster URLs dominate', () {
      expect(
        effectivePosterPrefetchConcurrency(
          baseConcurrency: 3,
          keyJobCount: 8,
          urlJobCount: 4,
          sameOriginPosterUrlCount: 4,
        ),
        5,
      );
    });

    test('clamps to 10', () {
      expect(
        effectivePosterPrefetchConcurrency(
          baseConcurrency: 9,
          keyJobCount: 20,
          urlJobCount: 0,
          sameOriginPosterUrlCount: 0,
        ),
        10,
      );
    });
  });

  group('posterUriIsSameOrigin', () {
    late HomeCinemaClient client;

    setUp(() {
      client = HomeCinemaClient(base: 'http://127.0.0.1:3456');
    });

    test('true for local poster API path', () {
      expect(
        client.posterUriIsSameOrigin(
          'http://127.0.0.1:3456/api/library/poster/abc.jpg',
        ),
        isTrue,
      );
    });

    test('false for remote TMDB URL', () {
      expect(
        client.posterUriIsSameOrigin(
          'https://image.tmdb.org/t/p/w500/example.jpg',
        ),
        isFalse,
      );
    });
  });
}
