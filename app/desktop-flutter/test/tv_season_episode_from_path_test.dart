import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/catalog/tv_season_episode_from_path.dart';
import 'package:homecinema_desktop/catalog/tv_show_folder_title.dart';

void main() {
  group('tvSeasonSortKeyFromItem', () {
    test('prefers path season when catalog season is stale', () {
      final key = tvSeasonSortKeyFromItem({
        'category': 'tv',
        'path': 'TV Shows/Twin Peaks/Season 2/Episode 14.mkv',
        'seasonNumber': 1,
      });
      expect(key, 2);
    });

    test('parses episode number from Episode N filename in path', () {
      final ep = tvEpisodeNumberFromItem({
        'category': 'tv',
        'path': 'TV Shows/Twin Peaks/Season 2/Episode 14.mkv',
      });
      expect(ep, 14);
    });

    test('prefers path episode when catalog episode is stale after rename', () {
      final ep = tvEpisodeNumberFromItem({
        'category': 'tv',
        'path': 'Harmonquest/Specials/HarmonQuest Expanded Universe (2016) - S00E47 - Rory.mkv',
        'episodeNumber': 1,
        'seasonNumber': 1,
      });
      expect(ep, 47);
    });
  });

  group('repairTvCatalogItem', () {
    test('fixes season and episode from folder layout', () {
      final repaired = repairTvCatalogItem({
        'category': 'tv',
        'path': 'TV Shows/Twin Peaks/Season 2/Episode 14.mkv',
        'tvShowTitle': 'Twin Peaks',
        'seasonNumber': 1,
        'episodeNumber': 14,
      });
      expect(repaired['seasonNumber'], 2);
      expect(repaired['episodeNumber'], 14);
    });

    test('parses Specials folder as season 0', () {
      expect(
        seasonNumberFromTvPath(
          'TV Shows/Doctor Who (2023)/Specials/The Giggle.mkv',
        ),
        0,
      );
      expect(
        tvSeasonSortKeyFromItem({
          'category': 'tv',
          'path': 'TV Shows/Doctor Who (2023)/Specials/The Giggle.mkv',
          'seasonNumber': null,
        }),
        0,
      );
    });

    test('parses Season 1 from disc-rip path without SxxExx', () {
      expect(
        seasonNumberFromTvPath(
          'TV Shows/Doctor Who (2023)/Season 1/Doctor Who - Season 1 - Disc 5_t01.mkv',
        ),
        1,
      );
      expect(
        episodeNumberFromTvPath(
          'TV Shows/Doctor Who (2023)/Season 1/Doctor Who - Season 1 - Disc 5_t01.mkv',
        ),
        isNull,
      );
    });

    test('parses S01E05 from filename', () {
      expect(
        seasonNumberFromTvPath(
          'TV Shows/Doctor Who (2023)/Season 1/S01E05.mkv',
        ),
        1,
      );
      expect(
        episodeNumberFromTvPath(
          'TV Shows/Doctor Who (2023)/Season 1/S01E05.mkv',
        ),
        5,
      );
    });

    test('folder season wins over mislabeled S01Exx in Season 2', () {
      const path = 'Parks and Recreation/Season 2/S01E01.mkv';
      expect(seasonNumberFromTvPath(path), 2);
      expect(episodeNumberFromTvPath(path), 1);
      expect(
        tvSeasonSortKeyFromItem({
          'category': 'tv',
          'path': path,
          'seasonNumber': 2,
        }),
        2,
      );
      expect(
        tvSeasonSortKeyFromItem({
          'category': 'tv',
          'path': path,
          'seasonNumber': 1,
        }),
        2,
      );
    });
  });

  group('tvShowGroupingKeyFromItem', () {
    test('prefers Plex folder over API tvShowTitle', () {
      expect(
        tvShowGroupingKeyFromItem({
          'path': 'TV Shows/Doctor Who (2023)/Specials/S00E04.mkv',
          'tvShowTitle': 'The Church on Ruby Road',
          'title': 'The Church on Ruby Road',
        }),
        'Doctor Who (2023)',
      );
    });

    test('tvEpisodeBelongsToShowHub matches by folder layout', () {
      expect(
        tvEpisodeBelongsToShowHub(
          {
            'category': 'tv',
            'path': 'TV Shows/Doctor Who (2023)/Season 1/S01E08.mkv',
            'tvShowTitle': 'Doctor Who',
            'title': 'Doctor Who',
          },
          'Doctor Who (2023)',
        ),
        isTrue,
      );
    });
  });

  group('repairTvBrowseHubRow', () {
    test('refreshes grid subtitle counts from repaired episodes', () {
      final row = repairTvBrowseHubRow({
        'title': 'Harmonquest',
        'gridSubtitle': '30 episodes · 3 seasons',
        '_tvHubEpisodes': [
          {
            'category': 'tv',
            'path': 'Harmonquest/Season 1/S01E01.mp4',
            'seasonNumber': 1,
            'episodeNumber': 1,
          },
          {
            'category': 'tv',
            'path': 'Harmonquest/Specials/HarmonQuest Expanded Universe (2016) - S00E47 - Rory.mkv',
            'seasonNumber': 1,
            'episodeNumber': 1,
          },
        ],
      });
      expect(row['gridSubtitle'], '2 episodes · 2 seasons');
      final eps = row['_tvHubEpisodes'] as List<Map<String, dynamic>>;
      final special = eps.firstWhere(
        (e) => '${e['path']}'.contains('Specials'),
      );
      expect(special['seasonNumber'], 0);
      expect(special['episodeNumber'], 47);
    });
  });

  group('dedupeTvHubEpisodes', () {
    test('counts unique root+path rows for grid subtitle', () {
      final row = repairTvBrowseHubRow({
        'title': 'Kevin can F Himself',
        'gridSubtitle': '20 episodes · 2 seasons',
        '_tvHubEpisodes': [
          {
            'root': 7,
            'category': 'tv',
            'path': 'Kevin can F Himself/Season 1/S01E01.mkv',
            'seasonNumber': 1,
            'episodeNumber': 1,
          },
          {
            'root': 7,
            'category': 'tv',
            'path': 'Kevin can F Himself/Season 1/S01E01.mkv',
            'seasonNumber': 1,
            'episodeNumber': 1,
          },
          {
            'root': 7,
            'category': 'tv',
            'path': 'Kevin can F Himself/Season 1/S01E02.mkv',
            'seasonNumber': 1,
            'episodeNumber': 2,
          },
        ],
      });
      expect(row['gridSubtitle'], '2 episodes · 1 season');
      expect((row['_tvHubEpisodes'] as List).length, 2);
    });
  });
}
