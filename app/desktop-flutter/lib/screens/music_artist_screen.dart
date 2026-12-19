import 'dart:async';

import 'package:flutter/material.dart';

import '../api/homecinema_client.dart';
import '../catalog/catalog_poster_uri.dart';
import '../catalog/library_sort_title.dart';
import '../catalog/music_album_display.dart';
import '../catalog/music_alphabet_filter.dart';
import '../catalog/music_library_path.dart';
import '../catalog/music_errored_tracks_store.dart';
import '../catalog/music_track_actions.dart';
import '../catalog/metadata_rematch_dialog.dart';
import '../catalog/user_metadata_priority.dart';
import '../navigation/library_route.dart';
import '../playback/music_playback_controller.dart';
import '../storage/detail_bundle_cache.dart';
import '../widgets/music_album_title_block.dart';
import '../widgets/music_track_table.dart';
import '../theme/app_spacing.dart';
import '../ui/loading/fade_shell_scaffold.dart';
import '../widgets/catalog_poster_image.dart';
import '../storage/catalog_local_store.dart';
import 'catalog_detail_screen.dart';

String _musicAlbumKey(Map<String, dynamic> item) {
  for (final k in ['pathAlbum', 'album']) {
    final v = item[k];
    if (v is String && v.trim().isNotEmpty) return v.trim();
  }
  return 'Unknown album';
}

int _compareAlbumTitle(String a, String b) => compareLibrarySortTitleStrings(a, b);

int _coerceRootId(dynamic root) {
  if (root is int) return root;
  if (root is num) return root.toInt();
  return 0;
}

RelativeRect? _secondaryTapMenuAnchor(BuildContext context, TapUpDetails details) {
  final overlayRo = Overlay.of(context).context.findRenderObject();
  if (overlayRo is! RenderBox) return null;
  final overlaySize = overlayRo.size;
  return RelativeRect.fromRect(
    Rect.fromPoints(details.globalPosition, details.globalPosition),
    Offset.zero & overlaySize,
  );
}

/// Pause server background library/metadata timers while [action] runs (when not already paused).
Future<T> _withUserMetadataPriority<T>(
  HomeCinemaClient client,
  Future<T> Function() action,
) {
  return withUserMetadataPriority(client, action);
}

/// Same artist grouping as [LibraryHomeScreen._musicArtistKey].
String _catalogArtistKey(Map<String, dynamic> item) =>
    musicArtistKeyFromItem(item);

Map<String, dynamic> _richestFirstSample(
  HomeCinemaClient client,
  List<Map<String, dynamic>> tracks,
) {
  // Prefer having posterLocalKey/posterUrl; otherwise first.
  for (final t in tracks) {
    if (resolveCatalogPosterUri(client, t) != null) return t;
  }
  return tracks.first;
}

class MusicArtistScreen extends StatefulWidget {
  const MusicArtistScreen({
    super.key,
    required this.client,
    required this.artistName,
    required this.tracks,
    this.libraryRootId = 0,
    this.catalogRevisionWhenOpened = 0,
    this.extensionFilter,
  });

  final HomeCinemaClient client;
  final String artistName;
  final List<Map<String, dynamic>> tracks;
  final int libraryRootId;
  /// Server [catalogRevision] when this route was pushed; used to pull deltas while metadata runs.
  final int catalogRevisionWhenOpened;
  final String? extensionFilter;

  @override
  State<MusicArtistScreen> createState() => _MusicArtistScreenState();
}

class _MusicArtistScreenState extends State<MusicArtistScreen> {
  String? _selectedAlbum;
  late List<Map<String, dynamic>> _tracks;
  late int _catalogRev;
  bool _folderScanInProgress = false;
  final Set<String> _pendingMetaNormPaths = {};
  late final CatalogLocalStore _catalogStore =
      CatalogLocalStore(widget.client.base);

