import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/catalog/playback_watch_status.dart';
import 'package:homecinema_desktop/playback/tv_quick_play.dart';

Map<String, dynamic> _ep({
  required int season,
  required int episode,
  String? path,
}) {
  return {
    'root': 0,
    'path': path ?? 'TV/Show/S${season.toString().padLeft(2, '0')}E${episode.toString().padLeft(2, '0')}.mkv',
    'seasonNumber': season,
    'episodeNumber': episode,
    'kind': 'tv',
    'category': 'tv',
  };
}

Map<String, dynamic> _progress({
  required Map<String, dynamic> ep,
  double positionSec = 120,
  double durationSec = 3600,
  bool completed = false,
  String? updatedAt,
}) {
  return {
    'root': ep['root'],
    'path': ep['path'],
    'positionSec': positionSec,
    'durationSec': durationSec,
    'completed': completed,
    if (updatedAt != null) 'updatedAt': updatedAt,
  };
}

void main() {
  test('pickEpisodeForSeasonQuickPlay prefers highest in-progress episode', () {
    final eps = [_ep(season: 1, episode: 1), _ep(season: 1, episode: 3), _ep(season: 1, episode: 7)];
    final index = PlaybackProgressIndex.fromEntries([
      _progress(ep: eps[0], positionSec: 600),
      _progress(ep: eps[1], positionSec: 300),
    ]);
    final pick = pickEpisodeForSeasonQuickPlay(eps, index);
    expect(pick, isNotNull);
    expect(pick!.episode['episodeNumber'], 3);
    expect(pick.resumePositionSec, 300);
  });

  test('pickEpisodeForSeasonQuickPlay picks highest unplayed when none in progress', () {
    final eps = [
      _ep(season: 1, episode: 1),
      _ep(season: 1, episode: 2),
      _ep(season: 1, episode: 3),
      _ep(season: 1, episode: 4),
      _ep(season: 1, episode: 5),
    ];
    final index = PlaybackProgressIndex.fromEntries([
      for (var i = 0; i < 4; i++)
        _progress(
          ep: eps[i],
          completed: true,
          positionSec: 3500,
          durationSec: 3600,
        ),
    ]);
    final pick = pickEpisodeForSeasonQuickPlay(eps, index);
    expect(pick, isNotNull);
    expect(pick!.episode['episodeNumber'], 5);
    expect(pick.resumePositionSec, isNull);
  });

  test('pickEpisodeForSeasonQuickPlay falls back to first when all completed', () {
    final eps = [_ep(season: 1, episode: 1), _ep(season: 1, episode: 2)];
    final index = PlaybackProgressIndex.fromEntries([
      _progress(ep: eps[0], completed: true, positionSec: 3500, durationSec: 3600),
      _progress(ep: eps[1], completed: true, positionSec: 3500, durationSec: 3600),
    ]);
    final pick = pickEpisodeForSeasonQuickPlay(eps, index);
    expect(pick, isNotNull);
    expect(pick!.episode['episodeNumber'], 1);
    expect(pick.resumePositionSec, isNull);
  });

  test('pickEpisodeForSeasonQuickPlay with no progress picks first episode', () {
    final eps = [_ep(season: 1, episode: 1), _ep(season: 1, episode: 2)];
    final index = PlaybackProgressIndex.fromEntries(const []);
    final pick = pickEpisodeForSeasonQuickPlay(eps, index);
    expect(pick, isNotNull);
    expect(pick!.episode['episodeNumber'], 2);
  });

  test('pickSeasonKeyForShowQuickPlay uses most recently updated progress', () {
    final s1e10 = _ep(season: 1, episode: 10);
    final s2e5 = _ep(season: 2, episode: 5);
    final index = PlaybackProgressIndex.fromEntries([
      _progress(ep: s1e10, positionSec: 100, updatedAt: '2026-01-01T00:00:00Z'),
      _progress(ep: s2e5, positionSec: 200, updatedAt: '2026-02-01T00:00:00Z'),
    ]);
    expect(pickSeasonKeyForShowQuickPlay([s1e10, s2e5], index), 2);
  });

  test('pickSeasonKeyForShowQuickPlay defaults to lowest season', () {
    final eps = [_ep(season: 2, episode: 1), _ep(season: 5, episode: 1)];
    final index = PlaybackProgressIndex.fromEntries(const []);
    expect(pickSeasonKeyForShowQuickPlay(eps, index), 2);
  });

  test('pickEpisodeForShowQuickPlay combines season pick and episode pick', () {
    final s1e1 = _ep(season: 1, episode: 1);
    final s2e3 = _ep(season: 2, episode: 3);
    final s2e7 = _ep(season: 2, episode: 7);
    final index = PlaybackProgressIndex.fromEntries([
      _progress(ep: s2e3, positionSec: 90, updatedAt: '2026-03-01T00:00:00Z'),
    ]);
    final pick = pickEpisodeForShowQuickPlay([s1e1, s2e3, s2e7], index);
    expect(pick, isNotNull);
    expect(pick!.episode['seasonNumber'], 2);
    expect(pick.episode['episodeNumber'], 3);
    expect(pick.resumePositionSec, 90);
  });

  test('resumePositionSecForEpisodeQuickPlay only when in progress', () {
    final ep = _ep(season: 1, episode: 1);
    final inProgress = PlaybackProgressIndex.fromEntries([
      _progress(ep: ep, positionSec: 42),
    ]);
    expect(resumePositionSecForEpisodeQuickPlay(inProgress, ep), 42);

    final completed = PlaybackProgressIndex.fromEntries([
      _progress(ep: ep, completed: true, positionSec: 3500, durationSec: 3600),
    ]);
    expect(resumePositionSecForEpisodeQuickPlay(completed, ep), isNull);
  });
}
