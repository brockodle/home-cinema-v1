import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../api/homecinema_client.dart';
import '../library/library_root.dart';
import '../storage/catalog_local_store.dart';
import 'catalog_path_display.dart';
import 'metadata_apply_coordinator.dart';
import 'tv_disk_sync_preflight.dart';
import 'user_metadata_priority.dart';

/// Shared hold so library SSE/revision sync cannot overwrite a just-applied Fix metadata row.
DateTime? metadataApplyCatalogMergeHoldUntil;

void holdMetadataApplyCatalogMerge([
  Duration hold = const Duration(seconds: 4),
]) {
  metadataApplyCatalogMergeHoldUntil = DateTime.now().add(hold);
}

bool metadataApplyCatalogMergeBlocked() {
  final until = metadataApplyCatalogMergeHoldUntil;
  return until != null && DateTime.now().isBefore(until);
}

void releaseMetadataApplyCatalogMergeHoldIfIdle() {
  if (MetadataApplyCoordinator.instance.queuedCount <= 0) {
    metadataApplyCatalogMergeHoldUntil = null;
  }
}

/// After metadata apply (especially async bulk), merge `/catalog/changes` onto the
/// local snapshot instead of downloading the full library (can fail on huge NAS catalogs).
Future<Map<String, dynamic>?> refreshCatalogAfterMetadataApply(
  HomeCinemaClient client, {
  int? serverRevision,
}) async {
  final store = CatalogLocalStore(client.base);
  final snap0 = await store.readSnapshot();
  if (snap0 == null) {
    try {
      final cat = await client.libraryCatalog(
        diskOnly: true,
        requestTimeout: const Duration(seconds: 90),
      );
      await store.writeSnapshot(cat);
      return cat;
    } catch (_) {
      return null;
    }
  }
  var snap = snap0;
  var currentRev = (snap['catalogRevision'] as num?)?.toInt() ?? 0;
  const maxAttempts = 10;
  for (var attempt = 0; attempt < maxAttempts; attempt++) {
    try {
      final changes = await client.libraryCatalogChangesSince(
        sinceRevision: currentRev,
        requestTimeout: const Duration(seconds: 30),
      );
      if (changes['unchanged'] == true) {
        final nr = (changes['catalogRevision'] as num?)?.toInt();
        final targetOk = serverRevision == null ||
            (nr != null && nr >= serverRevision);
        if (targetOk) {
          // Changelog can lag behind catalogRevision; never persist a revision-only
          // bump on stale items — that makes the client think it is synced while rows revert.
          if (serverRevision != null && nr != null && nr > currentRev) {
            try {
              final delta = await client.libraryCatalogDeltaSince(
                sinceRevision: currentRev,
                requestTimeout: const Duration(seconds: 60),
              );
              if (delta['unchanged'] != true && delta['items'] is List) {
                await store.writeSnapshot(delta);
                return delta;
              }
            } catch (_) {
              /* retry below */
            }
            if (attempt + 1 < maxAttempts) {
              await Future<void>.delayed(
                Duration(milliseconds: 200 + attempt * 150),
              );
              continue;
            }
            return null;
          }
          return snap;
        }
        if (attempt + 1 < maxAttempts) {
          await Future<void>.delayed(
            Duration(milliseconds: 200 + attempt * 150),
          );
          continue;
        }
        return snap;
      }
      if (changes['reset'] == true) {
        break;
      }
      final merged = mergeCatalogChangesIntoSnapshot(snap, changes);
      await store.writeSnapshot(merged);
      currentRev = (merged['catalogRevision'] as num?)?.toInt() ?? currentRev;
      snap = merged;
      if (serverRevision != null && currentRev < serverRevision &&
          attempt + 1 < maxAttempts) {
        await Future<void>.delayed(
          Duration(milliseconds: 200 + attempt * 150),
        );
        continue;
      }
      return merged;
    } catch (_) {
      if (attempt + 1 < maxAttempts) {
        await Future<void>.delayed(
          Duration(milliseconds: 200 + attempt * 150),
        );
        continue;
      }
    }
  }
  try {
    final cat = await client.libraryCatalog(
      diskOnly: true,
      requestTimeout: const Duration(seconds: 90),
    );
    await store.writeSnapshot(cat);
    return cat;
  } catch (e, st) {
    debugPrint('post-apply catalog refresh failed: $e\n$st');
    return null;
  }
}

/// User-readable API errors (same messaging as the library grid).
String rematchUserFacingApiError(String apiBase, Object error) {
  if (error is HomeCinemaHttpException) {
    if (error.statusCode == 404) {
      try {
        final j = jsonDecode(error.body);
        if (j is Map && j['error'] == 'unknown_job') {
          return 'The metadata apply job is no longer on the server '
              '(expired or the server restarted). Try Fix metadata again.';
        }
      } catch (_) {
        /* fall through */
      }
      return 'The server returned 404 for a Fix metadata request.\n\n'
          'For Retrieve artist profile, the server must expose '
          'POST /api/library/music/artist-profile/apply. '
          'Redeploy the latest Home Cinema server '
          '(scripts/sync-server-to-docker-server.sh) and confirm '
          '$apiBase/api/library/roots returns 200.';
    }
    if (error.statusCode == 409) {
      try {
        final j = jsonDecode(error.body);
        if (j is Map && j['message'] is String) {
          return j['message'] as String;
        }
      } catch (_) {
        /* fall through */
      }
    }
  }
  if (error is TimeoutException) {
    return 'The request timed out before the server finished.\n\n'
        'Loading rematch candidates or applying metadata can take a long time '
        '(library server, TMDB/TVDB, large catalogs). Those steps avoid short client caps where '
        'possible; if this persists, check proxies and the server log.\n\n$error';
  }
  if (error is http.ClientException) {
    return 'The HTTP connection dropped before the server finished responding.\n\n'
        'Fix metadata can run for a long time; the server may still be working — '
        'check its terminal. Try rematching a single movie or one episode first, or '
        'pause background scans. This is not the same as the server being offline.\n\n'
        '${error.message}';
  }
  final s = error.toString();
  if (s.contains('Connection reset') ||
      s.contains('Connection closed') ||
      s.contains('broken pipe') ||
      s.contains('Broken pipe')) {
    return 'The connection was reset while waiting for $apiBase.\n\n'
        'Long requests (Fix metadata, full library sync) often cause this if the '
        'socket closes early; the backend may still complete the work. Check the '
        'server log. Try applying metadata to fewer files at once.\n\nTechnical: $s';
  }
  if (s.contains('Connection refused') || s.contains('SocketException')) {
    return 'Cannot connect to the server at $apiBase.\n\n'
        'Start the Home Cinema backend on that host/port (for example '
        '`npm run dev` in the server folder), or set HOMECINEMA_BASE_URL / '
        '--dart-define=HOMECINEMA_BASE_URL=… if the API runs on another machine.\n\n'
        'Note: a port such as 50834 in the technical details is only the '
        'outgoing side of this PC’s connection, not the server’s port (often 8787).';
  }
  if (s.contains('Failed host lookup')) {
    return 'Could not resolve the server host name.\n$s';
  }
  if (s.contains('TimeoutException') || s.contains('timed out')) {
    return 'The request timed out. The server may be busy.\n$s';
  }
  return s;
}

