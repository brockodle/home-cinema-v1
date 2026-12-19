/// Heuristic helpers for “play next TV episode” from catalog-style library paths
/// (`…/Season 1/S01E01.mkv`, etc.).

import '../catalog/tv_season_episode_from_path.dart';

final RegExp _tvEpisodeCode = RegExp(
  r'([Ss])(\d{1,2})([Ee])(\d{1,2})(?=\.[^/]+$)',
);

bool relativePathLooksLikeTvEpisode(String relativePath) {
  final n = relativePath.replaceAll(r'\', '/');
  return _tvEpisodeCode.hasMatch(n);
}

/// Returns the same path with episode number incremented by 1, or null if no match.
String? guessNextEpisodeRelativePath(String relativePath) {
  final norm = relativePath.replaceAll(r'\', '/');
  final m = _tvEpisodeCode.firstMatch(norm);
  if (m == null) return null;
  final epDigits = m.group(4)!.length;
  final nextEp = int.parse(m.group(4)!) + 1;
  if (nextEp > 999) return null;
  final padEp = nextEp.toString().padLeft(epDigits, '0');
  final replacement = '${m.group(1)}${m.group(2)}${m.group(3)}$padEp';
  return norm.replaceRange(m.start, m.end, replacement);
}

/// Resolved next TV episode row for binge / skip-next.
class TvNextEpisodeCandidate {
  const TvNextEpisodeCandidate({
    required this.relativePath,
    required this.root,
    this.displayTitle,
    this.catalogRow,
  });

  final String relativePath;
  final int root;
  final String? displayTitle;
  final Map<String, dynamic>? catalogRow;
}

int _coerceRoot(dynamic v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse('$v') ?? 0;
}

String _normPath(String p) => p.replaceAll(r'\', '/');

bool _sameEpisodeRow(
  Map<String, dynamic> row,
  String currentPath,
  int currentRoot,
) {
  if (_coerceRoot(row['root']) != currentRoot) return false;
  return _normPath('${row['path'] ?? ''}') == _normPath(currentPath);
}

List<Map<String, dynamic>> _showEpisodesFromCatalogItems(
  Iterable<Map<String, dynamic>> items,
  Map<String, dynamic> meta,
  int root,
) {
  final tid = meta['tmdbId'];
  final tidInt = tid is num ? tid.toInt() : int.tryParse('$tid'.trim());
  final showTitle =
      '${meta['tvShowTitle'] ?? meta['title'] ?? ''}'.trim().toLowerCase();
  final out = <Map<String, dynamic>>[];
  for (final raw in items) {
    final row = Map<String, dynamic>.from(raw);
    final cat = '${row['category'] ?? row['kind'] ?? ''}'.toLowerCase();
    if (cat != 'tv') continue;
    if (_coerceRoot(row['root']) != root) continue;
    if (tidInt != null && tidInt > 0) {
      final rowTid = row['tmdbId'];
      final rowTidInt =
          rowTid is num ? rowTid.toInt() : int.tryParse('$rowTid'.trim());
      if (rowTidInt == tidInt) {
        out.add(row);
        continue;
      }
    }
    if (showTitle.isNotEmpty) {
      final rowShow =
          '${row['tvShowTitle'] ?? row['title'] ?? ''}'.trim().toLowerCase();
      if (rowShow == showTitle) out.add(row);
    }
  }
  out.sort((a, b) {
    final sa = tvSeasonSortKeyFromItem(a);
    final sb = tvSeasonSortKeyFromItem(b);
    if (sa != sb) return sa.compareTo(sb);
    final ea = tvEpisodeNumberFromItem(a) ?? 9999;
    final eb = tvEpisodeNumberFromItem(b) ?? 9999;
    if (ea != eb) return ea.compareTo(eb);
    return _normPath('${a['path'] ?? ''}')
        .compareTo(_normPath('${b['path'] ?? ''}'));
  });
  return out;
}

String? _episodeDisplayTitle(Map<String, dynamic> row) {
  final epTitle = '${row['episodeTitle'] ?? ''}'.trim();
  if (epTitle.isNotEmpty) return epTitle;
  final sn = tvSeasonSortKeyFromItem(row);
  final en = tvEpisodeNumberFromItem(row);
  if (sn >= 0 && en != null) {
    return 'S${sn.toString().padLeft(2, '0')}E${en.toString().padLeft(2, '0')}';
  }
  final t = '${row['title'] ?? row['fileName'] ?? ''}'.trim();
  return t.isNotEmpty ? t : null;
}

/// Catalog-first next episode (season rollover), then filename bump.
TvNextEpisodeCandidate? resolveNextTvEpisodeFromCatalog({
  required String currentPath,
  required int root,
  required Map<String, dynamic>? meta,
  Iterable<Map<String, dynamic>>? catalogItems,
}) {
  if (meta != null && catalogItems != null) {
    final eps = _showEpisodesFromCatalogItems(catalogItems, meta, root);
    for (var i = 0; i < eps.length; i++) {
      if (!_sameEpisodeRow(eps[i], currentPath, root)) continue;
      if (i + 1 >= eps.length) return null;
      final next = eps[i + 1];
      final path = '${next['path'] ?? ''}'.trim();
      if (path.isEmpty) return null;
      return TvNextEpisodeCandidate(
        relativePath: path,
        root: _coerceRoot(next['root'] ?? root),
        displayTitle: _episodeDisplayTitle(next),
        catalogRow: next,
      );
    }
  }
  final guessed = guessNextEpisodeRelativePath(currentPath);
  if (guessed == null) return null;
  return TvNextEpisodeCandidate(
    relativePath: guessed,
    root: root,
    displayTitle: guessed.split('/').last,
  );
}
