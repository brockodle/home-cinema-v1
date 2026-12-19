import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../cast/cast_playback.dart';
import '../api/homecinema_client.dart';
import '../catalog/library_ui_scheduler.dart';
import '../catalog/cast_display.dart';
import '../catalog/catalog_poster_uri.dart';
import '../catalog/catalog_movie_variants.dart';
import '../catalog/catalog_errored_items_store.dart';
import '../catalog/catalog_item_actions.dart';
import '../catalog/catalog_path_display.dart';
import '../catalog/file_rename_dialog.dart';
import '../catalog/mark_played_actions.dart';
import '../catalog/metadata_rematch_dialog.dart';
import '../catalog/user_metadata_priority.dart';
import '../catalog/tv_disk_sync_preflight.dart';
import '../catalog/tv_episode_display.dart';
import '../catalog/metadata_translate_actions.dart';
import '../catalog/translate_scope_menu.dart';
import '../widgets/homecinema_remote_image.dart';
import '../ui/loading/fade_shell_scaffold.dart';
import '../navigation/library_route.dart';
import '../playback/playback_route.dart';
import '../playback/playback_tv_nav.dart';
import '../playback/playback_preferences.dart';
import '../playback/playback_transport.dart';
import '../playback/tv_external_playlist.dart';
import '../playback/tv_next_episode.dart';
import 'tv_browse_screen.dart';
import '../storage/catalog_local_store.dart';
import '../storage/detail_bundle_cache.dart';
import '../storage/direct_play_resolver.dart';
import '../storage/movie_version_split_store.dart';
import '../storage/playback_preferences_store.dart';
import '../theme/app_spacing.dart';
import '../theme/section_accent.dart';
import '../library/library_root.dart';
import '../catalog/video_resolution_badge.dart';
import '../input/home_cinema_input_host.dart';
import '../navigation/library_section_bridge.dart';
import '../system/open_external_url.dart';
import '../widgets/detail/detail_hero_widgets.dart';
import '../widgets/playback_options_panel.dart';
import '../widgets/cast_headshot_row.dart';
import '../widgets/catalog_poster_image.dart';

int _coerceRoot(dynamic v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse('$v') ?? 0;
}

bool _isMusicItem(Map<String, dynamic> item) {
  final k = '${item['kind'] ?? ''}'.toLowerCase();
  final c = '${item['category'] ?? ''}'.toLowerCase();
  if (k == 'music_video' || c == 'music_video') return false;
  return k == 'music' || c == 'music';
}

bool _isMusicVideoCatalogItem(Map<String, dynamic> item) {
  if (item['pinnedMusicVideo'] == true) return true;
  final k = '${item['kind'] ?? ''}'.toLowerCase();
  final c = '${item['category'] ?? ''}'.toLowerCase();
  final s = '${item['source'] ?? ''}'.toLowerCase();
  return k == 'music_video' || c == 'music_video' || s == 'imvdb';
}

/// One metadata API per library tab (matches server `metadataSilo`).
String? _metadataSiloForCatalogItem(Map<String, dynamic> item) {
  if (_isMusicVideoCatalogItem(item)) return 'music_video';
  if (_isMusicItem(item)) return 'music';
  final k = '${item['kind'] ?? ''}'.toLowerCase();
  final c = '${item['category'] ?? ''}'.toLowerCase();
  if (k == 'tv' || c == 'tv') return 'tv';
  if (k == 'movie' || c == 'movie') return 'movie';
  return null;
}

String? _tmdbLargerStill(String? url, {String size = 'w780'}) {
  if (url == null || url.isEmpty) return null;
  if (!url.contains('image.tmdb.org')) return url;
  return url.replaceFirst(RegExp(r'/t/p/w\d+/'), '/t/p/$size/');
}

String _fmtHm(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60);
  if (h > 0) return '${h}h ${m}m';
  if (m > 0) return '${m}m';
  final s = d.inSeconds.remainder(60);
  return '${s}s';
}

String? _runtimeLabel(Map<String, dynamic> m, double? fileDurationSec) {
  if (fileDurationSec != null && fileDurationSec >= 1) {
    return _fmtHm(Duration(seconds: fileDurationSec.round()));
  }
  final ds = m['durationSec'];
  if (ds is num && ds >= 1) {
    return _fmtHm(Duration(seconds: ds.round()));
  }
  final rt = m['runtime'];
  if (rt is num && rt > 0) {
    return _fmtHm(Duration(minutes: rt.round()));
  }
  return null;
}

String? _releaseSnippet(Map<String, dynamic> m) {
  final rd = m['releaseDate'];
  if (rd is String && rd.length >= 4) {
    return rd.length >= 10 ? rd.substring(0, 10) : rd.substring(0, 4);
  }
  final fad = m['firstAirDate'];
  if (fad is String && fad.length >= 4) {
    return fad.length >= 10 ? fad.substring(0, 10) : fad.substring(0, 4);
  }
  final y = m['year'];
  if (y is num && y > 1900) return '${y.toInt()}';
  return null;
}

String? _formatVoteCount(dynamic v) {
  if (v is! num || v <= 0) return null;
  final n = v.round();
  if (n >= 1_000_000) {
    return '${(n / 1_000_000).toStringAsFixed(1)}M votes';
  }
  if (n >= 10_000) {
    return '${(n / 1000).toStringAsFixed(1)}k votes';
  }
  if (n >= 1000) {
    return '${(n / 1000).toStringAsFixed(1)}k votes';
  }
  return '$n votes';
}

List<({int season, String url})> _parseSeasonPosters(
  HomeCinemaClient client,
  dynamic v,
) {
  if (v is! List<dynamic>) return [];
  final out = <({int season, String url})>[];
  for (final x in v) {
    if (x is Map) {
      final sn = x['season'];
      final u = x['posterUrl'];
      final lk = x['posterLocalKey'];
      final season = sn is num ? sn.toInt() : int.tryParse('$sn') ?? -1;
      if (season < 0) continue;
      final local = resolveCatalogCachedImageUri(
        client,
        lk is String ? lk : null,
      );
      if (local != null) {
        out.add((season: season, url: local));
      } else {
        final abs = absolutizeTvdbArtworkUrl(u is String ? u : null);
        if (abs != null && abs.startsWith('http')) {
          out.add((season: season, url: abs));
        }
      }
    }
  }
  out.sort((a, b) => a.season.compareTo(b.season));
  return out;
}

/// True when [x] is a non-null value we should treat as authoritative on the catalog row.
bool _meaningfulCatalogValue(dynamic x) {
  if (x == null) return false;
  if (x is bool) return true;
  if (x is String) return x.trim().isNotEmpty;
  if (x is List) return x.isNotEmpty;
  if (x is Map) return x.isNotEmpty;
  if (x is num) return x == x;
  return true;
}

/// Fills gaps in [catalogItem] from bundle [meta]. **Never** overwrites a meaningful
/// catalog field — otherwise a stale on-disk detail bundle masks a fresh row after
/// rematch (library POST already merged TMDB into the catalog JSON).
Map<String, dynamic> _mergeItemWithMeta(
  Map<String, dynamic> catalogItem,
  Map<String, dynamic>? meta,
) {
  final m = Map<String, dynamic>.from(catalogItem);
  if (meta == null) return m;
  final isTv = '${m['kind'] ?? ''}'.toLowerCase() == 'tv' ||
      '${m['category'] ?? ''}'.toLowerCase() == 'tv';
  if (isTv) {
    for (final key in ['episodeTitle', 'episode_title']) {
      final incoming = meta[key];
      if (incoming is! String) continue;
      final inc = incoming.trim();
      if (inc.isEmpty || tvEpisodeHeadlineLooksLikeFilenameJunk(inc)) continue;
      final ex = m[key];
      final exStr = ex is String ? ex.trim() : '';
      if (tvEpisodeHeadlineLooksLikeFilenameJunk(exStr)) {
        m[key] = inc;
      }
    }
  }
  for (final e in meta.entries) {
    final v = e.value;
    final existing = m[e.key];
    if (_meaningfulCatalogValue(existing)) {
      continue;
    }
    if (v == null) continue;
    if (v is List && v.isEmpty) continue;
    if (v is String && v.trim().isEmpty) continue;
    if (v is Map && v.isEmpty) continue;
    m[e.key] = v;
  }
  return m;
}

Map<String, dynamic> _posterItemForHero(
  HomeCinemaClient client,
  Map<String, dynamic> display,
) {
  final copy = Map<String, dynamic>.from(display);
  final remote = copy['posterUrl'];
  if (remote is String &&
      remote.contains('image.tmdb.org') &&
      resolveCatalogPosterUri(client, copy) == remote) {
    copy['posterUrl'] = _tmdbLargerStill(remote, size: 'w780') ?? remote;
  }
  return copy;
}

/// TMDB title logo: keep a dim title visible and a spinner until the first frame
/// so the hero does not look empty while the logo URL resolves.
// CatalogHeroLogo lives in widgets/detail/detail_hero_widgets.dart

/// Detail + play for one row from `GET /api/library/catalog`.
class CatalogDetailScreen extends StatefulWidget {
  const CatalogDetailScreen({
    super.key,
    required this.client,
    required this.item,
  });

  final HomeCinemaClient client;
  final Map<String, dynamic> item;

  @override
  State<CatalogDetailScreen> createState() => _CatalogDetailScreenState();
}

class _CatalogDetailScreenState extends State<CatalogDetailScreen> {
  /// Thin bar only while calling the Home Cinema server for [libraryItemDetailBundle].
  /// Passive opens are **app-first**: on-disk detail JSON, then the catalog row as a
  /// synthetic bundle — no network unless [allowNetwork] (after rematch / re-fetch /
  /// rename / share refresh).
  bool _awaitingServer = false;
  /// Rematch / re-fetch metadata in flight from this screen.
  bool _detailMetaBusy = false;
  Set<MetadataTranslateScope> _translateScopes = {};
  bool _translateCapsAvailable = false;
  Object? _loadError;
  Map<String, dynamic>? _bundle;
  int _fetchToken = 0;
  bool _castInFlight = false;

  /// Updated when the user rematches metadata; keeps the open detail page in sync.
  late Map<String, dynamic> _catalogRow;

  PlaybackPreferences _playbackPrefs = const PlaybackPreferences();
  MediaStreamsSnapshot? _mediaStreams;
  List<Map<String, dynamic>> _movieVariants = const [];
  bool _mediaStreamsLoading = false;
  String? _mediaStreamsError;
  int _mediaStreamsToken = 0;
  Color? _screenAccent;
  late final DirectPlayResolver _playResolver =
      DirectPlayResolver(widget.client.base);
  List<LibraryRootEntry> _libraryRoots = const [];

