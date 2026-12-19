import '../api/homecinema_client.dart';

final _cachedArtworkKeyRe = RegExp(
  r'^[a-f0-9]{64}\.(jpg|jpeg|png|webp)$',
  caseSensitive: false,
);

/// Cached file name under the server poster dir → full URL for [Image.network].
String? resolveCatalogCachedImageUri(
  HomeCinemaClient client,
  String? localKey,
) {
  if (localKey == null || localKey.trim().isEmpty) return null;
  final k = localKey.trim();
  if (!_cachedArtworkKeyRe.hasMatch(k)) return null;
  final b = client.base.replaceAll(RegExp(r'/+$'), '');
  return '$b/api/library/poster/${Uri.encodeComponent(k)}';
}

/// Hosts that rate-limit direct client fetches; only the server poster cache may load these.
bool isBlockedRemotePosterHost(Uri uri) {
  final host = uri.host.toLowerCase();
  return host == 'commons.wikimedia.org' ||
      host == 'upload.wikimedia.org' ||
      host.endsWith('.wikimedia.org');
}

bool isAllowedRemotePosterUrl(String url) {
  final trimmed = url.trim();
  if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
    return false;
  }
  try {
    return !isBlockedRemotePosterHost(Uri.parse(trimmed));
  } catch (_) {
    return false;
  }
}

/// Ordered fetch URLs: **server poster file** (`posterLocalKey`) first, then
/// **remote** `posterUrl` (e.g. TMDB). Matches app → server → online priority.
List<String> catalogPosterFetchUris(
  HomeCinemaClient client,
  Map<String, dynamic> item,
) {
  final out = <String>[];
  final cached = resolveCatalogCachedImageUri(
    client,
    item['posterLocalKey'] is String ? item['posterLocalKey'] as String : null,
  );
  if (cached != null) out.add(cached);
  for (final key in ['posterUrl', 'coverUrl']) {
    final raw = item[key];
    if (raw is! String) continue;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) continue;
    final abs = absolutizeTvdbArtworkUrl(trimmed) ?? trimmed;
    if (isAllowedRemotePosterUrl(abs) && !out.contains(abs)) {
      out.add(abs);
    }
  }
  return out;
}

/// Episodes embedded on a TV hub browse row (slim or full).
List<Map<String, dynamic>> tvHubEpisodesFromItem(Map<String, dynamic> item) {
  final raw = item['_tvHubEpisodes'];
  if (raw is! List) return const [];
  final eps = <Map<String, dynamic>>[];
  for (final e in raw) {
    if (e is Map<String, dynamic>) {
      eps.add(e);
    } else if (e is Map) {
      eps.add(Map<String, dynamic>.from(e));
    }
  }
  return eps;
}

/// Best poster item for a TV hub tile — hub row, episode, or season poster.
Map<String, dynamic> tvHubGridPosterItem(
  HomeCinemaClient client,
  Map<String, dynamic> hubRow, {
  Iterable<Map<String, dynamic>>? episodes,
}) {
  if (resolveCatalogPosterUri(client, hubRow) != null) return hubRow;
  final eps = episodes ?? tvHubEpisodesFromItem(hubRow);
  for (final e in eps) {
    if (resolveCatalogPosterUri(client, e) != null) return e;
  }
  for (final e in eps) {
    final sp = e['seasonPosters'];
    if (sp is! List) continue;
    for (final row in sp) {
      if (row is! Map) continue;
      final m = Map<String, dynamic>.from(row);
      if (resolveSeasonPosterRowUri(client, m) != null) return m;
    }
  }
  return hubRow;
}

/// Upscale TMDB image paths (e.g. w500 → w1280).
String? tmdbLargerImageUrl(String? url, {String size = 'w780'}) {
  if (url == null || url.isEmpty) return null;
  if (!url.contains('image.tmdb.org')) return url;
  return url.replaceFirst(RegExp(r'/t/p/w\d+/'), '/t/p/$size/');
}

/// Series/movie backdrop: cached key first, then remote [backdropUrl].
String? resolveCatalogBackdropUri(
  HomeCinemaClient client,
  Map<String, dynamic> item,
) {
  final cached = resolveCatalogCachedImageUri(
    client,
    item['backdropLocalKey'] is String ? item['backdropLocalKey'] as String : null,
  );
  if (cached != null) return cached;
  final raw = item['backdropUrl'];
  if (raw is String && raw.trim().isNotEmpty) {
    final u = raw.trim();
    if (u.startsWith('http://') || u.startsWith('https://')) {
      return tmdbLargerImageUrl(u, size: 'w1280') ?? u;
    }
  }
  return null;
}

