import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/catalog/playback_watch_status.dart';

void main() {
  test('episode completed when completed flag set', () {
    final index = PlaybackProgressIndex.fromEntries([
      {
        'root': 0,
        'path': 'TV/Show/S01E01.mkv',
        'positionSec': 120,
        'durationSec': 1800,
        'completed': true,
      },
    ]);
    final state = index.displayForEpisode({
      'root': 0,
      'path': 'TV/Show/S01E01.mkv',
    });
    expect(state.kind, WatchDisplayKind.watched);
  });

  test('episode in progress uses scrub fraction', () {
    final index = PlaybackProgressIndex.fromEntries([
      {
        'root': 0,
        'path': 'TV/Show/S01E02.mkv',
        'positionSec': 900,
        'durationSec': 1800,
        'completed': false,
      },
    ]);
    final state = index.displayForEpisode({
      'root': 0,
      'path': 'TV/Show/S01E02.mkv',
    });
    expect(state.kind, WatchDisplayKind.inProgress);
    expect(state.progress, closeTo(0.5, 0.01));
  });

  test('show overlay counts watched episodes', () {
    final index = PlaybackProgressIndex.fromEntries([
      {
        'root': 1,
        'path': 'TV/Show/S01E01.mkv',
        'positionSec': 1800,
        'durationSec': 1800,
        'completed': true,
      },
      {
        'root': 1,
        'path': 'TV/Show/S01E02.mkv',
        'positionSec': 400,
        'durationSec': 1800,
        'completed': false,
      },
    ]);
    final state = index.displayForShow([
      {'root': 1, 'path': 'TV/Show/S01E01.mkv'},
      {'root': 1, 'path': 'TV/Show/S01E02.mkv'},
      {'root': 1, 'path': 'TV/Show/S01E03.mkv'},
    ]);
    expect(state.kind, WatchDisplayKind.inProgress);
    expect(state.completedCount, 1);
    expect(state.totalCount, 3);
    expect(state.countLabel, '1 / 3');
  });

  test('season fully watched shows checkmark state', () {
    final index = PlaybackProgressIndex.fromEntries([
      {
        'root': 0,
        'path': 'TV/Show/S01E01.mkv',
        'completed': true,
        'positionSec': 1,
        'durationSec': 100,
      },
      {
        'root': 0,
        'path': 'TV/Show/S01E02.mkv',
        'completed': true,
        'positionSec': 1,
        'durationSec': 100,
      },
    ]);
    final state = index.displayForSeason([
      {'root': 0, 'path': 'TV/Show/S01E01.mkv'},
      {'root': 0, 'path': 'TV/Show/S01E02.mkv'},
    ]);
    expect(state.kind, WatchDisplayKind.watched);
  });

  test('episode matches progress by path when roots differ', () {
    final index = PlaybackProgressIndex.fromEntries([
      {
        'root': 7,
        'path': 'Kevin can F Himself/Season 1/S01E02.mkv',
        'positionSec': 2697,
        'durationSec': 2697,
        'completed': true,
      },
      {
        'root': 7,
        'path': 'Kevin can F Himself/Season 1/S01E07.mkv',
        'positionSec': 120,
        'durationSec': 2597,
        'completed': false,
      },
    ]);
    final seasonEps = [
      {'root': 0, 'path': 'Kevin can F Himself/Season 1/S01E01.mkv'},
      {'root': 0, 'path': 'Kevin can F Himself/Season 1/S01E02.mkv'},
      {'root': 0, 'path': 'Kevin can F Himself/Season 1/S01E07.mkv'},
    ];
    final season = index.displayForSeason(
      seasonEps,
      fallbackRoot: 7,
    );
    expect(season.completedCount, 1);
    expect(season.totalCount, 3);
    expect(season.kind, WatchDisplayKind.inProgress);
  });

  test('path-only fallback works when episode root is zero', () {
    final index = PlaybackProgressIndex.fromEntries([
      {
        'root': 7,
        'path': 'Show/Season 1/S01E01.mkv',
        'completed': true,
        'positionSec': 100,
        'durationSec': 100,
      },
    ]);
    final state = index.displayForEpisode({
      'root': 0,
      'path': 'Show/Season 1/S01E01.mkv',
    });
    expect(state.kind, WatchDisplayKind.watched);
  });

  test('movie uses variant paths', () {
    final index = PlaybackProgressIndex.fromEntries([
      {
        'root': 2,
        'path': 'Movies/Foo (2020)/Foo.2160p.mkv',
        'positionSec': 600,
        'durationSec': 7200,
        'completed': false,
      },
    ]);
    final state = index.displayForMovie({
      'root': 2,
      'path': 'Movies/Foo (2020)/Foo.mkv',
      '_movieVariants': [
        {'path': 'Movies/Foo (2020)/Foo.2160p.mkv'},
      ],
    });
    expect(state.kind, WatchDisplayKind.inProgress);
  });

  test('Kevin and King season chips show N/M not 0/N with fixture rows', () {
    final index = PlaybackProgressIndex.fromEntries([
      for (var i = 1; i <= 4; i++)
        {
          'root': 0,
          'path':
              'TV Shows/Kevin Can F**k Himself/Season 1/Kevin - S01E0$i.mkv',
          'completed': true,
          'positionSec': 1800,
          'durationSec': 1800,
        },
      for (var i = 1; i <= 6; i++)
        {
          'root': 1,
          'path': 'TV Shows/King of the Hill/Season 1/King - S01E${i.toString().padLeft(2, '0')}.mkv',
          'completed': true,
          'positionSec': 1800,
          'durationSec': 1800,
        },
    ]);
    final kevinEps = List.generate(
      8,
      (i) => {
        'root': 0,
        'path':
            'TV Shows/Kevin Can F**k Himself/Season 1/Kevin - S01E${(i + 1).toString().padLeft(2, '0')}.mkv',
      },
    );
    final kingEps = List.generate(
      12,
      (i) => {
        'root': 1,
        'path':
            'TV Shows/King of the Hill/Season 1/King - S01E${(i + 1).toString().padLeft(2, '0')}.mkv',
      },
    );
    final kevin = index.displayForSeason(kevinEps, fallbackRoot: 0);
    final king = index.displayForSeason(kingEps, fallbackRoot: 1);
    expect(kevin.completedCount, 4);
    expect(kevin.totalCount, 8);
    expect(king.completedCount, 6);
    expect(king.totalCount, 12);
  });
}