  List<Map<String, dynamic>> _applyExtensionFilter(
    List<Map<String, dynamic>> rows,
  ) {
    return rows
        .where(
          (t) => musicTrackMatchesExtensionFilter(t, widget.extensionFilter),
        )
        .toList();
  }

  bool _isTrackErrored(Map<String, dynamic> track) {
    final root = _coerceRootId(track['root']);
    final p = normalizeCatalogRelPath('${track['path'] ?? ''}');
    if (p.isEmpty) return false;
    return musicErroredTracksStoreFor(widget.client.base).isErrored(root, p);
  }

  Future<void> _removeTrack(BuildContext context, Map<String, dynamic> track) async {
    await confirmAndRemoveMusicTrack(
      context: context,
      client: widget.client,
      track: track,
      isErrored: _isTrackErrored(track),
      catalogStore: _catalogStore,
      onCatalogApplied: (raw) {
        if (!mounted) return;
        _applyTracksFromCatalogPayload(raw);
      },
    );
  }

  @override
  void initState() {
    super.initState();
    _tracks = _applyExtensionFilter(
      List<Map<String, dynamic>>.from(widget.tracks),
    );
    _catalogRev = widget.catalogRevisionWhenOpened;
    unawaited(musicErroredTracksStoreFor(widget.client.base).ensureLoaded());
  }

  @override
  void dispose() {
    super.dispose();
  }

  bool _tracksLackMusicMetadata() {
    if (_tracks.isEmpty) return false;
    for (final t in _tracks) {
      if ('${t['musicArtistMbid'] ?? ''}'.trim().isNotEmpty) continue;
      if (resolveCatalogPosterUri(widget.client, t) != null) continue;
      return true;
    }
    return false;
  }

  Future<void> _syncCatalogIfStale() async {
    if (!mounted) return;
    try {
      final m = await widget.client.libraryCatalogMeta();
      if (!mounted || m['ok'] != true) return;
      final serverRev = (m['catalogRevision'] as num?)?.toInt() ?? 0;
      if (serverRev <= _catalogRev && !_tracksLackMusicMetadata()) return;

      const maxAttempts = 6;
      for (var attempt = 0; attempt < maxAttempts; attempt++) {
        if (!mounted) return;
        final raw = await widget.client.libraryCatalogDeltaSince(
          sinceRevision: _catalogRev,
        );
        if (!mounted) return;
        if (raw['unchanged'] == true) {
          final nr = (raw['catalogRevision'] as num?)?.toInt();
          if (nr != null && nr > _catalogRev) {
            setState(() => _catalogRev = nr);
          }
          if (serverRev > _catalogRev || _tracksLackMusicMetadata()) {
            if (attempt + 1 < maxAttempts) {
              await Future<void>.delayed(
                Duration(milliseconds: 350 + attempt * 250),
              );
              continue;
            }
          }
          return;
        }
        final parsed = parseCatalogPayload(raw);
        final next = parsed.items
            .where((e) {
              if ('${e['category']}'.toLowerCase() != 'music') return false;
              return _catalogArtistKey(e) == widget.artistName;
            })
            .toList()
          ..sort(compareCatalogItemsByMusicTrackOrder);
        final filtered = _applyExtensionFilter(next);
        final newRev = parsed.catalogRevision ?? serverRev;
        if (!mounted) return;
        setState(() {
          _catalogRev = newRev;
          if (filtered.isNotEmpty) {
            _tracks = filtered;
          }
          _pendingMetaNormPaths.clear();
        });
        if (_tracksLackMusicMetadata() && attempt + 1 < maxAttempts) {
          await Future<void>.delayed(
            Duration(milliseconds: 350 + attempt * 250),
          );
          continue;
        }
        return;
      }
    } catch (_) {
      /* offline — ignore */
    }
  }

  String? _artistMbid() {
    final mbid = musicArtistMbidForTrackGroup(_tracks);
    return mbid.isEmpty ? null : mbid;
  }