/// TVDB type-1 graphical banners (758×140) and v4 thin banners must not be used as 16:9 hero backdrops.
bool isTvdbSeriesBannerBackdropUrl(String url) {
  if (url.contains('artworks.thetvdb.com/banners/graphical/')) return true;
  return RegExp(
    r'/banners/v4/series/\d+/banners/',
    caseSensitive: false,
  ).hasMatch(url);
}

/// Full-bleed hero backdrop: prefer TMDB original (or w1280) over cached w780 copies.
/// TVDB `artworks.thetvdb.com/backgrounds/…` URLs are returned as-is (1920×1080).
String? resolveCatalogHeroBackdropUri(
  HomeCinemaClient client,
  Map<String, dynamic> item,
) {
  final raw = item['backdropUrl'];
  if (raw is String && raw.trim().isNotEmpty) {
    final u = raw.trim();
    if (isTvdbSeriesBannerBackdropUrl(u)) {
      // Stale rows stored banner URLs before background-only selection.
      return null;
    }
    if (u.startsWith('http://') || u.startsWith('https://')) {
      if (u.contains('image.tmdb.org')) {
        return tmdbLargerImageUrl(u, size: 'original') ??
            tmdbLargerImageUrl(u, size: 'w1280') ??
            u;
      }
      return u;
    }
  }
  if (raw is String &&
      raw.trim().isNotEmpty &&
      isTvdbSeriesBannerBackdropUrl(raw.trim())) {
    return null;
  }
  return resolveCatalogBackdropUri(client, item);
}

/// First URL to try (same order as [catalogPosterFetchUris]).
String? resolveCatalogPosterUri(
  HomeCinemaClient client,
  Map<String, dynamic> item,
) {
  final u = catalogPosterFetchUris(client, item);
  return u.isEmpty ? null : u.first;
}