  @override
  void dispose() {
    _fetchToken++;
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _catalogRow = Map<String, dynamic>.from(widget.item);
    _fetchBundle(allowNetwork: false);
    unawaited(_loadPlaybackOptionsContext());
    unawaited(_loadTranslateCapabilities());
    unawaited(_ensureLibraryRootsLoaded());
    // Accent sampling from posters was removed (UI hang risk). Keep shell theme.
  }

  Future<void> _ensureLibraryRootsLoaded() async {
    await _playResolver.refreshRootsFromServer(widget.client);
    final roots = await _playResolver.cachedRoots();
    if (mounted && roots.isNotEmpty) {
      setState(() => _libraryRoots = roots);
    }
  }

  bool _isRowErrored() {
    final root = _coerceRoot(_catalogRow['root']);
    final p = normalizeCatalogRelPath('${_catalogRow['path'] ?? ''}');
    if (p.isEmpty) return false;
    return catalogErroredItemsStoreFor(widget.client.base).isErrored(root, p);
  }

  String _physicalPathForRow(Map<String, dynamic> row) {
    return formatCatalogPhysicalPathFromRoots(
      _libraryRoots,
      _coerceRoot(row['root']),
      '${row['path'] ?? ''}',
    );
  }

  Widget _buildLibraryFileSection(String relPath, {required Color onBgDim}) {
    if (relPath.isEmpty) return const SizedBox.shrink();
    final kind =
        '${_catalogRow['kind'] ?? _catalogRow['category'] ?? ''}'.toLowerCase();
    if (kind != 'movie' && kind != 'tv') return const SizedBox.shrink();

    final physical = _physicalPathForRow(_catalogRow);
    final peersRaw = _catalogRow['replicaPeers'];
    final peers = <Map<String, dynamic>>[];
    if (peersRaw is List) {
      for (final p in peersRaw) {
        if (p is Map) peers.add(Map<String, dynamic>.from(p));
      }
    }
    final mp = _catalogRow['multipart'];
    String? multipartLabel;
    if (mp is Map) {
      final pi = mp['partIndex'];
      final pc = mp['partCount'];
      if (pi is num && pc is num) {
        multipartLabel = 'Part ${pi.toInt()} of ${pc.toInt()}';
      }
    }

    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (multipartLabel != null) ...[
            Text(
              multipartLabel,
              style: TextStyle(
                color: Theme.of(context).colorScheme.primary,
                fontWeight: FontWeight.w700,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 8),
          ],
          Text(
            'File location',
            style: TextStyle(
              color: onBgDim,
              fontWeight: FontWeight.w700,
              fontSize: 12,
              letterSpacing: 0.3,
            ),
          ),
          const SizedBox(height: 4),
          SelectableText(
            physical,
            style: TextStyle(
              color: onBgDim,
              fontSize: 12,
              fontFamily: 'monospace',
              height: 1.35,
            ),
          ),
          if (_isRowErrored()) ...[
            const SizedBox(height: 8),
            Text(
              'File missing or unreadable on the server.',
              style: TextStyle(
                color: Colors.orange.shade200,
                fontSize: 12,
              ),
            ),
          ],
          if (peers.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              'Replicas on other libraries',
              style: TextStyle(
                color: onBgDim,
                fontWeight: FontWeight.w700,
                fontSize: 12,
                letterSpacing: 0.3,
              ),
            ),
            const SizedBox(height: 6),
            for (final peer in peers) ...[
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: SelectableText(
                        _physicalPathForRow(peer),
                        style: TextStyle(
                          color: onBgDim,
                          fontSize: 11,
                          fontFamily: 'monospace',
                          height: 1.35,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: _detailMetaBusy
                          ? null
                          : () => unawaited(_removeReplicaPeer(peer)),
                      child: const Text('Remove'),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Future<void> _removeReplicaPeer(Map<String, dynamic> peer) async {
    final removed = await confirmAndRemoveCatalogItem(
      context: context,
      client: widget.client,
      row: peer,
      isErrored: false,
      catalogStore: CatalogLocalStore(widget.client.base),
      libraryRoots: _libraryRoots,
      onCatalogApplied: (_) {},
    );
    if (!mounted || !removed) return;
    Navigator.of(context).pop(true);
  }

  Future<void> _loadTranslateCapabilities() async {
    final caps = await fetchTranslateCapabilities(widget.client);
    if (!mounted) return;
    setState(() {
      _translateCapsAvailable = translateCapabilitiesAvailable(caps);
      _translateScopes = defaultTranslateScopesFromCapabilities(caps);
    });
  }

  Set<MetadataTranslateScope> _detailTranslateScopes() {
    if (!_translateCapsAvailable) return {};
    return tvTranslateScopesForItem(_catalogRow, _translateScopes);
  }

  Future<void> _runTranslate(MetadataTranslateScope scope) async {
    final relPath = '${_catalogRow['path'] ?? ''}';
    final root = _coerceRoot(_catalogRow['root']);
    if (scope == MetadataTranslateScope.episode && relPath.isEmpty) return;
    if (mounted) setState(() => _detailMetaBusy = true);
    try {
      final showTitleRaw =
          '${_catalogRow['tvShowTitle'] ?? _catalogRow['title'] ?? ''}'.trim();
      await translateMetadataToEnglish(
        context,
        client: widget.client,
        root: root,
        scope: scope,
        path: relPath.isNotEmpty ? relPath : null,
        tmdbTvId: catalogTmdbTvId(_catalogRow),
        showTitle: showTitleRaw.isNotEmpty ? showTitleRaw : null,
        seasonNumber: catalogSeasonNumber(_catalogRow),
        episodeNumber: catalogEpisodeNumber(_catalogRow),
        onFieldsUpdated: (fields, {source, catalogRevision}) {
          if (!mounted || fields.isEmpty) return;
          setState(() {
            _catalogRow.addAll(fields);
            final bundleMeta = _bundle?['meta'];
            if (bundleMeta is Map) {
              final m = Map<String, dynamic>.from(bundleMeta);
              m.addAll(fields);
              _bundle = {...?_bundle, 'meta': m};
            } else {
              _bundle = {
                ...?_bundle ?? _syntheticBundleFromCatalogItem(),
                'meta': {..._display, ...fields},
              };
            }
          });
        },
      );
    } finally {
      if (mounted) setState(() => _detailMetaBusy = false);
    }
  }

  Future<void> _loadPlaybackOptionsContext() async {
    if (!catalogItemIsMovieOrTv(_catalogRow)) return;
    final prefsStore = PlaybackPreferencesStore(widget.client.base);
    final splitStore = MovieVersionSplitStore(widget.client.base);
    final splitPaths = await splitStore.readPaths();
    final catalogStore = CatalogLocalStore(widget.client.base);
    final snap = await catalogStore.readSnapshot();
    final items =
        snap != null ? parseCatalogPayload(snap).items : <Map<String, dynamic>>[];
    final variants = findMovieVariants(
      catalogItems: items.isNotEmpty ? items : [_catalogRow],
      item: _catalogRow,
      splitNormPaths: splitPaths,
    );
    final loaded =
        await prefsStore.loadForItem(_catalogRow) ?? const PlaybackPreferences();
    if (!mounted) return;
    setState(() {
      _movieVariants = variants;
      _playbackPrefs = loaded;
    });
    final path = loaded.effectiveRelativePath('${_catalogRow['path'] ?? ''}');
    if (normalizeCatalogRelPath(path) !=
        normalizeCatalogRelPath('${_catalogRow['path'] ?? ''}')) {
      final root = _coerceRoot(_catalogRow['root']);
      final row = catalogRowForRelativePath(
        items.isNotEmpty ? items : [_catalogRow],
        root,
        path,
      );
      if (row != null && mounted) {
        setState(() => _catalogRow = row);
      }
    }
    unawaited(_probeMediaStreams());
  }

  Future<void> _probeMediaStreams() async {
    if (!catalogItemIsMovieOrTv(_catalogRow)) return;
    final rel = _playbackPrefs.effectiveRelativePath('${_catalogRow['path'] ?? ''}');
    if (rel.isEmpty) return;
    final t = ++_mediaStreamsToken;
    if (mounted) {
      setState(() {
        _mediaStreamsLoading = true;
        _mediaStreamsError = null;
      });
    }
    try {
      final snap = await fetchMediaStreamsSnapshot(
        widget.client,
        root: _coerceRoot(_catalogRow['root']),
        path: rel,
      );
      if (!mounted || t != _mediaStreamsToken) return;
      setState(() {
        _mediaStreams = snap;
        _mediaStreamsLoading = false;
      });
    } catch (e) {
      if (!mounted || t != _mediaStreamsToken) return;
      setState(() {
        _mediaStreams = null;
        _mediaStreamsLoading = false;
        _mediaStreamsError =
            friendlyMediaStreamsError(e) ?? 'Could not read embedded tracks.';
      });
    }
  }

  Future<void> _onPlaybackPrefsChanged(PlaybackPreferences next) async {
    setState(() => _playbackPrefs = next);
    await PlaybackPreferencesStore(widget.client.base)
        .saveForItem(_catalogRow, next);
    final root = _coerceRoot(_catalogRow['root']);
    final catalogPath = '${_catalogRow['path'] ?? ''}';
    final newPath = next.effectiveRelativePath(catalogPath);
    if (normalizeCatalogRelPath(newPath) !=
        normalizeCatalogRelPath(catalogPath)) {
      final catalogStore = CatalogLocalStore(widget.client.base);
      final snap = await catalogStore.readSnapshot();
      final items =
          snap != null ? parseCatalogPayload(snap).items : <Map<String, dynamic>>[];
      final row = catalogRowForRelativePath(
        items.isNotEmpty ? items : [_catalogRow],
        root,
        newPath,
      );
      if (row != null && mounted) {
        setState(() => _catalogRow = row);
        _fetchBundle(allowNetwork: false);
      }
    }
    if (mounted) unawaited(_probeMediaStreams());
  }

  Widget _buildPlaybackOptionsSection(String relPath, {bool dense = false}) {
    if (!catalogItemIsMovieOrTv(_catalogRow) || relPath.isEmpty) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: EdgeInsets.only(bottom: dense ? 12 : 16),
      child: PlaybackOptionsPanel(
        catalogRelativePath: relPath,
        preferences: _playbackPrefs,
        variants: _movieVariants,
        streams: _mediaStreams,
        loadingStreams: _mediaStreamsLoading,
        streamsError: _mediaStreamsError,
        dense: dense,
        onPreferencesChanged: (p) => unawaited(_onPlaybackPrefsChanged(p)),
      ),
    );
  }

  /// After server/detail-cache failures: still show whatever the catalog grid had.
  bool _catalogHasUsableOfflineDetail(Map<String, dynamic> it) {
    if (_isMusicItem(it)) return true;
    final o = '${it['overview'] ?? ''}'.trim();
    if (o.isNotEmpty) return true;
    final pk = it['posterLocalKey'];
    final pu = it['posterUrl'];
    if (pk is String && pk.trim().isNotEmpty) return true;
    if (pu is String && pu.trim().isNotEmpty) return true;
    final c = it['topCast'];
    if (c is List && c.isNotEmpty) return true;
    final gn = it['genreNames'];
    if (gn is List && gn.isNotEmpty) return true;
    final v = it['voteAverage'];
    if (v is num && v > 0) return true;
    return false;
  }

  Map<String, dynamic> _syntheticBundleFromCatalogItem() {
    final it = _catalogRow;
    return <String, dynamic>{
      'meta': Map<String, dynamic>.from(it),
      'durationSec': it['durationSec'] is num ? it['durationSec'] : null,
      'seasonPosters': it['seasonPosters'] is List
          ? List<dynamic>.from(it['seasonPosters'] as List)
          : <dynamic>[],
    };
  }

  Future<void> _fetchBundle({required bool allowNetwork}) async {
    final t = ++_fetchToken;
    if (_isMusicItem(_catalogRow)) {
      return;
    }
    final rel = '${_catalogRow['path'] ?? ''}';
    if (rel.isEmpty) {
      return;
    }
    final root = _coerceRoot(_catalogRow['root']);
    final store = CatalogLocalStore(widget.client.base);
    final snap = await store.readSnapshot();
    if (!mounted || t != _fetchToken) return;
    final catalogRev =
        snap == null ? null : parseCatalogPayload(snap).catalogRevision;
    final detailCache = DetailBundleCache(widget.client.base);

    /* Tier 1: on-disk detail bundle when revision matches the local catalog snapshot. */
    var diskHit = await detailCache.read(
      root: root,
      path: rel,
      catalogRevision: catalogRev,
    );
    /* Tier 1b: snapshot has no catalogRevision (older payloads) — still use saved bundle. */
    if (diskHit == null && catalogRev == null) {
      diskHit = await detailCache.read(
        root: root,
        path: rel,
        ignoreRevision: true,
      );
    }
    if (!mounted || t != _fetchToken) return;
    if (diskHit != null) {
      if (mounted && t == _fetchToken) {
        setState(() {
          _bundle = diskHit;
          _loadError = null;
        });
      }
      return;
    }

    /* Tier 2 (navigation): catalog row only — no server; library sync / explicit
       actions use [allowNetwork] to re-hydrate cast, duration, related titles, etc. */
    if (!allowNetwork) {
      if (mounted && t == _fetchToken) {
        setState(() {
          _bundle = _syntheticBundleFromCatalogItem();
          _loadError = null;
        });
      }
      return;
    }

    /* Tier 3: server bundle after user-driven catalog/detail invalidation. */
    if (mounted && t == _fetchToken) {
      setState(() => _awaitingServer = true);
    }
    try {
      final b = await widget.client.libraryItemDetailBundle(
        rel,
        root: root,
        refreshMeta: false,
        requestTimeout: const Duration(seconds: 120),
      );
      if (!mounted || t != _fetchToken) return;
      if (mounted && t == _fetchToken) {
        setState(() {
          _bundle = b;
          _loadError = null;
        });
      }
      if (t == _fetchToken) {
        await detailCache.write(
          root: root,
          path: rel,
          catalogRevision: catalogRev,
          bundle: b,
        );
      }
    } catch (e) {
      if (!mounted || t != _fetchToken) return;
      final stale = await detailCache.read(
        root: root,
        path: rel,
        ignoreRevision: true,
      );
      if (!mounted || t != _fetchToken) return;
      if (stale != null && mounted && t == _fetchToken) {
        setState(() {
          _bundle = stale;
          _loadError = null;
        });
        return;
      }
      try {
        final meta = await widget.client.libraryMetadata(
          rel,
          root: root,
          requestTimeout: const Duration(seconds: 60),
        );
        if (!mounted || t != _fetchToken) return;
        final fallback = <String, dynamic>{
          'meta': meta,
          'durationSec': null,
          'seasonPosters': <dynamic>[],
        };
        if (mounted && t == _fetchToken) {
          setState(() {
            _bundle = fallback;
            _loadError = null;
          });
        }
        if (t == _fetchToken) {
          await detailCache.write(
            root: root,
            path: rel,
            catalogRevision: catalogRev,
            bundle: fallback,
          );
        }
      } catch (_) {
        if (mounted && t == _fetchToken) {
          if (_catalogHasUsableOfflineDetail(_catalogRow)) {
            setState(() {
              _bundle = _syntheticBundleFromCatalogItem();
              _loadError = null;
            });
          } else {
            setState(() => _loadError = e);
          }
        }
      }
    } finally {
      if (mounted && t == _fetchToken) {
        setState(() => _awaitingServer = false);
      }
    }
  }

  Map<String, dynamic> get _display =>
      _mergeItemWithMeta(_catalogRow, _bundle?['meta'] as Map<String, dynamic>?);

  double? get _fileDurationSec {
    final v = _bundle?['durationSec'];
    if (v is num && v > 0) return v.toDouble();
    final c = _catalogRow['durationSec'];
    if (c is num && c > 0) return c.toDouble();
    final m = _bundle?['meta'] as Map<String, dynamic>?;
    final md = m?['durationSec'];
    if (md is num && md > 0) return md.toDouble();
    return null;
  }

  int? _tmdbTvShowIdForPlaylist() {
    final tid = _display['tmdbId'];
    if (tid is num && tid > 0) return tid.toInt();
    return null;
  }

  int? _tvSeasonNumberForPlaylist() {
    final s = _display['seasonNumber'] ?? _display['season'];
    if (s is num) return s.toInt();
    return int.tryParse('$s');
  }

  bool get _canBuildTvSeasonPlaylist {
    final tid = _tmdbTvShowIdForPlaylist();
    final sn = _tvSeasonNumberForPlaylist();
    return tid != null && tid > 0 && sn != null;
  }

  int? _playlistRootForTv() {
    final r = _coerceRoot(_catalogRow['root']);
    return r > 0 ? r : null;
  }

  Future<void> _launchTvSeasonPlaylist(bool useVlc) async {
    if (!_canBuildTvSeasonPlaylist) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Season playlist needs a TMDB show id and season on this row. '
            'TVDB-only matches cannot build this list yet — pick a TMDB show in Fix metadata.',
          ),
        ),
      );
      return;
    }
    final tid = _tmdbTvShowIdForPlaylist()!;
    final sn = _tvSeasonNumberForPlaylist()!;
    try {
      final ok = useVlc
          ? await launchTvSeasonPlaylistInVlc(
              widget.client,
              tmdbId: tid,
              season: sn,
              root: _playlistRootForTv(),
            )
          : await launchTvSeasonPlaylistInMpv(
              widget.client,
              tmdbId: tid,
              season: sn,
              root: _playlistRootForTv(),
            );
      if (!mounted) return;
      if (!ok) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              useVlc
                  ? 'Could not start VLC (is it installed?).'
                  : 'Could not start mpv (is it installed?).',
            ),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Playlist failed: $e')),
      );
    }
  }

  void _play({PlaybackTransportHint hint = PlaybackTransportHint.direct}) {
    unawaited(_openDefaultPlayback(transportHint: hint));
  }

  String? _castPosterUrl() {
    final row = _catalogRow;
    final local = resolveCatalogCachedImageUri(
      widget.client,
      row['posterLocalKey'] as String?,
    );
    if (local != null) return local;
    final u = row['posterUrl'];
    if (u is String && u.trim().startsWith('http')) return u.trim();
    return null;
  }

  Future<void> _playOnTv() async {
    if (_castInFlight || !mounted) return;
    final relPath = '${_catalogRow['path'] ?? ''}';
    if (relPath.isEmpty) return;
    final root = _coerceRoot(_catalogRow['root']);
    setState(() => _castInFlight = true);
    try {
      final title = '${_catalogRow['title'] ?? relPath.split('/').last}'.trim();
      final resumeSec = await castResumeSecForPlayback(
        widget.client,
        root: root,
        relativePath: relPath,
      );
      final dur = (_catalogRow['durationSec'] as num?)?.toDouble();
      await runPlayOnTv(
        context,
        widget.client,
        root: root,
        relativePath: relPath,
        title: title,
        subtitle: (_catalogRow['episodeTitle'] as String?)?.trim(),
        posterUrl: _castPosterUrl(),
        resumeSec: resumeSec,
        durationSec: dur != null && dur > 0 ? dur : null,
        catalogMeta: _catalogRow,
      );
    } finally {
      if (mounted) setState(() => _castInFlight = false);
    }
  }

  Future<void> _openDefaultPlayback({
    PlaybackTransportHint transportHint = PlaybackTransportHint.direct,
  }) async {
    final relPath = _playbackPrefs.effectiveRelativePath(
      '${_catalogRow['path'] ?? ''}',
    );
    final root = _coerceRoot(_catalogRow['root']);
    if (relPath.isEmpty) return;
    final nav = await openHomeCinemaPlayback(
      context,
      client: widget.client,
      root: root,
      relativePath: relPath,
      catalogSnapshot: _catalogRow,
      playbackPreferences: _playbackPrefs,
      playbackTransportHint: transportHint,
      onOpenTvShowHub: (ctx, meta, {initialSeasonSortKey}) =>
          openTvShowHubForMeta(
            ctx,
            widget.client,
            meta,
            initialSeasonSortKey: initialSeasonSortKey,
          ),
      onOpenTvEpisodeDetail: (ctx, meta) async {
        if (!ctx.mounted) return;
        await Navigator.of(ctx).push<void>(
          homeCinemaLibraryGateRoute<void>(
            prepare: (c) => precacheCatalogPosterForItem(
              c,
              client: widget.client,
              item: Map<String, dynamic>.from(meta),
            ),
            destinationBuilder: (c) => CatalogDetailScreen(
              client: widget.client,
              item: Map<String, dynamic>.from(meta),
            ),
          ),
        );
      },
    );
    if (!mounted) return;
    if (nav != null &&
        nav.directoryPath.isNotEmpty &&
        _metadataSiloForCatalogItem(_catalogRow) == 'tv') {
      await _openTvHubFromBreadcrumb(nav.directoryPath);
    }
  }

  Future<void> _openTvHubFromBreadcrumb(String directoryPath) async {
    final root = _coerceRoot(_catalogRow['root']);
    final showTitle =
        '${_catalogRow['tvShowTitle'] ?? _catalogRow['title'] ?? ''}'.trim();
    if (showTitle.isEmpty) return;
    try {
      final tid = (_catalogRow['tmdbId'] as num?)?.toInt();
      final scoped = await widget.client.libraryTvShowEpisodes(
        tmdbTvId: tid,
        showTitle: showTitle,
        root: root > 0 ? root : null,
      );
      final rawItems = scoped['items'];
      final items = <Map<String, dynamic>>[];
      if (rawItems is List) {
        for (final it in rawItems) {
          if (it is Map) items.add(Map<String, dynamic>.from(it));
        }
      }
      final prefix = normalizeCatalogRelPath(directoryPath);
      final eps = items.where((it) {
        final cat = '${it['category'] ?? it['kind'] ?? ''}'.toLowerCase();
        if (cat != 'tv') return false;
        if (_coerceRoot(it['root']) != root) return false;
        final p = normalizeCatalogRelPath('${it['path'] ?? ''}');
        if (p.isEmpty) return false;
        return p == prefix || p.startsWith('$prefix/');
      }).toList();
      if (!mounted) return;
      if (eps.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No catalog rows under $directoryPath.')),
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
      if (!mounted) return;
      final watchSeed = await widget.client
          .libraryPlaybackProgressList()
          .catchError((_) => <Map<String, dynamic>>[]);
      if (!mounted) return;
      await Navigator.of(context).push<void>(
        homeCinemaLibraryGateRoute<void>(
          prepare: (ctx) {
            Map<String, dynamic>? posterEp;
            for (final e in eps) {
              if (resolveCatalogPosterUri(widget.client, e) != null) {
                posterEp = e;
                break;
              }
            }
            posterEp ??= eps.isNotEmpty ? eps.first : null;
            if (posterEp == null) return Future<void>.value();
            return precacheCatalogPosterForItem(
              ctx,
              client: widget.client,
              item: posterEp,
            );
          },
          destinationBuilder: (c) => TvShowHubScreen(
            client: widget.client,
            showTitle: showTitle,
            episodes: eps,
            libraryRoot: root != 0 ? root : null,
            tmdbTvId: tmdbTvId,
            initialWatchEntries: watchSeed,
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open folder: $e')),
      );
    }
  }

  Future<void> _openExternalVlc() async {
    final relPath = '${_catalogRow['path'] ?? ''}';
    final root = _coerceRoot(_catalogRow['root']);
    if (relPath.isEmpty) return;
    await openLibraryFileInExternalVlcFromContext(
      context,
      client: widget.client,
      root: root,
      relativePath: relPath,
    );
  }

  Future<void> _markCurrentItemPlayed() async {
    final kind =
        '${_catalogRow['kind'] ?? _catalogRow['category'] ?? ''}'.toLowerCase();
    if (kind != 'movie' && kind != 'tv') return;
    final label = kind == 'tv'
        ? '${_catalogRow['title'] ?? _catalogRow['fileName'] ?? 'this episode'}'
        : '${_catalogRow['title'] ?? 'this movie'}';
    final targets = kind == 'movie'
        ? markPlayedTargetsFromMovieRow(_catalogRow)
        : [markPlayedTargetFromCatalogItem(_catalogRow)];
    await runMarkAsPlayedAction(
      context,
      client: widget.client,
      layerLabel: label,
      targets: targets,
    );
  }

  Future<void> _markCurrentItemUnplayed() async {
    final kind =
        '${_catalogRow['kind'] ?? _catalogRow['category'] ?? ''}'.toLowerCase();
    if (kind != 'movie' && kind != 'tv') return;
    final label = kind == 'tv'
        ? '${_catalogRow['title'] ?? _catalogRow['fileName'] ?? 'this episode'}'
        : '${_catalogRow['title'] ?? 'this movie'}';
    final targets = kind == 'movie'
        ? markPlayedTargetsFromMovieRow(_catalogRow)
        : [markPlayedTargetFromCatalogItem(_catalogRow)];
    await runMarkAsUnplayedAction(
      context,
      client: widget.client,
      layerLabel: label,
      targets: targets,
    );
  }

  Future<void> _openFixMetadata() async {
    final relPath = '${_catalogRow['path'] ?? ''}';
    final root = _coerceRoot(_catalogRow['root']);
    if (relPath.isEmpty) return;
    try {
      await openMetadataRematchFlow(
        context,
        client: widget.client,
        root: root,
        paths: [relPath],
        candidatePath: relPath,
        metadataSilo: _metadataSiloForCatalogItem(_catalogRow),
        localEpisodeHints: buildLocalEpisodeHintsFromCatalog(
          root: root,
          paths: [relPath],
          catalogItems: [_catalogRow],
        ),
        onCatalogUpdated: (raw) async {
          final store = CatalogLocalStore(widget.client.base);
          await store.writeSnapshot(raw);
          if (!mounted) return;
          final updated = catalogRowByPath(raw, root, relPath);
          final detailCache = DetailBundleCache(widget.client.base);
          await detailCache.delete(root: root, path: relPath);
          if (!mounted) return;
          holdMetadataApplyCatalogMerge();
          setState(() {
            if (updated != null) {
              _catalogRow = updated;
            }
            _bundle = null;
          });
          await _fetchBundle(allowNetwork: true);
        },
        onPathsMetadataBusy: (_, busy) {
          if (!mounted) return;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            setState(() => _detailMetaBusy = busy);
          });
        },
        libraryRoots: _libraryRoots,
      );
    } finally {
      if (mounted) setState(() => _detailMetaBusy = false);
    }
  }

  Future<void> _translateToEnglish() async {
    await _runTranslate(MetadataTranslateScope.episode);
  }

  Future<void> _flushMetadataCache() async {
    final relPath = '${_catalogRow['path'] ?? ''}';
    final root = _coerceRoot(_catalogRow['root']);
    if (relPath.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reset metadata cache?'),
        content: const Text(
          'Clears cached metadata for this file and marks it unmatched locally. '
          'Use Fix metadata to match again.\n\n'
          'If the filename changed outside Home Cinema, use Sync filename from disk.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Reset'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _detailMetaBusy = true);
    try {
      var flushPath = relPath;
      try {
        final pre = await preflightTvPathFromDisk(
          widget.client,
          root: root,
          paths: [relPath],
          refreshMetadataAfterRename: false,
        );
        if (pre.catalogPayload != null) {
          final store0 = CatalogLocalStore(widget.client.base);
          await store0.writeSnapshot(pre.catalogPayload!);
        }
        if (pre.resolvedPaths.isNotEmpty) {
          flushPath = pre.resolvedPaths.first.path;
        }
      } catch (_) {
        /* offline */
      }
      final raw = await enqueueUserMetadataWork(
        widget.client,
        () => widget.client.libraryMetadataFlushCache(
          root: root,
          paths: [flushPath],
        ),
      );
      final store = CatalogLocalStore(widget.client.base);
      await store.writeSnapshot(raw);
      if (!mounted) return;
      final updated = catalogRowByPath(raw, root, flushPath);
      final detailCache = DetailBundleCache(widget.client.base);
      await detailCache.delete(root: root, path: relPath);
      if (flushPath != relPath) {
        await detailCache.delete(root: root, path: flushPath);
      }
      if (!mounted) return;
      setState(() {
        if (updated != null) {
          _catalogRow = updated;
        }
        _bundle = null;
      });
      await _fetchBundle(allowNetwork: true);
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('Metadata cache reset.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('Reset metadata cache failed: $e')),
      );
    } finally {
      if (mounted) setState(() => _detailMetaBusy = false);
    }
  }

  Future<void> _autoResolveMetadata() async {
    final relPath = '${_catalogRow['path'] ?? ''}';
    final root = _coerceRoot(_catalogRow['root']);
    if (relPath.isEmpty) return;
    final silo = _metadataSiloForCatalogItem(_catalogRow);
    if (mounted) setState(() => _detailMetaBusy = true);
    try {
      var resolvePath = relPath;
      try {
        final pre = await preflightTvPathFromDisk(
          widget.client,
          root: root,
          paths: [relPath],
          refreshMetadataAfterRename: false,
        );
        if (pre.catalogPayload != null) {
          final store0 = CatalogLocalStore(widget.client.base);
          await store0.writeSnapshot(pre.catalogPayload!);
        }
        if (pre.resolvedPaths.isNotEmpty) {
          resolvePath = pre.resolvedPaths.first.path;
        }
      } catch (_) {
        /* offline */
      }
      final raw = await enqueueUserMetadataWork(
        widget.client,
        () => widget.client.libraryMetadataAutoResolve(
          root: root,
          paths: [resolvePath],
          metadataSilo: silo,
        ),
      );
      final store = CatalogLocalStore(widget.client.base);
      await store.writeSnapshot(raw);
      if (!mounted) return;
      final updated = catalogRowByPath(raw, root, resolvePath);
      final detailCache = DetailBundleCache(widget.client.base);
      await detailCache.delete(root: root, path: relPath);
      if (resolvePath != relPath) {
        await detailCache.delete(root: root, path: resolvePath);
      }
      if (!mounted) return;
      setState(() {
        if (updated != null) {
          _catalogRow = updated;
        }
        _bundle = null;
      });
      await _fetchBundle(allowNetwork: true);
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('Metadata re-fetched from filename.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('Re-fetch from filename failed: $e')),
      );
    } finally {
      if (mounted) setState(() => _detailMetaBusy = false);
    }
  }

  Future<void> _syncPathFromDisk() async {
    final relPath = '${_catalogRow['path'] ?? ''}';
    final root = _coerceRoot(_catalogRow['root']);
    if (relPath.isEmpty) return;
    if (mounted) setState(() => _detailMetaBusy = true);
    try {
      final raw = await enqueueUserMetadataWork(
        widget.client,
        () => widget.client.libraryCatalogSyncPathFromDisk(
          root: root,
          paths: [relPath],
        ),
      );
      await clearErroredStateForPaths(
        widget.client,
        resolvedPathsFromSyncResult(root, [relPath], raw),
      );
      final store = CatalogLocalStore(widget.client.base);
      final snap = await store.readSnapshot();
      Map<String, dynamic> payload = raw;
      final updated = raw['updatedItems'];
      if (updated is List &&
          updated.isNotEmpty &&
          raw['items'] is! List &&
          snap != null) {
        payload = mergeUpdatedCatalogItemsIntoSnapshot(
          snap,
          updated,
          catalogRevision: (raw['catalogRevision'] as num?)?.toInt(),
        );
      }
      await store.writeSnapshot(payload);
      if (!mounted) return;
      var row = catalogRowByPath(payload, root, relPath);
      if (row == null) {
        final results = raw['results'];
        if (results is List) {
          for (final r in results) {
            if (r is! Map) continue;
            final np = r['newPath'];
            if (np is String && np.isNotEmpty) {
              row = catalogRowByPath(payload, root, np);
              if (row != null) break;
            }
          }
        }
      }
      final detailCache = DetailBundleCache(widget.client.base);
      await detailCache.delete(root: root, path: relPath);
      final newPath = row?['path'];
      if (newPath is String && newPath.isNotEmpty && newPath != relPath) {
        await detailCache.delete(root: root, path: newPath);
      }
      if (!mounted) return;
      setState(() {
        if (row != null) {
          _catalogRow = row;
        }
        _bundle = null;
      });
      await _fetchBundle(allowNetwork: true);
      if (!mounted) return;
      final results = raw['results'];
      if (results is List) {
        final erroredStore =
            catalogErroredItemsStoreFor(widget.client.base);
        for (final r in results) {
          if (r is! Map) continue;
          if ('${r['action'] ?? ''}' != 'not_on_disk') continue;
          final p = r['path'];
          if (p is String && p.isNotEmpty) {
            await erroredStore.markErrored(
              root,
              p,
              reason: 'not_on_disk',
            );
          }
        }
      }
      if (!mounted) return;
      await showDiskSyncResultSnackBar(
        context,
        root: root,
        raw: raw,
        client: widget.client,
        catalogStore: store,
        catalogRows: [_catalogRow],
        onCatalogApplied: (payload) async {
          if (!mounted) return;
          final updatedRow =
              catalogRowByPath(payload, root, relPath) ?? row;
          if (updatedRow != null) {
            setState(() => _catalogRow = updatedRow);
          }
          await store.writeSnapshot(payload);
        },
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Sync filename from disk failed: $e')),
      );
    } finally {
      if (mounted) setState(() => _detailMetaBusy = false);
    }
  }

  Future<void> _refreshListingFromShareAfterRename() async {
    if (!mounted) return;
    try {
      final raw = await widget.client.libraryCatalogIncremental();
      if (!mounted) return;
      if (raw['unchanged'] == true) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              raw['backgroundPaused'] == true
                  ? 'Server catalog scans are paused — listing was not checked against the share.'
                  : 'Listing is already up to date with the share.',
            ),
          ),
        );
        return;
      }
      final store = CatalogLocalStore(widget.client.base);
      await store.writeSnapshot(raw);
      if (!mounted) return;
      final root = _coerceRoot(_catalogRow['root']);
      final path = '${_catalogRow['path'] ?? ''}';
      var updated =
          path.isNotEmpty ? catalogRowByPath(raw, root, path) : null;
      if (updated == null && path.isNotEmpty) {
        final stamp = _catalogRow['contentStamp'];
        if (stamp is String && stamp.isNotEmpty) {
          final items = raw['items'];
          if (items is List) {
            for (final it in items) {
              if (it is! Map) continue;
              if (_coerceRoot(it['root']) != root) continue;
              if (it['contentStamp'] == stamp) {
                updated = Map<String, dynamic>.from(it);
                break;
              }
            }
          }
        }
      }
      final detailCache = DetailBundleCache(widget.client.base);
      if (path.isNotEmpty) {
        await detailCache.delete(root: root, path: path);
      }
      final newPath = updated?['path'];
      if (newPath is String &&
          newPath.isNotEmpty &&
          newPath != path) {
        await detailCache.delete(root: root, path: newPath);
      }
      setState(() {
        if (updated != null) {
          _catalogRow = updated;
        }
        _bundle = null;
      });
      await _fetchBundle(allowNetwork: true);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Library listing refreshed from the share.'),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not refresh listing: $e')),
        );
      }
    }
  }

  Future<void> _openRenameFile() async {
    final relPath = '${_catalogRow['path'] ?? ''}';
    final root = _coerceRoot(_catalogRow['root']);
    if (relPath.isEmpty) return;
    final fn = _catalogRow['fileName'];
    late final String baseName;
    if (fn is String && fn.trim().isNotEmpty) {
      baseName = fn.trim();
    } else {
      final s = relPath.replaceAll(r'\', '/');
      final i = s.lastIndexOf('/');
      baseName = i < 0 ? s : s.substring(i + 1);
    }
    await openRenameFileDialog(
      context,
      client: widget.client,
      root: root,
      catalogPath: relPath,
      currentFileName: baseName,
      onRenamed: (raw, newFileName) async {
        final store = CatalogLocalStore(widget.client.base);
        await store.writeSnapshot(raw);
        if (!mounted) return;
        final oldNorm = normalizeCatalogRelPath(relPath);
        final slash = oldNorm.lastIndexOf('/');
        final newPath = slash < 0
            ? newFileName
            : '${oldNorm.substring(0, slash + 1)}$newFileName';
        final updated = catalogRowByPath(raw, root, newPath);
        setState(() {
          if (updated != null) {
            _catalogRow = updated;
          }
          _bundle = null;
        });
        await _fetchBundle(allowNetwork: true);
      },
      refreshLibraryListing: _refreshListingFromShareAfterRename,
    );
  }

  List<Map<String, dynamic>> _relatedMoviesFromBundle() {
    final raw = _bundle?['relatedMovies'];
    if (raw is! List<dynamic>) return [];
    final out = <Map<String, dynamic>>[];
    for (final x in raw) {
      if (x is Map) {
        final m = Map<String, dynamic>.from(x);
        final id = m['tmdbId'];
        if (id is num && id.toInt() > 0) out.add(m);
      }
    }
    return out;
  }

  Future<Map<String, dynamic>?> _findMovieRowByTmdbId(int tmdbId) async {
    final store = CatalogLocalStore(widget.client.base);
    final snap = await store.readSnapshot();
    if (snap == null) return null;
    final p = parseCatalogPayload(snap);
    for (final it in p.items) {
      if ('${it['category']}'.toLowerCase() != 'movie') continue;
      final k = '${it['kind'] ?? ''}'.toLowerCase();
      if (k == 'music_video') continue;
      final id = it['tmdbId'];
      if (id is num && id.toInt() == tmdbId) return it;
    }
    return null;
  }

  Future<void> _onRelatedMovieTap(Map<String, dynamic> rel) async {
    final id = rel['tmdbId'];
    if (id is! num || id.toInt() < 1) return;
    final tmdbId = id.toInt();
    final hit = await _findMovieRowByTmdbId(tmdbId);
    if (!mounted) return;
    if (hit != null) {
      await Navigator.of(context).push<bool?>(
        homeCinemaLibraryGateRoute<bool?>(
          prepare: (ctx) => precacheCatalogPosterForItem(
            ctx,
            client: widget.client,
            item: hit,
          ),
          destinationBuilder: (ctx) => CatalogDetailScreen(
            client: widget.client,
            item: hit,
          ),
        ),
      );
      return;
    }
    final title = '${rel['title'] ?? 'This title'}'.trim();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Not in library'),
        content: Text(
          '$title is not in your movie catalog yet.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmDeleteFile() async {
    final removed = await confirmAndRemoveCatalogItem(
      context: context,
      client: widget.client,
      row: _catalogRow,
      isErrored: _isRowErrored(),
      catalogStore: CatalogLocalStore(widget.client.base),
      libraryRoots: _libraryRoots,
      onCatalogApplied: (_) {},
    );
    if (!mounted || !removed) return;
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    if (_isMusicItem(_catalogRow)) {
      return _MusicDetailScaffold(
        client: widget.client,
        item: _catalogRow,
        onPlay: _play,
        onOpenExternalVlc: _openExternalVlc,
      );
    }

    final d = _display;
    final kind = '${d['kind'] ?? d['category'] ?? ''}'.toLowerCase();
    final title = kind == 'tv'
        ? tvEpisodePrimaryTitleForMap(d)
        : '${d['title'] ?? d['fileName'] ?? ''}';
    final overview = '${d['overview'] ?? ''}'.trim();
    final episodeOverview = '${d['episodeOverview'] ?? d['episode_overview'] ?? ''}'
        .trim();
    final episodeOverviewDistinct = kind == 'tv' &&
        episodeOverview.isNotEmpty &&
        (!overview.isNotEmpty ||
            episodeOverview.replaceAll(RegExp(r'\s+'), ' ') !=
                overview.replaceAll(RegExp(r'\s+'), ' '));
    final relatedMovies =
        kind == 'movie' ? _relatedMoviesFromBundle() : <Map<String, dynamic>>[];
    final unmatched = d['unmatched'] == true;
    final relPath = '${_catalogRow['path'] ?? ''}';
    final backdropLocal = resolveCatalogCachedImageUri(
      widget.client,
      d['backdropLocalKey'] is String ? d['backdropLocalKey'] as String : null,
    );
    final backdropRaw = d['backdropUrl'] is String ? d['backdropUrl'] as String : null;
    final backdropHttp = backdropLocal ??
        (backdropRaw != null && backdropRaw.startsWith('http')
            ? (_tmdbLargerStill(backdropRaw, size: 'w1280') ?? backdropRaw)
            : null);
    final genreNames = genreNamesList(d);
    final tagline = '${d['tagline'] ?? ''}'.trim();
    final directors = stringMetaList(d, 'directors');
    final writers = stringMetaList(d, 'writers');
    final studios = stringMetaList(d, 'studios');
    final keywords = stringMetaList(d, 'keywords');
    final imdbId = imdbIdFromMeta(d);
    final tmdbIdRaw = d['tmdbId'];
    final tmdbId = tmdbIdRaw is num
        ? tmdbIdRaw.round()
        : int.tryParse('${tmdbIdRaw ?? ''}'.trim());
    final vote = d['voteAverage'];
    final voteLabel =
        vote is num && vote > 0 ? vote.toStringAsFixed(1) : null;
    final voteCountLabel = _formatVoteCount(d['voteCount']);
    final contentRating = '${d['contentRating'] ?? ''}'.trim();
    final cast = parseTopCast(d['topCast']);
    final seasonPosters = _parseSeasonPosters(
      widget.client,
      _bundle?['seasonPosters'] ?? d['seasonPosters'],
    );
    final runtime = _runtimeLabel(d, _fileDurationSec);
    final release = _releaseSnippet(d);
    final posterItem = _posterItemForHero(widget.client, d);
    final hasPoster = resolveCatalogPosterUri(widget.client, posterItem) != null;
    final posterUri = resolveCatalogPosterUri(widget.client, posterItem);
    final logoUri = resolveCatalogLogoUri(widget.client, d);
    final episodeStillUrl =
        kind == 'tv' ? resolveEpisodeStillUri(widget.client, d) : null;
    final tvShowNameForHero =
        kind == 'tv' ? '${d['tvShowTitle'] ?? ''}'.trim() : '';

    final metaBits = <String>[];
    if (release != null) metaBits.add(release);
    if (runtime != null && runtime.isNotEmpty) metaBits.add(runtime);
    if (kind != 'tv') {
      final resolutionLabel = resolutionLabelForMovieRow(_catalogRow);
      if (resolutionLabel != null) metaBits.add(resolutionLabel);
      final ends = endsAtLabel(m: d, fileDurationSec: _fileDurationSec);
      if (ends != null) metaBits.add(ends);
    }
    final metaLine = metaBits.join(' · ');

    final tvSeason = d['seasonNumber'] ?? d['season'];
    final tvEp = d['episodeNumber'] ?? d['episode'];
    final epTitleRaw =
        '${d['episodeTitle'] ?? d['episode_title'] ?? ''}'.trim();
    final epTitle = epTitleRaw.isNotEmpty &&
            !tvEpisodeHeadlineLooksLikeFilenameJunk(epTitleRaw)
        ? epTitleRaw
        : '';
    String? episodeLine;
    if (kind == 'tv') {
      final sn = tvSeason is num ? tvSeason.toInt() : int.tryParse('$tvSeason');
      final en = tvEp is num ? tvEp.toInt() : int.tryParse('$tvEp');
      if (sn != null && en != null) {
        episodeLine =
            'S${sn.toString().padLeft(2, '0')}E${en.toString().padLeft(2, '0')}';
        if (epTitle.isNotEmpty) episodeLine = '$episodeLine · $epTitle';
      } else if (epTitle.isNotEmpty) {
        episodeLine = epTitle;
      }
    }

    const onBg = Colors.white;
    final onBgDim = Colors.white.withValues(alpha: 0.72);
    final onBgMuted = Colors.white.withValues(alpha: 0.52);
    final glass = Colors.white.withValues(alpha: 0.07);
    final glassBorder = Colors.white.withValues(alpha: 0.12);

    final topPad = MediaQuery.paddingOf(context).top + kToolbarHeight;

    final screen = Scaffold(
      backgroundColor: const Color(0xFF070A0F),
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.black.withValues(alpha: 0.35),
        foregroundColor: onBg,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        shadowColor: Colors.transparent,
        forceMaterialTransparency: true,
        actions: [
          if (relPath.isNotEmpty)
            PopupMenuButton<String>(
              tooltip: 'More',
              onSelected: (v) {
                if (v == 'mark_played') {
                  unawaited(_markCurrentItemPlayed());
                }
                if (v == 'mark_unplayed') {
                  unawaited(_markCurrentItemUnplayed());
                }
                if (v == 'fix') unawaited(_openFixMetadata());
                if (v == 'auto_resolve') unawaited(_autoResolveMetadata());
                if (v == 'flush_cache') unawaited(_flushMetadataCache());
                if (v == 'sync_disk') {
                  unawaited(_syncPathFromDisk());
                }
                if (v == 'rename') unawaited(_openRenameFile());
                if (v == 'delete') unawaited(_confirmDeleteFile());
              },
              itemBuilder: (ctx) => [
                if (kind == 'movie' || kind == 'tv') ...kWatchStatusMenuItems,
                const PopupMenuItem<String>(
                  value: 'fix',
                  child: Text('Fix metadata'),
                ),
                const PopupMenuItem<String>(
                  value: 'auto_resolve',
                  child: Text('Re-fetch from filename'),
                ),
                const PopupMenuItem<String>(
                  value: 'flush_cache',
                  child: Text('Reset metadata cache'),
                ),
                const PopupMenuItem<String>(
                  value: 'sync_disk',
                  child: Text('Sync filename from disk'),
                ),
                const PopupMenuItem<String>(
                  value: 'rename',
                  child: Text('Rename file…'),
                ),
                PopupMenuItem<String>(
                  value: 'delete',
                  child: Text(
                    _isRowErrored()
                        ? 'Remove from library…'
                        : 'Delete file…',
                    style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                  ),
                ),
              ],
            ),
          if (relPath.isNotEmpty && kind == 'tv') ...[
            IconButton(
              tooltip: _canBuildTvSeasonPlaylist
                  ? 'Season playlist in VLC'
                  : 'Season playlist (needs TMDB show id + season)',
              onPressed: () => unawaited(_launchTvSeasonPlaylist(true)),
              icon: const Icon(Icons.play_circle_outline),
            ),
            IconButton(
              tooltip: _canBuildTvSeasonPlaylist
                  ? 'Season playlist in mpv'
                  : 'Season playlist (needs TMDB show id + season)',
              onPressed: () => unawaited(_launchTvSeasonPlaylist(false)),
              icon: const Icon(Icons.play_arrow),
            ),
          ],
          if (relPath.isNotEmpty)
            IconButton(
              tooltip: 'Open in VLC (external)',
              onPressed: () => unawaited(_openExternalVlc()),
              icon: const Icon(Icons.open_in_new),
            ),
        ],
        title: Text(
          title.isEmpty ? 'Details' : title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontWeight: FontWeight.w600,
            shadows: [
              Shadow(blurRadius: 8, color: Colors.black54),
            ],
          ),
        ),
        bottom: (_awaitingServer || _detailMetaBusy)
            ? PreferredSize(
                preferredSize: Size.fromHeight(
                  _awaitingServer && _detailMetaBusy ? 4 : 2,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_awaitingServer)
                      const LinearProgressIndicator(minHeight: 2),
                    if (_detailMetaBusy)
                      LinearProgressIndicator(
                        minHeight: 2,
                        color: Theme.of(context).colorScheme.secondary,
                      ),
                  ],
                ),
              )
            : null,
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          _ImmersiveBackdropLayer(
            client: widget.client,
            backdropUrl: backdropHttp,
            posterFallbackUrl:
                backdropHttp == null ? posterUri : null,
          ),
          CustomScrollView(
            slivers: [
              SliverToBoxAdapter(child: SizedBox(height: topPad)),
              if (kind == 'tv')
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.detailHeroH,
                      AppSpacing.detailSectionV,
                      AppSpacing.detailHeroH,
                      16,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: episodeStillUrl != null
                              ? Image.network(
                                  episodeStillUrl,
                                  width: 220,
                                  height: 124,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, __, ___) =>
                                      hasPoster
                                          ? CatalogPosterImage(
                                              client: widget.client,
                                              item: posterItem,
                                              height: 300,
                                              width: 200,
                                              fit: BoxFit.cover,
                                            )
                                          : const SizedBox(
                                              width: 220,
                                              height: 124,
                                            ),
                                )
                              : hasPoster
                                  ? CatalogPosterImage(
                                      client: widget.client,
                                      item: posterItem,
                                      height: 300,
                                      width: 200,
                                      fit: BoxFit.cover,
                                    )
                                  : const SizedBox(width: 220, height: 124),
                        ),
                        const SizedBox(width: 20),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (tvShowNameForHero.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 6),
                                  child: Text(
                                    tvShowNameForHero,
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium
                                        ?.copyWith(
                                          color: onBgMuted,
                                          fontWeight: FontWeight.w700,
                                        ),
                                  ),
                                ),
                              Text(
                                title.isEmpty ? 'Details' : title,
                                style: Theme.of(context)
                                    .textTheme
                                    .headlineSmall
                                    ?.copyWith(
                                      color: onBg,
                                      fontWeight: FontWeight.w800,
                                      height: 1.15,
                                    ),
                              ),
                              if (episodeLine != null) ...[
                                const SizedBox(height: 8),
                                Text(
                                  episodeLine,
                                  style: TextStyle(
                                    color:
                                        Theme.of(context).colorScheme.primary,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 15,
                                    shadows: const [
                                      Shadow(
                                        blurRadius: 6,
                                        color: Colors.black87,
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                              const SizedBox(height: 12),
                              Text(
                                episodeOverview.isNotEmpty
                                    ? episodeOverview
                                    : (overview.isNotEmpty
                                        ? overview
                                        : 'No synopsis for this episode yet.'),
                                style: TextStyle(
                                  color: onBg.withValues(alpha: 0.92),
                                  fontSize: 15,
                                  height: 1.5,
                                ),
                              ),
                              if (metaLine.isNotEmpty) ...[
                                const SizedBox(height: 10),
                                Text(
                                  metaLine,
                                  style: TextStyle(
                                    color: onBgDim,
                                    fontSize: 13,
                                    height: 1.35,
                                  ),
                                ),
                              ],
                              if (unmatched) ...[
                                const SizedBox(height: 10),
                                Text(
                                  'Metadata may be incomplete — matched from filename only.',
                                  style: TextStyle(
                                    color: Colors.orange.shade200,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                              if (relPath.isNotEmpty) ...[
                                const SizedBox(height: 16),
                                DetailPlaybackStrip(
                                  embedded: true,
                                  playbackOptions: _buildPlaybackOptionsSection(
                                    relPath,
                                    dense: true,
                                  ),
                                  libraryFileSection: _buildLibraryFileSection(
                                    relPath,
                                    onBgDim: onBgDim,
                                  ),
                                  children: [
                                    DetailPlaybackActionButtons(
                                      children: [
                                        FilledButton.icon(
                                          onPressed: _isRowErrored() ? null : _play,
                                          icon: const Icon(
                                            Icons.play_arrow,
                                            size: 20,
                                          ),
                                          label: const Text('Play (direct SFTP)'),
                                          style: FilledButton.styleFrom(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 18,
                                              vertical: 10,
                                            ),
                                            visualDensity: VisualDensity.compact,
                                          ),
                                        ),
                                        if (!_isRowErrored())
                                          OutlinedButton.icon(
                                            onPressed: () => _play(
                                              hint: PlaybackTransportHint.serverHttp,
                                            ),
                                            icon: const Icon(
                                              Icons.dns_outlined,
                                              size: 18,
                                            ),
                                            label: const Text(
                                              'Play via server stream',
                                            ),
                                            style: OutlinedButton.styleFrom(
                                              padding: const EdgeInsets.symmetric(
                                                horizontal: 16,
                                                vertical: 10,
                                              ),
                                              visualDensity: VisualDensity.compact,
                                            ),
                                          ),
                                        OutlinedButton.icon(
                                          onPressed: _castInFlight
                                              ? null
                                              : () => unawaited(_playOnTv()),
                                          icon: _castInFlight
                                              ? const SizedBox(
                                                  width: 16,
                                                  height: 16,
                                                  child:
                                                      CircularProgressIndicator(
                                                    strokeWidth: 2,
                                                  ),
                                                )
                                              : const Icon(
                                                  Icons.cast,
                                                  size: 18,
                                                ),
                                          label: const Text('Play on TV'),
                                          style: OutlinedButton.styleFrom(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 16,
                                              vertical: 10,
                                            ),
                                            visualDensity: VisualDensity.compact,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 10),
                                    Wrap(
                                      spacing: 10,
                                      runSpacing: 8,
                                      children: [
                                        OutlinedButton.icon(
                                          onPressed: () => unawaited(
                                            _launchTvSeasonPlaylist(true),
                                          ),
                                          icon: const Icon(
                                            Icons.play_circle_outline,
                                            size: 18,
                                          ),
                                          label: const Text(
                                            'VLC playlist (season)',
                                          ),
                                          style: OutlinedButton.styleFrom(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 14,
                                              vertical: 10,
                                            ),
                                            visualDensity: VisualDensity.compact,
                                          ),
                                        ),
                                        OutlinedButton.icon(
                                          onPressed: () => unawaited(
                                            _launchTvSeasonPlaylist(false),
                                          ),
                                          icon: const Icon(
                                            Icons.play_arrow,
                                            size: 18,
                                          ),
                                          label: const Text(
                                            'mpv playlist (season)',
                                          ),
                                          style: OutlinedButton.styleFrom(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 14,
                                              vertical: 10,
                                            ),
                                            visualDensity: VisualDensity.compact,
                                          ),
                                        ),
                                      ],
                                    ),
                                    if (_loadError != null) ...[
                                      const SizedBox(height: 10),
                                      Text(
                                        'Could not load extra details: $_loadError',
                                        style: TextStyle(
                                          color: Colors.red.shade200,
                                          fontSize: 11,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ],
                              if (relPath.isNotEmpty &&
                                  catalogItemSupportsEnglishTranslation(
                                    _catalogRow,
                                  )) ...[
                                const SizedBox(height: 12),
                                TranslateScopeMenu(
                                  enabled: !_detailMetaBusy,
                                  busy: _detailMetaBusy,
                                  availableScopes: _detailTranslateScopes(),
                                  scopeOrder: tvTranslateScopeDisplayOrder,
                                  onScopeSelected: (scope) =>
                                      unawaited(_runTranslate(scope)),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              else ...[
                SliverToBoxAdapter(
                  child: DetailMetaStrip(
                    client: widget.client,
                    posterItem: hasPoster ? posterItem : null,
                    posterWidth: kind == 'movie' ? 180 : 144,
                    posterHeight: kind == 'movie' ? 270 : 216,
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.detailHeroH,
                      AppSpacing.detailSectionV,
                      AppSpacing.detailHeroH,
                      8,
                    ),
                    children: [
                      if (logoUri != null)
                        CatalogHeroLogo(
                          client: widget.client,
                          url: logoUri,
                          title: title,
                          maxHeight: 90,
                          maxWidth: math.min(
                            440,
                            MediaQuery.sizeOf(context).width * 0.9,
                          ),
                          titleColor: onBg,
                          dimmerTitleColor: onBgMuted,
                        )
                      else ...[
                        Text(
                          title.isEmpty ? 'Details' : title,
                          style: Theme.of(context)
                              .textTheme
                              .headlineSmall
                              ?.copyWith(
                                color: onBg,
                                fontWeight: FontWeight.w800,
                                height: 1.15,
                              ),
                        ),
                      ],
                      if (metaLine.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(
                          metaLine,
                          style: TextStyle(
                            color: onBgDim,
                            fontSize: 14,
                            height: 1.35,
                          ),
                        ),
                      ],
                      if (contentRating.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            border: Border.all(color: glassBorder),
                            borderRadius: BorderRadius.circular(8),
                            color: glass,
                          ),
                          child: Text(
                            contentRating,
                            style: const TextStyle(
                              color: onBg,
                              fontWeight: FontWeight.w800,
                              fontSize: 14,
                              letterSpacing: 0.3,
                            ),
                          ),
                        ),
                      ],
                      if (voteLabel != null) ...[
                        const SizedBox(height: 12),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              voteLabel,
                              style: const TextStyle(
                                color: onBg,
                                fontSize: 34,
                                fontWeight: FontWeight.w800,
                                height: 1,
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.only(
                                left: 6,
                                bottom: 6,
                              ),
                              child: Text(
                                '/ 10',
                                style: TextStyle(
                                  color: onBgMuted,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'TMDB audience score',
                                      style: TextStyle(
                                        color: onBgDim,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    if (voteCountLabel != null)
                                      Text(
                                        voteCountLabel,
                                        style: TextStyle(
                                          color: onBgMuted,
                                          fontSize: 12,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                      if (genreNames.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: genreNames
                              .map(
                                (g) => Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: glass,
                                    borderRadius: BorderRadius.circular(20),
                                    border: Border.all(color: glassBorder),
                                  ),
                                  child: Text(
                                    g,
                                    style: TextStyle(
                                      color: onBg.withValues(alpha: 0.9),
                                      fontSize: 12,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                              )
                              .toList(),
                        ),
                      ],
                      if (tagline.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Text(
                          tagline,
                          style: TextStyle(
                            fontStyle: FontStyle.italic,
                            color: onBgDim,
                            fontSize: 14,
                            height: 1.35,
                          ),
                        ),
                      ],
                      if (overview.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Text(
                          overview,
                          style: TextStyle(
                            color: onBg.withValues(alpha: 0.92),
                            fontSize: 15,
                            height: 1.5,
                          ),
                        ),
                      ],
                      if (keywords.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Text(
                          keywords.join(', '),
                          style: TextStyle(
                            color: onBgMuted,
                            fontSize: 12,
                            height: 1.4,
                          ),
                        ),
                      ],
                      if (imdbId != null ||
                          (tmdbId != null && tmdbId > 0)) ...[
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 12,
                          children: [
                            if (imdbId != null)
                              TextButton(
                                style: TextButton.styleFrom(
                                  foregroundColor: onBgDim,
                                  padding: EdgeInsets.zero,
                                  minimumSize: Size.zero,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                onPressed: () => unawaited(
                                  openExternalUrl(
                                    'https://www.imdb.com/title/$imdbId/',
                                  ),
                                ),
                                child: const Text('IMDb'),
                              ),
                            if (tmdbId != null && tmdbId > 0)
                              TextButton(
                                style: TextButton.styleFrom(
                                  foregroundColor: onBgDim,
                                  padding: EdgeInsets.zero,
                                  minimumSize: Size.zero,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                onPressed: () => unawaited(
                                  openExternalUrl(
                                    kind == 'tv'
                                        ? 'https://www.themoviedb.org/tv/$tmdbId'
                                        : 'https://www.themoviedb.org/movie/$tmdbId',
                                  ),
                                ),
                                child: const Text('TMDb'),
                              ),
                          ],
                        ),
                      ],
                      if (directors.isNotEmpty ||
                          writers.isNotEmpty ||
                          studios.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        ...[
                          if (directors.isNotEmpty)
                            _DetailCreditLine(
                              label: 'Director',
                              value: directors.join(', '),
                              labelColor: onBgMuted,
                              valueColor: onBg.withValues(alpha: 0.92),
                            ),
                          if (writers.isNotEmpty)
                            _DetailCreditLine(
                              label: 'Writer',
                              value: writers.join(', '),
                              labelColor: onBgMuted,
                              valueColor: onBg.withValues(alpha: 0.92),
                            ),
                          if (studios.isNotEmpty)
                            _DetailCreditLine(
                              label: 'Studios',
                              value: studios.join(', '),
                              labelColor: onBgMuted,
                              valueColor: onBg.withValues(alpha: 0.92),
                            ),
                        ],
                      ],
                      if (unmatched) ...[
                        const SizedBox(height: 10),
                        Text(
                          'Metadata may be incomplete — matched from filename only.',
                          style: TextStyle(
                            color: Colors.orange.shade200,
                            fontSize: 12,
                          ),
                        ),
                      ],
                      if (relPath.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        DetailPlaybackStrip(
                          embedded: true,
                          playbackOptions:
                              _buildPlaybackOptionsSection(relPath, dense: true),
                          libraryFileSection:
                              _buildLibraryFileSection(relPath, onBgDim: onBgDim),
                          children: [
                            DetailPlaybackActionButtons(
                              children: [
                                FilledButton.icon(
                                  onPressed: relPath.isEmpty || _isRowErrored()
                                      ? null
                                      : _play,
                                  icon: const Icon(Icons.play_arrow, size: 20),
                                  label: const Text('Play (direct SFTP)'),
                                  style: FilledButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 18,
                                      vertical: 10,
                                    ),
                                    visualDensity: VisualDensity.compact,
                                  ),
                                ),
                                if (!_isRowErrored())
                                  OutlinedButton.icon(
                                    onPressed: () => _play(
                                      hint: PlaybackTransportHint.serverHttp,
                                    ),
                                    icon: const Icon(
                                      Icons.dns_outlined,
                                      size: 18,
                                    ),
                                    label: const Text('Play via server stream'),
                                    style: OutlinedButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 16,
                                        vertical: 10,
                                      ),
                                      visualDensity: VisualDensity.compact,
                                    ),
                                  ),
                                if (!_isRowErrored())
                                  OutlinedButton.icon(
                                    onPressed: _castInFlight
                                        ? null
                                        : () => unawaited(_playOnTv()),
                                    icon: _castInFlight
                                        ? const SizedBox(
                                            width: 18,
                                            height: 18,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          )
                                        : const Icon(
                                            Icons.cast,
                                            size: 18,
                                          ),
                                    label: const Text('Play on TV'),
                                    style: OutlinedButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 16,
                                        vertical: 10,
                                      ),
                                      visualDensity: VisualDensity.compact,
                                    ),
                                  ),
                              ],
                            ),
                            if (_loadError != null) ...[
                              const SizedBox(height: 10),
                              Text(
                                'Could not load extra details: $_loadError',
                                style: TextStyle(
                                  color: Colors.red.shade200,
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                      if (kind == 'movie' && relPath.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Text(
                          'Metadata',
                          style: TextStyle(
                            color: onBg,
                            fontWeight: FontWeight.w700,
                            fontSize: 13,
                            letterSpacing: 0.3,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 10,
                          runSpacing: 8,
                          children: [
                            OutlinedButton.icon(
                              onPressed: _detailMetaBusy
                                  ? null
                                  : () => unawaited(_autoResolveMetadata()),
                              icon: const Icon(Icons.refresh, size: 18),
                              label: const Text('Re-fetch from filename'),
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 10,
                                ),
                                visualDensity: VisualDensity.compact,
                              ),
                            ),
                            OutlinedButton.icon(
                              onPressed: _detailMetaBusy
                                  ? null
                                  : () => unawaited(_flushMetadataCache()),
                              icon: const Icon(Icons.cached_outlined, size: 18),
                              label: const Text('Reset metadata cache'),
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 10,
                                ),
                                visualDensity: VisualDensity.compact,
                              ),
                            ),
                          ],
                        ),
                      ],
                      if (relPath.isNotEmpty &&
                          catalogItemSupportsEnglishTranslation(_catalogRow)) ...[
                        const SizedBox(height: 12),
                        TranslateScopeMenu(
                          enabled: !_detailMetaBusy,
                          busy: _detailMetaBusy,
                          availableScopes: _detailTranslateScopes(),
                          scopeOrder: tvTranslateScopeDisplayOrder,
                          onScopeSelected: (scope) =>
                              unawaited(_runTranslate(scope)),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
              if (episodeOverviewDistinct && kind != 'tv')
                SliverToBoxAdapter(
                  child: _DetailGlassSection(
                    margin: const EdgeInsets.fromLTRB(
                      AppSpacing.detailHeroH,
                      8,
                      AppSpacing.detailHeroH,
                      6,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Episode summary',
                          style: TextStyle(
                            color: onBg,
                            fontWeight: FontWeight.w700,
                            fontSize: 13,
                            letterSpacing: 0.3,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          episodeOverview,
                          style: TextStyle(
                            color: onBg.withValues(alpha: 0.92),
                            fontSize: 15,
                            height: 1.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              if (overview.isNotEmpty && kind == 'tv' && episodeOverviewDistinct)
                SliverToBoxAdapter(
                  child: _DetailGlassSection(
                    margin: EdgeInsets.fromLTRB(
                      AppSpacing.detailHeroH,
                      episodeOverviewDistinct ? 4 : 8,
                      AppSpacing.detailHeroH,
                      10,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (episodeOverviewDistinct) ...[
                          Text(
                            'Series overview',
                            style: TextStyle(
                              color: onBg,
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                              letterSpacing: 0.3,
                            ),
                          ),
                          const SizedBox(height: 10),
                        ],
                        Text(
                          overview,
                          style: TextStyle(
                            color: onBg.withValues(alpha: 0.92),
                            fontSize: 15,
                            height: 1.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              if (cast.isNotEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.detailHeroH,
                      18,
                      AppSpacing.detailHeroH,
                      12,
                    ),
                    child: CastHeadshotRow(
                      client: widget.client,
                      cast: cast,
                      avatarSize: 100,
                      itemWidth: 120,
                      height: 210,
                      nameColor: onBg,
                      roleColor: onBgMuted,
                      avatarBackground: glass,
                      titleStyle: TextStyle(
                        color: onBg,
                        fontWeight: FontWeight.w700,
                        fontSize: 18,
                      ),
                    ),
                  ),
                ),
              if (relatedMovies.isNotEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.detailHeroH,
                      18,
                      AppSpacing.detailHeroH,
                      10,
                    ),
                    child: Text(
                      'Related movies',
                      style: TextStyle(
                        color: onBg,
                        fontWeight: FontWeight.w700,
                        fontSize: 18,
                      ),
                    ),
                  ),
                ),
              if (relatedMovies.isNotEmpty)
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: 232,
                    child: ListView.separated(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpacing.detailHeroH,
                        0,
                        AppSpacing.detailHeroH,
                        12,
                      ),
                      scrollDirection: Axis.horizontal,
                      itemCount: relatedMovies.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 14),
                      itemBuilder: (context, i) {
                        final rm = relatedMovies[i];
                        final t = '${rm['title'] ?? '?'}'.trim();
                        final pu = rm['posterUrl'];
                        final poster = pu is String &&
                                (pu.startsWith('http://') ||
                                    pu.startsWith('https://'))
                            ? pu
                            : '';
                        return SizedBox(
                          width: 118,
                          child: InkWell(
                            onTap: () => unawaited(_onRelatedMovieTap(rm)),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: AspectRatio(
                                    aspectRatio: 2 / 3,
                                    child: poster.isNotEmpty
                                        ? HomeCinemaRemoteImage(
                                            client: widget.client,
                                            url: poster,
                                            fit: BoxFit.cover,
                                            fetchTimeout:
                                                const Duration(seconds: 45),
                                            placeholder: ColoredBox(
                                              color: glass,
                                              child: Icon(
                                                Icons.movie_outlined,
                                                color: onBgMuted,
                                                size: 40,
                                              ),
                                            ),
                                            error: ColoredBox(
                                              color: glass,
                                              child: Icon(
                                                Icons.movie_outlined,
                                                color: onBgMuted,
                                                size: 40,
                                              ),
                                            ),
                                          )
                                        : ColoredBox(
                                            color: glass,
                                            child: Icon(
                                              Icons.movie_outlined,
                                              color: onBgMuted,
                                              size: 40,
                                            ),
                                          ),
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  t,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  softWrap: true,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                    fontSize: 11,
                                    height: 1.25,
                                    color: onBg,
                                  ),
                                  strutStyle: const StrutStyle(
                                    fontSize: 11,
                                    height: 1.25,
                                    forceStrutHeight: true,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              if (seasonPosters.isNotEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.detailHeroH,
                      18,
                      AppSpacing.detailHeroH,
                      10,
                    ),
                    child: Text(
                      'Season posters',
                      style: TextStyle(
                        color: onBg,
                        fontWeight: FontWeight.w700,
                        fontSize: 18,
                      ),
                    ),
                  ),
                ),
              if (seasonPosters.isNotEmpty)
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: 250,
                    child: ListView.separated(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpacing.detailHeroH,
                        0,
                        AppSpacing.detailHeroH,
                        32,
                      ),
                      scrollDirection: Axis.horizontal,
                      itemCount: seasonPosters.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 14),
                      itemBuilder: (context, i) {
                        final sp = seasonPosters[i];
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: HomeCinemaRemoteImage(
                                client: widget.client,
                                url: sp.url,
                                height: 196,
                                width: 135,
                                fit: BoxFit.cover,
                                fetchTimeout: const Duration(seconds: 45),
                                error: ColoredBox(
                                  color: glass,
                                  child: const SizedBox(
                                    height: 196,
                                    width: 135,
                                    child: Icon(
                                      Icons.image_not_supported_outlined,
                                      color: onBg,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              sp.season == 0 ? 'Specials' : 'Season ${sp.season}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                height: 1.1,
                                color: onBgMuted,
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 24)),
            ],
          ),
        ],
      ),
    );
    final hosted = HomeCinemaInputHost(
      onSectionJump: LibrarySectionBridge.instance.jumpToSection,
      onBack: () => Navigator.maybePop(context),
      child: screen,
    );
    if (_screenAccent == null) return hosted;
    return Theme(
      data: themeWithPosterAccent(Theme.of(context), _screenAccent!),
      child: hosted,
    );
  }
}

/// Full-screen still + blur + gradient so the whole page sits on the artwork.
class _DetailCreditLine extends StatelessWidget {
  const _DetailCreditLine({
    required this.label,
    required this.value,
    required this.labelColor,
    required this.valueColor,
  });

  final String label;
  final String value;
  final Color labelColor;
  final Color valueColor;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: RichText(
        text: TextSpan(
          style: TextStyle(fontSize: 13, height: 1.4, color: valueColor),
          children: [
            TextSpan(
              text: '$label: ',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: labelColor,
              ),
            ),
            TextSpan(text: value),
          ],
        ),
      ),
    );
  }
}

class _ImmersiveBackdropLayer extends StatelessWidget {
  const _ImmersiveBackdropLayer({
    required this.client,
    required this.backdropUrl,
    this.posterFallbackUrl,
  });

  final HomeCinemaClient client;
  final String? backdropUrl;
  final String? posterFallbackUrl;

  @override
  Widget build(BuildContext context) {
    final primary = backdropUrl ?? posterFallbackUrl;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (primary != null &&
            (primary.startsWith('http://') || primary.startsWith('https://')))
          HomeCinemaRemoteImage(
            client: client,
            url: primary,
            fillParent: true,
            alignment: Alignment.center,
            filterQuality: FilterQuality.medium,
            fetchTimeout: const Duration(seconds: 60),
            placeholder: const ColoredBox(color: Color(0xFF070A0F)),
            error: const ColoredBox(color: Color(0xFF070A0F)),
          )
        else if (primary != null)
          const ColoredBox(color: Color(0xFF070A0F))
        else
          const ColoredBox(color: Color(0xFF070A0F)),
        if (primary != null)
          BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
            child: Container(
              color: Colors.black.withValues(alpha: 0.38),
            ),
          ),
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.black.withValues(alpha: 0.2),
                  Colors.black.withValues(alpha: 0.65),
                  Colors.black.withValues(alpha: 0.9),
                ],
                stops: const [0.0, 0.5, 1.0],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _DetailGlassSection extends StatelessWidget {
  const _DetailGlassSection({
    required this.child,
    required this.margin,
  });

  final Widget child;
  final EdgeInsets margin;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: margin,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.1),
        ),
      ),
      child: child,
    );
  }
}

class _MusicDetailScaffold extends StatelessWidget {
  const _MusicDetailScaffold({
    required this.client,
    required this.item,
    required this.onPlay,
    required this.onOpenExternalVlc,
  });

  final HomeCinemaClient client;
  final Map<String, dynamic> item;
  final VoidCallback onPlay;
  final Future<void> Function() onOpenExternalVlc;

  @override
  Widget build(BuildContext context) {
    final title = '${item['title'] ?? item['fileName'] ?? ''}';
    final overview = '${item['overview'] ?? ''}';
    final hasPoster = resolveCatalogPosterUri(client, item) != null;
    final relPath = '${item['path'] ?? ''}';

    return FadeShellScaffold(
      appBar: AppBar(
        title: Text(title.isEmpty ? 'Details' : title),
        actions: [
          if (relPath.isNotEmpty)
            IconButton(
              tooltip: 'Open in VLC (external)',
              onPressed: () => unawaited(onOpenExternalVlc()),
              icon: const Icon(Icons.open_in_new),
            ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (hasPoster)
              Center(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: CatalogPosterImage(
                    client: client,
                    item: item,
                    height: 240,
                    fit: BoxFit.contain,
                  ),
                ),
              ),
            if (hasPoster) const SizedBox(height: 16),
            Text(
              title,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 12),
            if (overview.isNotEmpty)
              Text(
                overview,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            const SizedBox(height: 28),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.icon(
                onPressed: relPath.isEmpty ? null : onPlay,
                icon: const Icon(Icons.play_arrow),
                label: const Text('Play'),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