int catalogCoerceRoot(dynamic v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse('$v') ?? 0;
}

/// Matches server [normalizeLibraryCatalogRelPath] for catalog row lookups.
String normalizeCatalogRelPath(String rel) {
  var s = rel.replaceAll(r'\', '/').trim();
  while (s.startsWith('/')) {
    s = s.substring(1);
  }
  while (s.contains('//')) {
    s = s.replaceAll('//', '/');
  }
  return s;
}

/// Finds the updated row in a catalog payload returned by [HomeCinemaClient.libraryMetadataApply].
Map<String, dynamic>? catalogRowByPath(
  Map<String, dynamic> catalogPayload,
  int root,
  String path,
) {
  final want = normalizeCatalogRelPath(path);
  final parsed = parseCatalogPayload(catalogPayload);
  for (final it in parsed.items) {
    if (catalogCoerceRoot(it['root']) != root) continue;
    if (normalizeCatalogRelPath('${it['path'] ?? ''}') == want) {
      return Map<String, dynamic>.from(it);
    }
  }
  return null;
}

String catalogBasename(String rel) {
  final s = rel.replaceAll(r'\', '/').trim();
  final i = s.lastIndexOf('/');
  return i >= 0 ? s.substring(i + 1) : s;
}

/// Rows for `POST …/metadata/apply` [`localEpisodeHints`]: same-TVDB episode fields from
/// the in-memory catalog so the server can skip TheTVDB for those (season, episode) keys.
List<Map<String, dynamic>> buildLocalEpisodeHintsFromCatalog({
  required int root,
  required List<String> paths,
  required Iterable<Map<String, dynamic>> catalogItems,
}) {
  final want = paths.map(normalizeCatalogRelPath).where((s) => s.isNotEmpty).toSet();
  if (want.isEmpty) return const [];

  final out = <Map<String, dynamic>>[];
  for (final item in catalogItems) {
    if (catalogCoerceRoot(item['root']) != root) continue;
    final p = normalizeCatalogRelPath('${item['path'] ?? ''}');
    if (p.isEmpty || !want.contains(p)) continue;
    if ('${item['source'] ?? ''}' != 'tvdb') continue;
    final tid = '${item['tvdbId'] ?? ''}'.trim();
    if (tid.isEmpty) continue;

    final et = item['episodeTitle'];
    final eo = item['episodeOverview'];
    final es = item['episodeStillUrl'];
    final title = et is String ? et.trim() : '';
    final overview = eo is String ? eo.trim() : '';
    final still = es is String ? es.trim() : '';
    if (title.isEmpty && overview.isEmpty && still.isEmpty) continue;

    out.add(<String, dynamic>{
      'path': p,
      'tvdbId': tid,
      if (title.isNotEmpty) 'episodeTitle': title,
      if (overview.isNotEmpty) 'episodeOverview': overview,
      if (still.isNotEmpty) 'episodeStillUrl': still,
    });
  }
  return out;
}

Map<String, dynamic>? _pickBodyFromCandidate(Map<String, dynamic> candidate) {
  final src = '${candidate['source'] ?? ''}';
  final idRaw = '${candidate['id'] ?? ''}';
  if (src == 'tmdb_movie' || src == 'tmdb_tv') {
    final id = int.tryParse(idRaw);
    if (id == null) return null;
    return src == 'tmdb_movie'
        ? <String, dynamic>{'source': 'tmdb_movie', 'tmdbId': id}
        : <String, dynamic>{'source': 'tmdb_tv', 'tmdbId': id};
  }
  if (src == 'tvdb') {
    final trimmed = idRaw.trim();
    if (trimmed.isEmpty) return null;
    return {'source': 'tvdb', 'tvdbId': trimmed};
  }
  if (src == 'imvdb') {
    final id = int.tryParse(idRaw);
    if (id == null) return null;
    return <String, dynamic>{'source': 'imvdb', 'imvdbVideoId': id};
  }
  if (src == 'musicbrainz') {
    final id = idRaw.trim();
    if (id.length < 10) return null;
    return <String, dynamic>{'source': 'musicbrainz', 'recordingMbid': id};
  }
  if (src == 'musicbrainz_release') {
    final id = idRaw.trim();
    if (id.length < 10) return null;
    return <String, dynamic>{
      'source': 'musicbrainz_release',
      'releaseMbid': id,
    };
  }
  if (src == 'musicbrainz_artist') {
    final id = idRaw.trim();
    if (id.length < 10) return null;
    return <String, dynamic>{
      'source': 'musicbrainz_artist',
      'artistMbid': id,
    };
  }
  return null;
}

Future<void> _rematchApplyPick(
  BuildContext parentContext,
  BuildContext dialogContext, {
  required HomeCinemaClient client,
  required int root,
  required List<String> paths,
  required Map<String, dynamic> candidate,
  String? metadataSilo,
  List<Map<String, dynamic>>? localEpisodeHints,
  Future<void> Function(Map<String, dynamic> catalogPayload)? onCatalogUpdated,
  void Function(List<String> paths, bool busy)? onPathsMetadataBusy,
}) async {
  Navigator.of(dialogContext).pop();
  if (!parentContext.mounted) {
    return;
  }
  final src = '${candidate['source'] ?? ''}';
  final pick = _pickBodyFromCandidate(candidate);
  if (pick == null) {
    if (!parentContext.mounted) return;
    final msg = src == 'tmdb_movie' || src == 'tmdb_tv'
        ? 'Invalid TMDB id.'
        : src == 'tvdb'
            ? 'Invalid TVDB id.'
            : src == 'imvdb'
                ? 'Invalid IMVDb video id.'
                : src == 'musicbrainz'
                    ? 'Invalid MusicBrainz recording id.'
                    : src == 'musicbrainz_release'
                        ? 'Invalid MusicBrainz release id.'
                        : 'Unknown source: $src';
    ScaffoldMessenger.of(parentContext).showSnackBar(
      SnackBar(content: Text(msg)),
    );
    return;
  }
  if (paths.length >= 2 && pick['source'] == 'musicbrainz') {
    if (!parentContext.mounted) return;
    ScaffoldMessenger.of(parentContext).showSnackBar(
      const SnackBar(
        content: Text(
          'Per-track MusicBrainz recording picks apply to one file. '
          'Choose a **release** candidate when fixing a whole album.',
        ),
      ),
    );
    return;
  }
  try {
    holdMetadataApplyCatalogMerge(const Duration(minutes: 30));
    await _runMetadataApplyWithProgress(
      parentContext,
      client: client,
      root: root,
      paths: paths,
      pick: pick,
      metadataSilo: metadataSilo,
      localEpisodeHints: localEpisodeHints,
      onCatalogUpdated: onCatalogUpdated,
      onPathsMetadataBusy: onPathsMetadataBusy,
    );
  } catch (e) {
    if (!parentContext.mounted) return;
    ScaffoldMessenger.of(parentContext).showSnackBar(
      SnackBar(
        content: Text(
          'Could not apply metadata.\n'
          '${rematchUserFacingApiError(client.base, e)}',
        ),
      ),
    );
  }
}

Future<void> _applyArtistProfilePick(
  BuildContext parentContext,
  BuildContext dialogContext, {
  required HomeCinemaClient client,
  required String pathArtist,
  required List<String> paths,
  required Map<String, dynamic> candidate,
  Future<void> Function(Map<String, dynamic> catalogPayload)? onCatalogUpdated,
  void Function(List<String> paths, bool busy)? onPathsMetadataBusy,
}) async {
  Navigator.of(dialogContext).pop();
  final pick = _pickBodyFromCandidate(candidate);
  if (pick == null || pick['source'] != 'musicbrainz_artist') {
    if (!parentContext.mounted) return;
    ScaffoldMessenger.of(parentContext).showSnackBar(
      const SnackBar(content: Text('Invalid MusicBrainz artist id.')),
    );
    return;
  }
  final mbid = '${pick['artistMbid'] ?? ''}'.trim();
  if (mbid.length < 10) {
    if (!parentContext.mounted) return;
    ScaffoldMessenger.of(parentContext).showSnackBar(
      const SnackBar(content: Text('Invalid MusicBrainz artist id.')),
    );
    return;
  }

  var showingProgress = false;
  try {
    holdMetadataApplyCatalogMerge(const Duration(minutes: 30));
    onPathsMetadataBusy?.call(paths, true);
    if (parentContext.mounted) {
      showingProgress = true;
      unawaited(
        showDialog<void>(
          context: parentContext,
          barrierDismissible: false,
          builder: (progressCtx) => PopScope(
            canPop: false,
            child: AlertDialog(
              content: Row(
                children: [
                  const SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Text('Fetching artist profile for $pathArtist…'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);
    }
    client.invalidateMusicArtistMeta(mbid);
    final applied = await MetadataApplyCoordinator.instance.enqueue(
      () => client.libraryMusicArtistProfileApply(
        pathArtist: pathArtist,
        artistMbid: mbid,
        paths: paths,
      ),
    );
    final cb = onCatalogUpdated;
    if (cb != null) {
      await cb(applied);
    }
    if (parentContext.mounted) {
      ScaffoldMessenger.of(parentContext).showSnackBar(
        SnackBar(
          content: Text('Updated artist profile for $pathArtist.'),
        ),
      );
    }
  } catch (e) {
    if (parentContext.mounted) {
      ScaffoldMessenger.of(parentContext).showSnackBar(
        SnackBar(
          content: Text(
            'Could not retrieve artist profile.\n'
            '${rematchUserFacingApiError(client.base, e)}',
          ),
        ),
      );
    }
  } finally {
    if (showingProgress && parentContext.mounted) {
      Navigator.of(parentContext).pop();
    }
    onPathsMetadataBusy?.call(paths, false);
    releaseMetadataApplyCatalogMergeHoldIfIdle();
  }
}

List<Map<String, dynamic>> _coerceCandidateList(dynamic raw) {
  if (raw is! List) return [];
  final list = <Map<String, dynamic>>[];
  for (final e in raw) {
    if (e is Map<String, dynamic>) {
      list.add(e);
    } else if (e is Map) {
      list.add(Map<String, dynamic>.from(e));
    }
  }
  return list;
}

class _MetadataRematchDialog extends StatefulWidget {
  const _MetadataRematchDialog({
    required this.parentContext,
    required this.dialogContext,
    required this.client,
    required this.root,
    required this.paths,
    required this.candidatePath,
    this.musicVideoOnly = false,
    this.metadataSilo,
    this.musicAlbumReleaseContext = false,
    this.artistProfilePick = false,
    this.pathArtist,
    this.localEpisodeHints,
    this.onCatalogUpdated,
    this.onPathsMetadataBusy,
    this.libraryRoots = const [],
  });

  final BuildContext parentContext;
  final BuildContext dialogContext;
  final HomeCinemaClient client;
  final int root;
  final List<String> paths;
  final String candidatePath;
  /// When true, candidates and quick search use IMVDb only (legacy; prefer [metadataSilo] `music_video`).
  final bool musicVideoOnly;
  /// `movie` | `tv` | `music` | `music_video` — one metadata provider for this dialog.
  final String? metadataSilo;
  /// Manual Fanart/Wikidata profile pick (MusicBrainz artist search + catalog stamp).
  final bool artistProfilePick;
  /// Folder artist name for [artistProfilePick] apply.
  final String? pathArtist;
  /// Album browser / album row: use MusicBrainz **release** search even for a single file.
  final bool musicAlbumReleaseContext;
  final List<Map<String, dynamic>>? localEpisodeHints;
  final Future<void> Function(Map<String, dynamic> catalogPayload)? onCatalogUpdated;
  final void Function(List<String> paths, bool busy)? onPathsMetadataBusy;
  final List<LibraryRootEntry> libraryRoots;

  @override
  State<_MetadataRematchDialog> createState() => _MetadataRematchDialogState();
}

class _MetadataRematchDialogState extends State<_MetadataRematchDialog> {
  static const Duration _debounceDelay = Duration(milliseconds: 350);

  final TextEditingController _searchController = TextEditingController();
  final ScrollController _rematchPathScrollController = ScrollController();
  Timer? _debounce;
  bool _suppressSearchListener = false;
  int _searchGeneration = 0;
  int _initialLoadGeneration = 0;

  bool _initialLoading = true;
  Object? _initialError;
  String _kind = '';
  List<Map<String, dynamic>> _candidates = [];

  bool _searchLoading = false;
  String? _searchError;

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_onSearchChanged);
    unawaited(_loadInitial());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.removeListener(_onSearchChanged);
    _searchController.dispose();
    _rematchPathScrollController.dispose();
    super.dispose();
  }

  /// One API per silo when set; otherwise infer from parsed file kind (TMDB vs TVDB).
  String? get _effectiveMetadataSilo =>
      widget.metadataSilo?.trim().toLowerCase().isNotEmpty == true
          ? widget.metadataSilo!.trim().toLowerCase()
          : (widget.musicVideoOnly ? 'music_video' : null);

  /// MusicBrainz **release** search + apply (multi-track, or single-track from album UI).
  bool get _musicAlbumMode =>
      _effectiveMetadataSilo == 'music' &&
      (widget.musicAlbumReleaseContext || widget.paths.length >= 2);

  String get _searchFieldLabel {
    switch (_effectiveMetadataSilo) {
      case 'music_video':
        return 'Search IMVDb';
      case 'movie':
        return 'Search TMDB (movies)';
      case 'tv':
        return 'Search TheTVDB';
      case 'music':
        return _musicAlbumMode
            ? 'Search MusicBrainz (releases)'
            : 'Search MusicBrainz';
      case 'music_artist':
        return 'Search MusicBrainz (artists)';
      default:
        break;
    }
    switch (_kind) {
      case 'tv':
        return 'Search TheTVDB';
      default:
        return 'Search TMDB (movies)';
    }
  }

  String get _candidatesFooterLine {
    switch (_effectiveMetadataSilo) {
      case 'music_video':
        return 'Results from IMVDb (updates as you type)';
      case 'movie':
        return 'Results from TMDB (updates as you type)';
      case 'tv':
        return 'Results from TheTVDB (updates as you type)';
      case 'music':
        return _musicAlbumMode
            ? 'Results from MusicBrainz releases (updates as you type)'
            : 'Results from MusicBrainz (updates as you type)';
      case 'music_artist':
        return 'Results from MusicBrainz artists (updates as you type)';
      default:
        break;
    }
    return _kind == 'tv'
        ? 'Results from TheTVDB (updates as you type)'
        : 'Results from TMDB (updates as you type)';
  }

  /// Path context for rematch (one file, or folder context when fixing a whole show).
  String get _rematchPathDisplay {
    String pathPrefix(String rel) =>
        formatCatalogPhysicalPathFromRoots(widget.libraryRoots, widget.root, rel);
    if (widget.artistProfilePick) {
      final name = widget.pathArtist?.trim() ?? '';
      final n = widget.paths.length;
      final prefix = widget.root != 0
          ? '${pathPrefix(widget.candidatePath)}\n'
          : '';
      return name.isEmpty
          ? '$prefix$n track${n == 1 ? '' : 's'}'
          : '$prefix$name · $n track${n == 1 ? '' : 's'}';
    }
    final p = normalizeCatalogRelPath(widget.candidatePath);
    if (p.isEmpty) {
      return widget.candidatePath.trim().isEmpty
          ? '(no path)'
          : widget.candidatePath.replaceAll(r'\', '/').trim();
    }
    final physical = pathPrefix(p);
    if (_musicAlbumMode) {
      final n = widget.paths.length;
      return '$physical · $n track${n == 1 ? '' : 's'} in this album — '
          'pick a MusicBrainz release to refresh metadata';
    }
    if (widget.paths.length >= 2) {
      final segs = p.split('/');
      if (segs.length >= 2) {
        final folder = segs.sublist(0, segs.length - 1).join('/');
        return '$physical\n$folder/ · ${widget.paths.length} episodes '
            '(search uses series folder, not filenames)';
      }
    }
    return physical;
  }

  Future<void> _loadInitial() async {
    final loadGen = ++_initialLoadGeneration;
    setState(() {
      _initialLoading = true;
      _initialError = null;
    });
    try {
      final data = await _fetchCandidatesData();
      if (!mounted || loadGen != _initialLoadGeneration) return;
      if (data['ok'] != true) {
        setState(() {
          _initialLoading = false;
          _initialError = data['error'] ?? 'No results';
        });
        return;
      }
      final hint = '${data['searchHint'] ?? ''}'.trim();
      final candidates = _coerceCandidateList(data['candidates']);
      setState(() {
        _initialLoading = false;
        _kind = '${data['kind'] ?? ''}'.trim();
        _candidates = candidates;
      });
      _suppressSearchListener = true;
      _searchController.text =
          hint.isNotEmpty ? hint : catalogBasename(widget.candidatePath);
      _suppressSearchListener = false;
    } catch (e) {
      if (!mounted || loadGen != _initialLoadGeneration) return;
      setState(() {
        _initialLoading = false;
        _initialError = e;
      });
    }
  }

  Future<Map<String, dynamic>> _fetchCandidatesData({String? searchQuery}) async {
    final q = searchQuery?.trim();
    return widget.client.libraryMetadataCandidates(
      widget.candidatePath,
      root: widget.root,
      searchQuery: q != null && q.length >= 2 ? q : null,
      metadataSilo: _effectiveMetadataSilo,
      albumPaths: _musicAlbumMode ? widget.paths : null,
      musicAlbumReleaseContext: widget.musicAlbumReleaseContext,
    );
  }

  void _onSearchChanged() {
    if (_suppressSearchListener) return;
    _debounce?.cancel();
    final t = _searchController.text;
    _debounce = Timer(_debounceDelay, () {
      if (!mounted) return;
      unawaited(_runSearch(t));
    });
  }

  Future<void> _runSearch(String raw) async {
    final searchGen = ++_searchGeneration;
    if (!mounted) return;
    setState(() {
      _searchLoading = true;
      _searchError = null;
    });
    try {
      final data = await _fetchCandidatesData(searchQuery: raw);
      if (!mounted || searchGen != _searchGeneration) return;
      if (data['ok'] != true) {
        setState(() {
          _searchLoading = false;
          _searchError = '${data['error'] ?? 'search_failed'}';
        });
        return;
      }
      final candidates = _coerceCandidateList(data['candidates']);
      setState(() {
        _searchLoading = false;
        _candidates = candidates;
        _searchError = null;
        _kind = '${data['kind'] ?? _kind}'.trim();
      });
    } catch (e) {
      if (!mounted || searchGen != _searchGeneration) return;
      setState(() {
        _searchLoading = false;
        _searchError = rematchUserFacingApiError(widget.client.base, e);
      });
    }
  }

  Widget _candidateTile(Map<String, dynamic> c) {
    final src = '${c['source'] ?? ''}';
    final sub = c['sublabel'];
    final subStr = sub == null ? '' : '$sub'.trim();
    final matchPct = c['matchPercent'];
    final matchStr = matchPct is num ? '${matchPct.round()}% match' : null;
    final subtitleParts = <String>[
      if (subStr.isNotEmpty) subStr,
      if (matchStr != null) matchStr,
      if (src.isNotEmpty) src,
    ];
    return ListTile(
      dense: true,
      title: Text(
        '${c['label'] ?? '?'}',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        subtitleParts.join(' · '),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      onTap: () {
        if (widget.artistProfilePick) {
          final artist = widget.pathArtist?.trim() ?? '';
          if (artist.isEmpty) return;
          unawaited(
            _applyArtistProfilePick(
              widget.parentContext,
              widget.dialogContext,
              client: widget.client,
              pathArtist: artist,
              paths: widget.paths,
              candidate: c,
              onCatalogUpdated: widget.onCatalogUpdated,
              onPathsMetadataBusy: widget.onPathsMetadataBusy,
            ),
          );
          return;
        }
        unawaited(
          _rematchApplyPick(
            widget.parentContext,
            widget.dialogContext,
            client: widget.client,
            root: widget.root,
            paths: widget.paths,
            candidate: c,
            metadataSilo: _effectiveMetadataSilo,
            localEpisodeHints: widget.localEpisodeHints,
            onCatalogUpdated: widget.onCatalogUpdated,
            onPathsMetadataBusy: widget.onPathsMetadataBusy,
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final String searchFieldHint;
    switch (_effectiveMetadataSilo) {
      case 'music_video':
        searchFieldHint = 'Artist / song (IMVDb)';
        break;
      case 'movie':
        searchFieldHint = 'Type a movie title (TMDB)';
        break;
      case 'tv':
        searchFieldHint = 'Type a show name (TheTVDB)';
        break;
      case 'music':
        searchFieldHint = _musicAlbumMode
            ? 'Album or artist (MusicBrainz releases)'
            : 'Artist / track (MusicBrainz)';
        break;
      case 'music_artist':
        searchFieldHint = 'Artist name (MusicBrainz)';
        break;
      default:
        searchFieldHint = _kind == 'tv'
            ? 'Type a show name (TheTVDB)'
            : 'Type a movie title (TMDB)';
    }
    return AlertDialog(
      title: Text(
        widget.artistProfilePick
            ? 'Retrieve artist profile'
            : 'Rematch metadata',
      ),
      content: SizedBox(
        width: 440,
        height: 520,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 120),
              child: Scrollbar(
                controller: _rematchPathScrollController,
                thumbVisibility: true,
                child: SingleChildScrollView(
                  controller: _rematchPathScrollController,
                  primary: false,
                  child: SelectableText(
                    _rematchPathDisplay,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontFamily: 'monospace',
                      fontSize: 13,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              widget.artistProfilePick
                  ? 'Search MusicBrainz for the correct artist. Applying fetches a Fanart portrait '
                      'and Wikidata bio, then stamps the MusicBrainz artist ID and portrait on all '
                      'tracks for this folder artist.'
                  : _musicAlbumMode
                  ? 'Choose the MusicBrainz release that matches this album. '
                      'Applying maps release tracks onto your files (order and titles; one file is enough when the album has a single track).'
                  : widget.paths.length >= 2 && _kind == 'tv'
                      ? 'The server resolves one sample file on the server, but series search uses the folder layout from the path (not individual episode filenames).'
                      : _effectiveMetadataSilo == 'music_video'
                          ? 'Music video rematch uses IMVDb only. The server still reads this file path from the server for context.'
                          : _effectiveMetadataSilo == 'movie'
                              ? 'Movies rematch uses The Movie Database (TMDB) only.'
                              : _effectiveMetadataSilo == 'tv'
                                  ? 'TV rematch uses TheTVDB only.'
                                  : _effectiveMetadataSilo == 'music'
                                      ? 'This is a per-file MusicBrainz recording search. '
                                          'For release search (including single-track albums), use Fix metadata from an album row or album card in the Music library.'
                                      : _effectiveMetadataSilo == 'music_artist'
                                          ? 'Artist rematch uses MusicBrainz. The folder artist name from your library path is used for search; applying sets the MusicBrainz artist ID on all tracks for this artist.'
                                          : 'Fix metadata uses this path on the share when resolving the file and searching TMDB/TVDB.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            if (_initialLoading) ...[
              const LinearProgressIndicator(minHeight: 8),
              const SizedBox(height: 12),
              Text(
                widget.artistProfilePick
                    ? 'Searching MusicBrainz artists…'
                    : _effectiveMetadataSilo == 'music_video'
                    ? 'Reading file + searching IMVDb…'
                    : _effectiveMetadataSilo == 'movie'
                        ? 'Reading file + searching TMDB…'
                        : _effectiveMetadataSilo == 'tv'
                            ? 'Reading file + searching TheTVDB…'
                            : _effectiveMetadataSilo == 'music'
                                ? 'Reading path + searching MusicBrainz…'
                                : _effectiveMetadataSilo == 'music_artist'
                                    ? 'Reading path + searching MusicBrainz artists…'
                                    : 'Reading file + searching TMDB/TVDB…',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium,
              ),
            ] else if (_initialError != null) ...[
              Expanded(
                child: SingleChildScrollView(
                  child: SelectableText(
                    _initialError is String
                        ? _initialError! as String
                        : rematchUserFacingApiError(
                            widget.client.base,
                            _initialError!,
                          ),
                    style: TextStyle(
                      color: theme.colorScheme.onSurface,
                      fontSize: 13,
                    ),
                  ),
                ),
              ),
            ] else ...[
              TextField(
                controller: _searchController,
                decoration: InputDecoration(
                  labelText: _searchFieldLabel,
                  hintText: searchFieldHint,
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => unawaited(_runSearch(_searchController.text)),
              ),
              const SizedBox(height: 8),
              if (_searchLoading)
                const LinearProgressIndicator(minHeight: 3),
              if (_searchError != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    _searchError!,
                    style: TextStyle(
                      fontSize: 12,
                      color: theme.colorScheme.error,
                    ),
                  ),
                ),
              Text(
                _candidatesFooterLine,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 4),
              Expanded(
                child: _candidates.isEmpty
                    ? Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          _searchController.text.trim().length < 2
                              ? 'Type at least 2 characters to refine results.'
                              : 'No matches — try different words.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      )
                    : ListView(
                        children: _candidates.map(_candidateTile).toList(),
                      ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(widget.dialogContext).pop(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}

const _libraryRootsDeployHint =
    'Redeploy the latest Home Cinema server '
    '(scripts/sync-server-to-docker-server.sh) and confirm '
    'GET /api/library/roots returns 200.';

/// Returns false when the server is too old to expose library roots (404).
Future<bool> probeLibraryRootsEndpoint(HomeCinemaClient client) async {
  try {
    await client.libraryRoots();
    return true;
  } on HomeCinemaHttpException catch (e) {
    if (e.statusCode == 404) return false;
    rethrow;
  }
}

Future<bool> ensureLibraryRootsForMetadataFlow(
  BuildContext context, {
  required HomeCinemaClient client,
}) async {
  try {
    if (await probeLibraryRootsEndpoint(client)) return true;
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(rematchUserFacingApiError(client.base, e)),
          duration: const Duration(seconds: 12),
        ),
      );
    }
    return false;
  }
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'This server does not expose GET /api/library/roots (404).\n\n'
          '$_libraryRootsDeployHint',
        ),
        duration: const Duration(seconds: 14),
      ),
    );
  }
  return false;
}

/// POST route probe — 400 means the handler exists; 404 means an old server build.
Future<bool> probeMusicArtistProfileApplyEndpoint(HomeCinemaClient client) async {
  try {
    final uri = Uri.parse('${client.base}/api/library/music/artist-profile/apply');
    final r = await http.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: '{}',
    );
    return r.statusCode != 404;
  } catch (_) {
    return true;
  }
}

Future<bool> ensureMusicArtistProfileApplyForMetadataFlow(
  BuildContext context, {
  required HomeCinemaClient client,
}) async {
  if (!await ensureLibraryRootsForMetadataFlow(context, client: client)) {
    return false;
  }
  if (await probeMusicArtistProfileApplyEndpoint(client)) return true;
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'This server does not expose POST /api/library/music/artist-profile/apply (404).\n\n'
          '$_libraryRootsDeployHint',
        ),
        duration: const Duration(seconds: 14),
      ),
    );
  }
  return false;
}

Future<bool> _resolveServerBackgroundAlreadyPaused(
  HomeCinemaClient client, {
  bool? serverBackgroundAlreadyPaused,
}) async {
  if (serverBackgroundAlreadyPaused != null) {
    return serverBackgroundAlreadyPaused;
  }
  try {
    final m = await client.libraryCatalogBackgroundPauseGet();
    return m['paused'] == true;
  } catch (_) {
    return false;
  }
}

/// Right-click / “Retrieve artist profile”: MusicBrainz artist search + Fanart/Wikidata apply.
Future<void> openMusicArtistProfilePickFlow(
  BuildContext context, {
  required HomeCinemaClient client,
  required int root,
  required List<String> paths,
  required String candidatePath,
  required String pathArtist,
  bool? serverBackgroundAlreadyPaused,
  Future<void> Function(Map<String, dynamic> catalogPayload)? onCatalogUpdated,
  void Function(List<String> paths, bool busy)? onPathsMetadataBusy,
  List<LibraryRootEntry> libraryRoots = const [],
}) async {
  if (paths.isEmpty || pathArtist.trim().isEmpty) return;
  if (!await ensureMusicArtistProfileApplyForMetadataFlow(
    context,
    client: client,
  )) {
    return;
  }
  final alreadyPaused = await _resolveServerBackgroundAlreadyPaused(
    client,
    serverBackgroundAlreadyPaused: serverBackgroundAlreadyPaused,
  );
  await withUserMetadataPriority(
    client,
    () => showDialog<void>(
      context: context,
      builder: (dialogCtx) {
        return _MetadataRematchDialog(
          parentContext: context,
          dialogContext: dialogCtx,
          client: client,
          root: root,
          paths: paths,
          candidatePath: candidatePath,
          metadataSilo: 'music_artist',
          artistProfilePick: true,
          pathArtist: pathArtist,
          onCatalogUpdated: onCatalogUpdated,
          onPathsMetadataBusy: onPathsMetadataBusy,
          libraryRoots: libraryRoots,
        );
      },
    ),
    serverAlreadyPaused: alreadyPaused,
  );
}

/// Right-click / “Fix metadata”: choose a candidate, POST apply, optional local follow-up.
Future<void> openMetadataRematchFlow(
  BuildContext context, {
  required HomeCinemaClient client,
  required int root,
  required List<String> paths,
  required String candidatePath,
  bool musicVideoOnly = false,
  String? metadataSilo,
  bool musicAlbumReleaseContext = false,
  List<Map<String, dynamic>>? localEpisodeHints,
  bool? serverBackgroundAlreadyPaused,
  Future<void> Function(Map<String, dynamic> catalogPayload)? onCatalogUpdated,
  void Function(List<String> paths, bool busy)? onPathsMetadataBusy,
  List<LibraryRootEntry> libraryRoots = const [],
}) async {
  if (paths.isEmpty) return;
  if (!await ensureLibraryRootsForMetadataFlow(context, client: client)) {
    return;
  }
  final alreadyPaused = await _resolveServerBackgroundAlreadyPaused(
    client,
    serverBackgroundAlreadyPaused: serverBackgroundAlreadyPaused,
  );
  await withUserMetadataPriority(
    client,
    () => showDialog<void>(
      context: context,
      builder: (dialogCtx) {
        return _MetadataRematchDialog(
          parentContext: context,
          dialogContext: dialogCtx,
          client: client,
          root: root,
          paths: paths,
          candidatePath: candidatePath,
          musicVideoOnly: musicVideoOnly,
          metadataSilo: metadataSilo,
          musicAlbumReleaseContext: musicAlbumReleaseContext,
          localEpisodeHints: localEpisodeHints,
          onCatalogUpdated: onCatalogUpdated,
          onPathsMetadataBusy: onPathsMetadataBusy,
          libraryRoots: libraryRoots,
        );
      },
    ),
    serverAlreadyPaused: alreadyPaused,
  );
}

Future<void> _runMetadataApplyWithProgress(
  BuildContext context, {
  required HomeCinemaClient client,
  required int root,
  required List<String> paths,
  required Map<String, dynamic> pick,
  String? metadataSilo,
  List<Map<String, dynamic>>? localEpisodeHints,
  Future<void> Function(Map<String, dynamic> catalogPayload)? onCatalogUpdated,
  void Function(List<String> paths, bool busy)? onPathsMetadataBusy,
}) async {
  try {
    holdMetadataApplyCatalogMerge(const Duration(minutes: 30));
    onPathsMetadataBusy?.call(paths, true);
    var applyPaths = paths;
    final silo = metadataSilo?.trim().toLowerCase();
    if (silo == 'tv') {
      try {
        final pre = await preflightTvPathFromDisk(
          client,
          root: root,
          paths: paths,
        );
        if (pre.catalogPayload != null) {
          try {
            await onCatalogUpdated?.call(pre.catalogPayload!);
          } catch (e) {
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('Could not refresh catalog: $e')),
              );
            }
          }
        }
        if (pre.resolvedPaths.isNotEmpty) {
          applyPaths = [for (final t in pre.resolvedPaths) t.path];
        }
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Disk sync skipped — applying with catalog paths.\n$e',
              ),
            ),
          );
        }
      }
    }
    Map<String, dynamic> start;
    try {
      start = await withUserMetadataPriority(
        client,
        () => MetadataApplyCoordinator.instance.applyAsyncStart(
          client: client,
          root: root,
          paths: applyPaths,
          pick: pick,
          localEpisodeHints: localEpisodeHints,
        ),
      );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Could not start metadata apply.\n'
              '${rematchUserFacingApiError(client.base, e)}',
            ),
          ),
        );
      }
      return;
    }
    if (start['ok'] != true) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Could not start apply: ${start['error'] ?? start}',
            ),
          ),
        );
      }
      return;
    }
    final jobId = '${start['jobId'] ?? ''}'.trim();
    if (jobId.isEmpty) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Server did not return an apply job id — try Fix metadata again.',
            ),
          ),
        );
      }
      return;
    }

    if (!context.mounted) {
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _MetadataApplyProgressDialog(
        client: client,
        jobId: jobId,
        paths: paths,
        onCatalogUpdated: onCatalogUpdated,
        onPathsMetadataBusy: onPathsMetadataBusy,
      ),
    );
    if (ok == true && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            paths.length > 1
                ? (pick['source'] == 'musicbrainz_release'
                    ? 'Updated metadata for ${paths.length} tracks from the release.'
                    : 'Updated metadata for ${paths.length} episodes.')
                : 'Updated metadata for this title.',
          ),
        ),
      );
    }
  } finally {
    onPathsMetadataBusy?.call(paths, false);
    releaseMetadataApplyCatalogMergeHoldIfIdle();
  }
}

