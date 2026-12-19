import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import '../auth/auth_models.dart';
import '../config.dart';
import '../library/library_root.dart';
import 'auth_injecting_client.dart';

bool _isForwardedMetadataSilo(String silo) =>
    silo == 'movie' ||
    silo == 'tv' ||
    silo == 'music' ||
    silo == 'music_video' ||
    silo == 'music_artist';

/// `GET /api/library/subdl/download` body plus optional batch cache fan-out count.
class SubdlSubtitleDownloadResult {
  const SubdlSubtitleDownloadResult({
    required this.body,
    this.episodesCached,
  });

  final String body;
  final int? episodesCached;
}

/// HTTP client for Home Cinema library `/api/library/*` and `/api/health`.
///
/// Uses [_http] for catalog/streaming/poster bytes, [_quickHttp] for polling and
/// **latency-sensitive user actions** (direct `smb://` URL for external VLC, M3U fetch),
/// and [_applyHttp] dedicated to [libraryMetadataApply] so long applies are not starved by
/// other traffic on the same pool.
///
/// [libraryCatalogMetadataRefreshForCategoryAsync] uses a **one-shot** [IOClient] so the tiny
/// `POST …/metadata-refresh?async=1` (expects **202** immediately) cannot sit behind dozens of
/// concurrent `GET …/smb/file` image requests on [_http] / [_quickHttp].
class HomeCinemaClient {
  HomeCinemaClient({
    String? base,
    this.timeout = const Duration(seconds: 120),
    this.tokenProvider,
    this.onUnauthorized,
  }) : _base = (base ?? homecinemaBaseUrl()).replaceAll(RegExp(r'/+$'), '') {
    _http = _createAuthIoClient(48);
    _quickHttp = _createAuthIoClient(24);
    _applyHttp = _createAuthIoClient(6);
    _npHttp = _createAuthIoClient(4);
  }

  /// Max wait for async catalog kickoff POSTs (should return **202** immediately).
  static const Duration asyncMetadataRefreshHandshake =
      Duration(seconds: 45);

  /// Music scan kickoff can lag when the server is writing a large on-disk catalog.
  static const Duration asyncMusicScanHandshake = Duration(seconds: 120);

  /// Now Playing / resume-progress must not queue behind catalog/poster traffic.
  static const Duration npTimeout = Duration(seconds: 8);

  static final Map<String, Future<Map<String, dynamic>>> _artistMetaFutures = {};
  static const Duration _artistMetaTimeout = Duration(seconds: 14);

  /// Dart’s default [HttpClient.idleTimeout] is 15s; long server work (metadata apply,
  /// full catalog) can exceed that on keep-alive connections and surface as bogus
  /// “connection” failures.
  http.Client _createAuthIoClient(int maxConnectionsPerHost) {
    final hc = HttpClient();
    hc.maxConnectionsPerHost = maxConnectionsPerHost;
    hc.idleTimeout = const Duration(hours: 24);
    return AuthInjectingClient(
      IOClient(hc),
      tokenProvider: () => tokenProvider?.call(),
      onUnauthorized: onUnauthorized,
      skipAuthPathPrefix: '/api/auth/',
    );
  }

  String _base;
  String get base => _base;

  /// Update API origin (Settings / login server URL) without recreating pools.
  void setBase(String next) {
    _base = next.replaceAll(RegExp(r'/+$'), '');
  }

  final Duration timeout;
  final String? Function()? tokenProvider;
  final void Function()? onUnauthorized;
  late final http.Client _http;
  late final http.Client _quickHttp;
  late final http.Client _applyHttp;
  late final http.Client _npHttp;

  void close() {
    _http.close();
    _quickHttp.close();
    _applyHttp.close();
    _npHttp.close();
  }

  /// Append `access_token` for players / SSE that cannot set Authorization.
  Uri withAccessToken(Uri uri) {
    final t = tokenProvider?.call()?.trim();
    if (t == null || t.isEmpty) return uri;
    final q = Map<String, String>.from(uri.queryParameters);
    q.putIfAbsent('access_token', () => t);
    return uri.replace(queryParameters: q);
  }

  /// Same-origin GET (poster bytes, etc.) on the shared client to avoid extra TCP
  /// connections and queue fairly with API calls.
  Future<List<int>?> readHttpBytes(
    Uri uri, {
    Duration timeout = const Duration(seconds: 28),
  }) async {
    try {
      final r = await _http.get(uri).timeout(timeout);
      if (r.statusCode < 200 || r.statusCode >= 300) return null;
      return r.bodyBytes;
    } catch (_) {
      return null;
    }
  }

  bool uriLooksSameOrigin(String uri) {
    try {
      final u = Uri.parse(uri);
      final h = Uri.parse(base);
      return u.hasScheme &&
          u.scheme == h.scheme &&
          u.host == h.host &&
          u.port == h.port;
    } catch (_) {
      return false;
    }
  }

  /// True when [uri] is a same-origin server poster cache URL.
  bool posterUriIsSameOrigin(String uri) {
    if (!uriLooksSameOrigin(uri)) return false;
    try {
      return Uri.parse(uri).path.contains('/api/library/poster/');
    } catch (_) {
      return false;
    }
  }

  Uri _rootUri() => Uri.parse(base);

  Uri _uri(String path, [Map<String, String>? query]) {
    final p = path.startsWith('/') ? path : '/$path';
    final root = _rootUri();
    final basePath = root.path.isEmpty || root.path == '/'
        ? ''
        : root.path.endsWith('/')
            ? root.path.substring(0, root.path.length - 1)
            : root.path;
    final fullPath = basePath.isEmpty ? p : '$basePath$p';
    return root.replace(
      path: fullPath,
      queryParameters: query,
    );
  }

  /// One-shot GET for tiny JSON responses that must not queue behind [_http] / [_quickHttp]
  /// (catalog refresh, posters, etc.). Used for playback-critical URLs.
  Future<Map<String, dynamic>> _getJsonOwnConnection(
    Uri uri, {
    Duration requestTimeout = const Duration(seconds: 25),
  }) async {
    final client = _createAuthIoClient(2);
    try {
      final r = await client.get(uri).timeout(requestTimeout);
      if (r.statusCode < 200 || r.statusCode >= 300) {
        throw HomeCinemaHttpException(r.statusCode, r.body);
      }
      final j = jsonDecode(r.body);
      if (j is! Map<String, dynamic>) {
        throw const FormatException('Expected JSON object');
      }
      return j;
    } finally {
      client.close();
    }
  }

