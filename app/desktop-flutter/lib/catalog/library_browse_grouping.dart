import 'metadata_rematch_dialog.dart';
import 'library_sort_title.dart';
import 'tv_season_episode_from_path.dart';
import 'tv_show_folder_title.dart';

int _compareCatalogVariantRichness(
  Map<String, dynamic> a,
  Map<String, dynamic> b,
) {
  double vote(Map<String, dynamic> m) {
    final v = m['voteAverage'];
    return v is num ? v.toDouble() : 0;
  }

  final dv = vote(b).compareTo(vote(a));
  if (dv != 0) return dv;
  final oa = '${a['overview'] ?? ''}'.length;
  final ob = '${b['overview'] ?? ''}'.length;
  if (oa != ob) return ob.compareTo(oa);
  final pea = a['episodeOverview'];
  final peb = b['episodeOverview'];
  final ea = pea is String ? pea.length : 0;
  final eb = peb is String ? peb.length : 0;
  if (ea != eb) return eb.compareTo(ea);
  return '${a['path'] ?? ''}'.compareTo('${b['path'] ?? ''}');
}

List<Map<String, dynamic>> variantsRankedRichestFirst(
  List<Map<String, dynamic>> variants,
) {
  final r = List<Map<String, dynamic>>.from(variants);
  r.sort(_compareCatalogVariantRichness);
  return r;
}

int coerceCatalogRootId(dynamic root) {
  if (root is int) return root;
  if (root is num) return root.toInt();
  return 0;
}

bool isImvdbMusicVideoRow(Map<String, dynamic> e) {
  if (e['pinnedMusicVideo'] == true) return true;
  final src = '${e['source'] ?? ''}'.toLowerCase();
  final k = '${e['kind'] ?? ''}'.toLowerCase();
  return src == 'imvdb' || k == 'music_video';
}

List<Map<String, dynamic>> catalogItemsByCategory(
  List<Map<String, dynamic>> items,
  String cat,
) {
  final list = items.where((e) {
    final c = '${e['category']}'.toLowerCase();
    if (cat == 'movie') {
      if (isImvdbMusicVideoRow(e)) return false;
      return c == 'movie';
    }
    if (cat == 'music_video') {
      return c == 'music_video' || isImvdbMusicVideoRow(e);
    }
    return c == cat;
  }).toList();
  list.sort(compareCatalogItemsByListingTitle);
  return list;
}

String movieGroupKey(
  Map<String, dynamic> item, {
  Set<String> versionSplitNormPaths = const {},
}) {
  final mp = item['multipart'];
  if (mp is Map) {
    final gid = mp['groupId'];
    if (gid is String && gid.trim().isNotEmpty) {
      return 'multipart:${gid.trim()}';
    }
  }
  final r = coerceCatalogRootId(item['root']);
  if (item['pinnedMusicVideo'] == true) {
    return 'r$r:path:${normalizeCatalogRelPath('${item['path'] ?? ''}')}';
  }
  final kind = '${item['kind'] ?? ''}'.toLowerCase();
  if (kind == 'music' || kind == 'music_video') {
    return 'r$r:path:${item['path'] ?? ''}';
  }
  final norm = normalizeCatalogRelPath('${item['path'] ?? ''}');
  if (norm.isNotEmpty && versionSplitNormPaths.contains(norm)) {
    return 'r$r:m:split:$norm';
  }
  final tid = item['tmdbId'];
  if (tid is num && tid > 0) {
    return 'r$r:m:tmdb:${tid.toInt()}';
  }
  var title =
      '${item['title'] ?? item['fileName'] ?? '?'}'.trim().toLowerCase();
  title = title.replaceAll(RegExp(r'\s+'), ' ');
  final y = item['year'];
  if (y is num && y >= 1870 && y <= 2100) {
    return 'r$r:m:title:$title:y${y.toInt()}';
  }
  return 'r$r:m:title:$title';
}

