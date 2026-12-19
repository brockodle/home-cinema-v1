import 'metadata_rematch_dialog.dart' show normalizeCatalogRelPath;
import 'tv_show_folder_title.dart';

List<String> _pathSegments(String rel) {
  return rel
      .replaceAll(r'\', '/')
      .split('/')
      .where((s) => s.trim().isNotEmpty)
      .toList();
}

int? _romanToInt(String s) {
  const map = {
    'i': 1,
    'ii': 2,
    'iii': 3,
    'iv': 4,
    'v': 5,
    'vi': 6,
    'vii': 7,
    'viii': 8,
    'ix': 9,
    'x': 10,
    'xi': 11,
    'xii': 12,
  };
  return map[s.trim().toLowerCase()];
}

/// Mirrors server [parseSeasonFolderName].
int? parseSeasonFolderName(String name) {
  final t = name.trim();
  final m1 = RegExp(r'^season\s*(\d+)', caseSensitive: false).firstMatch(t);
  if (m1 != null) return int.tryParse(m1.group(1)!);
  final m2 = RegExp(r'^s(\d{1,2})$', caseSensitive: false).firstMatch(t);
  if (m2 != null) return int.tryParse(m2.group(1)!);
  final m2prefix =
      RegExp(r'^s(\d{1,2})(?=[\s._-]|$)', caseSensitive: false).firstMatch(t);
  if (m2prefix != null) return int.tryParse(m2prefix.group(1)!);
  if (RegExp(r'^specials?$', caseSensitive: false).hasMatch(t)) return 0;
  if (RegExp(r'^extras?$', caseSensitive: false).hasMatch(t)) return 0;

  final seriesNum = RegExp(
    r'^(?:series|série)\s*(\d{1,2})\b',
    caseSensitive: false,
  ).firstMatch(t);
  if (seriesNum != null) return int.tryParse(seriesNum.group(1)!);

  final seriesRoman = RegExp(
    r'^(?:series|série)\s*([ivx]{1,4})\b',
    caseSensitive: false,
  ).firstMatch(t);
  if (seriesRoman != null) {
    return _romanToInt(seriesRoman.group(1)!);
  }

  final bookNum =
      RegExp(r'^book\s*(\d{1,2})\b', caseSensitive: false).firstMatch(t);
  if (bookNum != null) return int.tryParse(bookNum.group(1)!);

  final bookRoman =
      RegExp(r'^book\s*([ivx]{1,4})\b', caseSensitive: false).firstMatch(t);
  if (bookRoman != null) {
    return _romanToInt(bookRoman.group(1)!);
  }

  return null;
}

bool _isSeasonLikeFolder(String name) {
  final t = name.trim();
  return parseSeasonFolderName(name) != null ||
      RegExp(r'^season\s*\d+', caseSensitive: false).hasMatch(t) ||
      RegExp(r'^s\d{1,2}$', caseSensitive: false).hasMatch(t) ||
      RegExp(
        r'^(?:series|série)\s*(\d{1,2}|[ivx]{1,4})\b',
        caseSensitive: false,
      ).hasMatch(t) ||
      RegExp(
        r'^book\s*(\d{1,2}|[ivx]{1,4})\b',
        caseSensitive: false,
      ).hasMatch(t);
}

/// Season index from folder layout (mirrors server parseStandardTvShowLayout walk).
int? seasonNumberFromTvLayout(String rel) {
  final segs = _pathSegments(rel);
  if (segs.length < 2) return null;

  final tvIdx = segs.indexWhere((s) {
    final n = s.trim().toLowerCase();
    return n == 'tv shows' || n == 'tv-shows';
  });
  final tail = tvIdx >= 0 ? segs.sublist(tvIdx + 1) : segs;
  if (tail.length < 2) return null;

  if (tvIdx >= 0 && tail.length >= 3) {
    for (var i = tail.length - 2; i >= 1; i--) {
      final seg = tail[i];
      if (_isSeasonLikeFolder(seg)) {
        return parseSeasonFolderName(seg);
      }
    }
  }

  if (tail.length >= 3) {
    final seasonFolder = tail[tail.length - 2];
    if (_isSeasonLikeFolder(seasonFolder)) {
      return parseSeasonFolderName(seasonFolder);
    }
  }

  return null;
}

/// Parse `S02E10` (or `s2e10`) from a library relative path.
(int?, int?) seasonEpisodeFromTvPath(String rel) {
  final norm = rel.replaceAll(r'\', '/');
  final m = RegExp(r'[Ss](\d{1,2})[Ee](\d{1,4})\b').firstMatch(norm);
  if (m == null) return (null, null);
  return (int.tryParse(m.group(1)!), int.tryParse(m.group(2)!));
}

int? seasonNumberFromTvPath(String rel) {
  final norm = rel.replaceAll(r'\', '/');
  final fromLayout = seasonNumberFromTvLayout(norm);
  final fromCode = seasonEpisodeFromTvPath(norm).$1;
  // Plex folder season wins over mislabeled SxxExx (e.g. Season 2/S01E01.mkv).
  if (fromLayout != null) return fromLayout;
  if (fromCode != null) return fromCode;
  final m = RegExp(r'season\s*(\d+)', caseSensitive: false).firstMatch(norm);
  if (m != null) return int.tryParse(m.group(1)!);
  return null;
}

int? episodeNumberFromTvPath(String rel) {
  final fromCode = seasonEpisodeFromTvPath(rel).$2;
  if (fromCode != null) return fromCode;
  final norm = rel.replaceAll(r'\', '/');
  final m = RegExp(r'episode\s*(\d+)', caseSensitive: false).firstMatch(norm);
  if (m != null) return int.tryParse(m.group(1)!);
  return null;
}

/// Season grouping key: path wins when it disagrees with stale catalog metadata.
int tvSeasonSortKeyFromItem(Map<String, dynamic> item) {
  final fromPath = seasonNumberFromTvPath('${item['path'] ?? ''}');
  final s = item['seasonNumber'] ?? item['season'];
  if (fromPath != null && s is num && s.toInt() != fromPath) {
    return fromPath;
  }
  if (s is int) return s;
  if (s is num) return s.toInt();
  if (fromPath != null) return fromPath;
  return -1;
}

int? _episodeNumberFromCatalogFields(Map<String, dynamic> item) {
  final e = item['episodeNumber'] ?? item['episode'];
  if (e is int) return e;
  if (e is num) return e.toInt();
  return int.tryParse('$e'.trim());
}

/// Episode index for display/sort: path wins when it disagrees with stale catalog metadata.
int? tvEpisodeNumberFromItem(Map<String, dynamic> item) {
  final fromPath = episodeNumberFromTvPath('${item['path'] ?? ''}');
  final fromCatalog = _episodeNumberFromCatalogFields(item);
  if (fromPath != null &&
      fromCatalog != null &&
      fromCatalog != fromPath) {
    return fromPath;
  }
  if (fromCatalog != null) return fromCatalog;
  return fromPath;
}

/// Fix stale TV rows where metadata season/episode disagree with folder layout.
Map<String, dynamic> repairTvCatalogItem(Map<String, dynamic> item) {
  final path = item['path'];
  if (path is! String || path.trim().isEmpty) return item;
  // Slim browse stubs omit `category` — still repair when path looks like TV.
  final cat = '${item['category'] ?? item['kind'] ?? ''}'.toLowerCase();
  final pathLooksTv = seasonNumberFromTvPath(path.trim()) != null ||
      episodeNumberFromTvPath(path.trim()) != null ||
      inferTvShowFolderTitleFromRelPath(path.trim()) != null;
  if (cat != 'tv' && !pathLooksTv) return item;
  final p = path.trim();
  final inferredShow = inferTvShowFolderTitleFromRelPath(p);
  final inferredSeason = seasonNumberFromTvPath(p);
  final inferredEpisode = episodeNumberFromTvPath(p);
  var changed = false;
  final next = Map<String, dynamic>.from(item);
  if (inferredShow != null && inferredShow.trim().isNotEmpty) {
    final cur = '${item['tvShowTitle'] ?? ''}'.trim();
    if (cur.isEmpty || cur.toLowerCase() != inferredShow.toLowerCase()) {
      next['tvShowTitle'] = inferredShow.trim();
      changed = true;
    }
  }
  if (inferredSeason != null) {
    final curSn = item['seasonNumber'];
    if (curSn is! num || curSn.toInt() != inferredSeason) {
      next['seasonNumber'] = inferredSeason;
      changed = true;
    }
  }
  if (inferredEpisode != null) {
    final curEn = item['episodeNumber'];
    if (curEn is! num || curEn.toInt() != inferredEpisode) {
      next['episodeNumber'] = inferredEpisode;
      changed = true;
    }
  }
  return changed ? next : item;
}

String catalogItemKeyFromRow(Map<String, dynamic> row) {
  final root = row['root'];
  final r = root is int ? root : (root is num ? root.toInt() : 0);
  final p = normalizeCatalogRelPath('${row['path'] ?? ''}');
  return '$r:$p';
}

int _tvRowRichnessScore(Map<String, dynamic> row) {
  var s = 0;
  if ('${row['posterUrl'] ?? ''}'.trim().isNotEmpty) s += 4;
  if ('${row['posterLocalKey'] ?? ''}'.trim().isNotEmpty) s += 3;
  if ('${row['overview'] ?? ''}'.trim().isNotEmpty) s += 2;
  if (row['unmatched'] != true) s += 1;
  final sp = row['seasonPosters'];
  if (sp is List && sp.isNotEmpty) s += 2;
  return s;
}

/// One row per root+path — duplicate catalog rows must not inflate hub counts.
List<Map<String, dynamic>> dedupeTvHubEpisodes(
  List<Map<String, dynamic>> eps,
) {
  final byKey = <String, Map<String, dynamic>>{};
  for (final raw in eps) {
    final e = Map<String, dynamic>.from(raw);
    final k = catalogItemKeyFromRow(e);
    if (k.endsWith(':')) continue;
    final prev = byKey[k];
    if (prev == null || _tvRowRichnessScore(e) > _tvRowRichnessScore(prev)) {
      byKey[k] = e;
    }
  }
  return byKey.values.toList();
}

/// Repair embedded hub episodes and refresh the grid subtitle episode/season counts.
Map<String, dynamic> repairTvBrowseHubRow(Map<String, dynamic> row) {
  final raw = row['_tvHubEpisodes'];
  if (raw is! List) return row;
  final next = Map<String, dynamic>.from(row);
  final eps = <Map<String, dynamic>>[];
  for (final e in raw) {
    if (e is Map<String, dynamic>) {
      eps.add(repairTvCatalogItem(e));
    } else if (e is Map) {
      eps.add(repairTvCatalogItem(Map<String, dynamic>.from(e)));
    }
  }
  final unique = dedupeTvHubEpisodes(eps);
  unique.sort((a, b) {
    final sa = tvSeasonSortKeyFromItem(a);
    final sb = tvSeasonSortKeyFromItem(b);
    if (sa != sb) return sa.compareTo(sb);
    final ea = tvEpisodeNumberFromItem(a) ?? 9999;
    final eb = tvEpisodeNumberFromItem(b) ?? 9999;
    if (ea != eb) return ea.compareTo(eb);
    final ta = '${a['title'] ?? a['fileName'] ?? ''}'.trim().toLowerCase();
    final tb = '${b['title'] ?? b['fileName'] ?? ''}'.trim().toLowerCase();
    return ta.compareTo(tb);
  });
  final seasonKeys = unique.map(tvSeasonSortKeyFromItem).toSet();
  final epWord = unique.length == 1 ? 'episode' : 'episodes';
  final seaWord = seasonKeys.length == 1 ? 'season' : 'seasons';
  next['_tvHubEpisodes'] = unique;
  next['gridSubtitle'] =
      '${unique.length} $epWord · ${seasonKeys.length} $seaWord';

  final hasHubPoster =
      '${next['posterUrl'] ?? ''}'.trim().isNotEmpty ||
      '${next['posterLocalKey'] ?? ''}'.trim().isNotEmpty;
  if (!hasHubPoster) {
    unique.sort((a, b) => _tvRowRichnessScore(b).compareTo(_tvRowRichnessScore(a)));
    for (final e in unique) {
      final u = '${e['posterUrl'] ?? ''}'.trim();
      if (u.startsWith('http://') || u.startsWith('https://')) {
        next['posterUrl'] = u;
        final pk = '${e['posterLocalKey'] ?? ''}'.trim();
        if (pk.isNotEmpty) next['posterLocalKey'] = pk;
        break;
      }
    }
    if ('${next['posterUrl'] ?? ''}'.trim().isEmpty &&
        '${next['posterLocalKey'] ?? ''}'.trim().isEmpty) {
      for (final e in unique) {
        final pk = '${e['posterLocalKey'] ?? ''}'.trim();
        if (pk.isNotEmpty) {
          next['posterLocalKey'] = pk;
          break;
        }
      }
    }
    if ('${next['posterUrl'] ?? ''}'.trim().isEmpty &&
        '${next['posterLocalKey'] ?? ''}'.trim().isEmpty) {
      outer:
      for (final e in unique) {
        final sp = e['seasonPosters'];
        if (sp is! List) continue;
        for (final row in sp) {
          if (row is! Map) continue;
          final m = Map<String, dynamic>.from(row);
          final pk = '${m['posterLocalKey'] ?? ''}'.trim();
          if (pk.isNotEmpty) {
            next['posterLocalKey'] = pk;
            break outer;
          }
          final su = '${m['posterUrl'] ?? ''}'.trim();
          if (su.startsWith('http://') || su.startsWith('https://')) {
            next['posterUrl'] = su;
            break outer;
          }
        }
      }
    }
  }
  return next;
}