  void _applyTracksFromCatalogPayload(Map<String, dynamic> raw) {
    final parsed = parseCatalogPayload(raw);
    final rev = parsed.catalogRevision;
    final next = parsed.items
        .where((e) {
          if ('${e['category']}'.toLowerCase() != 'music') return false;
          return _catalogArtistKey(e) == widget.artistName;
        })
        .toList()
      ..sort(compareCatalogItemsByMusicTrackOrder);
    setState(() {
      _tracks = _applyExtensionFilter(next);
      if (rev != null) _catalogRev = rev;
    });
  }

  Future<void> _onTrackSecondaryTap(
    BuildContext context,
    TapUpDetails details,
    Map<String, dynamic> track,
  ) async {
    final anchor = _secondaryTapMenuAnchor(context, details);
    if (anchor == null) return;
    final p = '${track['path'] ?? ''}'.trim();
    if (p.isEmpty) return;
    final errored = _isTrackErrored(track);
    final choice = await showMusicTrackContextMenu(
      context: context,
      position: anchor,
      isErrored: errored,
    );
    if (!context.mounted) return;
    if (choice == 'remove') {
      await _removeTrack(context, track);
    }
  }

  void _onPathsMetadataBusy(List<String> paths, bool busy) {
    final norms = paths
        .map(normalizeCatalogRelPath)
        .where((s) => s.isNotEmpty)
        .toSet();
    if (!mounted || norms.isEmpty) return;
    setState(() {
      if (busy) {
        _pendingMetaNormPaths.addAll(norms);
      } else {
        _pendingMetaNormPaths.removeAll(norms);
      }
    });
  }

  bool _albumPathsPending(List<Map<String, dynamic>> tracks) {
    for (final t in tracks) {
      final n = normalizeCatalogRelPath('${t['path'] ?? ''}');
      if (n.isNotEmpty && _pendingMetaNormPaths.contains(n)) return true;
    }
    return false;
  }

  Future<void> _onArtistHeaderSecondaryTap(
    BuildContext context,
    TapUpDetails details,
  ) async {
    final anchor = _secondaryTapMenuAnchor(context, details);
    if (anchor == null) return;
    final choice = await showMenu<String>(
      context: context,
      position: anchor,
      items: const [
        PopupMenuItem<String>(
          value: 'fix_artist',
          child: Text('Fix artist metadata'),
        ),
        PopupMenuItem<String>(
          value: 'retrieve_profile',
          child: Text('Retrieve artist profile…'),
        ),
        PopupMenuItem<String>(
          value: 'discover_folder',
          child: Text('Check folder for new files'),
        ),
      ],
    );
    if (!context.mounted) return;
    final paths = _tracks
        .map((t) => '${t['path'] ?? ''}'.trim())
        .where((p) => p.isNotEmpty)
        .toList();
    if (paths.isEmpty) return;
    final root = _coerceRootId(_tracks.first['root']);
    if (choice == 'fix_artist') {
      await _withUserMetadataPriority(widget.client, () async {
        await openMetadataRematchFlow(
          context,
          client: widget.client,
          root: root,
          paths: paths,
          candidatePath: paths.first,
          metadataSilo: 'music_artist',
          onCatalogUpdated: (raw) async {
            await CatalogLocalStore(widget.client.base).writeSnapshot(raw);
            if (!mounted) return;
            _applyTracksFromCatalogPayload(raw);
          },
          onPathsMetadataBusy: _onPathsMetadataBusy,
        );
      });
      return;
    }
    if (choice == 'retrieve_profile') {
      await _withUserMetadataPriority(widget.client, () async {
        await openMusicArtistProfilePickFlow(
          context,
          client: widget.client,
          root: root,
          paths: paths,
          candidatePath: paths.first,
          pathArtist: widget.artistName,
          onCatalogUpdated: (raw) async {
            await CatalogLocalStore(widget.client.base).writeSnapshot(raw);
            if (!mounted) return;
            _applyTracksFromCatalogPayload(raw);
          },
          onPathsMetadataBusy: _onPathsMetadataBusy,
        );
      });
      return;
    }
    if (choice == 'discover_folder') {
      await _checkFolderForNewFiles(context);
    }
  }