  Future<Map<String, dynamic>> _getJson(
    http.Client client,
    String path, [
    Map<String, String>? query,
  ]) async {
    final r = await client.get(_uri(path, query)).timeout(timeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return j;
  }

  Future<Map<String, dynamic>> _getJsonUri(
    http.Client client,
    Uri uri, {
    Duration? requestTimeout,
  }) async {
    final r = await client
        .get(uri)
        .timeout(requestTimeout ?? metadataQueryTimeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return j;
  }

  /// Same as [_getJson] but no client-side timeout (long SMB / TMDB server work).
  Future<Map<String, dynamic>> _getJsonUnbounded(
    http.Client client,
    String path, [
    Map<String, String>? query,
  ]) async {
    final r = await client.get(_uri(path, query));
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return j;
  }

  Future<Map<String, dynamic>> _getJsonUnboundedUri(
    http.Client client,
    Uri uri,
  ) async {
    final r = await client.get(uri);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return j;
  }

  /// Rematch search / candidate lists — latency-sensitive; must not wait behind
  /// unbounded catalog or metadata apply traffic on [_http].
  static const Duration metadataQueryTimeout = Duration(seconds: 90);

  /// `GET …/metadata/candidates` with repeated `path=` (MusicBrainz **album** rematch).
  Uri _uriMetadataCandidatesAlbum({
    required Map<String, String> query,
    required List<String> albumPaths,
  }) {
    final parts = <String>[];
    query.forEach((k, v) {
      parts.add(
        '${Uri.encodeQueryComponent(k)}=${Uri.encodeQueryComponent(v)}',
      );
    });
    for (final p in albumPaths) {
      parts.add('path=${Uri.encodeQueryComponent(p)}');
    }
    return Uri.parse('$base/api/library/metadata/candidates?${parts.join('&')}');
  }

  Future<Map<String, dynamic>> _get(
    String path, [
    Map<String, String>? query,
  ]) =>
      _getJson(_http, path, query);

  Future<Map<String, dynamic>> _getQuick(
    String path, [
    Map<String, String>? query,
  ]) =>
      _getJson(_quickHttp, path, query);

  Future<Map<String, dynamic>> health() => _getQuick('/api/health');

  Future<AuthLoginResult> authLogin(String email, String password) async {
    final r = await _http
        .post(
          _uri('/api/auth/login'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'email': email, 'password': password}),
        )
        .timeout(const Duration(seconds: 30));
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    final userRaw = j['user'];
    final token = '${j['token'] ?? ''}';
    if (userRaw is! Map<String, dynamic> || token.isEmpty) {
      throw const FormatException('Invalid login response');
    }
    return AuthLoginResult(
      user: AuthUser.fromJson(userRaw),
      token: token,
    );
  }

  Future<AuthUser> authMe() async {
    final r = await _http
        .get(_uri('/api/auth/me'))
        .timeout(const Duration(seconds: 15));
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    final userRaw = j['user'];
    if (userRaw is! Map<String, dynamic>) {
      throw const FormatException('Invalid /auth/me response');
    }
    return AuthUser.fromJson(userRaw);
  }

  Future<void> authLogout() async {
    try {
      await _http
          .post(_uri('/api/auth/logout'))
          .timeout(const Duration(seconds: 10));
    } catch (_) {
      /* soft-fail */
    }
  }

  /// Per-root library list at library root (auth/path debugging).
  Future<Map<String, dynamic>> libraryDiag() => _get('/api/library/diag');

  /// Configured library roots (cached on device for offline direct-play URLs).
  Future<List<LibraryRootEntry>> libraryRoots() async {
    final m = await _getQuick('/api/library/roots');
    final list = m['roots'];
    if (list is! List) return const [];
    final out = <LibraryRootEntry>[];
    for (final e in list) {
      if (e is Map<String, dynamic>) {
        out.add(LibraryRootEntry.fromJson(e));
      } else if (e is Map) {
        out.add(LibraryRootEntry.fromJson(Map<String, dynamic>.from(e)));
      }
    }
    return out;
  }

  /// Bounded library walk (no TMDB); use to verify roots list nested video files.
  Future<Map<String, dynamic>> libraryDiscoverPreview({
    int? rootIndex,
    int maxDepth = 16,
    int maxFiles = 100,
    bool clearPathCache = false,
  }) {
    final q = <String, String>{
      'maxDepth': '$maxDepth',
      'maxFiles': '$maxFiles',
      if (clearPathCache) 'clearCache': '1',
      if (rootIndex != null) 'root': '$rootIndex',
    };
    return _get('/api/library/discover-preview', q);
  }

  /// Live TMDB search + TVDB login/search (no secrets returned).
  Future<Map<String, dynamic>> diagMetadata() => _get('/api/diag/metadata');

  /// Full Library catalog; server may run for a very long time (scan + metadata + posters).
  ///
  /// [requestTimeout]: omit or pass `null` for **no client-side limit** (waits until the
  /// server responds). Pass a [Duration] only when you need a hard cap (e.g. tests).
  /// Incremental server reconcile (filesystem walk + metadata only for new/changed files).
  /// Response is either a full catalog object or `{ unchanged: true, catalogRevision, … }`.
  ///
  /// When [libraryCategory] is set, only library roots with that `libraryCategory` hint
  /// (see `MEDIA_PATH_MAP_*` / `LIBRARY_ROOTS`) are walked.
  Future<Map<String, dynamic>> libraryCatalogIncremental({
    bool refreshMetadata = false,
    String? libraryCategory,
    int? scopeRoot,
    String? scopePrefix,
    Duration? requestTimeout,
  }) async {
    final q = <String, String>{
      if (refreshMetadata) 'refreshMetadata': '1',
      if (libraryCategory != null && libraryCategory.trim().isNotEmpty)
        'libraryCategory': libraryCategory.trim(),
      if (scopeRoot != null) 'scopeRoot': '$scopeRoot',
      if (scopePrefix != null && scopePrefix.trim().isNotEmpty)
        'scopePrefix': scopePrefix.trim(),
    };
    final req = _http.post(
      _uri(
        '/api/library/catalog/incremental',
        q.isEmpty ? null : q,
      ),
    );
    final r = requestTimeout == null
        ? await req
        : await req.timeout(requestTimeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return j;
  }

  /// Re-resolve metadata for every catalog row in [catalogCategory] (no filesystem walk).
  Future<Map<String, dynamic>> libraryCatalogMetadataRefreshForCategory({
    required String catalogCategory,
    Duration? requestTimeout,
  }) async {
    final uri = _uri('/api/library/catalog/metadata-refresh');
    final req = _http.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(<String, dynamic>{'catalogCategory': catalogCategory}),
    );
    final r = requestTimeout == null
        ? await req
        : await req.timeout(requestTimeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return j;
  }

  /// Apply a manual MusicBrainz artist pick: fetch Fanart portrait + Wikidata bio
  /// and stamp MBID + portrait on all catalog rows for [pathArtist].
  ///
  /// Returns full catalog JSON (same shape as [libraryMetadataApply]).
  Future<Map<String, dynamic>> libraryMusicArtistProfileApply({
    required String pathArtist,
    required String artistMbid,
    List<String>? paths,
    Duration? requestTimeout,
  }) async {
    final uri = _uri('/api/library/music/artist-profile/apply', {});
    final trackPaths = paths
        ?.map((p) => p.trim())
        .where((p) => p.isNotEmpty)
        .toList();
    final req = _applyHttp.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(<String, dynamic>{
        'pathArtist': pathArtist.trim(),
        'artistMbid': artistMbid.trim(),
        if (trackPaths != null && trackPaths.isNotEmpty) 'paths': trackPaths,
      }),
    );
    final r = requestTimeout == null
        ? await req
        : await req.timeout(requestTimeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return j;
  }

  /// Start Fanart.tv portrait + Wikidata bio refresh for all folder artists.
  Future<void> libraryMusicArtistProfilesRefreshAsync({
    Duration? requestTimeout,
  }) async {
    final uri = _uri(
      '/api/library/music/artist-profiles/refresh',
      <String, String>{'async': '1'},
    );
    final client = _createAuthIoClient(2);
    try {
      final r = await client
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'Connection': 'close',
            },
          )
          .timeout(requestTimeout ?? asyncMusicScanHandshake);
      if (r.statusCode < 200 || r.statusCode >= 300) {
        throw HomeCinemaHttpException(r.statusCode, r.body);
      }
    } finally {
      client.close();
    }
  }

