import 'package:flutter/material.dart';

import '../api/homecinema_client.dart';
import '../catalog/catalog_poster_uri.dart';
import '../navigation/library_route.dart';
import '../screens/tv_browse_screen.dart';
import '../storage/catalog_local_store.dart';

int _coerceRoot(dynamic v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse('$v') ?? 0;
}

/// Opens [TvShowHubScreen] for the show in [meta], optionally selecting a season tab.
Future<void> openTvShowHubForMeta(
  BuildContext context,
  HomeCinemaClient client,
  Map<String, dynamic> meta, {
  int? initialSeasonSortKey,
  List<Map<String, dynamic>>? initialWatchEntries,
}) async {
  final root = _coerceRoot(meta['root']);
  final showTitle =
      '${meta['tvShowTitle'] ?? meta['title'] ?? ''}'.trim();
  if (showTitle.isEmpty) return;
  try {
    var watchSeed = initialWatchEntries;
    if (watchSeed == null || watchSeed.isEmpty) {
      watchSeed = await client
          .libraryPlaybackProgressList()
          .catchError((_) => <Map<String, dynamic>>[]);
    }
    final tidRaw = meta['tmdbId'];
    final tidInt = tidRaw is num
        ? tidRaw.toInt()
        : int.tryParse('$tidRaw'.trim());
    final scoped = await client.libraryTvShowEpisodes(
      tmdbTvId: tidInt,
      showTitle: showTitle,
      root: root > 0 ? root : null,
    );
    final rawItems = scoped['items'];
    final eps = <Map<String, dynamic>>[];
    if (rawItems is List) {
      for (final it in rawItems) {
        if (it is! Map) continue;
        final row = Map<String, dynamic>.from(it);
        if (_coerceRoot(row['root']) != root && root > 0) continue;
        eps.add(row);
      }
    }
    if (!context.mounted) return;
    if (eps.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No catalog rows for “$showTitle”.')),
      );
      return;
    }
    int? tmdbTvId;
    for (final e in eps) {
      final id = e['tmdbId'];
      if (id is num && id.toInt() > 0) {
        tmdbTvId = id.toInt();
        break;
      }
    }
    if (!context.mounted) return;
    await Navigator.of(context).push<void>(
      homeCinemaLibraryGateRoute<void>(
        prepare: (ctx) {
          Map<String, dynamic>? posterEp;
          for (final e in eps) {
            if (resolveCatalogPosterUri(client, e) != null) {
              posterEp = e;
              break;
            }
          }
          posterEp ??= eps.isNotEmpty ? eps.first : null;
          if (posterEp == null) return Future<void>.value();
          return precacheCatalogPosterForItem(
            ctx,
            client: client,
            item: posterEp,
          );
        },
        destinationBuilder: (c) => TvShowHubScreen(
          client: client,
          showTitle: showTitle,
          episodes: eps,
          libraryRoot: root != 0 ? root : null,
          tmdbTvId: tmdbTvId,
          initialSeasonSortKey: initialSeasonSortKey,
          initialWatchEntries: watchSeed,
        ),
      ),
    );
  } catch (e) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Could not open show: $e')),
    );
  }
}