List<Map<String, dynamic>> movieVariantsOf(Map<String, dynamic> item) {
  final v = item['_movieVariants'];
  if (v is List && v.isNotEmpty) {
    final out = <Map<String, dynamic>>[];
    for (final e in v) {
      if (e is Map<String, dynamic>) {
        out.add(e);
      } else if (e is Map) {
        out.add(Map<String, dynamic>.from(e));
      }
    }
    if (out.isNotEmpty) return out;
  }
  return [Map<String, dynamic>.from(item)];
}

Map<String, dynamic> buildMergedMovieGridRow(
  List<Map<String, dynamic>> variants,
) {
  final primary = variants.first;
  final ranked = variantsRankedRichestFirst(variants);
  String? posterUrl;
  String? posterLocalKey;
  for (final e in ranked) {
    final u = e['posterUrl'];
    if (u is String &&
        (u.startsWith('http://') || u.startsWith('https://'))) {
      posterUrl = u.trim();
      final pk = e['posterLocalKey'];
      posterLocalKey =
          pk is String && pk.trim().isNotEmpty ? pk.trim() : null;
      break;
    }
  }
  if (posterUrl == null) {
    for (final e in ranked) {
      final pk = e['posterLocalKey'];
      if (pk is String && pk.trim().isNotEmpty) {
        posterLocalKey = pk.trim();
        break;
      }
    }
  }
  final title =
      '${ranked.first['title'] ?? ranked.first['fileName'] ?? '?'}';
  final n = variants.length;
  int? collId;
  String? collName;
  for (final e in ranked) {
    final c = e['tmdbCollectionId'];
    if (c is num && c > 0) {
      collId = c.toInt();
      final nm = e['tmdbCollectionName'];
      if (nm is String && nm.trim().isNotEmpty) {
        collName = nm.trim();
      }
      break;
    }
  }

  int? maxInt(String key) {
    int? best;
    for (final e in variants) {
      final x = e[key];
      if (x is num) {
        final ni = x.toInt();
        if (ni > 0 && (best == null || ni > best)) best = ni;
      }
    }
    return best;
  }

  String? firstStr(String key) {
    for (final e in ranked) {
      final x = e[key];
      if (x is String && x.trim().isNotEmpty) return x.trim();
    }
    return null;
  }

  int? firstInt(String key) {
    for (final e in ranked) {
      final x = e[key];
      if (x is num) return x.toInt();
    }
    return null;
  }

  double? firstDouble(String key) {
    for (final e in ranked) {
      final x = e[key];
      if (x is num) return x.toDouble();
    }
    return null;
  }

  List<dynamic>? firstNonEmptyList(String key) {
    for (final e in ranked) {
      final x = e[key];
      if (x is List && x.isNotEmpty) return List<dynamic>.from(x);
    }
    return null;
  }

  final overview = firstStr('overview');
  final backdropUrl = firstStr('backdropUrl');
  String? backdropLocalKey;
  for (final e in ranked) {
    final x = e['backdropLocalKey'];
    if (x is String && x.trim().isNotEmpty) {
      backdropLocalKey = x.trim();
      break;
    }
  }
  final year = firstInt('year');
  final releaseDate = firstStr('releaseDate');
  var kind = firstStr('kind');
  final durationSec = firstDouble('durationSec');
  var unmatched = false;
  for (final e in variants) {
    if (e['unmatched'] == true) {
      unmatched = true;
      break;
    }
  }
  final runtime = firstInt('runtime');
  final voteAverage = firstDouble('voteAverage');
  final voteCount = firstInt('voteCount');
  final contentRating = firstStr('contentRating');
  final tagline = firstStr('tagline');
  final genre = firstStr('genre');
  final genreNames = firstNonEmptyList('genreNames');
  final topCast = firstNonEmptyList('topCast');
  final source = firstStr('source');

  var mergedCategory = 'movie';
  var mergedPinned = false;
  for (final e in variants) {
    if (e['pinnedMusicVideo'] == true) mergedPinned = true;
    final c = '${e['category'] ?? ''}'.toLowerCase();
    final k = '${e['kind'] ?? ''}'.toLowerCase();
    if (c == 'music_video' || k == 'music_video' || e['pinnedMusicVideo'] == true) {
      mergedCategory = 'music_video';
      break;
    }
  }
  if (mergedCategory == 'music_video') {
    kind = 'music_video';
  }

  String gridSubtitle;
  final mp = primary['multipart'];
  if (mp is Map && mp['partCount'] is num) {
    final pc = (mp['partCount'] as num).toInt();
    gridSubtitle = pc > 1 ? '$pc parts' : '1 part';
  } else if (primary['crossRootReplica'] == true) {
    final nPeers = primary['replicaPeerCount'];
    gridSubtitle = nPeers is num && nPeers.toInt() > 1
        ? 'Replica on ${nPeers.toInt()} libraries'
        : 'Replica';
  } else {
    gridSubtitle = '$n versions';
  }
  final mergedRow = {
    'title': title,
    if (posterUrl != null) 'posterUrl': posterUrl,
    if (posterLocalKey != null) 'posterLocalKey': posterLocalKey,
    '_movieVariants': variants,
    'root': primary['root'],
    'path': primary['path'],
    'fileName': primary['fileName'],
    if (maxInt('videoHeight') != null) 'videoHeight': maxInt('videoHeight'),
    if (maxInt('videoWidth') != null) 'videoWidth': maxInt('videoWidth'),
    'category': mergedCategory,
    if (mergedPinned) 'pinnedMusicVideo': true,
    if (collId != null) 'tmdbCollectionId': collId,
    if (collName != null) 'tmdbCollectionName': collName,
    if (overview != null) 'overview': overview,
    if (backdropUrl != null) 'backdropUrl': backdropUrl,
    if (backdropLocalKey != null) 'backdropLocalKey': backdropLocalKey,
    if (year != null) 'year': year,
    if (releaseDate != null) 'releaseDate': releaseDate,
    if (kind != null) 'kind': kind,
    if (durationSec != null) 'durationSec': durationSec,
    'unmatched': unmatched,
    if (runtime != null) 'runtime': runtime,
    if (voteAverage != null) 'voteAverage': voteAverage,
    if (voteCount != null) 'voteCount': voteCount,
    if (contentRating != null) 'contentRating': contentRating,
    if (tagline != null) 'tagline': tagline,
    if (genre != null) 'genre': genre,
    if (genreNames != null) 'genreNames': genreNames,
    if (topCast != null) 'topCast': topCast,
    if (source != null) 'source': source,
  };
  mergedRow['gridSubtitle'] = gridSubtitle;
  return mergedRow;
}