  Future<void> _checkFolderForNewFiles(BuildContext context) async {
    final scope = musicArtistFolderScopeFromTracks(_tracks);
    if (scope == null) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not determine this artist’s folder on the NAS.'),
        ),
      );
      return;
    }
    if (mounted) setState(() => _folderScanInProgress = true);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Scanning folder "${scope.prefix}"…'),
          duration: const Duration(seconds: 2),
        ),
      );
    }
    try {
      final raw = await widget.client.libraryCatalogIncremental(
        libraryCategory: 'music',
        scopeRoot: scope.root,
        scopePrefix: scope.prefix,
      );
      debugPrint(
        '[MusicArtist] checkFolder response: unchanged=${raw['unchanged']}, '
        'backgroundPaused=${raw['backgroundPaused']}, '
        'coalesced=${raw['coalesced']}, '
        'stats=${raw['stats']}',
      );
      if (!mounted) return;
      setState(() => _folderScanInProgress = false);
      if (raw['unchanged'] == true) {
        if (raw['coalesced'] == true) {
          if (!context.mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Scan already in progress for this artist.')),
          );
          return;
        }
        await _syncCatalogIfStale();
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              raw['skippedForUserApplyQueue'] == true
                  ? 'Catalog is busy applying metadata — try again in a moment.'
                  : 'No new files found in this artist folder.',
            ),
          ),
        );
        return;
      }
      await _catalogStore.writeSnapshot(raw);
      _applyTracksFromCatalogPayload(raw);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Artist folder updated from NAS.')),
      );
    } catch (e) {
      if (mounted) setState(() => _folderScanInProgress = false);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not scan artist folder.\n$e')),
      );
    }
  }

  Future<void> _onAlbumSecondaryTap(
    BuildContext context,
    TapUpDetails details,
    String albumName,
    List<Map<String, dynamic>> tracks,
  ) async {
    final anchor = _secondaryTapMenuAnchor(context, details);
    if (anchor == null) return;
    final choice = await showMenu<String>(
      context: context,
      position: anchor,
      items: const [
        PopupMenuItem<String>(value: 'fix', child: Text('Fix metadata…')),
        PopupMenuItem<String>(
          value: 'local_pass1',
          child: Text(
            'Re-scan tags for existing tracks (Pass 1)',
          ),
        ),
      ],
    );
    if (!context.mounted) return;
    if (choice == 'fix') {
      final sorted = List<Map<String, dynamic>>.from(tracks)
        ..sort(compareCatalogItemsByMusicTrackOrder);
      final paths = sorted
          .map((t) => '${t['path'] ?? ''}'.trim())
          .where((p) => p.isNotEmpty)
          .toList();
      if (paths.isEmpty) return;
      final root = _coerceRootId(sorted.first['root']);
      await _withUserMetadataPriority(widget.client, () async {
        await openMetadataRematchFlow(
          context,
          client: widget.client,
          root: root,
          paths: paths,
          candidatePath: paths.first,
          metadataSilo: 'music',
          musicAlbumReleaseContext: true,
          onCatalogUpdated: (raw) async {
            final store = CatalogLocalStore(widget.client.base);
            await store.writeSnapshot(raw);
            final cache = DetailBundleCache(widget.client.base);
            for (final p in paths) {
              await cache.delete(root: root, path: p);
            }
            if (!mounted) return;
            _applyTracksFromCatalogPayload(raw);
          },
          onPathsMetadataBusy: _onPathsMetadataBusy,
        );
      });
    } else if (choice == 'local_pass1') {
      final paths = tracks
          .map((t) => '${t['path'] ?? ''}'.trim())
          .where((p) => p.isNotEmpty)
          .toList();
      if (paths.isEmpty) return;
      await _withUserMetadataPriority(widget.client, () async {
        await widget.client.libraryMusicScanAsync(mode: 'local', paths: paths);
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Local metadata re-scan started (Pass 1) for this album.',
            ),
          ),
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final byAlbum = <String, List<Map<String, dynamic>>>{};
    for (final t in _tracks) {
      byAlbum.putIfAbsent(_musicAlbumKey(t), () => []).add(t);
    }
    final albums = byAlbum.keys.toList()..sort(_compareAlbumTitle);

    final mbid = _artistMbid();

    return FadeShellScaffold(
      extendBodyBehindAppBar: false,
      appBar: AppBar(title: Text(widget.artistName)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.chromeH,
          AppSpacing.pageV,
          AppSpacing.chromeH,
          AppSpacing.pageV,
        ),
        children: [
          GestureDetector(
            onSecondaryTapUp: (d) =>
                unawaited(_onArtistHeaderSecondaryTap(context, d)),
            behavior: HitTestBehavior.deferToChild,
            child: _ArtistHeader(
              client: widget.client,
              artistName: widget.artistName,
              artistMbid: mbid,
              catalogRevision: _catalogRev,
              tracks: _tracks,
              folderScanInProgress: _folderScanInProgress,
              onPlayAll: () {
                final sorted = List<Map<String, dynamic>>.from(_tracks)
                  ..sort(compareCatalogItemsByMusicTrackOrder);
                unawaited(
                  musicPlaybackController.playArtist(
                    widget.client,
                    tracks: sorted,
                    artistName: widget.artistName,
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'Albums',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
          ),
          const SizedBox(height: 10),
          _ArtistAlbumWrap(
            client: widget.client,
            artistName: widget.artistName,
            albums: albums,
            byAlbum: byAlbum,
            selectedAlbum: _selectedAlbum,
            libraryRootId: widget.libraryRootId,
            albumPathsPending: _albumPathsPending,
            onSelect: (alb) => setState(() {
              _selectedAlbum = _selectedAlbum == alb ? null : alb;
            }),
            onAlbumSecondaryTap: _onAlbumSecondaryTap,
            isTrackErrored: _isTrackErrored,
            onRemoveTrack: _removeTrack,
            onTrackSecondaryTap: _onTrackSecondaryTap,
          ),
        ],
      ),
    );
  }
}

Widget _metadataBusyOverlay() {
  return const ColoredBox(
    color: Color(0x66000000),
    child: Center(
      child: SizedBox.square(
        dimension: 44,
        child: SizedBox.square(
          dimension: 34,
          child: CircularProgressIndicator(strokeWidth: 2.5),
        ),
      ),
    ),
  );
}

class _ArtistHeader extends StatefulWidget {
  const _ArtistHeader({
    required this.client,
    required this.artistName,
    required this.artistMbid,
    required this.catalogRevision,
    required this.tracks,
    required this.onPlayAll,
    this.folderScanInProgress = false,
  });

  final HomeCinemaClient client;
  final String artistName;
  final String? artistMbid;
  final int catalogRevision;
  final List<Map<String, dynamic>> tracks;
  final VoidCallback onPlayAll;
  final bool folderScanInProgress;

  @override
  State<_ArtistHeader> createState() => _ArtistHeaderState();
}

class _ArtistHeaderState extends State<_ArtistHeader> {
  Map<String, dynamic>? _metaResponse;
  String? _loadedMbid;

  static const _placeholderArt = ColoredBox(color: Color(0xFF1A1D28));

  bool _metaResponseOk(Map<String, dynamic>? raw) {
    return raw != null && raw['ok'] == true;
  }

  @override
  void initState() {
    super.initState();
    _loadedMbid = widget.artistMbid?.trim();
    _loadBioIfNeeded();
  }

  @override
  void didUpdateWidget(covariant _ArtistHeader oldWidget) {
    super.didUpdateWidget(oldWidget);
    final mbid = widget.artistMbid?.trim();
    final mbidChanged = mbid != _loadedMbid;
    final revBumped = widget.catalogRevision != oldWidget.catalogRevision;
    if (mbidChanged) {
      _loadedMbid = mbid;
      _metaResponse = null;
    }
    if (mbidChanged || revBumped) {
      _loadBioIfNeeded(refresh: revBumped);
    }
  }

  Future<void> _loadBioIfNeeded({bool refresh = false}) async {
    final mbid = widget.artistMbid?.trim();
    if (mbid == null || mbid.isEmpty) return;
    try {
      final j = await widget.client.libraryMusicArtistMeta(
        artistMbid: mbid,
        refresh: refresh,
      );
      if (!mounted) return;
      setState(() {
        if (_metaResponseOk(j)) {
          _metaResponse = j;
        }
      });
    } catch (_) {
      /* keep last good bio */
    }
  }

  Widget _portraitArt() {
    final catalogKey =
        musicArtistPortraitLocalKeyForTrackGroup(widget.tracks);
    final meta = _metaResponse?['meta'];
    final m = meta is Map<String, dynamic> ? meta : null;
    final metaKey = '${m?['posterLocalKey'] ?? ''}'.trim();
    final portraitKey = catalogKey.isNotEmpty ? catalogKey : metaKey;
    if (portraitKey.isEmpty) return _placeholderArt;
    return CatalogPosterImage(
      key: ValueKey<String>('artistHdr|$portraitKey'),
      client: widget.client,
      item: <String, dynamic>{'posterLocalKey': portraitKey},
      fit: BoxFit.cover,
      placeholder: _placeholderArt,
      errorPlaceholder: _placeholderArt,
      showNetworkProgress: false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final art = _portraitArt();

    final meta = _metaResponse?['meta'];
    final m = meta is Map<String, dynamic> ? meta : null;
    final descRaw = m != null ? m['description'] : null;
    final desc = descRaw is String ? descRaw.trim() : '';

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: SizedBox(
            width: 108,
            height: 108,
            child: Stack(
              fit: StackFit.expand,
              children: [
                art,
                if (widget.folderScanInProgress)
                  Container(
                    color: Colors.black54,
                    alignment: Alignment.center,
                    child: const SizedBox(
                      width: 28,
                      height: 28,
                      child: CircularProgressIndicator(strokeWidth: 3),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.artistName,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              if (desc.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  desc,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    height: 1.45,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
              if (widget.tracks.isNotEmpty) ...[
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: widget.onPlayAll,
                  icon: const Icon(Icons.play_arrow),
                  label: Text(
                    'Play all (${widget.tracks.length} track${widget.tracks.length == 1 ? '' : 's'})',
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// Album tiles in a [Wrap]; selecting an album inserts a full-width track list on the next line.
String _trackCatalogRelativePath(Map<String, dynamic> track) {
  for (final k in ['path', 'smbPath', 'relPath']) {
    final v = track[k];
    if (v is String && v.trim().isNotEmpty) {
      return v.trim().replaceAll(r'\', '/');
    }
  }
  return '';
}

class _ArtistAlbumWrap extends StatelessWidget {
  const _ArtistAlbumWrap({
    required this.client,
    required this.artistName,
    required this.albums,
    required this.byAlbum,
    required this.selectedAlbum,
    required this.libraryRootId,
    required this.albumPathsPending,
    required this.onSelect,
    required this.onAlbumSecondaryTap,
    required this.isTrackErrored,
    required this.onRemoveTrack,
    required this.onTrackSecondaryTap,
  });

  final HomeCinemaClient client;
  final String artistName;
  final List<String> albums;
  final Map<String, List<Map<String, dynamic>>> byAlbum;
  final String? selectedAlbum;
  final int libraryRootId;
  final bool Function(List<Map<String, dynamic>> tracks) albumPathsPending;
  final ValueChanged<String> onSelect;
  final Future<void> Function(
    BuildContext context,
    TapUpDetails details,
    String albumName,
    List<Map<String, dynamic>> tracks,
  ) onAlbumSecondaryTap;
  final bool Function(Map<String, dynamic> track) isTrackErrored;
  final Future<void> Function(BuildContext context, Map<String, dynamic> track)
      onRemoveTrack;
  final Future<void> Function(
    BuildContext context,
    TapUpDetails details,
    Map<String, dynamic> track,
  ) onTrackSecondaryTap;

  @override
  Widget build(BuildContext context) {
    const maxTileCross = 220.0;
    const gutter = 12.0;
    const titleSize = 13.5;
    const subtitleSize = 12.0;

    return LayoutBuilder(
      builder: (context, constraints) {
        final usable = constraints.maxWidth;
        if (usable <= 0) return const SizedBox.shrink();
        var nCols = ((usable + gutter) / (maxTileCross + gutter)).floor();
        if (nCols < 1) nCols = 1;
        final tileW = (usable - gutter * (nCols - 1)) / nCols;

        final children = <Widget>[];
        for (final alb in albums) {
          final tracks = List<Map<String, dynamic>>.from(byAlbum[alb] ?? const [])
            ..sort(compareCatalogItemsByMusicTrackOrder);
          final sample =
              tracks.isNotEmpty ? _richestFirstSample(client, tracks) : null;
          final isSelected = selectedAlbum == alb;
          final yearLabel = musicAlbumDisplayYear(tracks);
          final busy = albumPathsPending(tracks);

          final tileItem = <String, dynamic>{
            if (sample != null && sample['posterLocalKey'] != null)
              'posterLocalKey': sample['posterLocalKey'],
            if (sample != null && sample['posterUrl'] != null)
              'posterUrl': sample['posterUrl'],
          };

          children.add(
            SizedBox(
              width: tileW,
              child: GestureDetector(
                onSecondaryTapUp: (d) =>
                    unawaited(onAlbumSecondaryTap(context, d, alb, tracks)),
                behavior: HitTestBehavior.deferToChild,
                child: InkWell(
                  onTap: () => onSelect(alb),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AspectRatio(
                        aspectRatio: 1,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              resolveCatalogPosterUri(client, tileItem) != null
                                  ? CatalogPosterImage(
                                      client: client,
                                      item: tileItem,
                                      fit: BoxFit.cover,
                                    )
                                  : const ColoredBox(color: Color(0xFF1A1D28)),
                              if (isSelected)
                                const Positioned.fill(
                                  child: ColoredBox(color: Color(0x44000000)),
                                ),
                              if (busy)
                                Positioned.fill(child: _metadataBusyOverlay()),
                              if (tracks.isNotEmpty)
                                Positioned(
                                  right: 6,
                                  bottom: 6,
                                  child: Material(
                                    color: Colors.black.withValues(alpha: 0.55),
                                    borderRadius: BorderRadius.circular(20),
                                    clipBehavior: Clip.antiAlias,
                                    child: IconButton(
                                      tooltip: 'Play album',
                                      visualDensity: VisualDensity.compact,
                                      icon: const Icon(
                                        Icons.play_arrow,
                                        color: Colors.white,
                                      ),
                                      onPressed: () {
                                        unawaited(
                                          musicPlaybackController.playAlbum(
                                            client,
                                            tracks: tracks,
                                            albumName: alb,
                                            artistName: artistName,
                                            startIndex: 0,
                                            rootId: libraryRootId,
                                          ),
                                        );
                                      },
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            MusicAlbumTitleBlock(
                              albumName: alb,
                              year: yearLabel,
                              textAlign: TextAlign.center,
                              titleStyle: const TextStyle(
                                fontSize: titleSize,
                                height: 1.2,
                                fontWeight: FontWeight.w600,
                              ),
                              yearStyle: TextStyle(
                                fontSize: subtitleSize,
                                height: 1.2,
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${tracks.length} track${tracks.length == 1 ? '' : 's'}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: subtitleSize,
                                height: 1.2,
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );

          if (isSelected) {
            children.add(
              SizedBox(
                width: usable,
                child: _AlbumTrackList(
                  client: client,
                  albumName: alb,
                  artistName: artistName,
                  tracks: tracks,
                  libraryRootId: libraryRootId,
                  isTrackErrored: isTrackErrored,
                  onRemoveTrack: onRemoveTrack,
                  onTrackSecondaryTap: onTrackSecondaryTap,
                ),
              ),
            );
          }
        }

        return Wrap(
          spacing: gutter,
          runSpacing: gutter,
          alignment: WrapAlignment.start,
          crossAxisAlignment: WrapCrossAlignment.start,
          children: children,
        );
      },
    );
  }
}

class _AlbumTrackList extends StatelessWidget {
  const _AlbumTrackList({
    required this.client,
    required this.albumName,
    required this.artistName,
    required this.tracks,
    required this.libraryRootId,
    required this.isTrackErrored,
    required this.onRemoveTrack,
    required this.onTrackSecondaryTap,
  });

  final HomeCinemaClient client;
  final String albumName;
  final String artistName;
  final List<Map<String, dynamic>> tracks;
  final int libraryRootId;
  final bool Function(Map<String, dynamic> track) isTrackErrored;
  final Future<void> Function(BuildContext context, Map<String, dynamic> track)
      onRemoveTrack;
  final Future<void> Function(
    BuildContext context,
    TapUpDetails details,
    Map<String, dynamic> track,
  ) onTrackSecondaryTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final yearLabel = musicAlbumDisplayYear(tracks);
    final overview = musicAlbumOverview(tracks);

    return Material(
      color: cs.surfaceContainerHighest.withValues(
            alpha: 0.35,
          ),
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MusicAlbumTitleBlock(
              albumName: albumName,
              year: yearLabel,
              titleStyle: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            if (overview != null && overview.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                overview,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  height: 1.45,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 10),
            musicTrackTableHeader(context),
            ValueListenableBuilder<int>(
              valueListenable:
                  musicErroredTracksStoreFor(client.base).revision,
              builder: (context, _, __) {
                return ValueListenableBuilder<MusicPlaybackSnapshot?>(
                  valueListenable: musicPlaybackController.snapshot,
                  builder: (context, snap, _) {
                    return Column(
                      children: [
                        for (var i = 0; i < tracks.length; i++)
                          Builder(
                            builder: (context) {
                              final t = tracks[i];
                              final rel = _trackCatalogRelativePath(t);
                              final root = _coerceRootId(t['root']);
                              final effectiveRoot =
                                  root > 0 ? root : libraryRootId;
                              final playing = rel.isNotEmpty &&
                                  musicPlaybackController.isPlayingTrack(
                                    effectiveRoot,
                                    rel,
                                  );
                              final errored = isTrackErrored(t);
                              return MusicTrackTableRow(
                                track: t,
                                isPlaying: playing,
                                isErrored: errored,
                                onRemoveErrored: errored
                                    ? () => onRemoveTrack(context, t)
                                    : null,
                                onTap: () {
                                  unawaited(
                                    musicPlaybackController.playAlbum(
                                      client,
                                      tracks: tracks,
                                      albumName: albumName,
                                      artistName: artistName,
                                      startIndex: i,
                                      rootId: libraryRootId,
                                    ),
                                  );
                                },
                                onSecondaryTapUp: (d) => unawaited(
                                  onTrackSecondaryTap(context, d, t),
                                ),
                                trailing: IconButton(
                                  tooltip: 'Details',
                                  onPressed: () {
                                    Navigator.of(context).push(
                                      homeCinemaLibraryGateRoute<void>(
                                        destinationBuilder: (ctx) =>
                                            CatalogDetailScreen(
                                          client: client,
                                          item: t,
                                        ),
                                        prepare: (ctx) =>
                                            precacheCatalogPosterForItem(
                                          ctx,
                                          client: client,
                                          item: t,
                                        ),
                                      ),
                                    );
                                  },
                                  icon: const Icon(Icons.info_outline),
                                ),
                              );
                            },
                          ),
                      ],
                    );
                  },
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

