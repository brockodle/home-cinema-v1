import 'package:flutter/material.dart';

import '../api/homecinema_client.dart';
import '../catalog/catalog_poster_uri.dart';
import '../catalog/playback_watch_status.dart';
import '../catalog/tv_season_episode_from_path.dart';
import '../navigation/library_route.dart';
import '../screens/catalog_detail_screen.dart';
import 'open_inapp_playback.dart';
import 'playback_transport.dart';
import 'playback_tv_nav.dart';

/// Result of picking an episode for quick-play within one season.
typedef TvQuickPlayPick = ({
  Map<String, dynamic> episode,
  double? resumePositionSec,
});

int _coerceRoot(dynamic v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse('$v') ?? 0;
}

bool _entryCompleted(Map<String, dynamic> e) {
  if (e['completed'] == true) return true;
  final pos = (e['positionSec'] as num?)?.toDouble() ?? 0;
  final dur = (e['durationSec'] as num?)?.toDouble() ?? 0;
  if (dur > 10 && pos / dur > 0.92) return true;
  return false;
}

bool _entryInProgress(Map<String, dynamic> e) {
  if (_entryCompleted(e)) return false;
  final pos = (e['positionSec'] as num?)?.toDouble() ?? 0;
  return pos >= 5;
}

bool _isNewer(Map<String, dynamic> a, Map<String, dynamic> b) {
  final ta = '${a['updatedAt'] ?? ''}';
  final tb = '${b['updatedAt'] ?? ''}';
  return ta.compareTo(tb) > 0;
}

int _episodeSortKey(Map<String, dynamic> ep) =>
    tvEpisodeNumberFromItem(ep) ?? 9999;

List<Map<String, dynamic>> _sortedSeasonEpisodes(
  List<Map<String, dynamic>> seasonEpisodes,
) {
  final sorted = List<Map<String, dynamic>>.from(seasonEpisodes);
  sorted.sort((a, b) {
    final ea = _episodeSortKey(a);
    final eb = _episodeSortKey(b);
    if (ea != eb) return ea.compareTo(eb);
    final ta = '${a['title'] ?? a['fileName'] ?? ''}'.trim().toLowerCase();
    final tb = '${b['title'] ?? b['fileName'] ?? ''}'.trim().toLowerCase();
    return ta.compareTo(tb);
  });
  return sorted;
}

Map<String, dynamic>? _progressEntry(
  PlaybackProgressIndex watchIndex,
  Map<String, dynamic> episode,
) {
  return watchIndex.entryFor(
    root: playbackProgressRoot(episode['root']),
    path: '${episode['path'] ?? ''}',
  );
}

bool _episodeUnplayed(
  PlaybackProgressIndex watchIndex,
  Map<String, dynamic> episode,
) {
  final e = _progressEntry(watchIndex, episode);
  if (e == null) return true;
  return !_entryCompleted(e) && !_entryInProgress(e);
}

/// Resume position for one episode when it is in-progress.
double? resumePositionSecForEpisodeQuickPlay(
  PlaybackProgressIndex watchIndex,
  Map<String, dynamic> episode,
) {
  final e = _progressEntry(watchIndex, episode);
  if (e == null || !_entryInProgress(e)) return null;
  return (e['positionSec'] as num?)?.toDouble();
}