List<Map<String, dynamic>> groupMovieCatalogRows(
  List<Map<String, dynamic>> items, {
  Set<String> versionSplitNormPaths = const {},
}) {
  final buckets = <String, List<Map<String, dynamic>>>{};
  for (final raw in items) {
    buckets
        .putIfAbsent(
          movieGroupKey(raw, versionSplitNormPaths: versionSplitNormPaths),
          () => [],
        )
        .add(raw);
  }
  final out = <Map<String, dynamic>>[];
  for (final group in buckets.values) {
    group.sort(
      (a, b) => '${a['path'] ?? ''}'.compareTo('${b['path'] ?? ''}'),
    );
    if (group.length == 1) {
      out.add(group.single);
    } else {
      final variants =
          group.map((e) => Map<String, dynamic>.from(e)).toList();
      out.add(buildMergedMovieGridRow(variants));
    }
  }
  out.sort(
    (a, b) => compareCatalogItemsByListingTitle(
      movieVariantsOf(a).first,
      movieVariantsOf(b).first,
    ),
  );
  return out;
}

Map<String, dynamic> buildTvHubRow(
  String showName,
  List<Map<String, dynamic>> eps,
) {
  final copy = dedupeTvHubEpisodes(
    eps
        .map((e) => repairTvCatalogItem(Map<String, dynamic>.from(e)))
        .toList(),
  );
  copy.sort((a, b) {
    final sa = tvSeasonSortKeyFromItem(a);
    final sb = tvSeasonSortKeyFromItem(b);
    if (sa != sb) return sa.compareTo(sb);
    final ea = tvEpisodeNumberFromItem(a) ?? 9999;
    final eb = tvEpisodeNumberFromItem(b) ?? 9999;
    if (ea != eb) return ea.compareTo(eb);
    return compareCatalogItemsByListingTitle(a, b);
  });
  final seasonKeys = copy.map(tvSeasonSortKeyFromItem).toSet();
  final epWord = copy.length == 1 ? 'episode' : 'episodes';
  final seaWord = seasonKeys.length == 1 ? 'season' : 'seasons';
  var tvHubRoot = 0;
  final tvPaths = <String>[];
  for (final e in copy) {
    final p = '${e['path'] ?? ''}'.trim();
    if (p.isNotEmpty) tvPaths.add(p);
    if (tvHubRoot == 0) {
      tvHubRoot = coerceCatalogRootId(e['root']);
    }
  }
  final ranked = variantsRankedRichestFirst(copy);
  String? hubPosterUrl;
  String? hubPosterLocalKey;
  for (final e in ranked) {
    final u = '${e['posterUrl'] ?? ''}'.trim();
    if (u.startsWith('http://') || u.startsWith('https://')) {
      hubPosterUrl = u;
      final pk = '${e['posterLocalKey'] ?? ''}'.trim();
      hubPosterLocalKey = pk.isEmpty ? null : pk;
      break;
    }
  }
  if (hubPosterUrl == null) {
    for (final e in ranked) {
      final pk = '${e['posterLocalKey'] ?? ''}'.trim();
      if (pk.isNotEmpty) {
        hubPosterLocalKey = pk;
        break;
      }
    }
  }
  if (hubPosterUrl == null && hubPosterLocalKey == null) {
    for (final e in ranked) {
      final sp = e['seasonPosters'];
      if (sp is! List) continue;
      for (final row in sp) {
        if (row is! Map) continue;
        final m = Map<String, dynamic>.from(row);
        final pk = '${m['posterLocalKey'] ?? ''}'.trim();
        if (pk.isNotEmpty) {
          hubPosterLocalKey = pk;
          break;
        }
        final su = '${m['posterUrl'] ?? ''}'.trim();
        if (su.startsWith('http://') || su.startsWith('https://')) {
          hubPosterUrl = su;
          break;
        }
      }
      if (hubPosterUrl != null || hubPosterLocalKey != null) break;
    }
  }
  final gridSubtitle =
      '${copy.length} $epWord · ${seasonKeys.length} $seaWord';
  int? maxHeight;
  for (final e in copy) {
    final h = e['videoHeight'];
    if (h is num && h > 0) {
      final hi = h.toInt();
      if (maxHeight == null || hi > maxHeight) maxHeight = hi;
    }
  }
  return {
    'title': showName,
    if (hubPosterUrl != null) 'posterUrl': hubPosterUrl,
    if (hubPosterLocalKey != null) 'posterLocalKey': hubPosterLocalKey,
    'gridSubtitle': gridSubtitle,
    if (maxHeight != null) 'videoHeight': maxHeight,
    '_tvHubEpisodes': copy,
    '_tvHubRoot': tvHubRoot,
    '_tvHubPaths': tvPaths,
  };
}

List<Map<String, dynamic>> groupTvShowCatalogRows(
  List<Map<String, dynamic>> items,
) {
  final byShow = <String, List<Map<String, dynamic>>>{};
  for (final r in items) {
    byShow
        .putIfAbsent(tvShowGroupingKeyFromItem(r), () => [])
        .add(r);
  }
  final showNames = byShow.keys.toList()
    ..sort(
      (a, b) => compareCatalogItemsByListingTitle(
        {'title': a},
        {'title': b},
      ),
    );
  return showNames
      .map((name) => buildTvHubRow(name, byShow[name]!))
      .toList();
}
