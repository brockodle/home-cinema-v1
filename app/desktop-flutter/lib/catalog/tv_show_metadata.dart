import '../api/homecinema_client.dart';
import 'catalog_poster_uri.dart';

/// TVDB type-3 Background hero URLs (1920×1080).
///
/// Prefer `/banners/fanart/original/…`; fall back to v4
/// `/banners/v4/series/{id}/backgrounds/…` when no fanart exists.
bool isTvdbSeriesFanartBackgroundUrl(String url) {
  return url.contains('/banners/fanart/original/');
}

bool isTvdbSeriesV4BackgroundUrl(String url) {
  return RegExp(
    r'/banners/v4/series/\d+/backgrounds/',
    caseSensitive: false,
  ).hasMatch(url);
}

bool isTvdbSeriesV4BannerUrl(String url) {
  return RegExp(
    r'/banners/v4/series/\d+/banners/',
    caseSensitive: false,
  ).hasMatch(url);
}

bool isTvdbSeriesHeroBackdropUrl(String url) {
  final u = url.trim();
  if (u.isEmpty || isTvdbSeriesBannerBackdropUrl(u)) return false;
  if (!u.contains('artworks.thetvdb.com')) return false;
  if (isTvdbSeriesFanartBackgroundUrl(u)) return true;
  if (isTvdbSeriesV4BackgroundUrl(u)) return true;
  if (u.contains('/backgrounds/series/')) return true;
  return false;
}

/// Landscape hero backdrops only — never posters, season art, or episode stills.
bool isLandscapeTvShowHeroBackdropUrl(String url) {
  final u = url.trim();
  if (u.isEmpty) return false;
  if (isTvdbSeriesBannerBackdropUrl(u)) return false;
  if (isTvdbSeriesHeroBackdropUrl(u)) return true;
  if (u.contains('image.tmdb.org')) {
    // TMDB backdrops live under /t/p/…; reject poster-sized profile paths.
    return !u.contains('/profile/');
  }
  return u.startsWith('http://') || u.startsWith('https://');
}

/// Parse TVDB series id from artwork URLs when catalog rows omit [tvdbId].
String? extractTvdbSeriesIdFromArtworkUrl(String? raw) {
  if (raw == null || raw.trim().isEmpty) return null;
  final s = raw.trim();
  final fanartOriginal = RegExp(
    r'/banners/fanart/original/(\d{3,8})(?:[-.]|$)',
    caseSensitive: false,
  ).firstMatch(s);
  if (fanartOriginal != null) return fanartOriginal.group(1);
  final v4Series = RegExp(
    r'/banners/v4/series/(\d{3,8})/',
    caseSensitive: false,
  ).firstMatch(s);
  if (v4Series != null) return v4Series.group(1);
  final m1 = RegExp(
    r'/(?:banners/(?:graphical|posters|fanart|seasons)|backgrounds/series)/(\d{3,8})(?:[-/_.]|$)',
    caseSensitive: false,
  ).firstMatch(s);
  if (m1 != null) return m1.group(1);
  final m2 = RegExp(
    r'/banners/episodes/(\d{3,8})/',
    caseSensitive: false,
  ).firstMatch(s);
  return m2?.group(1);
}

/// Series-level hero backdrop from catalog (TVDB Background fanart or TMDB).
String? resolveTvShowSeriesBackdropUri(
  HomeCinemaClient client,
  Map<String, dynamic> item,
) {
  final raw = item['backdropUrl'];
  if (raw is! String || raw.trim().isEmpty) return null;
  final u = raw.trim();
  if (isTvdbSeriesBannerBackdropUrl(u)) return null;
  if (isTvdbSeriesHeroBackdropUrl(u) || u.contains('image.tmdb.org')) {
    return resolveCatalogHeroBackdropUri(client, item);
  }
  return null;
}

/// Infer TheTVDB series id from episode catalog rows.
String? inferTvdbSeriesIdFromEpisodes(Iterable<Map<String, dynamic>> episodes) {
  for (final e in episodes) {
    final id = '${e['tvdbId'] ?? ''}'.trim();
    if (id.isNotEmpty && id != 'null') return id;
  }
  for (final e in episodes) {
    final fromPoster = extractTvdbSeriesIdFromArtworkUrl(
      e['posterUrl'] is String ? e['posterUrl'] as String : null,
    );
    if (fromPoster != null) return fromPoster;
    final fromBackdrop = extractTvdbSeriesIdFromArtworkUrl(
      e['backdropUrl'] is String ? e['backdropUrl'] as String : null,
    );
    if (fromBackdrop != null) return fromBackdrop;
    final fromStill = extractTvdbSeriesIdFromArtworkUrl(
      e['episodeStillUrl'] is String ? e['episodeStillUrl'] as String : null,
    );
    if (fromStill != null) return fromStill;
  }
  return null;
}

bool tvShowEpisodesHaveSeriesBackground(Iterable<Map<String, dynamic>> episodes) {
  for (final e in episodes) {
    final raw = e['backdropUrl'];
    if (raw is String &&
        raw.trim().isNotEmpty &&
        isTvdbSeriesHeroBackdropUrl(raw.trim())) {
      return true;
    }
  }
  return false;
}

/// Hero image for a TV show hub: landscape backdrops only (TVDB Background / TMDB).
/// Posters and episode stills belong in [DetailMetaStrip], not the hero banner.
String? bestTvShowHeroImageUri(
  HomeCinemaClient client,
  Iterable<Map<String, dynamic>> episodes, {
  String? fetchedSeriesBackdropUrl,
}) {
  final fetched = fetchedSeriesBackdropUrl?.trim();
  if (fetched != null &&
      fetched.isNotEmpty &&
      isLandscapeTvShowHeroBackdropUrl(fetched)) {
    return fetched;
  }
  for (final e in episodes) {
    final bg = resolveTvShowSeriesBackdropUri(client, e);
    if (bg != null &&
        bg.isNotEmpty &&
        isLandscapeTvShowHeroBackdropUrl(bg)) {
      return bg;
    }
  }
  return null;
}

/// Prefer same-origin cached hero bytes, else remote TVDB/TMDB URL after a byte probe.
Future<String?> verifyAndPickTvHeroDisplayUri(
  HomeCinemaClient client, {
  String? backdropUrl,
  String? backdropLocalKey,
}) async {
  final cached = resolveCatalogCachedImageUri(client, backdropLocalKey);
  if (cached != null) {
    final bytes = await client.readHttpBytes(Uri.parse(cached));
    if (bytes != null && bytes.length >= 32) return cached;
  }
  final raw = backdropUrl?.trim();
  if (raw != null &&
      raw.isNotEmpty &&
      isLandscapeTvShowHeroBackdropUrl(raw)) {
    final bytes = await client.readHttpBytes(Uri.parse(raw));
    if (bytes != null && bytes.length >= 32) return raw;
  }
  return null;
}

/// Prefer the longest non-trivial series overview (often duplicated on episode rows).
String? bestTvShowOverviewFromEpisodes(
  Iterable<Map<String, dynamic>> episodes,
) {
  String? best;
  var bestLen = 0;
  for (final e in episodes) {
    final o = e['overview'];
    if (o is! String) continue;
    final t = o.trim();
    if (t.length < 24) continue;
    if (t.length > bestLen) {
      bestLen = t.length;
      best = t;
    }
  }
  return best;
}