/// Priority: highest in-progress episode, else highest unplayed, else first.
TvQuickPlayPick? pickEpisodeForSeasonQuickPlay(
  List<Map<String, dynamic>> seasonEpisodes,
  PlaybackProgressIndex watchIndex,
) {
  if (seasonEpisodes.isEmpty) return null;
  final sorted = _sortedSeasonEpisodes(seasonEpisodes);

  Map<String, dynamic>? bestInProgress;
  var bestInProgressEp = -1;
  for (final ep in sorted) {
    final e = _progressEntry(watchIndex, ep);
    if (e == null || !_entryInProgress(e)) continue;
    final en = _episodeSortKey(ep);
    if (en > bestInProgressEp) {
      bestInProgressEp = en;
      bestInProgress = ep;
    }
  }
  if (bestInProgress != null) {
    final entry = _progressEntry(watchIndex, bestInProgress)!;
    return (
      episode: bestInProgress,
      resumePositionSec: (entry['positionSec'] as num?)?.toDouble(),
    );
  }

  Map<String, dynamic>? bestUnplayed;
  var bestUnplayedEp = -1;
  for (final ep in sorted) {
    if (!_episodeUnplayed(watchIndex, ep)) continue;
    final en = _episodeSortKey(ep);
    if (en > bestUnplayedEp) {
      bestUnplayedEp = en;
      bestUnplayed = ep;
    }
  }
  if (bestUnplayed != null) {
    return (episode: bestUnplayed, resumePositionSec: null);
  }

  return (episode: sorted.first, resumePositionSec: null);
}

/// Season with the most recently updated progress row, else lowest season key.
int? pickSeasonKeyForShowQuickPlay(
  List<Map<String, dynamic>> allEpisodes,
  PlaybackProgressIndex watchIndex,
) {
  if (allEpisodes.isEmpty) return null;

  Map<String, dynamic>? latestProgress;
  int? latestSeason;
  for (final ep in allEpisodes) {
    final e = _progressEntry(watchIndex, ep);
    if (e == null) continue;
    final sk = tvSeasonSortKeyFromItem(ep);
    if (latestProgress == null || _isNewer(e, latestProgress)) {
      latestProgress = e;
      latestSeason = sk;
    }
  }
  if (latestSeason != null) return latestSeason;

  final keys = allEpisodes.map(tvSeasonSortKeyFromItem).toSet().toList()
    ..sort();
  return keys.isEmpty ? null : keys.first;
}

/// Most recently played season, then [pickEpisodeForSeasonQuickPlay].
TvQuickPlayPick? pickEpisodeForShowQuickPlay(
  List<Map<String, dynamic>> allEpisodes,
  PlaybackProgressIndex watchIndex,
) {
  final seasonKey = pickSeasonKeyForShowQuickPlay(allEpisodes, watchIndex);
  if (seasonKey == null) return null;
  final seasonEps = allEpisodes
      .where((ep) => tvSeasonSortKeyFromItem(ep) == seasonKey)
      .toList();
  return pickEpisodeForSeasonQuickPlay(seasonEps, watchIndex);
}

/// Opens direct SFTP playback for [episode], loading prefs from disk when unset.
Future<void> openTvEpisodeQuickPlay(
  BuildContext context, {
  required HomeCinemaClient client,
  required Map<String, dynamic> episode,
  double? resumePositionSec,
  VoidCallback? onPlayerClosed,
}) async {
  final path = '${episode['path'] ?? ''}'.trim();
  if (path.isEmpty) return;
  final root = _coerceRoot(episode['root']);
  if (!context.mounted) return;
  await openHomeCinemaPlayback(
    context,
    client: client,
    root: root,
    relativePath: path,
    catalogSnapshot: episode,
    playbackTransportHint: PlaybackTransportHint.direct,
    resumePositionSec: resumePositionSec,
    onPlayerClosed: onPlayerClosed,
    onOpenTvShowHub: (ctx, meta, {initialSeasonSortKey}) =>
        openTvShowHubForMeta(
          ctx,
          client,
          meta,
          initialSeasonSortKey: initialSeasonSortKey,
        ),
    onOpenTvEpisodeDetail: (ctx, meta) async {
      if (!ctx.mounted) return;
      await Navigator.of(ctx).push<void>(
        homeCinemaLibraryGateRoute<void>(
          prepare: (c) => precacheCatalogPosterForItem(
            c,
            client: client,
            item: Map<String, dynamic>.from(meta),
          ),
          destinationBuilder: (c) => CatalogDetailScreen(
            client: client,
            item: Map<String, dynamic>.from(meta),
          ),
        ),
      );
    },
  );
}