String _normCatalogPath(String raw) {
  return raw
      .replaceAll(r'\', '/')
      .replaceAll(RegExp(r'/+'), '/')
      .replaceAll(RegExp(r'^/|/$'), '')
      .trim();
}

/// Stable [ValueKey] for [CatalogPosterImage] — avoids remounting (and restarting
/// spinners) when [posterUrl] / [posterLocalKey] change during metadata refresh.
String catalogPosterStableWidgetKey(Map<String, dynamic> item) {
  final rootRaw = item['root'] ?? item['_tvHubRoot'];
  final root = rootRaw is int
      ? rootRaw
      : (rootRaw is num ? rootRaw.toInt() : 0);
  final hub = item['_tvHubPaths'];
  if (hub is List) {
    for (final p in hub) {
      if (p is! String) continue;
      final n = _normCatalogPath(p);
      if (n.isNotEmpty) return 'poster|$root|$n';
    }
  }
  final path = _normCatalogPath('${item['path'] ?? ''}');
  if (path.isNotEmpty) return 'poster|$root|$path';
  final title = '${item['title'] ?? item['fileName'] ?? ''}'.trim();
  return 'poster|$root|$title';
}

/// TVDB clearlogo/clearart only — fanart and posters belong in the hero, not the logo slot.
bool isCatalogTitleLogoUrl(String url) {
  final u = url.trim();
  if (u.isEmpty) return false;
  if (isTvdbSeriesBannerBackdropUrl(u)) return false;
  if (u.contains('/banners/fanart/original/') ||
      u.contains('/backgrounds/series/') ||
      RegExp(r'/banners/v4/series/\d+/backgrounds/', caseSensitive: false)
          .hasMatch(u)) {
    return false;
  }
  if (u.contains('/banners/posters/') ||
      u.contains('/banners/seasons/') ||
      u.contains('/banners/episodes/')) {
    return false;
  }
  if (u.contains('artworks.thetvdb.com')) {
    return u.contains('/clearlogo/') || u.contains('/clearart/');
  }
  return u.startsWith('http://') || u.startsWith('https://');
}

/// TMDB/TVDB title logo: cached server file first, then remote [logoUrl].
String? resolveCatalogLogoUri(
  HomeCinemaClient client,
  Map<String, dynamic> item,
) {
  final rawLogo = item['logoUrl'];
  if (rawLogo is String && rawLogo.trim().isNotEmpty) {
    if (!isCatalogTitleLogoUrl(rawLogo.trim())) {
      return null;
    }
  } else if (rawLogo != null) {
    return null;
  }
  final cached = resolveCatalogCachedImageUri(
    client,
    item['logoLocalKey'] is String ? item['logoLocalKey'] as String : null,
  );
  if (cached != null) return cached;
  final u = item['logoUrl'];
  if (u is String &&
      (u.startsWith('http://') || u.startsWith('https://'))) {
    return u;
  }
  return null;
}

/// TVDB v4 artwork `image` paths → full `artworks.thetvdb.com` URL.
String? absolutizeTvdbArtworkUrl(String? raw) {
  if (raw == null) return null;
  final s = raw.trim();
  if (s.isEmpty) return null;
  if (s.startsWith('http://') || s.startsWith('https://')) return s;
  const base = 'https://artworks.thetvdb.com';
  if (s.startsWith('/')) return '$base$s';
  // v4 relative paths: graphical/…, banners/seasons/…, etc.
  if (RegExp(r'^[a-z0-9_-]+/', caseSensitive: false).hasMatch(s)) {
    return '$base/$s';
  }
  return null;
}

/// One `seasonPosters[]` row: cached key first, then absolutized remote URL.
String? resolveSeasonPosterRowUri(
  HomeCinemaClient client,
  Map<String, dynamic> row,
) {
  final cached = resolveCatalogCachedImageUri(
    client,
    row['posterLocalKey'] is String ? row['posterLocalKey'] as String : null,
  );
  if (cached != null) return cached;
  final u = row['posterUrl'];
  if (u is! String) return null;
  final abs = absolutizeTvdbArtworkUrl(u);
  if (abs != null && isAllowedRemotePosterUrl(abs)) return abs;
  return null;
}

/// Per-season poster row from any episode’s shared `seasonPosters[]` list.
Map<String, dynamic>? seasonPosterItemForSeason(
  HomeCinemaClient client,
  int seasonKey,
  Iterable<Map<String, dynamic>> episodes,
) {
  for (final e in episodes) {
    final sp = e['seasonPosters'];
    if (sp is! List<dynamic>) continue;
    for (final row in sp) {
      if (row is! Map) continue;
      final m = Map<String, dynamic>.from(row);
      final sn = m['season'];
      final sNum = sn is num ? sn.toInt() : int.tryParse('$sn');
      if (sNum != seasonKey) continue;
      final uri = resolveSeasonPosterRowUri(client, m);
      if (uri == null) continue;
      final item = <String, dynamic>{};
      final lk = m['posterLocalKey'];
      if (lk is String && lk.trim().isNotEmpty) {
        item['posterLocalKey'] = lk.trim();
      }
      if (item['posterLocalKey'] == null) {
        item['posterUrl'] = uri;
      } else {
        final pu = m['posterUrl'];
        if (pu is String && pu.trim().isNotEmpty) {
          item['posterUrl'] = pu.trim();
        }
      }
      return item;
    }
  }
  return null;
}

/// Per-season poster from any episode row’s shared `seasonPosters[]` list.
String? seasonPosterUriForSeason(
  HomeCinemaClient client,
  int seasonKey,
  Iterable<Map<String, dynamic>> episodes,
) {
  final item = seasonPosterItemForSeason(client, seasonKey, episodes);
  if (item == null) return null;
  return resolveSeasonPosterRowUri(client, item);
}

/// TV episode still: cached server file first, then TMDB URL.
String? resolveEpisodeStillUri(
  HomeCinemaClient client,
  Map<String, dynamic> episode,
) {
  final lk = episode['episodeStillLocalKey'];
  final cached = resolveCatalogCachedImageUri(
    client,
    lk is String ? lk : null,
  );
  if (cached != null) return cached;
  final u = episode['episodeStillUrl'];
  if (u is String &&
      (u.startsWith('http://') || u.startsWith('https://'))) {
    return u;
  }
  return null;
}

/// Episode still sized for hero banners (upscale TMDB paths when possible).
String? resolveEpisodeStillHeroUri(
  HomeCinemaClient client,
  Map<String, dynamic> episode,
) {
  final still = resolveEpisodeStillUri(client, episode);
  if (still == null || still.isEmpty) return null;
  if (still.contains('image.tmdb.org')) {
    return tmdbLargerImageUrl(still, size: 'w1280') ??
        tmdbLargerImageUrl(still, size: 'w780') ??
        still;
  }
  return still;
}