  /// Start a music library scan (`mode`: smart default, local, remote, or full).
  Future<void> libraryMusicScanAsync({
    String? mode,
    List<String>? paths,
    Duration? requestTimeout,
  }) async {
    final query = <String, String>{'async': '1'};
    final m = mode?.trim();
    if (m != null && m.isNotEmpty) query['mode'] = m;
    final uri = _uri('/api/library/music/scan', query);
    final body = paths != null && paths.isNotEmpty
        ? jsonEncode(<String, dynamic>{'paths': paths})
        : null;
    final client = _createAuthIoClient(2);
    try {
      final r = await client
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'Connection': 'close',
            },
            body: body,
          )
          .timeout(requestTimeout ?? asyncMusicScanHandshake);
      if (r.statusCode < 200 || r.statusCode >= 300) {
        throw HomeCinemaHttpException(r.statusCode, r.body);
      }
    } finally {
      client.close();
    }
  }

  /// Start a per-tab metadata refresh without blocking this request.
  /// Poll [libraryCatalogStatus] or listen to catalog SSE for progress / completion.
  Future<void> libraryCatalogMetadataRefreshForCategoryAsync({
    required String catalogCategory,
  }) async {
    final uri = _uri(
      '/api/library/catalog/metadata-refresh',
      <String, String>{'async': '1'},
    );
    final client = _createAuthIoClient(2);
    try {
      final r = await client
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'Connection': 'close',
            },
            body: jsonEncode(<String, dynamic>{'catalogCategory': catalogCategory}),
          )
          .timeout(asyncMetadataRefreshHandshake);
      if (r.statusCode < 200 || r.statusCode >= 300) {
        throw HomeCinemaHttpException(r.statusCode, r.body);
      }
    } finally {
      client.close();
    }
  }

  Future<void> libraryCatalogCancel() async {
    final r = await _quickHttp
        .post(_uri('/api/library/catalog/cancel'))
        .timeout(timeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
  }

  /// Preempt category refresh / bulk catalog mutations without cancelling metadata apply jobs.
  Future<void> libraryCatalogPreemptUserPriority() async {
    final r = await _quickHttp
        .post(_uri('/api/library/catalog/preempt-user-priority'))
        .timeout(timeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
  }

  /// Drop cached in-flight/finished artist-meta future (e.g. before `refresh=1`).
  void invalidateMusicArtistMeta(String artistMbid) {
    final k = artistMbid.trim().toLowerCase();
    if (k.isEmpty) return;
    _artistMetaFutures.remove(k);
  }

  /// True when artist-meta JSON includes a server-cached portrait file key.
  static bool artistMetaHasPortrait(Map<String, dynamic>? raw) {
    if (raw == null || raw['ok'] != true) return false;
    final meta = raw['meta'];
    if (meta is! Map) return false;
    final lk = meta['posterLocalKey'];
    return lk is String && lk.trim().isNotEmpty;
  }

  Future<Map<String, dynamic>> _fetchSmbMusicArtistMeta({
    required String artistMbid,
    required bool refresh,
  }) async {
    final q = <String, String>{'artistMbid': artistMbid};
    if (refresh) q['refresh'] = '1';
    return _getQuick('/api/library/music/artist-meta', q)
        .timeout(_artistMetaTimeout);
  }

  Future<Map<String, dynamic>> libraryMusicArtistMeta({
    required String artistMbid,
    bool refresh = false,
  }) async {
    final k = artistMbid.trim().toLowerCase();
    if (k.isEmpty || !RegExp(r'^[0-9a-f-]{36}$', caseSensitive: false).hasMatch(k)) {
      return <String, dynamic>{};
    }
    if (refresh) {
      invalidateMusicArtistMeta(artistMbid);
    } else {
      final existing = _artistMetaFutures[k];
      if (existing != null) {
        final cached = await existing;
        if (artistMetaHasPortrait(cached)) return cached;
        invalidateMusicArtistMeta(artistMbid);
      }
    }
    return _artistMetaFutures.putIfAbsent(k, () async {
      try {
        return await _fetchSmbMusicArtistMeta(
          artistMbid: artistMbid,
          refresh: refresh,
        );
      } catch (_) {
        _artistMetaFutures.remove(k);
        rethrow;
      }
    });
  }

  Future<Map<String, dynamic>> libraryMusicArtistMetaPrefetch({
    required List<String> artistMbids,
  }) async {
    final uri = _uri('/api/library/music/artist-meta/prefetch');
    final r = await _quickHttp
        .post(
          uri,
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(<String, dynamic>{'artistMbids': artistMbids}),
        )
        .timeout(timeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return j;
  }

  Future<Map<String, dynamic>> tvSeasonInfo({
    required int root,
    required int tmdbId,
    required int season,
  }) =>
      _getQuick('/api/library/tv/season-info', {
        'root': '$root',
        'tmdbId': '$tmdbId',
        'season': '$season',
      });

  Uri tvSeasonPlaylistUri({
    required int tmdbId,
    required int season,
    int? root,
  }) {
    final q = <String, String>{
      'kind': 'tv_season',
      'tmdbId': '$tmdbId',
      'season': '$season',
    };
    if (root != null) q['root'] = '$root';
    return _uri('/api/library/playlist.m3u', q);
  }

  Future<String> tvSeasonPlaylistM3u({
    required int tmdbId,
    required int season,
    int? root,
  }) async {
    final r = await _quickHttp.get(tvSeasonPlaylistUri(
      tmdbId: tmdbId,
      season: season,
      root: root,
    ));
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    return r.body;
  }

  /// Sidecar meta for cheap revision polling (no full catalog download).
  Future<Map<String, dynamic>> libraryCatalogMeta() =>
      _getQuick('/api/library/catalog/meta');

  /// When [sinceRevision] matches the persisted catalog, returns `{ unchanged: true }`.
  /// Otherwise returns full `items` + `version` / `scanWarnings` like a disk-only catalog read.
  Future<Map<String, dynamic>> libraryCatalogDeltaSince({
    required int sinceRevision,
    Duration? requestTimeout,
  }) async {
    final req = _quickHttp.get(
      _uri('/api/library/catalog/delta', {
        'sinceRevision': '$sinceRevision',
      }),
    );
    final r = requestTimeout == null
        ? await req
        : await req.timeout(requestTimeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return j;
  }

  /// Item-level delta since [sinceRevision]: `added`, `updated`, `removed`.
  /// Returns `{ reset: true }` when the server changelog window was pruned.
  Future<Map<String, dynamic>> libraryCatalogChangesSince({
    required int sinceRevision,
    Duration? requestTimeout,
  }) async {
    final req = _quickHttp.get(
      _uri('/api/library/catalog/changes', {
        'sinceRevision': '$sinceRevision',
      }),
    );
    final r = requestTimeout == null
        ? await req
        : await req.timeout(requestTimeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return j;
  }

  Future<Map<String, dynamic>> libraryCatalogPage({
    int offset = 0,
    int limit = 500,
    Duration? requestTimeout,
  }) async {
    final req = _quickHttp.get(
      _uri('/api/library/catalog/page', {
        'offset': '$offset',
        'limit': '$limit',
      }),
    );
    final r = requestTimeout == null
        ? await req
        : await req.timeout(requestTimeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return j;
  }

  /// Poster-bearing catalog rows for Home collection tile collages.
  Future<Map<String, dynamic>> libraryCatalogCollageSamples({
    required String category,
    int limit = 4,
  }) async {
    return _getQuick('/api/library/catalog/collage-samples', {
      'category': category,
      'limit': '$limit',
    });
  }

  /// Paged Movies/TV browse (grouped display rows, optional A–Z letter filter).
  Future<Map<String, dynamic>> libraryBrowse({
    required String category,
    int offset = 0,
    int? limit,
    String? letter,
    String? searchQuery,
    bool slim = true,
    Duration? requestTimeout,
  }) async {
    final q = <String, String>{
      'category': category,
      'offset': '$offset',
    };
    if (limit != null) q['limit'] = '$limit';
    // Always send explicitly: the server defaults a missing `slim` to "1", so
    // omitting it for slim:false would still return slim rows (episodes stripped).
    q['slim'] = slim ? '1' : '0';
    if (letter != null && letter.trim().isNotEmpty) {
      q['letter'] = letter.trim();
    } else {
      q['letter'] = 'all';
    }
    if (searchQuery != null && searchQuery.trim().length >= 2) {
      q['q'] = searchQuery.trim();
    }
    final req = _quickHttp.get(_uri('/api/library/browse', q));
    final r = requestTimeout == null
        ? await req
        : await req.timeout(requestTimeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return j;
  }

  /// Default poster prefetch worker count: slightly higher for same-host dev servers.
  ///
  /// Override at build time: `--dart-define=HOME_CINEMA_POSTER_PREFETCH_CONCURRENCY=4`
  /// (clamped to 1–8).
  int posterPrefetchConcurrencyDefault() {
    const overrideRaw =
        String.fromEnvironment('HOME_CINEMA_POSTER_PREFETCH_CONCURRENCY');
    if (overrideRaw.isNotEmpty) {
      final n = int.tryParse(overrideRaw);
      if (n != null) return n.clamp(1, 8);
    }
    try {
      final h = Uri.parse(base).host.toLowerCase();
      if (h == '127.0.0.1' || h == 'localhost' || h == '::1') {
        return 6;
      }
    } catch (_) {}
    return 3;
  }

  /// SSE stream URL; server pushes catalog meta after each successful catalog write.
  Uri libraryCatalogEventsUri() =>
      withAccessToken(_uri('/api/library/catalog/events'));

  /// When [diskOnly] is true, reads the last saved catalog JSON from disk only
  /// (no filesystem walk / rebuild). Use after metadata apply jobs to avoid [getOrBuildCatalog] stalls.
  Future<Map<String, dynamic>> libraryCatalog({
    bool refresh = false,
    bool diskOnly = false,
    Duration? requestTimeout,
  }) async {
    final q = <String, String>{};
    if (refresh) q['refresh'] = '1';
    if (diskOnly) q['diskOnly'] = '1';
    final req = _http.get(
      _uri(
        '/api/library/catalog',
        q.isEmpty ? null : q,
      ),
    );
    final r = requestTimeout == null
        ? await req
        : await req.timeout(requestTimeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return j;
  }

  /// Live status while `/api/library/catalog` is scanning/enriching.
  Future<Map<String, dynamic>> libraryCatalogStatus() =>
      _getQuick('/api/library/catalog/status');

  /// Whether timer-driven Library scans and stale-metadata refresh are paused on the server.
  Future<Map<String, dynamic>> libraryCatalogBackgroundPauseGet() =>
      _getQuick('/api/library/catalog/background-pause');

  /// Pause or resume background scans (does not affect manual sync or Fix metadata).
  Future<Map<String, dynamic>> libraryCatalogBackgroundPauseSet({
    required bool paused,
  }) async {
    final uri = _uri('/api/library/catalog/background-pause');
    final r = await _quickHttp
        .put(
          uri,
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(<String, dynamic>{'paused': paused}),
        )
        .timeout(timeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return j;
  }

  /// Enqueues a server-side metadata backfill (TMDB/TVDB/MusicBrainz) for stale cache rows.
  /// The HTTP response returns immediately; poll [libraryCatalogStatus] or catalog SSE for progress.
  Future<void> libraryCatalogStaleMetadataRefreshEnqueue() async {
    final r = await _quickHttp
        .post(_uri('/api/library/catalog/metadata-refresh'))
        .timeout(timeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
  }

  /// Set [remux] so the server runs FFmpeg → fragmented MP4 (MKV/MPEG-2/DVD-style rips).
  ///
  /// [startSec]: input seek before demux (remux only). Enables resume/scrub by reopening
  /// the stream at a new offset (each seek restarts FFmpeg).
  ///
  /// [audioIndex] / [subtitleIndex]: ffprobe absolute stream indices (remux only).
  /// Pass [subtitleIndex] `-1` to omit subtitles in remux output (preferred — softsubs
  /// use the extracted SRT overlay instead of muxing into remux).
  Uri libraryFileUri(
    String relativePath, {
    int root = 0,
    bool remux = false,
    double? startSec,
    int? audioIndex,
    int? subtitleIndex,
  }) {
    return withAccessToken(
      _uri(
        '/api/library/file',
        <String, String>{
          'root': '$root',
          'path': relativePath,
          if (remux) 'remux': '1',
          if (remux && startSec != null && startSec >= 0.05)
            'startSec': startSec.toStringAsFixed(3),
          if (remux && audioIndex != null && audioIndex >= 0)
            'audioIndex': '$audioIndex',
          if (remux && subtitleIndex != null)
            'subtitleIndex': '$subtitleIndex',
        },
      ),
    );
  }

  /// HTTP byte-range proxy URL for VLC / media_kit. Host is rewritten for libVLC loopback
  /// quirks (see [homecinemaRewriteHttpPlaybackUrlForVlc]).
  String libraryFilePlaybackUrl(
    String relativePath, {
    int root = 0,
    bool remux = false,
    double? startSec,
    int? audioIndex,
    int? subtitleIndex,
  }) =>
      homecinemaRewriteHttpPlaybackUrlForVlc(
        libraryFileUri(
          relativePath,
          root: root,
          remux: remux,
          startSec: startSec,
          audioIndex: audioIndex,
          subtitleIndex: subtitleIndex,
        ).toString(),
      );

  /// Soft Stack chapter tile still (`GET …/chapter-thumb`).
  Uri libraryChapterThumbUri({
    required int root,
    required String path,
    required double startSec,
  }) {
    return withAccessToken(
      _uri('/api/library/chapter-thumb', {
        'root': '$root',
        'path': path,
        'startSec': startSec.toStringAsFixed(3),
      }),
    );
  }

  /// ffprobe stream list for embedded audio/subtitle tracks (`GET …/media-streams`).
  ///
  /// Own connection + long timeout — must not sit behind catalog/poster pool traffic
  /// when the player CC sheet needs extractable tracks during direct play.
  Future<Map<String, dynamic>> libraryMediaStreams({
    required int root,
    required String path,
  }) =>
      _getJsonOwnConnection(
        _uri('/api/library/media-streams', {
          'root': '$root',
          'path': path,
        }),
        requestTimeout: const Duration(seconds: 120),
      );

  /// `smb://host/share/…` MRL for [relativePath] (no TMDB; same path the server uses).
  ///
  /// Uses a **dedicated** short-lived HTTP client so this never blocks on [_http] / [_quickHttp]
  /// when those pools are saturated (music metadata refresh, poster tiles, etc.).
  Future<String?> libraryDirectPlaybackUrl(
    String relativePath, {
    int root = 0,
  }) async {
    try {
      final m = await _getJsonOwnConnection(
        _uri('/api/library/direct-url', {
          'root': '$root',
          'path': relativePath,
        }),
      );
      final u = m['directPlayUrl'] ?? m['smbDirectPlayUrl'];
      if (u is String && u.trim().isNotEmpty) return u.trim();
    } catch (_) {}
    return null;
  }

  Future<Map<String, dynamic>> libraryFsBrowse(
    String relativePath, {
    int root = 0,
  }) {
    final q = <String, String>{'root': '$root'};
    if (relativePath.isNotEmpty) {
      q['path'] = relativePath;
    }
    return _get('/api/library/fs/browse', q);
  }

  /// [requestTimeout]: `null` = wait as long as the server needs (TVDB/TMDB can be slow).
  Future<Map<String, dynamic>> libraryMetadata(
    String relativePath, {
    int root = 0,
    bool refresh = false,
    Duration? requestTimeout,
  }) async {
    final query = <String, String>{
      'root': '$root',
      'path': relativePath,
      if (refresh) 'refresh': '1',
    };
    final req = _http.get(_uri('/api/library/metadata', query));
    final r = requestTimeout == null
        ? await req
        : await req.timeout(requestTimeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return j;
  }

  /// All library playback progress rows (newest first).
  Future<List<Map<String, dynamic>>> libraryPlaybackProgressList() async {
    final r = await _getQuick('/api/library/playback-progress');
    final raw = r['entries'];
    if (raw is! List) return [];
    return raw
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  /// One row for [path] on [root], or null.
  Future<Map<String, dynamic>?> libraryPlaybackProgressGetOne(
    String path, {
    int root = 0,
  }) async {
    final r = await _getQuick('/api/library/playback-progress', {
      'root': '$root',
      'path': path,
    });
    final e = r['entry'];
    if (e == null) return null;
    if (e is Map<String, dynamic>) return e;
    return Map<String, dynamic>.from(e as Map);
  }

  Future<void> libraryPlaybackProgressPut({
    required int root,
    required String path,
    required double positionSec,
    double? durationSec,
    bool completed = false,
    bool clearCompleted = false,
    /// Live player heartbeat for server Now Playing sessions (omit for resume-only writes).
    bool? active,
    bool? paused,
    bool? playing,
    String? clientId,
    String? deviceName,
    String? title,
    String? subtitle,
    String? posterUrl,
  }) async {
    final uri = _uri('/api/library/playback-progress', {'root': '$root'});
    final body = jsonEncode(<String, dynamic>{
      'path': path,
      'positionSec': positionSec,
      if (durationSec != null) 'durationSec': durationSec,
      'completed': completed,
      if (clearCompleted) 'clearCompleted': true,
      if (active != null) 'active': active,
      if (paused != null) 'paused': paused,
      if (playing != null) 'playing': playing,
      if (clientId != null && clientId.isNotEmpty) 'clientId': clientId,
      if (deviceName != null && deviceName.isNotEmpty) 'deviceName': deviceName,
      if (title != null && title.isNotEmpty) 'title': title,
      if (subtitle != null && subtitle.isNotEmpty) 'subtitle': subtitle,
      if (posterUrl != null && posterUrl.isNotEmpty) 'posterUrl': posterUrl,
    });
    final r = await _npHttp
        .put(
          uri,
          headers: {'Content-Type': 'application/json'},
          body: body,
        )
        .timeout(npTimeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
  }

  /// Mark one or more catalog files fully watched (batch; Jellyfin sync when linked).
  ///
  /// Falls back to per-file [libraryPlaybackProgressPut] when the server has not
  /// been upgraded with `POST .../mark-played` yet (404).
  Future<Map<String, dynamic>> libraryPlaybackProgressMarkPlayed(
    List<Map<String, dynamic>> items,
  ) async {
    if (items.isEmpty) {
      return {'ok': true, 'marked': 0, 'jellyfinSynced': 0};
    }
    final uri = _uri('/api/library/playback-progress/mark-played', const {});
    final r = await _quickHttp
        .post(
          uri,
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(<String, dynamic>{'items': items}),
        )
        .timeout(timeout);
    if (r.statusCode == 404) {
      return _libraryPlaybackProgressMarkPlayedViaPut(items);
    }
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is Map<String, dynamic>) return j;
    return Map<String, dynamic>.from(j as Map);
  }

  Future<Map<String, dynamic>> _libraryPlaybackProgressMarkPlayedViaPut(
    List<Map<String, dynamic>> items,
  ) async {
    var marked = 0;
    for (final item in items) {
      final root = _markPlayedRootFromJson(item['root']);
      final path = '${item['path'] ?? ''}'.trim();
      if (path.isEmpty) continue;
      final dur = item['durationSec'];
      double? durationSec;
      if (dur is num && dur > 0) durationSec = dur.toDouble();
      final positionSec = durationSec ?? 1.0;
      await libraryPlaybackProgressPut(
        root: root,
        path: path,
        positionSec: positionSec,
        durationSec: durationSec,
        completed: true,
      );
      marked++;
    }
    return {'ok': true, 'marked': marked, 'jellyfinSynced': 0};
  }

  /// Clear watched state for one or more catalog files (batch; Jellyfin sync when linked).
  ///
  /// Falls back to per-file [libraryPlaybackProgressDelete] when the server has not
  /// been upgraded with `POST .../mark-unplayed` yet (404).
  Future<Map<String, dynamic>> libraryPlaybackProgressMarkUnplayed(
    List<Map<String, dynamic>> items,
  ) async {
    if (items.isEmpty) {
      return {'ok': true, 'cleared': 0, 'jellyfinSynced': 0};
    }
    final uri = _uri('/api/library/playback-progress/mark-unplayed', const {});
    final r = await _quickHttp
        .post(
          uri,
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(<String, dynamic>{'items': items}),
        )
        .timeout(timeout);
    if (r.statusCode == 404) {
      return _libraryPlaybackProgressMarkUnplayedViaDelete(items);
    }
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is Map<String, dynamic>) return j;
    return Map<String, dynamic>.from(j as Map);
  }

  Future<Map<String, dynamic>> _libraryPlaybackProgressMarkUnplayedViaDelete(
    List<Map<String, dynamic>> items,
  ) async {
    var cleared = 0;
    for (final item in items) {
      final root = _markPlayedRootFromJson(item['root']);
      final path = '${item['path'] ?? ''}'.trim();
      if (path.isEmpty) continue;
      await libraryPlaybackProgressDelete(root: root, path: path);
      cleared++;
    }
    return {'ok': true, 'cleared': cleared, 'jellyfinSynced': 0};
  }

  int _markPlayedRootFromJson(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse('$value') ?? 0;
  }

  /// Remove one saved playback row for [path] on [root].
  Future<void> libraryPlaybackProgressDelete({
    required int root,
    required String path,
  }) async {
    final uri = _uri('/api/library/playback-progress', {
      'root': '$root',
      'path': path,
    });
    final r = await _quickHttp.delete(uri).timeout(timeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
  }

  /// Clear all saved playback positions (continue watching).
  Future<void> libraryPlaybackProgressClear() async {
    final uri = _uri('/api/library/playback-progress/clear');
    final r = await _quickHttp.post(uri).timeout(timeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
  }

  /// Live Now Playing heartbeat (music / games / players) — no resume-progress write.
  Future<void> nowPlayingSessionPut({
    required String path,
    int root = 0,
    bool active = true,
    bool playing = true,
    bool paused = false,
    String? clientId,
    String? deviceName,
    String? title,
    String? subtitle,
    String? posterUrl,
    double? positionSec,
    double? durationSec,
    String? contentType,
  }) async {
    final uri = _uri('/api/now-playing/session');
    final body = jsonEncode(<String, dynamic>{
      'path': path,
      'root': root,
      'active': active,
      'playing': playing && active,
      'paused': paused,
      if (clientId != null && clientId.isNotEmpty) 'clientId': clientId,
      if (deviceName != null && deviceName.isNotEmpty) 'deviceName': deviceName,
      if (title != null && title.isNotEmpty) 'title': title,
      if (subtitle != null && subtitle.isNotEmpty) 'subtitle': subtitle,
      if (posterUrl != null && posterUrl.isNotEmpty) 'posterUrl': posterUrl,
      if (positionSec != null) 'positionSec': positionSec,
      if (durationSec != null) 'durationSec': durationSec,
      if (contentType != null && contentType.isNotEmpty) 'contentType': contentType,
    });
    final r = await _npHttp
        .put(
          uri,
          headers: {'Content-Type': 'application/json'},
          body: body,
        )
        .timeout(npTimeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
  }

  Future<void> nowPlayingSessionEnd({required String clientId}) async {
    final uri = _uri('/api/now-playing/session', {'clientId': clientId});
    final r = await _npHttp.delete(uri).timeout(npTimeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
  }

  /// Merge (default) or replace local continue-watching from Jellyfin UserData.
  /// Server requires `JELLYFIN_SERVER_URL`, `JELLYFIN_API_KEY`, `JELLYFIN_USER_ID`,
  /// and `pathPrefix` map rows (`JELLYFIN_MEDIA_PATH_MAP_SYNC_JSON`).
  Future<Map<String, dynamic>> libraryPlaybackProgressJellyfinImport({
    bool replace = false,
  }) async {
    const jellyfinImportTimeout = Duration(seconds: 300);
    final uri = _uri('/api/library/playback-progress/jellyfin-import', const {});
    final r = await _quickHttp
        .post(
          uri,
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(<String, dynamic>{
            if (replace) 'replace': true,
          }),
        )
        .timeout(jellyfinImportTimeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return j;
  }

  /// [SubDL](https://subdl.com/) — search subtitles (server uses metadata cache + path).
  /// Requires `SUBDL_API_KEY` on the server.
  ///
  /// Set [ignoreCatalogIds] so the server omits cached TMDB (and library title default);
  /// pair with [filmName] for a manual title search when metadata matched the wrong film.
  Future<Map<String, dynamic>> subdlSubtitleSearch(
    String relativePath, {
    int root = 0,
    int? tmdbId,
    String? filmName,
    String? type,
    int? seasonNumber,
    int? episodeNumber,
    String? languages,
    bool ignoreCatalogIds = false,
    Duration requestTimeout = const Duration(seconds: 300),
  }) async {
    final q = <String, String>{
      'root': '$root',
      'path': relativePath,
    };
    if (ignoreCatalogIds) q['ignore_catalog_ids'] = '1';
    if (tmdbId != null) q['tmdb_id'] = '$tmdbId';
    final fn = filmName?.trim() ?? '';
    if (fn.isNotEmpty) q['film_name'] = fn;
    final ty = type?.trim().toLowerCase();
    if (ty == 'movie' || ty == 'tv') q['type'] = ty!;
    if (seasonNumber != null) q['season_number'] = '$seasonNumber';
    if (episodeNumber != null) q['episode_number'] = '$episodeNumber';
    final langs = languages?.trim() ?? '';
    if (langs.isNotEmpty) q['languages'] = langs;
    final r = await _http
        .get(_uri('/api/library/subdl/search', q))
        .timeout(requestTimeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return j;
  }

  /// Last-downloaded muxed SRT for this file on the server (`null` if none).
  ///
  /// **404** (`subdl_local_miss`) is expected when no subtitle was downloaded yet —
  /// not a playback error.
  Future<String?> subdlSubtitleTryLocal(
    String relativePath, {
    int root = 0,
    Duration requestTimeout = const Duration(seconds: 45),
  }) async {
    final r = await _http
        .get(
          _uri('/api/library/subdl/local', {
            'root': '$root',
            'path': relativePath,
          }),
        )
        .timeout(requestTimeout);
    if (r.statusCode == 404) return null;
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    return r.body;
  }

  /// Extract embedded subtitle stream to SRT (server ffmpeg, cached).
  Future<String?> librarySubtitleExtract(
    String relativePath, {
    required int subtitleIndex,
    int root = 0,
    Duration requestTimeout = const Duration(seconds: 120),
  }) async {
    return librarySubtitleFile(
      relativePath,
      source: 'embedded',
      subtitleIndex: subtitleIndex,
      root: root,
      requestTimeout: requestTimeout,
    );
  }

  /// Unified SRT file fetch: `source` = embedded | subdl | sibling.
  ///
  /// Uses a **dedicated** short-lived client so a long PGS OCR extract cannot
  /// starve NP heartbeats / playback-progress on [_http].
  Future<String?> librarySubtitleFile(
    String relativePath, {
    required String source,
    int? subtitleIndex,
    String? language,
    int root = 0,
    Duration? requestTimeout,
  }) async {
    final q = <String, String>{
      'root': '$root',
      'path': relativePath,
      'source': source,
    };
    if (subtitleIndex != null) q['subtitleIndex'] = '$subtitleIndex';
    final lang = language?.trim() ?? '';
    if (lang.isNotEmpty) q['language'] = lang;
    final timeout = requestTimeout ??
        (source == 'embedded'
            ? const Duration(minutes: 15)
            : const Duration(seconds: 120));
    final client = _createAuthIoClient(2);
    try {
      final r = await client.get(_uri('/api/library/subtitle/file', q)).timeout(
            timeout,
          );
      if (r.statusCode == 404) return null;
      if (r.statusCode == 422) return null;
      if (r.statusCode < 200 || r.statusCode >= 300) {
        // Prefer server `message` so PGS OCR failures surface in the player.
        String detail = r.body;
        try {
          final decoded = jsonDecode(r.body);
          if (decoded is Map && decoded['message'] != null) {
            detail = '${decoded['error'] ?? 'subtitle_failed'}: '
                '${decoded['message']}';
          }
        } catch (_) {
          /* body may be plain text */
        }
        throw HomeCinemaHttpException(r.statusCode, detail);
      }
      return r.body;
    } finally {
      client.close();
    }
  }

  /// Download one SubDL subtitle as UTF-8 SRT (`subtitle_id` = search `fileId` / zip slug).
  /// Pass [relativePath] + [root] so the server can persist the SRT for later sessions.
  Future<SubdlSubtitleDownloadResult> subdlSubtitleDownload(
    String subtitleId, {
    int root = 0,
    String? relativePath,
    Duration requestTimeout = const Duration(seconds: 120),
  }) async {
    final q = <String, String>{
      'subtitle_id': subtitleId,
      'root': '$root',
    };
    final rp = relativePath?.trim() ?? '';
    if (rp.isNotEmpty) q['path'] = rp;
    final uri = _uri('/api/library/subdl/download', q);
    final r = await _http.get(uri).timeout(requestTimeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final cachedHeader =
        r.headers['x-homecinema-subtitle-episodes-cached']?.trim();
    int? episodesCached;
    if (cachedHeader != null && cachedHeader.isNotEmpty) {
      episodesCached = int.tryParse(cachedHeader);
    }
    return SubdlSubtitleDownloadResult(
      body: r.body,
      episodesCached: episodesCached,
    );
  }

  /// Scoped TV show episodes (avoids full-catalog download for hub sync / binge).
  Future<Map<String, dynamic>> libraryTvShowEpisodes({
    int? tmdbTvId,
    String? showTitle,
    int? root,
    Duration? requestTimeout,
  }) async {
    final q = <String, String>{};
    if (tmdbTvId != null && tmdbTvId > 0) q['tmdbTvId'] = '$tmdbTvId';
    if (showTitle != null && showTitle.trim().isNotEmpty) {
      q['showTitle'] = showTitle.trim();
    }
    if (root != null && root > 0) q['root'] = '$root';
    final req = _quickHttp.get(_uri('/api/library/tv/show-episodes', q));
    final r = requestTimeout == null
        ? await req
        : await req.timeout(requestTimeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return j;
  }

  /// Thin music artist index (server-side grouping).
  Future<Map<String, dynamic>> libraryMusicArtists({
    int offset = 0,
    int limit = 200,
    String? letter,
    String? searchQuery,
    Duration? requestTimeout,
  }) async {
    final q = <String, String>{
      'offset': '$offset',
      'limit': '$limit',
    };
    if (letter != null && letter.trim().isNotEmpty) {
      q['letter'] = letter.trim();
    }
    if (searchQuery != null && searchQuery.trim().length >= 2) {
      q['q'] = searchQuery.trim();
    }
    final req = _quickHttp.get(_uri('/api/library/music/artists', q));
    final r = requestTimeout == null
        ? await req
        : await req.timeout(requestTimeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return j;
  }

  /// Tracks for one music artist (server-side filter).
  Future<Map<String, dynamic>> libraryMusicArtistTracks(
    String artist, {
    Duration? requestTimeout,
  }) async {
    final q = <String, String>{'artist': artist.trim()};
    final req = _quickHttp.get(_uri('/api/library/music/artist-tracks', q));
    final r = requestTimeout == null
        ? await req
        : await req.timeout(requestTimeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return j;
  }

  /// Thin music album index (server-side grouping).
  Future<Map<String, dynamic>> libraryMusicAlbums({
    int offset = 0,
    int limit = 200,
    String? letter,
    String? searchQuery,
    Duration? requestTimeout,
  }) async {
    final q = <String, String>{
      'offset': '$offset',
      'limit': '$limit',
    };
    if (letter != null && letter.trim().isNotEmpty) {
      q['letter'] = letter.trim();
    }
    if (searchQuery != null && searchQuery.trim().length >= 2) {
      q['q'] = searchQuery.trim();
    }
    final req = _quickHttp.get(_uri('/api/library/music/albums', q));
    final r = requestTimeout == null
        ? await req
        : await req.timeout(requestTimeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return j;
  }

  /// Tracks for one music album (server-side filter).
  Future<Map<String, dynamic>> libraryMusicAlbumTracks({
    required String artist,
    required String album,
    Duration? requestTimeout,
  }) async {
    final q = <String, String>{
      'artist': artist.trim(),
      'album': album.trim(),
    };
    final req = _quickHttp.get(_uri('/api/library/music/album-tracks', q));
    final r = requestTimeout == null
        ? await req
        : await req.timeout(requestTimeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return j;
  }

  /// Cached metadata + file duration (ffprobe) + TV season posters in one response.
  ///
  /// When [refreshMeta] is true, re-fetches TMDB/TVDB and updates the metadata cache
  /// (use so cast, genres, ratings, and certifications stay current).
  Future<Map<String, dynamic>> libraryItemDetailBundle(
    String relativePath, {
    int root = 0,
    bool refreshMeta = false,
    Duration? requestTimeout,
  }) async {
    final query = <String, String>{
      'root': '$root',
      'path': relativePath,
      if (refreshMeta) 'refreshMeta': '1',
    };
    final req = _http.get(_uri('/api/library/item-detail-bundle', query));
    final r = requestTimeout == null
        ? await req
        : await req.timeout(requestTimeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return j;
  }

  /// Search hits for manual movie/TV/IMVDb metadata rematch (`path` = one catalog file path).
  ///
  /// Optional [searchQuery] (`q` on the server) replaces the parsed title when searching
  /// TMDB/TVDB/IMVDb while still using [path] for file kind and SMB context.
  ///
  /// Optional [metadataSilo] (`movie`, `tv`, `music`, `music_video`, `music_artist`)
  /// restricts the provider
  /// on the server. Legacy [musicVideoOnly] sets `musicVideo=1` (same as `music_video`).
  ///
  /// When [metadataSilo] is `music` and [albumPaths] has at least two paths, the server
  /// returns **MusicBrainz release** candidates for an album-wide rematch (repeated `path=`
  /// query parameters).
  ///
  /// With [musicAlbumReleaseContext] true and a single path in [albumPaths] (or [path]
  /// only), sends `musicAlbum=1` so single-track folders still get **release** search
  /// (album row / explicit album fix).
  ///
  /// No client-side time limit (server may hit SMB + TMDB/TVDB for a long time).
  Future<Map<String, dynamic>> libraryMetadataCandidates(
    String path, {
    int root = 0,
    String? searchQuery,
    bool musicVideoOnly = false,
    String? metadataSilo,
    List<String>? albumPaths,
    bool musicAlbumReleaseContext = false,
  }) {
    final silo = metadataSilo?.trim().toLowerCase();
    final ap = albumPaths ?? const <String>[];
    final pathsForAlbumUri = ap.isNotEmpty
        ? ap
        : (musicAlbumReleaseContext && path.trim().isNotEmpty ? <String>[path] : ap);
    final useReleaseAlbum =
        silo == 'music' &&
        (pathsForAlbumUri.length >= 2 ||
            (musicAlbumReleaseContext && pathsForAlbumUri.isNotEmpty));
    if (useReleaseAlbum) {
      final q = <String, String>{'root': '$root', 'metadataSilo': 'music'};
      final sq = searchQuery?.trim() ?? '';
      if (sq.length >= 2) {
        q['q'] = sq;
      }
      if (musicAlbumReleaseContext && pathsForAlbumUri.length < 2) {
        q['musicAlbum'] = '1';
      }
      if (musicVideoOnly) {
        q['musicVideo'] = '1';
      }
      final uri = _uriMetadataCandidatesAlbum(
        query: q,
        albumPaths: pathsForAlbumUri,
      );
      return _getJsonUri(
        _quickHttp,
        uri,
        requestTimeout: metadataQueryTimeout,
      );
    }
    final q = <String, String>{'root': '$root', 'path': path};
    final sq = searchQuery?.trim() ?? '';
    if (sq.length >= 2) {
      q['q'] = sq;
    }
    if (silo != null && silo.isNotEmpty && _isForwardedMetadataSilo(silo)) {
      q['metadataSilo'] = silo;
    } else if (musicVideoOnly) {
      q['musicVideo'] = '1';
    }
    return _getJsonUri(
      _quickHttp,
      _uri('/api/library/metadata/candidates', q),
      requestTimeout: metadataQueryTimeout,
    );
  }

  /// Text-only TMDB/TVDB/IMVDb search for rematch UI.
  /// [source]: `tvdb`, `tmdb_movie`, `tmdb_tv`, or `imvdb`.
  /// [source]: `tvdb` | `tmdb_movie` | `tmdb_tv` | `imvdb` | `musicbrainz` | `musicbrainz_release`.
  Future<Map<String, dynamic>> libraryMetadataSearchQuick({
    required String source,
    required String q,
  }) {
    return _getJsonUri(
      _quickHttp,
      _uri('/api/library/metadata/search', {'source': source, 'q': q}),
      requestTimeout: metadataQueryTimeout,
    );
  }

  /// TV show hub hero: first TVDB Background (type 3) from `/series/{id}/artworks`.
  Future<Map<String, dynamic>> libraryTvSeriesBackdrop({
    required String tvdbId,
  }) {
    return _getJsonUri(
      _quickHttp,
      _uri('/api/library/metadata/tv-series-backdrop', {'tvdbId': tvdbId}),
      requestTimeout: metadataQueryTimeout,
    );
  }

  /// Rename one file on the share (basename only); returns full catalog JSON.
  Future<Map<String, dynamic>> renameLibraryFile({
    required int root,
    required String path,
    required String newFileName,
  }) async {
    final uri = _uri('/api/library/file/rename', {'root': '$root'});
    final r = await _http
        .post(
          uri,
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(<String, dynamic>{
            'path': path,
            'newFileName': newFileName,
          }),
        )
        .timeout(timeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return j;
  }

  /// Permanently deletes one media file on the library storage; returns full catalog JSON.
  /// When [catalogOnly] is true, removes catalog/metadata only (missing file).
  Future<Map<String, dynamic>> deleteLibraryFile({
    required int root,
    required String path,
    bool catalogOnly = false,
  }) async {
    final uri = _uri('/api/library/file/delete', {'root': '$root'});
    final r = await _http
        .post(
          uri,
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(<String, dynamic>{
            'path': path,
            if (catalogOnly) 'catalogOnly': true,
          }),
        )
        .timeout(timeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return j;
  }

  /// Apply chosen candidate; returns full catalog JSON (same shape as `libraryCatalog`).
  ///
  /// [requestTimeout]: `null` = no client limit (TV rematch + poster cache can run a long time).
  Future<Map<String, dynamic>> libraryMetadataApply({
    required int root,
    required List<String> paths,
    required Map<String, dynamic> pick,
    List<Map<String, dynamic>>? localEpisodeHints,
    Duration? requestTimeout,
  }) async {
    final uri = _uri('/api/library/metadata/apply', {'root': '$root'});
    final body = <String, dynamic>{
      'paths': paths,
      'pick': pick,
      if (localEpisodeHints != null && localEpisodeHints.isNotEmpty)
        'localEpisodeHints': localEpisodeHints,
    };
    final req = _applyHttp.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(body),
    );
    final r = requestTimeout == null
        ? await req
        : await req.timeout(requestTimeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return j;
  }

  /// Re-run automatic filename/path resolution; returns full catalog JSON like [libraryMetadataApply].
  /// Overwrites manual metadata picks for the given paths.
  ///
  /// Optional [metadataSilo] (`movie`, `tv`, `music`, `music_video`, `music_artist`)
  /// forces one resolver on the server. Legacy [musicVideoOnly] is equivalent to
  /// `music_video`.
  Future<Map<String, dynamic>> libraryMetadataAutoResolve({
    required int root,
    required List<String> paths,
    bool musicVideoOnly = false,
    String? metadataSilo,
    Duration? requestTimeout,
  }) async {
    final uri = _uri('/api/library/metadata/auto-resolve', {'root': '$root'});
    final silo = metadataSilo?.trim().toLowerCase();
    final body = <String, dynamic>{
      'paths': paths,
      if (silo != null && silo.isNotEmpty && _isForwardedMetadataSilo(silo))
        'metadataSilo': silo
      else if (musicVideoOnly)
        'musicVideoOnly': true,
    };
    final req = _applyHttp.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(body),
    );
    final r = requestTimeout == null
        ? await req
        : await req.timeout(requestTimeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return j;
  }

  /// Delete metadata cache and reset catalog rows to unmatched/local state.
  Future<Map<String, dynamic>> libraryMetadataFlushCache({
    required int root,
    required List<String> paths,
    Duration? requestTimeout,
  }) async {
    final uri = _uri('/api/library/metadata/flush-cache', {'root': '$root'});
    final body = <String, dynamic>{'paths': paths};
    final req = _applyHttp.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(body),
    );
    final r = requestTimeout == null
        ? await req
        : await req.timeout(requestTimeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return j;
  }

  /// Check one or more catalog paths on disk (parent folder only); migrate renames + re-fetch metadata.
  Future<Map<String, dynamic>> libraryCatalogSyncPathFromDisk({
    required int root,
    required List<String> paths,
    bool refreshMetadata = true,
    Duration? requestTimeout,
  }) async {
    final uri = _uri(
      '/api/library/catalog/sync-path-from-disk',
      {'root': '$root'},
    );
    final body = <String, dynamic>{
      'paths': paths,
      if (!refreshMetadata) 'refreshMetadata': false,
    };
    final req = _applyHttp.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(body),
    );
    final r = requestTimeout == null
        ? await req
        : await req.timeout(requestTimeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return j;
  }

  /// Pin video paths to the Music videos tab; returns full catalog JSON like [libraryMetadataApply].
  Future<Map<String, dynamic>> pinMusicVideoPaths({
    required int root,
    required List<String> paths,
  }) async {
    final uri = _uri('/api/library/catalog/pin-music-video', {'root': '$root'});
    final r = await _http
        .post(
          uri,
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(<String, dynamic>{'paths': paths}),
        )
        .timeout(timeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return j;
  }

  /// Queues bulk metadata apply; returns `{ ok: true, jobId }`. Poll [libraryMetadataApplyStatus].
  Future<Map<String, dynamic>> libraryMetadataApplyAsync({
    required int root,
    required List<String> paths,
    required Map<String, dynamic> pick,
    List<Map<String, dynamic>>? localEpisodeHints,
  }) async {
    final uri = _uri('/api/library/metadata/apply-async', {'root': '$root'});
    final body = <String, dynamic>{
      'paths': paths,
      'pick': pick,
      if (localEpisodeHints != null && localEpisodeHints.isNotEmpty)
        'localEpisodeHints': localEpisodeHints,
    };
    final r = await _applyHttp.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(body),
    );
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return j;
  }

  /// Progress for [libraryMetadataApplyAsync]: `state` is `queued` | `running` | `done` | `error`.
  ///
  /// Uses no per-request timeout: the server can be busy for a long time (SMB + TMDB/TVDB)
  /// while still processing; the client only waits for each lightweight status response.
  Future<Map<String, dynamic>> libraryMetadataApplyStatus(String jobId) =>
      _getJsonUnbounded(_quickHttp, '/api/library/metadata/apply/status', {
        'jobId': jobId,
      });

  /// Translation API capabilities from the server (scopes, version, providers).
  Future<Map<String, dynamic>> libraryMetadataTranslateCapabilities() async {
    final uri = _uri('/api/library/metadata/translate/capabilities', {});
    final r = await _quickHttp.get(uri);
    if (r.statusCode == 404) {
      return {
        'ok': false,
        'capsUnavailable': true,
        'error': 'translate_api_unavailable',
        'httpStatus': 404,
        'scopes': <String>[],
      };
    }
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return j;
  }

  /// Sync translation — [scope] must be `episode` (single catalog path).
  Future<Map<String, dynamic>> libraryMetadataTranslateToEnglish({
    required int root,
    String? path,
    int? tmdbTvId,
    int? seasonNumber,
    int? episodeNumber,
    Duration? requestTimeout,
  }) async {
    final uri = _uri('/api/library/metadata/translate-to-english', {
      'root': '$root',
      'scope': 'episode',
      if (path != null && path.trim().isNotEmpty) 'path': path.trim(),
      if (tmdbTvId != null && tmdbTvId > 0) 'tmdbTvId': '$tmdbTvId',
      if (seasonNumber != null) 'seasonNumber': '$seasonNumber',
      if (episodeNumber != null) 'episodeNumber': '$episodeNumber',
    });
    final req = _applyHttp.post(uri);
    final r = requestTimeout == null
        ? await req
        : await req.timeout(requestTimeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return j;
  }

  /// Async batch translation for TV [scope] `season` or `show`.
  Future<Map<String, dynamic>> libraryMetadataTranslateToEnglishAsync({
    required int root,
    required String scope,
    int? tmdbTvId,
    String? showTitle,
    int? seasonNumber,
  }) async {
    final uri = _uri('/api/library/metadata/translate-to-english-async', {
      'root': '$root',
      'scope': scope,
      if (tmdbTvId != null && tmdbTvId > 0) 'tmdbTvId': '$tmdbTvId',
      if (showTitle != null && showTitle.trim().isNotEmpty)
        'showTitle': showTitle.trim(),
      if (seasonNumber != null) 'seasonNumber': '$seasonNumber',
    });
    final r = await _applyHttp.post(uri);
    if (r.statusCode != 202 && (r.statusCode < 200 || r.statusCode >= 300)) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return j;
  }

  /// Poll async translation job progress.
  Future<Map<String, dynamic>> libraryMetadataTranslateStatus(String jobId) =>
      _getJsonUnbounded(_quickHttp, '/api/library/metadata/translate/status', {
        'jobId': jobId,
      });

  /// [requestTimeout]: `null` → a generous per-attempt default (SMB can stall while
  /// the embedded player holds other range streams open on the same host).
  ///
  Future<String?> verifyLibraryFilePlayback(
    String relativePath, {
    int root = 0,
    Duration? requestTimeout,
  }) async {
    final uri = libraryFileUri(relativePath, root: root);
    const headers = <String, String>{
      'Range': 'bytes=0-0',
      'Connection': 'close',
    };
    final perTry = requestTimeout ?? const Duration(seconds: 45);
    const maxAttempts = 3;
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      if (attempt > 0) {
        await Future<void>.delayed(Duration(milliseconds: 120 * attempt));
      }
      final probe = _createAuthIoClient(1);
      try {
        final r = await probe.get(uri, headers: headers).timeout(perTry);
        if (r.statusCode == 200 || r.statusCode == 206) {
          return null;
        }
        return _formatApiError(r.statusCode, r.body);
      } catch (e) {
        final msg = e.toString();
        final transient = msg.contains('Connection closed before full header') ||
            msg.contains('Connection reset by peer') ||
            msg.contains('Broken pipe') ||
            msg.contains('SocketException') ||
            msg.contains('HandshakeException');
        if (transient && attempt < maxAttempts - 1) {
          continue;
        }
        return msg;
      } finally {
        probe.close();
      }
    }
    return 'verify_smb_file_playback_failed_after_retries';
  }

  /// On-demand ffmpeg cropdetect for playback preflight (session-scoped).
  Future<Map<String, dynamic>?> probePictureBounds(
    String relativePath, {
    int root = 0,
    double? durationSec,
    Duration? requestTimeout,
  }) async {
    final q = <String, String>{
      'root': '$root',
      'path': relativePath,
    };
    if (durationSec != null && durationSec > 0) {
      q['durationSec'] = '$durationSec';
    }
    try {
      final r = await _quickHttp
          .post(_uri('/api/library/picture-bounds/probe', q))
          .timeout(requestTimeout ?? const Duration(seconds: 22));
      if (r.statusCode == 200) {
        final decoded = jsonDecode(r.body);
        if (decoded is Map<String, dynamic>) return decoded;
      }
    } catch (_) {}
    return null;
  }

  static String _formatApiError(int status, String body) {
    try {
      final j = jsonDecode(body);
      if (j is Map) {
        final err = j['error'];
        final msg = j['message'];
        if (err != null && msg != null) return '$err: $msg';
        if (err != null) return '$err';
        if (msg != null) return '$msg';
      }
    } catch (_) {}
    final snippet =
        body.length > 280 ? '${body.substring(0, 280)}…' : body;
    return 'HTTP $status $snippet';
  }

  /// Cast receiver config (`GET /api/cast/config`).
  Future<Map<String, dynamic>> castConfig() async {
    return _getQuick('/api/cast/config');
  }

  /// Start or replace the active TV cast session.
  Future<Map<String, dynamic>> castSessionStart(
    Map<String, dynamic> body,
  ) async {
    final r = await _http
        .post(
          _uri('/api/cast/session'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 30));
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return j;
  }

  /// Discover Chromecast / Google TV devices on the LAN (`GET /api/cast/devices`).
  Future<Map<String, dynamic>> castDevices({bool refresh = false}) async {
    return _getQuick(
      '/api/cast/devices',
      refresh ? const {'refresh': '1'} : null,
    );
  }

  /// Launch CAF receiver on device and start cast session (`POST /api/cast/play`).
  Future<Map<String, dynamic>> castPlay(Map<String, dynamic> body) async {
    final r = await _quickHttp
        .post(
          _uri('/api/cast/play'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 30));
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return j;
  }

  /// Server-side TV binge queue (`GET /api/cast/binge-queue`).
  Future<Map<String, dynamic>> castBingeQueue({
    required int root,
    required String path,
    String? title,
    int limit = 3,
  }) async {
    final q = <String, String>{
      'root': '$root',
      'path': path,
      'limit': '$limit',
    };
    if (title != null && title.trim().isNotEmpty) {
      q['title'] = title.trim();
    }
    return _get('/api/cast/binge-queue', q);
  }

  /// Active TV cast session (`GET /api/cast/session`).
  Future<Map<String, dynamic>> castSessionGet() async {
    return _getQuick('/api/cast/session');
  }

  /// SSE stream URL; server pushes cast session on every change.
  Uri castSessionEventsUri() =>
      withAccessToken(_uri('/api/cast/session/events'));

  /// Clear active TV cast session (`DELETE /api/cast/session`).
  Future<void> castSessionClear() async {
    final r = await _http
        .delete(_uri('/api/cast/session'))
        .timeout(const Duration(seconds: 15));
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
  }

  /// List merged games library (`GET /api/games`).
  Future<List<Map<String, dynamic>>> gamesList() async {
    final j = await _get('/api/games');
    final games = j['games'];
    if (games is! List) return const [];
    return games
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  /// Desktop Steam scan sync (`POST /api/games/sync`).
  Future<Map<String, dynamic>> gamesSync(
    List<Map<String, dynamic>> installedRows,
  ) async {
    final r = await _http
        .post(
          _uri('/api/games/sync'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(<String, dynamic>{'games': installedRows}),
        )
        .timeout(timeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return j;
  }

  Future<Map<String, dynamic>> gamesDetail(String appId) async {
    return _get('/api/games/${Uri.encodeComponent(appId)}');
  }

  Future<Map<String, dynamic>> gamesStatus() async {
    return _getQuick('/api/games/status');
  }

  Future<void> gamesRefreshMetadataAsync() async {
    final r = await _quickHttp
        .post(_uri('/api/games/metadata/refresh-all'))
        .timeout(const Duration(seconds: 45));
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
  }

  Future<Map<String, dynamic>> gamesRefreshOne(String appId) async {
    final r = await _http
        .post(_uri('/api/games/${Uri.encodeComponent(appId)}/metadata/refresh'))
        .timeout(timeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return j;
  }

  Future<Map<String, dynamic>> gamesFlushMetadataCache(String appId) async {
    final r = await _http
        .post(
          _uri('/api/games/${Uri.encodeComponent(appId)}/metadata/flush-cache'),
        )
        .timeout(timeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return j;
  }

  Future<Map<String, dynamic>> gamesMetadataSearch(String query) async {
    final r = await _http
        .get(
          _uri('/api/games/metadata/search', {'q': query}),
        )
        .timeout(timeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return j;
  }

  Future<Map<String, dynamic>> gamesMetadataApply({
    required String appId,
    required int igdbId,
  }) async {
    final r = await _http
        .post(
          _uri('/api/games/${Uri.encodeComponent(appId)}/metadata/apply'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(<String, dynamic>{'igdbId': igdbId}),
        )
        .timeout(timeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return j;
  }

  Future<void> gamesMarkLaunched(String appId) async {
    try {
      await _quickHttp
          .post(_uri('/api/games/${Uri.encodeComponent(appId)}/launch'))
          .timeout(const Duration(seconds: 12));
    } catch (_) {
      /* fire-and-forget */
    }
  }

  /// Refresh NP session TTL without incrementing play count.
  Future<void> gamesMarkHeartbeat(String appId) async {
    try {
      await _quickHttp
          .post(_uri('/api/games/${Uri.encodeComponent(appId)}/heartbeat'))
          .timeout(const Duration(seconds: 8));
    } catch (_) {
      /* fire-and-forget */
    }
  }

  Future<void> gamesMarkStopped(String appId) async {
    try {
      await _quickHttp
          .post(_uri('/api/games/${Uri.encodeComponent(appId)}/stop'))
          .timeout(const Duration(seconds: 8));
    } catch (_) {
      /* fire-and-forget */
    }
  }

  Future<Map<String, dynamic>> gamesSetFavorite(
    String appId, {
    required bool favorite,
  }) async {
    final r = await _http
        .put(
          _uri('/api/games/${Uri.encodeComponent(appId)}/favorite'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(<String, dynamic>{'favorite': favorite}),
        )
        .timeout(const Duration(seconds: 30));
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return j;
  }
}

class HomeCinemaHttpException implements Exception {
  const HomeCinemaHttpException(this.statusCode, this.body);
  final int statusCode;
  final String body;

  bool get isUnauthorized => statusCode == 401 || statusCode == 403;

  String get shortMessage {
    final t = body.trim();
    if (t.isEmpty) return 'HTTP $statusCode';
    try {
      final j = jsonDecode(t);
      if (j is Map && j['message'] is String) {
        return j['message'] as String;
      }
      if (j is Map && j['error'] is String) {
        return j['error'] as String;
      }
    } catch (_) {}
    return t.length > 180 ? '${t.substring(0, 180)}…' : t;
  }

  @override
  String toString() =>
      'HTTP $statusCode: ${body.length > 200 ? '${body.substring(0, 200)}…' : body}';
}
