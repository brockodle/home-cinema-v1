import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/api/homecinema_client.dart';
import 'package:homecinema_desktop/catalog/catalog_poster_uri.dart';
import 'package:homecinema_desktop/screens/tv_hub_widgets.dart';
import 'package:homecinema_desktop/widgets/library/library_browse_grid_metrics.dart';
import 'package:homecinema_desktop/widgets/library/library_home_style_poster_tile.dart';

void main() {
  group('LibraryBrowseGridMetrics', () {
    test('uses square tiles and +15% poster width', () {
      expect(LibraryBrowseGridMetrics.tileRadius, 0);
      expect(LibraryBrowseGridMetrics.posterCrossExtent, closeTo(201.25, 0.01));
      expect(LibraryBrowseGridMetrics.mainAxisExtent, closeTo(345, 0.01));
    });

    test('responsiveCrossExtent stays within bounds', () {
      for (final w in [360.0, 800.0, 1600.0, 2400.0]) {
        final cross = LibraryBrowseGridMetrics.responsiveCrossExtent(w);
        expect(
          cross,
          greaterThanOrEqualTo(LibraryBrowseGridMetrics.minPosterCrossExtent),
        );
        expect(
          cross,
          lessThanOrEqualTo(LibraryBrowseGridMetrics.maxPosterCrossExtent),
        );
      }
    });
  });

  group('season poster URIs', () {
    test('absolutizeTvdbArtworkUrl expands season banner paths', () {
      expect(
        absolutizeTvdbArtworkUrl('/banners/seasons/79216-1-6.jpg'),
        'https://artworks.thetvdb.com/banners/seasons/79216-1-6.jpg',
      );
      expect(
        absolutizeTvdbArtworkUrl('banners/seasons/79216-1-6.jpg'),
        'https://artworks.thetvdb.com/banners/seasons/79216-1-6.jpg',
      );
      expect(
        absolutizeTvdbArtworkUrl('graphical/5d6108db6816a.jpg'),
        'https://artworks.thetvdb.com/graphical/5d6108db6816a.jpg',
      );
    });

    test('seasonPosterUriForSeason reads relative TVDB paths from seasonPosters', () {
      final client = HomeCinemaClient(base: 'http://127.0.0.1:8787');
      final uri = seasonPosterUriForSeason(client, 1, [
        {
          'seasonPosters': [
            {
              'season': 1,
              'posterUrl': '/banners/seasons/79216-1-6.jpg',
            },
          ],
        },
      ]);
      expect(
        uri,
        'https://artworks.thetvdb.com/banners/seasons/79216-1-6.jpg',
      );
    });

    test('seasonPosterUriForSeason reads graphical TVDB paths from seasonPosters', () {
      final client = HomeCinemaClient(base: 'http://127.0.0.1:8787');
      final uri = seasonPosterUriForSeason(client, 2, [
        {
          'seasonPosters': [
            {
              'season': 2,
              'posterUrl': 'graphical/5d6108db6816a.jpg',
            },
          ],
        },
      ]);
      expect(
        uri,
        'https://artworks.thetvdb.com/graphical/5d6108db6816a.jpg',
      );
    });

    test('resolveCatalogHeroBackdropUri rejects TVDB graphical banners', () {
      final client = HomeCinemaClient(base: 'http://127.0.0.1:8787');
      final uri = resolveCatalogHeroBackdropUri(client, {
        'source': 'tvdb',
        'backdropUrl':
            'https://artworks.thetvdb.com/banners/graphical/313815-g.jpg',
        'backdropLocalKey': 'abc123.jpg',
      });
      expect(uri, isNull);
    });

    test('resolveCatalogLogoUri rejects fanart mis-labeled as logo', () {
      final client = HomeCinemaClient(base: 'http://127.0.0.1:8787');
      final uri = resolveCatalogLogoUri(client, {
        'logoUrl':
            'https://artworks.thetvdb.com/banners/fanart/original/78441-2.jpg',
        'logoLocalKey': '631c70cfa5a73e7318fd624237aba536f8e0ef8ec88093d13b0be7adc11c467e.jpg',
      });
      expect(uri, isNull);
    });

    test('resolveCatalogLogoUri keeps clearlogo URLs', () {
      final client = HomeCinemaClient(base: 'http://127.0.0.1:8787');
      final uri = resolveCatalogLogoUri(client, {
        'logoUrl':
            'https://artworks.thetvdb.com/banners/v4/series/71470/clearlogo/611b5571f1e27.png',
      });
      expect(uri, contains('/clearlogo/'));
    });
  });

  testWidgets('LibraryHomeStylePosterTile uses hard-edge clip', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 120,
              height: 180,
              child: LibraryHomeStylePosterTile(
                accentColor: const Color(0xFF2EBFA5),
                child: const ColoredBox(color: Color(0xFF141820)),
              ),
            ),
          ),
        ),
      ),
    );

    final clip = tester.widget<AnimatedContainer>(
      find.descendant(
        of: find.byType(LibraryHomeStylePosterTile),
        matching: find.byType(AnimatedContainer),
      ),
    );
    expect(clip.clipBehavior, Clip.hardEdge);
  });

  testWidgets('TvHubEpisodeTile respects opacity during cascade', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TvHubEpisodeTile(
            title: 'Episode 1',
            subhead: 'Season 1, Episode 1',
            snippet: null,
            thumbUri: null,
            accent: const Color(0xFF2EBFA5),
            scale: 1,
            titleSize: 15,
            subSize: 12,
            interactionsEnabled: false,
            opacity: 0,
            onTap: () {},
          ),
        ),
      ),
    );

    final opacity = tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity));
    expect(opacity.opacity, 0);
  });
}
