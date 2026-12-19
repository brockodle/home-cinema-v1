import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/api/homecinema_client.dart';
import 'package:homecinema_desktop/catalog/tv_show_metadata.dart';

void main() {
  final client = HomeCinemaClient(base: 'http://127.0.0.1:8787');

  const bannerBackdrop =
      'https://artworks.thetvdb.com/banners/graphical/71470-g.jpg';
  const backgroundBackdrop =
      'https://artworks.thetvdb.com/banners/fanart/original/71470-28.jpg';
  const episodeStill =
      'https://artworks.thetvdb.com/banners/episodes/71470/12345.jpg';

  final staleEpisode = {
    'source': 'tvdb',
    'backdropUrl': bannerBackdrop,
    'episodeStillUrl': episodeStill,
    'posterUrl': 'https://artworks.thetvdb.com/banners/posters/71470-1.jpg',
  };

  group('inferTvdbSeriesIdFromEpisodes', () {
    test('reads tvdbId when present', () {
      expect(
        inferTvdbSeriesIdFromEpisodes([
          {'tvdbId': '71470'},
        ]),
        '71470',
      );
    });

    test('parses series id from episode still URL', () {
      expect(
        inferTvdbSeriesIdFromEpisodes([staleEpisode]),
        '71470',
      );
    });
  });

  group('bestTvShowHeroImageUri', () {
    test('prefers fetched TVDB background over episode still', () {
      final uri = bestTvShowHeroImageUri(
        client,
        [staleEpisode],
        fetchedSeriesBackdropUrl: backgroundBackdrop,
      );
      expect(uri, backgroundBackdrop);
    });

    test('never uses episode still or poster when backdrop is a banner', () {
      final uri = bestTvShowHeroImageUri(
        client,
        [staleEpisode],
      );
      expect(uri, isNull);
    });

    test('accepts TVDB fanart/original background URLs', () {
      expect(
        isTvdbSeriesHeroBackdropUrl(
          'https://artworks.thetvdb.com/banners/fanart/original/71470-28.jpg',
        ),
        isTrue,
      );
      expect(
        extractTvdbSeriesIdFromArtworkUrl(
          'https://artworks.thetvdb.com/banners/fanart/original/71470-28.jpg',
        ),
        '71470',
      );
    });

    test('uses catalog fanart/original backdrop URL when present', () {
      final uri = bestTvShowHeroImageUri(
        client,
        [
          {
            ...staleEpisode,
            'backdropUrl': backgroundBackdrop,
          },
        ],
      );
      expect(uri, backgroundBackdrop);
    });

    test('accepts TVDB v4 background URLs when no fanart exists', () {
      const v4Bg =
          'https://artworks.thetvdb.com/banners/v4/series/371980/backgrounds/61bdee7c62d99.jpg';
      expect(isTvdbSeriesHeroBackdropUrl(v4Bg), isTrue);
      expect(isTvdbSeriesV4BackgroundUrl(v4Bg), isTrue);
      expect(
        extractTvdbSeriesIdFromArtworkUrl(v4Bg),
        '371980',
      );
      final uri = bestTvShowHeroImageUri(
        client,
        [staleEpisode],
        fetchedSeriesBackdropUrl: v4Bg,
      );
      expect(uri, v4Bg);
    });

    test('rejects v4 thin banner URLs as hero', () {
      final v4Banner =
          'https://artworks.thetvdb.com/banners/v4/series/371980/banners/67d3854a3f3f2.jpg';
      expect(isTvdbSeriesHeroBackdropUrl(v4Banner), isFalse);
      expect(
        bestTvShowHeroImageUri(
          client,
          [staleEpisode],
          fetchedSeriesBackdropUrl: v4Banner,
        ),
        isNull,
      );
    });

    test('parses tvdb id from graphical banner backdrop URL', () {
      expect(
        inferTvdbSeriesIdFromEpisodes([
          {
            'backdropUrl':
                'https://artworks.thetvdb.com/banners/graphical/3876-g.jpg',
          },
        ]),
        '3876',
      );
    });
  });
}