class _MetadataApplyProgressDialog extends StatefulWidget {
  const _MetadataApplyProgressDialog({
    required this.client,
    required this.jobId,
    required this.paths,
    this.onCatalogUpdated,
    this.onPathsMetadataBusy,
  });

  final HomeCinemaClient client;
  final String jobId;
  final List<String> paths;
  final Future<void> Function(Map<String, dynamic> catalogPayload)? onCatalogUpdated;
  final void Function(List<String> paths, bool busy)? onPathsMetadataBusy;

  @override
  State<_MetadataApplyProgressDialog> createState() =>
      _MetadataApplyProgressDialogState();
}

class _MetadataApplyProgressDialogState extends State<_MetadataApplyProgressDialog> {
  int _done = 0;
  int _total = 0;
  String? _state;
  int? _queuePosition;
  String? _stepMessage;
  String? _error;
  bool _savingStuck = false;
  bool _longRunning = false;
  late final DateTime _startedAt;
  Timer? _elapsedTicker;

  @override
  void initState() {
    super.initState();
    _startedAt = DateTime.now();
    _elapsedTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || _error != null) return;
      setState(() {});
    });
    _poll();
  }

  @override
  void dispose() {
    _elapsedTicker?.cancel();
    super.dispose();
  }

  String _formatElapsed(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    if (m > 0) return '${m}m ${s}s';
    return '${s}s';
  }

  String _statusLine() {
    final st = _state ?? '';
    if (_longRunning && _error == null) {
      return 'Still waiting on NAS…';
    }
    if (st == 'queued') {
      final pos = _queuePosition;
      if (pos != null && pos > 0) {
        return 'Queued — position $pos in line';
      }
      return 'Queued…';
    }
    if (_total > 0) {
      final phase = st == 'running' ? '' : '';
      return '$phase$_done / $_total paths';
    }
    return switch (st) {
      'running' => 'Starting…',
      _ => 'Starting…',
    };
  }

  double _progressFraction() {
    if (_total <= 0) return 0;
    return (_done / _total).clamp(0.0, 1.0);
  }

  Future<void> _cancelApply() async {
    try {
      await widget.client.libraryCatalogCancel();
    } catch (_) {
      /* best-effort */
    }
    widget.onPathsMetadataBusy?.call(widget.paths, false);
    if (!mounted) return;
    Navigator.of(context).pop(false);
  }

  void _dismissSavingInBackground() {
    widget.onPathsMetadataBusy?.call(widget.paths, false);
    if (!mounted) return;
    Navigator.of(context).pop(false);
  }

  Future<void> _poll() async {
    while (mounted) {
      Map<String, dynamic> s;
      try {
        s = await widget.client.libraryMetadataApplyStatus(widget.jobId);
      } catch (e) {
        if (!mounted) return;
        _elapsedTicker?.cancel();
        _elapsedTicker = null;
        setState(() {
          _error = rematchUserFacingApiError(widget.client.base, e);
        });
        return;
      }
      if (!mounted) return;
      if (s['ok'] != true) {
        _elapsedTicker?.cancel();
        _elapsedTicker = null;
        final err = '${s['error'] ?? 'unknown_job'}';
        setState(() {
          _error = err == 'unknown_job'
              ? 'Apply job expired on the server — try Fix metadata again.'
              : err;
        });
        return;
      }
      final total = (s['total'] as num?)?.toInt() ?? 0;
      final done = (s['done'] as num?)?.toInt() ?? 0;
      final state = s['state'] as String?;
      final rawMsg = s['message'];
      final step =
          rawMsg is String && rawMsg.trim().isNotEmpty ? rawMsg.trim() : null;
      final queuePos = (s['queuePosition'] as num?)?.toInt();
      setState(() {
        _total = total;
        _done = done;
        _state = state;
        _queuePosition = queuePos;
        _stepMessage = step;
        _error = null;
        final elapsed = DateTime.now().difference(_startedAt);
        _savingStuck = state == 'running' &&
            total > 0 &&
            done >= total &&
            step != null &&
            step.toLowerCase().contains('saving catalog') &&
            elapsed > const Duration(seconds: 90);
        _longRunning = state == 'running' &&
            elapsed > const Duration(minutes: 2) &&
            !_savingStuck;
      });

      if (state == 'error' &&
          '${s['error'] ?? ''}'.contains('catalog_cancelled')) {
        _elapsedTicker?.cancel();
        _elapsedTicker = null;
        widget.onPathsMetadataBusy?.call(widget.paths, false);
        if (!mounted) return;
        Navigator.of(context).pop(false);
        return;
      }

      if (state == 'done') {
        _elapsedTicker?.cancel();
        _elapsedTicker = null;
        final client = widget.client;
        final cb = widget.onCatalogUpdated;
        final serverRevision = (s['catalogRevision'] as num?)?.toInt();
        Map<String, dynamic>? cat;
        final updatedRaw = s['updatedItems'];
        if (updatedRaw is List && updatedRaw.isNotEmpty) {
          final store = CatalogLocalStore(client.base);
          final snap = await store.readSnapshot();
          if (snap != null) {
            cat = mergeUpdatedCatalogItemsIntoSnapshot(
              snap,
              updatedRaw,
              catalogRevision: serverRevision,
            );
            await store.writeSnapshot(cat);
          }
        }
        cat ??= await refreshCatalogAfterMetadataApply(
          client,
          serverRevision: serverRevision,
        );
        if (cat == null) {
          if (!mounted) return;
          setState(() {
            _error =
                'Apply finished but catalog could not be refreshed locally.';
          });
          return;
        }
        if (cb != null) {
          try {
            await cb(cat);
          } catch (e) {
            if (!mounted) return;
            setState(() {
              _error = 'Apply finished but UI update failed: $e';
            });
            return;
          }
        }
        if (!mounted) return;
        Navigator.of(context).pop(true);
        return;
      }
      if (state == 'error') {
        _elapsedTicker?.cancel();
        _elapsedTicker = null;
        setState(() {
          _error = '${s['error'] ?? 'metadata_apply_failed'}';
        });
        return;
      }

      await Future<void>.delayed(const Duration(milliseconds: 400));
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Applying metadata'),
      content: SizedBox(
        width: 320,
        child: _error != null
            ? SelectableText(
                _error!,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurface,
                  fontSize: 13,
                ),
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_total > 0)
                    LinearProgressIndicator(
                      minHeight: 8,
                      value: _progressFraction(),
                    )
                  else
                    const LinearProgressIndicator(minHeight: 8),
                  if (_total > 0) ...[
                    const SizedBox(height: 8),
                    Text(
                      '${(_progressFraction() * 100).round()}%',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Text(
                    _statusLine(),
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 13),
                  ),
                  if (_stepMessage != null && _stepMessage!.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      _stepMessage!,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  const SizedBox(height: 6),
                  Text(
                    'Elapsed: ${_formatElapsed(DateTime.now().difference(_startedAt))}',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
      ),
      actions: [
        if (_error != null)
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Close'),
          )
        else if (_savingStuck)
          TextButton(
            onPressed: _dismissSavingInBackground,
            child: const Text('Close (save continues)'),
          )
        else
          TextButton(
            onPressed: _cancelApply,
            child: const Text('Stop'),
          ),
      ],
    );
  }
}
