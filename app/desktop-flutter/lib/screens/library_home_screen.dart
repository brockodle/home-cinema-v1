import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../api/homecinema_client.dart';
import '../api/immich_api_client.dart';
import '../auth/auth_controller.dart';
import '../cast/cast_playback.dart';
import '../cast/tv_receiver_setup_card.dart';
import '../catalog/catalog_poster_uri.dart';
import '../catalog/tv_show_folder_title.dart';
import '../catalog/tv_season_episode_from_path.dart';
import '../catalog/library_sort_title.dart';
import '../catalog/interaction_pause_controller.dart';
import '../catalog/library_user_priority_gate.dart';
import '../catalog/library_browse_grouping.dart';
import '../catalog/library_poster_prefetch_controller.dart';
import '../bootstrap/library_bootstrap.dart';
import '../bootstrap/library_catalog_fetch.dart';
import '../catalog/catalog_session_cache.dart';
import '../catalog/music_album_display.dart';
import '../catalog/music_alphabet_filter.dart';
import '../catalog/catalog_errored_items_store.dart';
import '../catalog/catalog_item_actions.dart';
import '../catalog/catalog_path_display.dart';
import '../library/library_root.dart';
import '../catalog/music_library_path.dart';
import '../catalog/music_track_actions.dart';
import '../catalog/file_rename_dialog.dart';
import '../catalog/mark_played_actions.dart';
import '../config.dart';
import '../config/immich_config.dart';
import '../catalog/metadata_rematch_dialog.dart';
import '../catalog/playback_watch_status.dart';
import '../catalog/playback_progress_repository.dart';
import '../catalog/movie_collection_order.dart';
import '../catalog/movie_browse_page_size.dart';
import '../catalog/metadata_apply_coordinator.dart';
import '../catalog/category_refresh_controller.dart';
import '../catalog/user_metadata_priority.dart';
import '../catalog/tv_disk_sync_preflight.dart';
import '../playback/music_playback_controller.dart';
import '../storage/movie_version_split_store.dart';
import '../storage/movie_browse_preferences_store.dart';
import '../storage/movie_collection_order_store.dart';
import '../storage/poster_disk_cache.dart';
import '../storage/catalog_local_store.dart';
import '../storage/detail_bundle_cache.dart';
import '../storage/direct_play_resolver.dart';
import '../route_observer.dart';
import '../widgets/music_artist_portrait_tile.dart';
import '../widgets/catalog_poster_image.dart';
import 'music_artist_screen.dart';
import '../playback/playback_route.dart';
import '../playback/playback_transport.dart';
import '../playback/playback_tv_nav.dart';
import '../playback/tv_next_episode.dart';
import '../playback/tv_quick_play.dart';
import '../catalog/library_activity_controller.dart';
import '../catalog/library_catalog_controller.dart';
import '../catalog/library_catalog_sync_controller.dart';
import '../catalog/library_catalog_sync_service.dart';
import '../catalog/library_session_state.dart';
import '../catalog/library_status_controller.dart';
import '../catalog/library_ui_scheduler.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import '../theme/section_accent.dart';
import '../widgets/alphabet_index_bar.dart';
import '../widgets/home/collection_recent_items.dart';
import '../widgets/home/collections_strip.dart';
import '../widgets/home/continue_watching_tile.dart';
import '../widgets/home/home_hub_metrics.dart';
import '../widgets/home/home_responsive_wrap.dart';
import '../widgets/home/media_shelf.dart';
import '../widgets/library/library_sync_panel.dart';
import '../widgets/library/library_sync_panel_bridge.dart';
import '../widgets/library/library_overlay_drawer.dart';
import '../widgets/library/library_nav_drawer.dart';
import '../widgets/library/library_browse_grid_metrics.dart';
import '../widgets/library/library_home_style_poster_tile.dart';
import '../widgets/library/library_poster_track_grid.dart';
import '../widgets/library_poster_tile.dart';
import '../widgets/music_album_title_block.dart';
import '../widgets/music_track_table.dart';
import '../widgets/movie_catalog_grid.dart';
import '../widgets/game_catalog_grid.dart';
import '../games/games_library_service.dart';
import '../games/games_local_store.dart';
import '../games/games_models.dart';
import '../games/game_metadata_fix_dialog.dart';
import '../photos/photos_library_service.dart';
import '../photos/photos_models.dart';
import 'game_detail_screen.dart';
import 'photo_asset_screen.dart';
import 'photos_album_screen.dart';
import 'account_settings_sheet.dart';
import 'photos_settings_sheet.dart';
import '../widgets/photos/photo_timeline_grid.dart';
import '../widgets/movie_collection_screen.dart';
import '../catalog/video_resolution_badge.dart';
import '../widgets/watch_status_overlay.dart';
import '../widgets/poster_quick_play_button.dart';
import '../ui/loading/cascade_reveal.dart';
import '../ui/loading/progressive_fade.dart';
import 'catalog_detail_screen.dart';
import 'tv_browse_screen.dart';
import 'library/library_shell.dart';
import 'library/tabs/games_tab.dart';
import 'library/tabs/home_tab.dart';
import 'library/tabs/movies_tab.dart';
import 'library/tabs/music_tab.dart';
import 'library/tabs/music_videos_tab.dart';
import 'library/tabs/photos_tab.dart';
import 'library/tabs/tv_tab.dart';
import 'library/tabs/movies_flat_tab.dart';
import 'library/browse/library_movies_browse_controller.dart';
import 'library/browse/library_tv_browse_controller.dart';
import 'library/browse/library_grid_cascade_controller.dart';
import 'library/library_tab_fade_shell.dart';
import 'library/widgets/library_catalog_gate.dart';
import 'library/widgets/browse_fallback_banner.dart';
import 'library/widgets/browse_error_panel.dart';
import 'library/widgets/browse_letter_empty_hint.dart';
import 'library/widgets/browse_pager_footer.dart';
import 'library/browse/library_browse_common.dart';
import '../navigation/library_route.dart';
import '../navigation/library_section_bridge.dart';
import '../ui/loading/masked_content_host.dart';
import '../input/browse_focus_scope.dart';
import '../input/browse_grid.dart';
import '../input/browse_grid_controller.dart';
import '../input/home_cinema_input_host.dart';
import '../input/home_cinema_intents.dart';

class _RematchTarget {
  const _RematchTarget({
    required this.root,
    required this.paths,
    required this.candidatePath,
  });

  final int root;
  final List<String> paths;
  final String candidatePath;
}

/// Prefer catalog rows that look most enriched (e.g. after TMDB rematch) so merged
/// movie/TV tiles do not keep another file's stale [posterLocalKey] ahead of a new
/// [posterUrl].
Map<String, dynamic> _musicSampleTrackPreferringArt(
  HomeCinemaClient client,
  List<Map<String, dynamic>> tracks,
) {
  for (final t in tracks) {
    if (resolveCatalogPosterUri(client, t) != null) return t;
  }
  for (final t in tracks) {
    final m = '${t['musicArtistMbid'] ?? ''}'.trim();
    if (m.isNotEmpty) return t;
  }
  return variantsRankedRichestFirst(tracks).first;
}

bool _libraryTrackGridItemPending(
  Set<String> pending,
  Map<String, dynamic> item,
) {
  final hub = item['_tvHubPaths'];
  if (hub is List<dynamic>) {
    for (final p in hub) {
      if (p is! String) continue;
      final n = normalizeCatalogRelPath(p);
      if (n.isNotEmpty && pending.contains(n)) return true;
    }
    return false;
  }
  final n = normalizeCatalogRelPath('${item['path'] ?? ''}');
  return n.isNotEmpty && pending.contains(n);
}

enum _MovieBrowseMode {
  flat,
  collections,
}

enum _MusicBrowseMode {
  artists,
  albums,
}

enum _PhotosBrowseMode {
  timeline,
  albums,
}

/// Movies / TV / Music grids from `GET /api/library/catalog` (no folder UI).
class LibraryHomeScreen extends StatefulWidget {
  const LibraryHomeScreen({
    super.key,
    required this.client,
    required this.immich,
    required this.photos,
    this.bootstrap,
    this.openedWithLocalFallbackOnly = false,
    this.auth,
  });

  final HomeCinemaClient client;
  final ImmichApiClient immich;
  final PhotosLibraryService photos;
  final LibraryBootstrapResult? bootstrap;

  /// Gate could not confirm library on the server, but a saved catalog exists.
  final bool openedWithLocalFallbackOnly;
  final AuthController? auth;

  @override
  State<LibraryHomeScreen> createState() => _LibraryHomeScreenState();
}

const _offlineSavedCatalogNote =
    'Home Cinema server is not reachable. Showing the catalog saved on this '
    'device — new files and metadata will not update until the server is back online.';

const _serverUnreachableSavedCatalogNote =
    'Lost connection to the Home Cinema server. Showing your last saved catalog '
    'on this device. Check that the server is running, then tap Refresh to sync.';

/// Above this title count, Movies "All" page size is disabled (client grouping cost).
const _moviesAllBrowseMaxTitles = 5000;

class _LibraryHomeScreenState extends State<LibraryHomeScreen>
    with SingleTickerProviderStateMixin, RouteAware, WidgetsBindingObserver {
  late final TabController _tabs =
      TabController(length: 7, vsync: this);
  final LibraryStatusController _libraryStatus = LibraryStatusController();
  final LibraryCatalogSyncController _catalogSync = LibraryCatalogSyncController();
  LibraryCatalogSyncService? _catalogSyncService;
  LibraryPosterPrefetchController? _posterPrefetch;
  final GlobalKey<LibraryOverlayDrawerHostState> _overlayDrawerKey =
      GlobalKey<LibraryOverlayDrawerHostState>();
  final BrowseGridController _moviesGridController = BrowseGridController();
  final BrowseGridController _tvGridController = BrowseGridController();
  final BrowseGridController _videosGridController = BrowseGridController();
  final BrowseGridController _musicGridController = BrowseGridController();
  final BrowseGridController _gamesGridController = BrowseGridController();
  final BrowseGridController _photosGridController = BrowseGridController();

  bool _photosConfigured = false;
  _PhotosBrowseMode _photosBrowseMode = _PhotosBrowseMode.timeline;
  bool _photosLoading = false;
  Object? _photosError;
  String? _photosStatusNote;

  List<Map<String, dynamic>> _playbackProgress = [];
  bool _jellyfinImportReady = false;
  /// True only while the user-initiated Jellyfin sync runs (inline button feedback).
  bool _jellyfinSyncInFlight = false;
  late final PlaybackProgressRepository _progressRepo =
      playbackProgressRepository(widget.client);
  Map<String, dynamic>? _castConfig;

  late final CatalogLocalStore _catalogStore =
      CatalogLocalStore(widget.client.base);
  late final DirectPlayResolver _playResolver =
      DirectPlayResolver(widget.client.base);

  List<LibraryRootEntry> _libraryRoots = [];

  List<Map<String, dynamic>> _items = [];
  final LibrarySessionState _sessionState = LibrarySessionState();

  /// True once the thin splash bootstrap succeeded. Stays true even after the
  /// Music tab lazily loads tracks into [_items], so Home-hub counts/collage
  /// keep using server-provided data instead of the partial [_items] mirror.
  bool _thinModeActive = false;
  bool get _thinCatalogClient => _thinModeActive || _items.isEmpty;

  /// Server per-category counts (thin mode) for Home-hub collection tiles.
  Map<String, int> _thinCategoryCounts = const {};
  bool get _loading => _catalogSync.loading;
  set _loading(bool value) {
    if (_catalogSync.loading == value) return;
    _catalogSync.setLoading(value);
    _publishSyncPanelToBridge();
  }

  Object? get _error => _catalogSync.error;
  set _error(Object? value) => _catalogSync.setError(value);

  String? get _libraryStatusNote => _catalogSync.libraryStatusNote;
  set _libraryStatusNote(String? value) => _catalogSync.setStatusNote(value);

  List<String> get _scanWarnings => _catalogSync.scanWarnings;

  String? _generatedAt;
  /// Last known server `catalogRevision` from snapshot or catalog payload.
  int? _localCatalogRevision;
  final TextEditingController _search = TextEditingController();
  final ValueNotifier<String> _searchFilter = ValueNotifier('');
  final FocusNode _searchFocusNode = FocusNode();
  _MovieBrowseMode _movieBrowseMode = _MovieBrowseMode.flat;
  List<Map<String, dynamic>> _movieBrowseGroupedAll = [];
  List<Map<String, dynamic>> _movieCollectionsRows = [];
  bool _movieCollectionsLoading = false;
  bool _movieCollectionsLoadedOnce = false;
  Object? _movieCollectionsError;
  List<Map<String, dynamic>> _tvBrowseGroupedAll = [];
  List<Map<String, dynamic>> _musicBrowseGroupedAll = [];
  List<Map<String, dynamic>> _musicVideoBrowseGroupedAll = [];
  /// Thin-client cache: metadata rows keyed by `root:path` for Continue Watching art.
  final Map<String, Map<String, dynamic>> _cwCatalogCache = {};
  bool _cwCatalogHydrateInFlight = false;
  int _cwCatalogHydrateGen = 0;
  late final LibraryMoviesBrowseController _moviesBrowseController;
  late final LibraryTvBrowseController _tvBrowseController;
  final LibraryGridCascadeController _moviesGridCascade =
      LibraryGridCascadeController();
  final LibraryGridCascadeController _tvGridCascade =
      LibraryGridCascadeController();
  Object? _tvCascadeGeneration;
  String? _musicExtFilter;
  _MusicBrowseMode _musicBrowseMode = _MusicBrowseMode.artists;
  /// `null` = All (same default as Movies/TV); `#` = non-alpha names only.
  String? _musicLetterFilter;
  int? _musicGroupingCacheRevision;
  String? _musicGroupingCacheExtFilter;
  Map<String, List<Map<String, dynamic>>>? _musicByArtistCache;
  Map<String, List<Map<String, dynamic>>>? _musicByCompositeAlbumCache;
  String? _selectedMusicAlbum;
  final GlobalKey _selectedMusicAlbumTracksKey = GlobalKey();
  /// During music category refresh: last [enrichedCount] merged into local catalog.
  int _musicRefreshLastArtistsDone = 0;
  List<GameLibraryItem> _games = [];
  bool _gamesLoading = false;
  Object? _gamesError;
  String? _gamesStatusNote;
  bool _gamesRefreshBusy = false;
  double? _gamesRefreshProgress;
  String? _gamesRefreshLabel;
  String _gamesSearch = '';
  late final GamesLibraryService _gamesLibrary =
      GamesLibraryService(widget.client);
  /// Server [savedCatalogRevision] at each completed artist index (0-based).
  final Map<int, int> _musicRefreshSavedRevisionByArtist = {};
  /// Serialized silent catalog pulls so checkpoint deltas are never dropped.
  Future<void>? _catalogPullChain;
  /// Bumped when interaction pauses background work so in-flight silent pulls abort.
  int _silentCatalogPullGen = 0;
  /// True while [InteractionPauseController] is held for an active scroll gesture.
  bool _scrollInteractionPaused = false;
  /// Frame-throttle for [LibraryUserPriorityGate.bumpInteraction] during scroll.
  bool _scrollBumpScheduled = false;
  VoidCallback? _cancelScrollSettleResume;
  bool _musicArtistPortraitCheckpointInFlight = false;
  final ValueNotifier<int> _musicArtistPortraitWarmup = ValueNotifier(0);
  Set<String> _musicArtistPortraitWarmupMbids = {};
  Timer? _musicPortraitWarmupDebounce;
  int? _musicPortraitWarmupDoneRevision;
  String? _musicPortraitWarmupDoneLetter;
  bool _musicPortraitWarmupPassScheduled = false;
  static const int _musicPortraitWarmupMaxArtists = 36;
  static const int _musicPortraitWarmupChunk = 24;
  Map<String, dynamic>? get _catalogStatus => _libraryStatus.catalogStatus;
  bool get _serverBackgroundPaused => _libraryStatus.serverBackgroundPaused;
  bool _musicLocalPassComplete = false;
  /// After kicking server metadata work, poll status on the next tick (skip idle backoff).
  bool _forceNextCatalogStatusPoll = false;
  /// Prevents overlapping `libraryCatalogStatus` calls (short timer + slow server = request pile-up).
  bool _catalogStatusHttpInFlight = false;
  /// When catalog is idle, poll status only every N timer ticks (see [_catalogStatusPollPeriod]).
  int _idleCatalogStatusSkips = 0;
  /// True while the non-refresh path is awaiting the first catalog response.
  bool _catalogLoadInFlight = false;
  int _catalogLoadGen = 0;

  /// When another route (e.g. player) is on top, stop timers/SSE so we do not
  /// starve library HTTP while video or detail screens need the server.
  bool _libraryBackgroundPaused = false;
  int? _catalogRevisionAtRoutePush;

  Timer? _searchDebounce;

  int? _categoryFilterCacheRevision;
  String _categoryFilterSearch = '';
  final Map<String, List<Map<String, dynamic>>> _categoryFilterCache = {};

  static const int _posterPrefetchCols = 5;
  static const int _posterPrefetchVisibleRows = 6;
  static const int _posterPrefetchLookaheadRows = 4;

  /// Server-side pause for timer library scans + stale-metadata refresh (see AppBar control).

  late final MovieVersionSplitStore _movieSplitStore =
      MovieVersionSplitStore(widget.client.base);
  late final MovieBrowsePreferencesStore _movieBrowsePrefsStore =
      MovieBrowsePreferencesStore(widget.client.base);
  late final MovieCollectionOrderStore _movieCollectionOrderStore =
      MovieCollectionOrderStore(widget.client.base);
  /// Catalog paths (normalized) listed separately instead of merging with same-TMDB siblings.
  Set<String> _movieVersionSplitNormPaths = {};
  /// Normalized paths with metadata fix / re-fetch / apply in flight.
  final Set<String> _pendingMetaNormPaths = <String>{};
  /// Block SSE / revision silent sync briefly after Fix metadata so stale deltas cannot overwrite apply.
  DateTime? _metadataApplyMergeHoldUntil;

  /// Avoid setState during pointer / mouse-tracker device updates (context menus, dialogs).
  void _deferSetState(VoidCallback fn) {
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(fn);
    });
  }

  void _holdBackgroundCatalogMerge([
    Duration hold = const Duration(seconds: 4),
  ]) {
    _metadataApplyMergeHoldUntil = DateTime.now().add(hold);
    holdMetadataApplyCatalogMerge(hold);
  }

  bool _blocksBackgroundCatalogMerge() {
    if (_pendingMetaNormPaths.isNotEmpty) return true;
    if (MetadataApplyCoordinator.instance.queuedCount > 0) return true;
    if (metadataApplyCatalogMergeBlocked()) return true;
    final until = _metadataApplyMergeHoldUntil;
    if (until != null && DateTime.now().isBefore(until)) return true;
    return _musicRefreshBlocksCatalogMerge();
  }

  /// True while a user metadata apply is in-flight (per-item thumbnail loaders).
  bool _metadataApplyUiActive() {
    return _pendingMetaNormPaths.isNotEmpty ||
        MetadataApplyCoordinator.instance.queuedCount > 0 ||
        metadataApplyCatalogMergeBlocked();
  }

  /// Suppress full-grid browse masks during category refresh or metadata apply.
  bool _suppressBrowseGridMask() {
    return _deferBrowseGridReload() || _metadataApplyUiActive();
  }

  Future<void> _commitMetadataApplyCatalog(
    Map<String, dynamic> raw, {
    Iterable<({int root, String path})>? detailPaths,
  }) async {
    Map<String, dynamic> payload = raw;
    final updated = raw['updatedItems'];
    final items = raw['items'];
    if (updated is List && updated.isNotEmpty && items is! List) {
      final snap = await _catalogStore.readSnapshot();
      if (snap != null) {
        payload = mergeUpdatedCatalogItemsIntoSnapshot(
          snap,
          updated,
          catalogRevision: (raw['catalogRevision'] as num?)?.toInt(),
        );
      }
    }
    await _catalogStore.writeSnapshot(payload);
    if (detailPaths != null) {
      final detailCache = DetailBundleCache(widget.client.base);
      for (final t in detailPaths) {
        await detailCache.delete(root: t.root, path: t.path);
      }
    }
    _holdBackgroundCatalogMerge();
    if (!mounted) return;
    final rowsToPrefetch = <Map<String, dynamic>>[];
    if (updated is List) {
      for (final e in updated) {
        if (e is Map<String, dynamic>) {
          rowsToPrefetch.add(e);
        } else if (e is Map) {
          rowsToPrefetch.add(Map<String, dynamic>.from(e));
        }
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() {
        _applyCatalogPayload(payload);
        _libraryStatusNote = null;
      });
      _schedulePosterPrefetch();
      if (_tabs.index == 2) {
        _patchTvBrowseHubsAfterMetadataApply(
          detailPaths: detailPaths,
          updatedItems: rowsToPrefetch.isNotEmpty ? rowsToPrefetch : null,
        );
      }
      if (rowsToPrefetch.isNotEmpty) {
        LibraryUserPriorityGate.instance.whenIdle(() {
          if (!mounted || _libraryBackgroundPaused) return;
          unawaited(
            PosterDiskCache.instance.prefetchForCatalog(
              widget.client,
              rowsToPrefetch,
              concurrency: widget.client.posterPrefetchConcurrencyDefault(),
              shouldContinue: () =>
                  mounted &&
                  !_libraryBackgroundPaused &&
                  LibraryUserPriorityGate.instance.canRunHeavyBackgroundWork &&
                  !InteractionPauseController.instance.isPaused,
            ),
          );
        });
      }
      unawaited(_loadPlaybackProgress());
    });
  }
  /// Per-collection refresh sessions (Movies, TV, Music, Music videos).
  final CategoryRefreshCoordinator _refreshCoordinator =
      CategoryRefreshCoordinator();
  /// User pressed Stop — skip follow-up metadata refresh.
  bool _refreshAbortedByUser = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    homeCinemaRouteObserver.unsubscribe(this);
    final route = ModalRoute.of(context);
    if (route is PageRoute<dynamic>) {
      homeCinemaRouteObserver.subscribe(this, route);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _progressRepo.removeListener(_onPlaybackProgressRepoChanged);
    homeCinemaRouteObserver.unsubscribe(this);
    _catalogSyncService?.dispose();
    _tabs.removeListener(_onTabChanged);
    _tabs.dispose();
    _moviesGridController.dispose();
    _tvGridController.dispose();
    _videosGridController.dispose();
    _musicGridController.dispose();
    _photosGridController.dispose();
    _searchDebounce?.cancel();
    _musicPortraitWarmupDebounce?.cancel();
    _cancelScrollSettleResume?.call();
    _cancelScrollSettleResume = null;
    if (_scrollInteractionPaused) {
      _scrollInteractionPaused = false;
      InteractionPauseController.instance.resume();
    }
    LibraryUserPriorityGate.instance.onUserInteraction = null;
    LibraryUserPriorityGate.instance.onUserIdle = null;
    LibraryUserPriorityGate.instance.dispose();
    _musicArtistPortraitWarmup.dispose();
    _searchFilter.dispose();
    _search.dispose();
    _searchFocusNode.dispose();
    _libraryStatus.dispose();
    _moviesBrowseController.dispose();
    _tvBrowseController.dispose();
    _moviesGridCascade.dispose();
    _tvGridCascade.dispose();
    _catalogSync.dispose();
    LibrarySyncPanelBridge.instance.clear();
    LibrarySectionBridge.instance.unregisterJumpHandler();
    super.dispose();
  }

  @override
  void didPushNext() {
    _moviesBrowseController.cancelInFlight();
    _tvBrowseController.cancelInFlight();
    _catalogRevisionAtRoutePush = _localCatalogRevision;
    _pauseLibraryBackgroundWork();
  }

  @override
  void didPopNext() {
    _resumeLibraryBackgroundWork();
    if (mounted &&
        _moviesBrowseController.loading &&
        _moviesBrowseController.rows.isNotEmpty) {
      _moviesBrowseController.cancelInFlight();
    }
    if (mounted &&
        _tvBrowseController.loading &&
        _tvBrowseController.rows.isNotEmpty) {
      _tvBrowseController.cancelInFlight();
    }
  }

  void _pauseDeferrableBackgroundWork() {
    _silentCatalogPullGen++;
    _posterPrefetch?.paused = true;
    _posterPrefetch?.cancel();
    _musicPortraitWarmupDebounce?.cancel();
    _catalogSyncService?.pause();
  }

  void _resumeDeferrableBackgroundWork() {
    if (_libraryBackgroundPaused || !mounted) return;
    _posterPrefetch?.paused = InteractionPauseController.instance.isPaused;
    _catalogSyncService?.start();
    _resumeDeferrableBackgroundForActiveTab();
  }

  void _resumeDeferrableBackgroundForActiveTab() {
    if (!LibraryUserPriorityGate.instance.canRunHeavyBackgroundWork) return;
    _schedulePosterPrefetch();
    if (_tabs.index != 4 || _musicByArtistCache == null) return;
    final byArtist = _musicByArtistCache!;
    var artists = byArtist.keys.toList()
      ..sort(compareLibrarySortTitleStrings);
    artists = artists
        .where((a) => musicLetterMatchesName(a, _musicLetterFilter))
        .toList();
    _primeMusicPortraitWarmupWindow(byArtist, artists);
  }

  void _pauseLibraryBackgroundWork() {
    if (_libraryBackgroundPaused) return;
    _libraryBackgroundPaused = true;
    _moviesBrowseController.setBackgroundPaused(true);
    _tvBrowseController.setBackgroundPaused(true);
    _posterPrefetch?.paused = true;
    _posterPrefetch?.cancel();
    _catalogSyncService?.pause();
  }

  void _resumeLibraryBackgroundWork() {
    if (!_libraryBackgroundPaused) return;
    _libraryBackgroundPaused = false;
    _moviesBrowseController.setBackgroundPaused(false);
    _tvBrowseController.setBackgroundPaused(false);
    if (!mounted) return;
    _posterPrefetch?.paused = false;
    _catalogSyncService?.start();
    // Server owns discovery (FS watch / timers). On return, refresh visible
    // browse/progress only — never POST incremental without user Sync.
    _reloadVisibleAfterServerRevision();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state != AppLifecycleState.resumed) return;
    if (_libraryBackgroundPaused || !mounted) return;
    _reloadVisibleAfterServerRevision();
  }

  BrowseGridController? _activeGridController() {
    switch (_tabs.index) {
      case 1:
        return _moviesGridController;
      case 2:
        return _tvGridController;
      case 3:
        return _videosGridController;
      case 4:
        return _musicGridController;
      case 5:
        return _gamesGridController;
      case 6:
        return _photosGridController;
      default:
        return null;
    }
  }

  void _dismissSearchForNavigation() {
    if (_searchFocusNode.hasFocus) {
      _searchFocusNode.unfocus();
    }
  }

  void _focusActiveGridFirst() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _activeGridController()?.focusFirst();
    });
  }

  void _onTabNext() {
    _dismissSearchForNavigation();
    final next = (_tabs.index + 1) % _tabs.length;
    _tabs.animateTo(next);
    _focusActiveGridFirst();
  }

  void _onTabPrev() {
    _dismissSearchForNavigation();
    final prev = (_tabs.index - 1 + _tabs.length) % _tabs.length;
    _tabs.animateTo(prev);
    _focusActiveGridFirst();
  }

  void _jumpToSection(int index) {
    if (index < 0 || index >= _tabs.length) return;
    LibraryUserPriorityGate.instance.bumpInteraction();
    _dismissSearchForNavigation();
    LibrarySectionBridge.instance.popDetailRoutes();
    _tabs.animateTo(index);
    _focusActiveGridFirst();
  }

  void _onCollectionTileTap(int index) {
    LibraryUserPriorityGate.instance.bumpInteraction();
    LibrarySectionBridge.instance.popDetailRoutes();
    _tabs.animateTo(index);
    _focusActiveGridFirst();
    if (index == 5) {
      unawaited(_loadGames());
    } else if (index == 6) {
      unawaited(_ensurePhotosTabReady());
    }
  }

  bool _searchArrowRedirectsToGrid(KeyEvent event) {
    if (event is! KeyDownEvent || !_searchFocusNode.hasFocus) return false;
    if (_search.text.isNotEmpty) return false;
    GridMoveDirection? direction;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowUp:
        direction = GridMoveDirection.up;
      case LogicalKeyboardKey.arrowDown:
        direction = GridMoveDirection.down;
      case LogicalKeyboardKey.arrowLeft:
        direction = GridMoveDirection.left;
      case LogicalKeyboardKey.arrowRight:
        direction = GridMoveDirection.right;
      default:
        return false;
    }
    _dismissSearchForNavigation();
    final moved = _activeGridController()?.move(direction) ?? false;
    if (!moved) {
      _activeGridController()?.focusFirst();
    }
    return true;
  }

  void _onTabChanged() {
    if (_tabs.indexIsChanging) return;
    LibraryUserPriorityGate.instance.bumpInteraction();
    _pauseDeferrableBackgroundWork();
    // Hold pause for the full tab settle window (not just reverse 180ms).
    InteractionPauseController.instance.pause(InteractionKind.tab);
    _moviesBrowseController.cancelInFlight();
    _tvBrowseController.cancelInFlight();
    _publishSyncPanelToBridge();
    deferAfterTabAnimation(_tabs, () {
      if (!mounted) return;
      InteractionPauseController.instance.resume();
      if (_tabs.index == 0 || _tabs.index == 1 || _tabs.index == 2) {
        unawaited(_loadPlaybackProgress());
      }
      if (_tabs.index == 1 && _movieBrowseMode == _MovieBrowseMode.flat) {
        unawaited(_loadMovieBrowse());
      }
      if (_tabs.index == 2) {
        unawaited(_loadTvBrowse());
      }
      // Music videos (3) and Music (4) both need the music/music_video rows,
      // which a thin client doesn't hold until the tab is first opened.
      if ((_tabs.index == 3 || _tabs.index == 4) &&
          _thinCatalogClient &&
          !_musicCatalogLazyLoaded) {
        unawaited(_loadMusicCatalogLazy());
      }
      if (_tabs.index == 5) {
        unawaited(_loadGames());
      }
      if (_tabs.index == 6) {
        unawaited(_ensurePhotosTabReady());
      }
      if (_tabs.index != 4) {
        _musicPortraitWarmupPassScheduled = false;
      }
      _posterPrefetch?.scrollRow = 0;
      _posterPrefetch?.scrollPending = false;
      LibraryUserPriorityGate.instance.whenIdle(_resumeDeferrableBackgroundForActiveTab);
    });
  }

  void _onDrawerOpenChanged(bool opened) {
    if (opened) {
      return;
    }
    LibraryUserPriorityGate.instance.bumpInteraction();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focusActiveGridFirst();
    });
    _posterPrefetch?.paused = InteractionPauseController.instance.isPaused;
    LibraryUserPriorityGate.instance.whenIdle(_resumeDeferrableBackgroundWork);
  }

  bool get _isDrawerOpen =>
      _overlayDrawerKey.currentState?.isDrawerOpen ?? false;

  void _openLibraryDrawer() {
    _overlayDrawerKey.currentState?.toggleDrawer();
  }

  void _onSearchChanged(String _) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 280), () {
      if (!mounted) return;
      _searchFilter.value = _search.text.trim().toLowerCase();
      _categoryFilterCacheRevision = null;
    });
  }

  String _refreshCollectionButtonLabel() {
    switch (_tabs.index) {
      case 0:
        return 'Refresh entire library';
      case 1:
        return 'Refresh Movies collection';
      case 2:
        return 'Refresh TV collection';
      case 3:
        return 'Refresh Music videos collection';
      case 4:
        return 'Refresh Music collection';
      case 6:
        return 'Refresh Photos';
      default:
        return 'Refresh library';
    }
  }

  bool _appBarRefreshDisabled() {
    if (_items.isEmpty && _loading) return true;
    if (_tabs.index == 0) return _loading;
    return false;
  }

  Future<void> _onAppBarSyncPressed() async {
    await _incrementalRefresh(
      libraryCategory: _libraryCategoryForTabIndex(_tabs.index),
    );
  }

  /// Category passed to scoped incremental reconcile for the current library tab.
  String? _libraryCategoryForTabIndex(int index) {
    switch (index) {
      case 1:
        return 'movie';
      case 2:
        return 'tv';
      case 3:
        return 'music_video';
      case 4:
        return 'music';
      default:
        return null;
    }
  }

  Future<void> _onAppBarRebuildPressed() async {
    if (_tabs.index != 0) return;
    final messenger = ScaffoldMessenger.of(context);
    await _load(refresh: true);
      if (!mounted) return;
      if (_error != null && _items.isNotEmpty) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              'Rebuild failed; showing saved library.\n$_error',
            ),
          ),
        );
      } else if (_error != null) {
        messenger.showSnackBar(
          SnackBar(
            content: Text('Library rebuild failed.\n$_error'),
          ),
        );
      } else {
        messenger.showSnackBar(
          const SnackBar(content: Text('Library index updated.')),
        );
      }
      _reloadBrowseForCurrentTab(resetOffset: true);
  }

  Future<void> _onDockRefreshPressed() async {
    if (_tabs.index == 0) {
      await _onAppBarRebuildPressed();
    } else {
      await _onRefreshCollectionFromToolbar();
    }
  }

  void _reloadBrowseForCurrentTab({bool resetOffset = false}) {
    if (_tabs.index == 1 && _movieBrowseMode == _MovieBrowseMode.flat) {
      unawaited(_loadMovieBrowse(resetOffset: resetOffset));
    } else if (_tabs.index == 2) {
      unawaited(_loadTvBrowse(resetOffset: resetOffset));
    }
  }

  /// Visible-surface refresh after server revision bump (SSE / resume). Never
  /// POSTs incremental or pulls the full catalog onto the UI isolate.
  void _reloadVisibleAfterServerRevision() {
    if (!mounted || _libraryBackgroundPaused) return;
    _reloadBrowseForCurrentTab();
    if (_tabs.index == 0) {
      unawaited(_loadPlaybackProgress());
      unawaited(_loadHomeCollageSamples());
    }
  }

  Future<void> _onRefreshCollectionFromToolbar() async {
    switch (_tabs.index) {
      case 0:
        await _incrementalRefresh();
        return;
      case 1:
        await _refreshLibraryCategory('movie');
        return;
      case 2:
        await _refreshLibraryCategory('tv');
        return;
      case 3:
        await _refreshLibraryCategory('music_video');
        return;
      case 4:
        await _refreshLibraryCategory('music');
        return;
      case 5:
        await _refreshGamesMetadata();
        return;
      case 6:
        await _refreshPhotos();
        return;
      default:
        return;
    }
  }

  @override
  void initState() {
    super.initState();
    _photosConfigured = widget.photos.isConfigured;
    LibrarySectionBridge.instance.registerJumpHandler(_jumpToSection);
    _moviesBrowseController = LibraryMoviesBrowseController(
      client: widget.client,
      localFallbackItems: () => _thinCatalogClient ? const [] : _filteredForTab('movie'),
      onApplyClientFallback: ({
        required groupedAll,
        required String? letter,
        required int offset,
        required MovieBrowsePageSize pageSize,
      }) {
        _movieBrowseGroupedAll = groupedAll;
      },
    );
    _tvBrowseController = LibraryTvBrowseController(
      client: widget.client,
      localFallbackItems: () => _thinCatalogClient ? const [] : _filteredForTab('tv'),
      onApplyClientFallback: ({
        required groupedAll,
        required String? letter,
        required int offset,
        required int limit,
      }) {
        _tvBrowseGroupedAll = groupedAll;
      },
    );
    WidgetsBinding.instance.addObserver(this);
    final boot = widget.bootstrap;
    if (boot != null && boot.hasUsableLibrary) {
      _items = List<Map<String, dynamic>>.from(boot.catalogItems);
      _thinModeActive = boot.catalogItems.isEmpty;
      _thinCategoryCounts = boot.categoryCounts;
      _localCatalogRevision = boot.catalogRevision;
      _sessionState.catalogRevision = boot.catalogRevision;
      _movieBrowseGroupedAll = List<Map<String, dynamic>>.from(boot.movieBrowseRows);
      _tvBrowseGroupedAll = List<Map<String, dynamic>>.from(boot.tvBrowseRows);
      _musicBrowseGroupedAll =
          List<Map<String, dynamic>>.from(boot.musicBrowseRows);
      _musicVideoBrowseGroupedAll =
          List<Map<String, dynamic>>.from(boot.musicVideoBrowseRows);
      _moviesBrowseController.seedGroupedAll(boot.movieBrowseRows);
      _tvBrowseController.seedGroupedAll(boot.tvBrowseRows);
      if (boot.movieBrowseRows.isNotEmpty) {
        _moviesBrowseController.applyClientPage(asFallback: false);
      }
      if (boot.tvBrowseRows.isNotEmpty) {
        _tvBrowseController.applyClientPage(asFallback: false);
      }
      _loading = false;
    }
    _posterPrefetch = LibraryPosterPrefetchController(client: widget.client);
    LibraryUserPriorityGate.instance.onUserInteraction =
        _pauseDeferrableBackgroundWork;
    LibraryUserPriorityGate.instance.onUserIdle = _resumeDeferrableBackgroundWork;
    _catalogSyncService = LibraryCatalogSyncService(
      client: widget.client,
      onCatalogMeta: _onSseCatalogMeta,
      onRevisionPoll: _pollServerCatalogRevision,
      onStatusPoll: _fetchCatalogStatus,
      isActive: () =>
          mounted &&
          !_libraryBackgroundPaused &&
          LibraryUserPriorityGate.instance.canRunHeavyBackgroundWork,
    );
    _progressRepo.addListener(_onPlaybackProgressRepoChanged);
    _tabs.addListener(_onTabChanged);
    LibraryUserPriorityGate.instance.armInitialIdle();
    _catalogSyncService!.start();
    if (boot == null || !boot.hasUsableLibrary) {
      unawaited(_load(refresh: false));
    } else {
      unawaited(_loadPlaybackProgress());
      unawaited(_preloadHomeHubPhotos());
      unawaited(_loadHomeCollageSamples());
    }
    unawaited(_fetchCastConfig());
    unawaited(_fetchCatalogBackgroundPause());
    unawaited(_loadMovieSplitPrefs());
    unawaited(_movieCollectionOrderStore.ensureLoaded());
    unawaited(catalogErroredItemsStoreFor(widget.client.base).ensureLoaded());
    unawaited(_ensureLibraryRootsLoaded());
    unawaited(_loadGames());
    WidgetsBinding.instance
        .addPostFrameCallback((_) => unawaited(_loadPlaybackProgress()));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _publishSyncPanelToBridge();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _loadMovieBrowsePageSizePref();
      if (!mounted) return;
      if (widget.bootstrap != null) {
        _moviesBrowseController.applyClientPage(asFallback: false);
        _tvBrowseController.applyClientPage(asFallback: false);
      } else {
        _reloadActiveBrowseTab();
      }
      _maybeWarnSftpUnconfigured();
      _maybeWarnApiUnreachable();
    });
  }

  void _maybeWarnApiUnreachable() {
    if (!mounted) return;
    unawaited(() async {
      try {
        final h = await widget.client
            .health()
            .timeout(const Duration(seconds: 10));
        if (!mounted) return;
        if (h['ok'] == true) return;
      } catch (_) {
        if (!mounted) return;
        final base = widget.client.base;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Cannot reach the Home Cinema API at $base. '
              'Check HOMECINEMA_BASE_URL in your install .env and that the NAS '
              'server is running (port 8787).',
            ),
            duration: const Duration(seconds: 12),
          ),
        );
      }
    }());
  }

  void _maybeWarnSftpUnconfigured() {
    if (!mounted) return;
    if (!homecinemaApiHostIsRemote()) return;
    if (homecinemaLibrarySshConfigured()) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'SFTP playback disabled — add LIBRARY_SSH_HOST to your install .env '
          '(e.g. ~/Apps/Home Cinema/.env).',
        ),
        duration: Duration(seconds: 8),
      ),
    );
  }

  void _reloadActiveBrowseTab() {
    if (_tabs.index == 1 && _movieBrowseMode == _MovieBrowseMode.flat) {
      unawaited(_loadMovieBrowse());
    } else if (_tabs.index == 2) {
      unawaited(_loadTvBrowse());
    } else if (_tabs.index == 5) {
      unawaited(_loadGames());
    } else if (_tabs.index == 6) {
      unawaited(_ensurePhotosTabReady());
    }
  }

  Future<void> _ensureLibraryRootsLoaded() async {
    await _playResolver.refreshRootsFromServer(widget.client);
    final roots = await _playResolver.cachedRoots();
    if (mounted && roots.isNotEmpty) {
      setState(() => _libraryRoots = roots);
    }
  }

  String _physicalPathForRow(Map<String, dynamic> row) {
    return formatCatalogPhysicalPathFromRoots(
      _libraryRoots,
      _coerceRootId(row['root']),
      '${row['path'] ?? ''}',
    );
  }

  /// Rounded to whole minutes for Continue watching (`HH:MM`).
  String _formatResumeHhMm(double seconds) {
    var s = seconds;
    if (s.isNaN || s.isInfinite || s < 0) s = 0;
    var mins = (s / 60).round();
    if (mins == 0 && s >= 1) mins = 1;
    mins = mins.clamp(0, 99999);
    final h = mins ~/ 60;
    final m = mins % 60;
    return '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}';
  }

  String _continueWatchingTimestamp(double pos, double? dur) {
    if (dur != null && dur > 1) {
      return '${_formatResumeHhMm(pos)} / ${_formatResumeHhMm(dur)}';
    }
    return _formatResumeHhMm(pos);
  }

  bool _progressRowLooksLikeTv(
    Map<String, dynamic>? catalogRow,
    String path,
  ) {
    if (catalogRow != null) {
      final k = '${catalogRow['kind'] ?? ''}'.toLowerCase();
      final c = '${catalogRow['category'] ?? ''}'.toLowerCase();
      if (k == 'tv' || c == 'tv') return true;
    }
    final norm = path.replaceAll(r'\', '/').toLowerCase();
    if (norm.contains('/tv shows/') || norm.contains('/tv-shows/')) return true;
    return seasonEpisodeFromTvPath(path).$1 != null;
  }

  ({String title, String subtitle}) _continueWatchingRowLabels(
    Map<String, dynamic> progress,
    Map<String, dynamic>? catalogRow,
  ) {
    final path = '${progress['path'] ?? ''}'.replaceAll(r'\', '/');
    final pos = (progress['positionSec'] as num?)?.toDouble() ?? 0;
    final dur = (progress['durationSec'] as num?)?.toDouble();
    final timestamp = _continueWatchingTimestamp(pos, dur);

    if (_progressRowLooksLikeTv(catalogRow, path)) {
      final showTitle = catalogRow != null
          ? _tvShowGroupingKey(catalogRow)
          : (inferTvShowFolderTitleFromRelPath(path) ?? path.split('/').last);
      var season = catalogRow != null ? _seasonSortKey(catalogRow) : null;
      if (season != null && season < 0) season = null;
      season ??= seasonNumberFromTvPath(path);
      var episode = catalogRow != null ? _episodeNum(catalogRow) : null;
      episode ??= episodeNumberFromTvPath(path);

      final parts = <String>[];
      if (season != null && episode != null) {
        parts.add('Season $season · Episode $episode');
      } else if (season != null) {
        parts.add('Season $season');
      } else if (episode != null) {
        parts.add('Episode $episode');
      }

      if (catalogRow != null) {
        final epTitle = '${catalogRow['title'] ?? ''}'.trim();
        final showNorm = showTitle.trim().toLowerCase();
        if (epTitle.isNotEmpty && epTitle.toLowerCase() != showNorm) {
          parts.add(epTitle);
        }
      }

      parts.add(timestamp);
      return (title: showTitle, subtitle: parts.join(' · '));
    }

    final movieTitle = catalogRow != null
        ? '${catalogRow['title'] ?? catalogRow['fileName'] ?? path.split('/').last}'
        : path.split('/').last;
    return (title: movieTitle, subtitle: timestamp);
  }

  /// One Continue Watching row per TV series (latest episode by [updatedAt]).
  List<Map<String, dynamic>> _collapseContinueWatchingByShow(
    List<Map<String, dynamic>> rows,
  ) {
    final movies = <Map<String, dynamic>>[];
    final tvByShow = <String, Map<String, dynamic>>{};

    for (final row in rows) {
      final catalog = _catalogItemForProgress(row);
      final path = '${row['path'] ?? ''}';
      if (!_progressRowLooksLikeTv(catalog, path)) {
        movies.add(row);
        continue;
      }
      final showKey = catalog != null
          ? _tvShowGroupingKey(catalog)
          : (inferTvShowFolderTitleFromRelPath(path) ?? path);
      final prev = tvByShow[showKey];
      if (prev == null || _continueWatchingRowIsNewer(row, prev)) {
        tvByShow[showKey] = row;
      }
    }

    final tv = tvByShow.values.toList()
      ..sort((a, b) => _continueWatchingSortKey(b).compareTo(_continueWatchingSortKey(a)));
    final out = [...movies, ...tv];
    out.sort((a, b) => _continueWatchingSortKey(b).compareTo(_continueWatchingSortKey(a)));
    return out;
  }

  String _continueWatchingSortKey(Map<String, dynamic> row) {
    return '${row['updatedAt'] ?? ''}';
  }

  bool _continueWatchingRowIsNewer(
    Map<String, dynamic> candidate,
    Map<String, dynamic> existing,
  ) {
    final cAt = '${candidate['updatedAt'] ?? ''}';
    final eAt = '${existing['updatedAt'] ?? ''}';
    if (cAt != eAt) return cAt.compareTo(eAt) > 0;
    final cPos = (candidate['positionSec'] as num?)?.toDouble() ?? 0;
    final ePos = (existing['positionSec'] as num?)?.toDouble() ?? 0;
    return cPos > ePos;
  }

  Future<void> _fetchCatalogBackgroundPause() async {
    try {
      final m = await widget.client.libraryCatalogBackgroundPauseGet();
      if (!mounted) return;
      final p = m['paused'] == true;
      if (p != _serverBackgroundPaused) {
        _libraryStatus.setBackgroundPaused(p);
      }
    } catch (_) {
      /* offline */
    }
  }

  /// While [action] runs, pause server timer library walks when they were enabled,
  /// so MusicBrainz apply / re-fetch is not starved. Restores prior pause state
  /// only when this call turned the pause on.
  Future<T> _withUserMetadataPriority<T>(Future<T> Function() action) async {
    return withUserMetadataPriority(
      widget.client,
      action,
      serverAlreadyPaused: _serverBackgroundPaused,
      onPauseStateChanged: (paused) {
        if (mounted) _deferSetState(() => _libraryStatus.setBackgroundPaused(paused));
      },
    );
  }

  Future<void> _toggleServerBackgroundPause() async {
    final next = !_serverBackgroundPaused;
    try {
      await widget.client.libraryCatalogBackgroundPauseSet(paused: next);
      if (!mounted) return;
      _libraryStatus.setBackgroundPaused(next);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            next
                ? 'Background library scans and metadata refresh are paused on the server. '
                    'Use the sync button when you want updates.'
                : 'Background library work resumed on the server.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not change server pause.\n$e')),
      );
    }
  }

  Future<void> _fetchCastConfig() async {
    final cfg = await fetchCastReceiverConfig(widget.client);
    if (mounted) setState(() => _castConfig = cfg);
  }

  void _onPlaybackProgressRepoChanged() {
    if (!mounted) return;
    _playbackProgress = _progressRepo.entries;
    _jellyfinImportReady = _progressRepo.jellyfinImportReady;
    _jellyfinSyncInFlight = _progressRepo.jellyfinSyncInFlight;
    LibraryUserPriorityGate.instance.whenIdle(() {
      unawaited(_hydrateContinueWatchingCatalog());
    });
  }

  Future<void> _loadPlaybackProgress() async {
    if (!mounted) return;
    try {
      await _progressRepo.refreshFromServer();
      if (!mounted) return;
      setState(() {
        _playbackProgress = _progressRepo.entries;
        _jellyfinImportReady = _progressRepo.jellyfinImportReady;
      });
      LibraryUserPriorityGate.instance.whenIdle(() {
        unawaited(_hydrateContinueWatchingCatalog());
      });
    } catch (e) {
      if (kDebugMode && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not load watch progress: $e')),
        );
      }
    }
  }

  String _jellyfinImportResultMessage(Map<String, dynamic> r) {
    final hasWatchedImport = r.containsKey('watchedImported');
    if (!hasWatchedImport) {
      final n = r['imported'];
      final count = n is num ? n.toInt() : 0;
      return 'Jellyfin resume synced ($count row(s)), but this server build does not '
          'include watched-import. Rebuild and redeploy the Home Cinema server, '
          'then sync again.';
    }
    final n = r['imported'];
    final fromJellyfin = r['playableRowsFromJellyfin'];
    final unmatched = r['unmatchedSample'];
    final watched = r['watchedImported'];
    final resume = r['resumeImported'];

    if (n is num && n > 0) {
      var msg = 'Synced ${n.toInt()} title(s) from Jellyfin';
      final parts = <String>[];
      if (watched is num && watched > 0) {
        parts.add('${watched.toInt()} watched');
      }
      if (resume is num && resume > 0) {
        parts.add('${resume.toInt()} in progress');
      }
      if (parts.isNotEmpty) msg += ' (${parts.join(', ')})';
      if (fromJellyfin is num && fromJellyfin > n) {
        msg += ' — ${(fromJellyfin - n).toInt()} path mismatch';
      }
      msg += '.';
      return msg;
    }
    if (fromJellyfin is num && fromJellyfin == 0) {
      return 'Jellyfin has no resume or played items for this user. '
          'Watch something partially in Jellyfin, then sync again.';
    }
    final sample = unmatched is List && unmatched.isNotEmpty
        ? ' Example paths from Jellyfin: ${unmatched.take(2).map((e) => '$e').join(' · ')}.'
        : '';
    return 'Jellyfin had ${fromJellyfin is num ? fromJellyfin.toInt() : '?'} file(s) '
        'but none matched JELLYFIN_MEDIA_PATH_MAP_SYNC_JSON.$sample';
  }

  Future<void> _syncFromJellyfin({bool replace = false}) async {
    if (!mounted || _progressRepo.jellyfinSyncInFlight) return;
    try {
      final r = await _progressRepo.runJellyfinImport(replace: replace);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_jellyfinImportResultMessage(r))),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Jellyfin sync failed: $e')),
      );
    }
  }

  Future<void> _castContinueWatchingRow(
    Map<String, dynamic> progress,
    Map<String, dynamic>? catalogRow,
  ) async {
    if (!mounted) return;
    final root = (progress['root'] as num?)?.toInt() ?? 0;
    final path = '${progress['path'] ?? ''}';
    if (path.isEmpty) return;
    final labels = _continueWatchingRowLabels(progress, catalogRow);
    final pos = (progress['positionSec'] as num?)?.toDouble();
    final dur = (progress['durationSec'] as num?)?.toDouble();
    String? posterUrl;
    if (catalogRow != null) {
      posterUrl = resolveCatalogCachedImageUri(
        widget.client,
        catalogRow['posterLocalKey'] as String?,
      );
      final u = catalogRow['posterUrl'];
      if (posterUrl == null && u is String && u.trim().startsWith('http')) {
        posterUrl = u.trim();
      }
    }
    await runPlayOnTv(
      context,
      widget.client,
      root: root,
      relativePath: path,
      title: labels.title,
      subtitle: labels.subtitle,
      posterUrl: posterUrl,
      resumeSec: pos != null && pos >= 1 ? pos : null,
      durationSec: dur != null && dur > 0 ? dur : null,
      catalogMeta: catalogRow,
    );
  }

  Future<void> _confirmDeleteOneProgress(Map<String, dynamic> e) async {
    final root = (e['root'] as num?)?.toInt() ?? 0;
    final path = '${e['path'] ?? ''}';
    if (path.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove saved position?'),
        content: const Text(
          'This title will disappear from Continue watching until you play it again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await widget.client.libraryPlaybackProgressDelete(root: root, path: path);
      if (!mounted) return;
      await _loadPlaybackProgress();
    } catch (err) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not remove entry.\n$err')),
      );
    }
  }

  Future<void> _confirmClearPlaybackProgress() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear all continue watching?'),
        content: const Text(
          'Every saved play position on this server will be removed. '
          'This does not delete media files.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Clear all'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await widget.client.libraryPlaybackProgressClear();
      if (!mounted) return;
      await _loadPlaybackProgress();
    } catch (err) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not clear history.\n$err')),
      );
    }
  }

  PlaybackProgressIndex get _watchProgressIndex =>
      _progressRepo.entries.isNotEmpty
          ? _progressRepo.index
          : PlaybackProgressIndex.fromEntries(_playbackProgress);

  List<Map<String, dynamic>> _tvHubEpisodesFromItem(Map<String, dynamic> item) {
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

  /// Poster/path-only slim stubs (no titles/stills) must not short-circuit fat reload.
  bool _tvHubEpisodesAreThinStubs(List<Map<String, dynamic>> eps) {
    if (eps.isEmpty) return false;
    for (final e in eps) {
      final et = '${e['episodeTitle'] ?? e['episode_title'] ?? ''}'.trim();
      final still =
          '${e['episodeStillUrl'] ?? e['episodeStillLocalKey'] ?? ''}'.trim();
      final cat = '${e['category'] ?? e['kind'] ?? ''}'.trim().toLowerCase();
      final fn = '${e['fileName'] ?? ''}'.trim();
      if (et.isNotEmpty || still.isNotEmpty || cat == 'tv' || fn.isNotEmpty) {
        return false;
      }
    }
    return true;
  }

  /// Slim browse rows omit `_tvHubEpisodes`; rebuild from catalog + hub paths.
  List<Map<String, dynamic>> _resolveTvHubEpisodesForBrowseRow(
    Map<String, dynamic> item,
  ) {
    final embedded = _tvHubEpisodesFromItem(item);
    if (embedded.isNotEmpty && !_tvHubEpisodesAreThinStubs(embedded)) {
      return embedded
          .map((e) => repairTvCatalogItem(Map<String, dynamic>.from(e)))
          .toList();
    }
    final hubRootRaw = item['_tvHubRoot'];
    final hubRoot = hubRootRaw is int
        ? hubRootRaw
        : (hubRootRaw is num ? hubRootRaw.toInt() : 0);
    final rawPaths = item['_tvHubPaths'];
    if (rawPaths is List && rawPaths.isNotEmpty && hubRoot > 0) {
      final wantPaths = rawPaths
          .whereType<String>()
          .map(normalizeCatalogRelPath)
          .where((p) => p.isNotEmpty)
          .toSet();
      if (wantPaths.isNotEmpty) {
        final eps = <Map<String, dynamic>>[];
        for (final it in _items) {
          if (_coerceRootId(it['root']) != hubRoot) continue;
          final p = normalizeCatalogRelPath('${it['path'] ?? ''}');
          if (!wantPaths.contains(p)) continue;
          eps.add(repairTvCatalogItem(Map<String, dynamic>.from(it)));
        }
        if (eps.isNotEmpty) return dedupeTvHubEpisodes(eps);
      }
    }
    final showTitle = '${item['title'] ?? ''}'.trim();
    if (showTitle.isEmpty) return const [];
    final want = showTitle.toLowerCase();
    final eps = _items
        .where((it) {
          if ('${it['category']}'.toLowerCase() != 'tv') return false;
          final layout = inferTvShowFolderTitleFromRelPath('${it['path'] ?? ''}');
          if (layout != null && layout.trim().toLowerCase() == want) {
            return true;
          }
          return _tvShowGroupingKey(it).trim().toLowerCase() == want;
        })
        .map((e) => repairTvCatalogItem(Map<String, dynamic>.from(e)))
        .toList();
    return dedupeTvHubEpisodes(eps);
  }

  final Map<String, List<Map<String, dynamic>>> _tvHubEpisodeFetchCache = {};

  String _tvHubCacheKey(Map<String, dynamic> item) {
    final root = _hubRootFromBrowseRow(item) ?? 0;
    final title = '${item['title'] ?? ''}'.trim().toLowerCase();
    return '$root::$title';
  }

  /// Thin client: a slim TV browse row has no episodes and there is no local
  /// catalog to rebuild them from. Re-query browse for this show (non-slim) so
  /// the server returns the full `_tvHubEpisodes`, then cache + stamp the row.
  Future<List<Map<String, dynamic>>> _ensureTvHubEpisodes(
    Map<String, dynamic> item,
  ) async {
    final local = _resolveTvHubEpisodesForBrowseRow(item);
    if (local.isNotEmpty) return local;

    final cacheKey = _tvHubCacheKey(item);
    final cached = _tvHubEpisodeFetchCache[cacheKey];
    if (cached != null) return cached;

    final title = '${item['title'] ?? ''}'.trim();
    if (title.length < 2) return const [];
    final wantRoot = _hubRootFromBrowseRow(item);
    try {
      final raw = await widget.client
          .libraryBrowse(
            category: 'tv',
            searchQuery: title,
            slim: false,
            limit: 30,
          )
          .timeout(const Duration(seconds: 20));
      final rows = parseLibraryBrowseRows(raw);
      Map<String, dynamic>? match;
      for (final r in rows) {
        if ('${r['title'] ?? ''}'.trim().toLowerCase() !=
            title.toLowerCase()) {
          continue;
        }
        if (wantRoot != null) {
          final rRoot = _hubRootFromBrowseRow(r);
          if (rRoot != null && rRoot != wantRoot) continue;
        }
        match = r;
        break;
      }
      match ??= rows.isNotEmpty ? rows.first : null;
      if (match == null) return const [];
      final eps = _tvHubEpisodesFromItem(match)
          .map((e) => repairTvCatalogItem(Map<String, dynamic>.from(e)))
          .toList();
      final deduped = dedupeTvHubEpisodes(eps);
      if (deduped.isNotEmpty) {
        _tvHubEpisodeFetchCache[cacheKey] = deduped;
        item['_tvHubEpisodes'] = deduped;
      }
      return deduped;
    } catch (_) {
      return const [];
    }
  }

  int? _hubRootFromBrowseRow(Map<String, dynamic> item) {
    final hubRootRaw = item['_tvHubRoot'];
    final hubRoot = hubRootRaw is int
        ? hubRootRaw
        : (hubRootRaw is num ? hubRootRaw.toInt() : 0);
    if (hubRoot > 0) return hubRoot;
    final eps = _resolveTvHubEpisodesForBrowseRow(item);
    for (final e in eps) {
      final r = playbackProgressRootFromItem(e);
      if (r > 0) return r;
    }
    return null;
  }

  WatchDisplayState _watchDisplayForGridItem(
    Map<String, dynamic> item,
    String category,
  ) {
    final index = _watchProgressIndex;
    if (category == 'tv') {
      final eps = _resolveTvHubEpisodesForBrowseRow(item);
      return index.displayForShow(
        eps,
        fallbackRoot: _hubRootFromBrowseRow(item),
      );
    }
    if (category == 'movie') {
      return index.displayForMovie(item);
    }
    return WatchDisplayState.none;
  }

  Map<String, dynamic>? _catalogItemForProgress(Map<String, dynamic> e) {
    final root = (e['root'] as num?)?.toInt() ?? 0;
    final path = '${e['path'] ?? ''}'.replaceAll(r'\', '/');
    if (path.isEmpty) return null;

    final cacheKey = '$root:$path';
    final cached = _cwCatalogCache[cacheKey];
    if (cached != null) return cached;

    final detail = _sessionState.detailRows.get(root, path);
    if (detail != null) return detail;

    for (final it in _items) {
      if (it['root'] != root) continue;
      final p = '${it['path'] ?? ''}'.replaceAll(r'\', '/');
      if (p == path) return it;
    }

    for (final eps in _tvHubEpisodeFetchCache.values) {
      for (final ep in eps) {
        if (playbackProgressRootFromItem(ep) != root) continue;
        final p = '${ep['path'] ?? ''}'.replaceAll(r'\', '/');
        if (p == path) return ep;
      }
    }

    for (final show in _tvBrowseGroupedAll) {
      for (final ep in _resolveTvHubEpisodesForBrowseRow(show)) {
        if (playbackProgressRootFromItem(ep) != root) continue;
        final p = '${ep['path'] ?? ''}'.replaceAll(r'\', '/');
        if (p == path) return ep;
      }
    }

    for (final row in _movieBrowseGroupedAll) {
      if (_coerceRootId(row['root']) != root) continue;
      final p = '${row['path'] ?? ''}'.replaceAll(r'\', '/');
      if (p == path) return row;
    }

    return null;
  }

  String _progressCatalogCacheKey(int root, String path) =>
      '$root:${path.replaceAll(r'\', '/')}';

  bool _catalogRowHasContinueWatchingArt(
    Map<String, dynamic>? row, {
    required bool isTv,
  }) {
    if (row == null) return false;
    if (isTv) {
      if (resolveEpisodeStillUri(widget.client, row) != null) return true;
      if (resolveCatalogBackdropUri(widget.client, row) != null) return true;
      return resolveCatalogPosterUri(widget.client, row) != null;
    }
    if (resolveCatalogBackdropUri(widget.client, row) != null) return true;
    return resolveCatalogPosterUri(widget.client, row) != null;
  }

  Future<void> _hydrateContinueWatchingCatalog() async {
    if (!mounted || !_thinCatalogClient) return;
    final active = _collapseContinueWatchingByShow(
      _progressRepo.entries.where((e) => e['completed'] != true).toList(),
    ).take(24);
    final pending = <Map<String, dynamic>>[];
    for (final e in active) {
      final path = '${e['path'] ?? ''}'.replaceAll(r'\', '/');
      if (path.isEmpty) continue;
      final root = (e['root'] as num?)?.toInt() ?? 0;
      final key = _progressCatalogCacheKey(root, path);
      if (_cwCatalogCache.containsKey(key)) continue;
      final existing = _catalogItemForProgress(e);
      final isTv = _progressRowLooksLikeTv(existing, path);
      if (_catalogRowHasContinueWatchingArt(existing, isTv: isTv)) {
        if (existing != null) {
          _cwCatalogCache[key] = existing;
          _sessionState.detailRows.put(root, path, existing);
        }
        continue;
      }
      pending.add(e);
    }
    if (pending.isEmpty) return;

    final gen = ++_cwCatalogHydrateGen;
    if (_cwCatalogHydrateInFlight) return;
    _cwCatalogHydrateInFlight = true;
    var changed = false;
    try {
      const batchSize = 4;
      for (var i = 0; i < pending.length; i += batchSize) {
        if (!mounted || gen != _cwCatalogHydrateGen) return;
        if (!LibraryUserPriorityGate.instance.canRunHeavyBackgroundWork) {
          LibraryUserPriorityGate.instance.whenIdle(() {
            unawaited(_hydrateContinueWatchingCatalog());
          });
          return;
        }
        final batch = pending.skip(i).take(batchSize);
        await Future.wait(
          batch.map((e) async {
            final root = (e['root'] as num?)?.toInt() ?? 0;
            final path = '${e['path'] ?? ''}';
            if (path.isEmpty) return;
            try {
              final meta = await widget.client.libraryMetadata(
                path,
                root: root,
                requestTimeout: const Duration(seconds: 18),
              );
              if (meta.isEmpty) return;
              final row = Map<String, dynamic>.from(meta);
              row['root'] = root;
              row['path'] = path.replaceAll(r'\', '/');
              final key = _progressCatalogCacheKey(root, path);
              _cwCatalogCache[key] = row;
              _sessionState.detailRows.put(root, path, row);
              changed = true;
            } catch (_) {
              /* best-effort */
            }
          }),
        );
      }
    } finally {
      _cwCatalogHydrateInFlight = false;
    }
    if (changed &&
        mounted &&
        gen == _cwCatalogHydrateGen &&
        LibraryUserPriorityGate.instance.canRunHeavyBackgroundWork) {
      setState(() {});
    }
  }

  Future<void> _preloadHomeHubPhotos() async {
    await widget.photos.refreshConfiguration();
    if (!mounted) return;
    final configured = widget.photos.isConfigured;
    if (configured != _photosConfigured) {
      setState(() => _photosConfigured = configured);
    }
    if (!configured || widget.photos.timeline.isNotEmpty) return;
    try {
      await widget.photos.loadTimeline(reset: true);
      if (mounted) setState(() {});
    } catch (_) {
      /* collage stays placeholder until Photos tab opens */
    }
  }

  Future<void> _loadHomeCollageSamples() async {
    if (!_thinCatalogClient) return;
    try {
      final music = await fetchCatalogCollageSamples(
        widget.client,
        'music',
      );
      final musicVideo = await fetchCatalogCollageSamples(
        widget.client,
        'music_video',
      );
      if (!mounted) return;
      if (music.isEmpty && musicVideo.isEmpty) return;
      setState(() {
        if (music.isNotEmpty) {
          _musicBrowseGroupedAll = music;
        }
        if (musicVideo.isNotEmpty) {
          _musicVideoBrowseGroupedAll = musicVideo;
        }
      });
    } catch (_) {
      /* best-effort; tiles keep gradient placeholders */
    }
  }

  void _openPlayerFromProgress(
    Map<String, dynamic> e,
    Map<String, dynamic>? catalogRow,
  ) {
    unawaited(_openPlayerFromProgressImpl(e, catalogRow));
  }

  Future<void> _openPlayerFromProgressImpl(
    Map<String, dynamic> e,
    Map<String, dynamic>? catalogRow,
  ) async {
    final root = (e['root'] as num?)?.toInt() ?? 0;
    final path = '${e['path'] ?? ''}';
    if (path.isEmpty) return;
    final resume = (e['positionSec'] as num?)?.toDouble();
    if (!mounted) return;
    await openHomeCinemaPlayback(
      context,
      client: widget.client,
      root: root,
      relativePath: path,
      catalogSnapshot: catalogRow,
      resumePositionSec: resume,
      onPlayerClosed: () => unawaited(_loadPlaybackProgress()),
      onOpenTvShowHub: (ctx, meta, {initialSeasonSortKey}) =>
          openTvShowHubForMeta(
            ctx,
            widget.client,
            meta,
            initialSeasonSortKey: initialSeasonSortKey,
            initialWatchEntries: List<Map<String, dynamic>>.from(
              _playbackProgress,
            ),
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
  }

  List<Map<String, dynamic>> _tvHubEpisodesFromGridItem(
    Map<String, dynamic> item,
  ) {
    final raw = item['_tvHubEpisodes'];
    if (raw is List && raw.isNotEmpty) {
      final eps = <Map<String, dynamic>>[];
      for (final e in raw) {
        if (e is Map<String, dynamic>) {
          eps.add(e);
        } else if (e is Map) {
          eps.add(Map<String, dynamic>.from(e));
        }
      }
      if (eps.isNotEmpty) return eps;
    }
    return _tvHubEpisodesFromItem(item);
  }

  // NOTE: The tile [BuildContext] passed by the grid can be defunct after the
  // episode fetch await (the TV grid rebuilds during the cascade reveal / poster
  // prefetch). Navigate off the State's own context, guarded by [mounted].
  Future<void> _openTvShowHub(
    BuildContext _tileContext,
    Map<String, dynamic> item,
  ) async {
    final eps = await _ensureTvHubEpisodes(item);
    if (!mounted || eps.isEmpty) return;
    final name = '${item['title'] ?? '?'}';
    final hubRoot = _hubRootFromBrowseRow(item) ?? 0;
    int? tmdbTvId;
    for (final e in eps) {
      final id = e['tmdbId'];
      if (id is num) {
        tmdbTvId = id.toInt();
        break;
      }
    }
    await Navigator.of(context).push(
      homeCinemaLibraryGateRoute<void>(
        prepare: (c) => precacheCatalogPosterForItem(
          c,
          client: widget.client,
          item: item,
        ),
        destinationBuilder: (c) => TvShowHubScreen(
          client: widget.client,
          showTitle: name,
          episodes: eps,
          libraryRoot: hubRoot != 0 ? hubRoot : null,
          tmdbTvId: tmdbTvId,
          initialWatchEntries: List<Map<String, dynamic>>.from(
            _playbackProgress,
          ),
        ),
      ),
    );
    if (!mounted) return;
    unawaited(_loadPlaybackProgress());
  }

  Future<void> _quickPlayTvShowFromGrid(
    BuildContext _tileContext,
    Map<String, dynamic> item,
  ) async {
    final eps = await _ensureTvHubEpisodes(item);
    if (!mounted || eps.isEmpty) return;
    final pick = pickEpisodeForShowQuickPlay(eps, _watchProgressIndex);
    if (pick == null || !mounted) return;
    await openTvEpisodeQuickPlay(
      context,
      client: widget.client,
      episode: pick.episode,
      resumePositionSec: pick.resumePositionSec,
      onPlayerClosed: () => unawaited(_loadPlaybackProgress()),
    );
  }

  Widget _homeTabBody(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }

    return ListView(
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        CollectionsStrip(
          client: widget.client,
          immichClient: widget.photos.client,
          tiles: _collectionTiles(),
          onTileTap: _onCollectionTileTap,
        ),
        if (!_photosConfigured)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              HomeHubMetrics.pagePaddingH,
              12,
              HomeHubMetrics.pagePaddingH,
              0,
            ),
            child: Card(
              color: LibrarySection.photos.accentMuted,
              child: ListTile(
                leading: Icon(
                  Icons.photo_library_outlined,
                  color: LibrarySection.photos.accent,
                ),
                title: const Text('Connect Photos'),
                subtitle: const Text(
                  'Link your Immich library to browse photos here.',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _onCollectionTileTap(6),
              ),
            ),
          ),
        MediaShelf(
          title: 'Continue Watching',
          height: null,
          belowTitle: ListenableBuilder(
            listenable: _progressRepo,
            builder: (context, _) {
              final active = _collapseContinueWatchingByShow(
                _progressRepo.entries
                    .where((e) => e['completed'] != true)
                    .toList(),
              ).take(24).toList();
              return Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  TextButton(
                    onPressed: _progressRepo.jellyfinSyncInFlight
                        ? null
                        : () => unawaited(_syncFromJellyfin()),
                    child: _progressRepo.jellyfinSyncInFlight
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('Sync from Jellyfin'),
                  ),
                  if (active.isNotEmpty)
                    TextButton(
                      onPressed: _progressRepo.jellyfinSyncInFlight
                          ? null
                          : () => unawaited(_confirmClearPlaybackProgress()),
                      child: const Text('Clear all'),
                    ),
                ],
              );
            },
          ),
          child: ListenableBuilder(
            listenable: _progressRepo,
            builder: (context, _) {
              final active = _collapseContinueWatchingByShow(
                _progressRepo.entries
                    .where((e) => e['completed'] != true)
                    .toList(),
              ).take(24).toList();
              if (active.isEmpty) {
                return Padding(
                  padding: const EdgeInsets.fromLTRB(
                    HomeHubMetrics.pagePaddingH,
                    0,
                    HomeHubMetrics.pagePaddingH,
                    0,
                  ),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      _progressRepo.jellyfinImportReady
                          ? 'Play something from your library, or sync resume positions from Jellyfin.'
                          : 'Play something from Movies, TV, or Music to see it here.',
                      style: homeCinemaBodyStyle(
                        fontSize: HomeHubMetrics.bodySubtitleSize,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                );
              }
              return LayoutBuilder(
                builder: (context, constraints) {
                  final rowWidth = constraints.maxWidth -
                      HomeHubMetrics.pagePaddingH * 2;
                  return HomeFlowWrap(
                    gap: HomeHubMetrics.cwTileGap,
                    children: [
                      for (final e in active) ...[
                        Builder(
                          builder: (context) {
                            final it = _catalogItemForProgress(e);
                            final labels =
                                _continueWatchingRowLabels(e, it);
                            final path = '${e['path'] ?? ''}';
                            final isTv =
                                _progressRowLooksLikeTv(it, path);
                            final row = it ?? <String, dynamic>{
                              'root': e['root'],
                              'path': e['path'],
                              'title': labels.title,
                              'fileName': labels.title,
                              if (isTv) 'category': 'tv',
                            };
                            final pos =
                                (e['positionSec'] as num?)?.toDouble() ??
                                    0;
                            final dur =
                                (e['durationSec'] as num?)?.toDouble() ??
                                    0;
                            final idealW = HomeHubMetrics.cwThumbnailWidth;
                            final tileW = HomeHubMetrics.fitItemWidth(
                              idealWidth: idealW,
                              maxRowWidth: rowWidth,
                            );
                            return ContinueWatchingTile(
                              client: widget.client,
                              catalogItem: row,
                              title: labels.title,
                              subtitle: labels.subtitle,
                              positionSec: pos,
                              durationSec: dur,
                              isTv: isTv,
                              tileWidth: tileW,
                              onTap: () => _openPlayerFromProgress(e, row),
                              onCast: () => unawaited(
                                _castContinueWatchingRow(e, row),
                              ),
                              onRemove: () =>
                                  unawaited(_confirmDeleteOneProgress(e)),
                            );
                          },
                        ),
                      ],
                    ],
                  );
                },
              );
            },
          ),
        ),
        MediaShelf(
          title: 'Recently added',
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              HomeHubMetrics.pagePaddingH,
              0,
              HomeHubMetrics.pagePaddingH,
              0,
            ),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Not tracked per file yet. Browse a collection after a catalog refresh.',
                style: homeCinemaBodyStyle(
                  fontSize: HomeHubMetrics.bodySubtitleSize,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            HomeHubMetrics.pagePaddingH,
            8,
            HomeHubMetrics.pagePaddingH,
            0,
          ),
          child: TvReceiverSetupCard(config: _castConfig),
        ),
      ],
    );
  }

  String _collectionCountLabel(int count, String singular, String plural) {
    if (count == 1) return '1 $singular';
    return '$count $plural';
  }

  int _collectionCountFor(String category) {
    if (_thinCatalogClient) {
      return _thinCategoryCounts[category] ?? 0;
    }
    return _filteredForTab(category).length;
  }

  /// Poster sources for a Home-hub tile. Prefer full-catalog collage when we
  /// have items for the category (full mode, or music after the Music tab lazy
  /// loads), else fall back to server browse rows (movie/TV already carry
  /// poster fields in thin mode).
  List<Map<String, dynamic>> _collectionCollageFor(
    String category,
    List<Map<String, dynamic>> thinRows,
  ) {
    final fromItems = recentCollageItemsForCategory(_items, category);
    if (fromItems.isNotEmpty) return fromItems;
    if (category == 'music') {
      final posterRows = recentPosterItemsForCategory(thinRows, category);
      if (posterRows.isNotEmpty) return posterRows;
    }
    return thinRows
        .where(catalogItemHasPoster)
        .take(4)
        .map((r) => Map<String, dynamic>.from(r))
        .toList();
  }

  List<CollectionTileData> _collectionTiles() {
    final gamesCount = _games.length;
    return [
      CollectionTileData(
        section: LibrarySection.movies,
        tabIndex: 1,
        label: 'Movies',
        countLabel:
            _collectionCountLabel(_collectionCountFor('movie'), 'title', 'titles'),
        collageItems: _collectionCollageFor('movie', _movieBrowseGroupedAll),
      ),
      CollectionTileData(
        section: LibrarySection.tv,
        tabIndex: 2,
        label: 'TV',
        countLabel:
            _collectionCountLabel(_collectionCountFor('tv'), 'episode', 'episodes'),
        collageItems: _collectionCollageFor('tv', _tvBrowseGroupedAll),
      ),
      CollectionTileData(
        section: LibrarySection.musicVideo,
        tabIndex: 3,
        label: 'Music videos',
        countLabel: _collectionCountLabel(
            _collectionCountFor('music_video'), 'video', 'videos'),
        collageItems: _collectionCollageFor('music_video', _musicVideoBrowseGroupedAll),
      ),
      CollectionTileData(
        section: LibrarySection.music,
        tabIndex: 4,
        label: 'Music',
        countLabel:
            _collectionCountLabel(_collectionCountFor('music'), 'track', 'tracks'),
        collageItems: _collectionCollageFor('music', _musicBrowseGroupedAll),
      ),
      CollectionTileData(
        section: LibrarySection.games,
        tabIndex: 5,
        label: 'Games',
        countLabel: _collectionCountLabel(gamesCount, 'game', 'games'),
        collageItems: _games
            .take(4)
            .map(
              (g) => <String, dynamic>{
                'title': g.title,
                'posterUrl': g.coverUrl,
                'posterLocalKey': g.posterLocalKey,
              },
            )
            .toList(),
      ),
      if (_photosConfigured)
        CollectionTileData(
          section: LibrarySection.photos,
          tabIndex: 6,
          label: 'Photos',
          countLabel: _collectionCountLabel(
            widget.photos.timeline.length,
            'photo',
            'photos',
          ),
          collageItems: widget.photos.timeline
              .take(4)
              .map(
                (a) => <String, dynamic>{
                  'title': a.originalFileName,
                  'immichAssetId': a.id,
                },
              )
              .toList(),
        ),
    ];
  }

  /// During music refresh the server owns metadata; client syncs once at completion.
  bool _musicRefreshObserveOnly() =>
      _refreshCoordinator.forKind('music').isActive;

  /// Artist-profiles refresh may merge catalog changelog for new MBIDs mid-job.
  bool _musicRefreshBlocksCatalogMerge() =>
      _musicRefreshObserveOnly() &&
      !_refreshCoordinator.musicArtistProfiles.isActive;

  void _onSseCatalogMeta(Map<String, dynamic> m) {
    if (!mounted || _catalogLoadInFlight) return;
    if (_loading && _items.isEmpty) return;
    if (_thinCatalogClient) {
      final raw = m['categoryCounts'];
      if (raw is Map) {
        final counts = <String, int>{};
        raw.forEach((k, v) {
          final n = (v is num) ? v.toInt() : int.tryParse('$v');
          if (n != null) counts['$k'] = n;
        });
        if (counts.isNotEmpty) {
          setState(() => _thinCategoryCounts = counts);
        }
      }
    }
    final serverRev = (m['catalogRevision'] as num?)?.toInt() ?? 0;
    final local = _localCatalogRevision;
    if (local == null || serverRev > local) {
      if (mounted) {
        setState(() {
          _localCatalogRevision = serverRev;
          _sessionState.catalogRevision = serverRev;
        });
      }
      LibraryUserPriorityGate.instance.whenIdle(_reloadVisibleAfterServerRevision);
    }
  }

  void _startRevisionPolling() {
    _catalogSyncService?.start();
  }

  /// SSE reconnect fallback: meta only — refresh visible pages, never full pull.
  Future<void> _pollServerCatalogRevision() async {
    if (!mounted || (_loading && _items.isEmpty) || _libraryBackgroundPaused) {
      return;
    }
    if (!LibraryUserPriorityGate.instance.canRunHeavyBackgroundWork) return;
    if (_localCatalogRevision == null) return;
    try {
      final m = await widget.client.libraryCatalogMeta();
      if (!mounted || m['ok'] != true) return;
      final serverRev = (m['catalogRevision'] as num?)?.toInt() ?? 0;
      if (serverRev > _localCatalogRevision!) {
        setState(() {
          _localCatalogRevision = serverRev;
          _sessionState.catalogRevision = serverRev;
        });
        _reloadVisibleAfterServerRevision();
      }
    } catch (_) {
      /* offline — ignore */
    }
  }

  /// Pull catalog after a **user-initiated** refresh/scan finishes.
  /// Not used for SSE / idle revision bumps (see [_reloadVisibleAfterServerRevision]).
  Future<void> _enqueueSilentCatalogPull({int? untilRevision}) {
    if (!LibraryUserPriorityGate.instance.canRunHeavyBackgroundWork) {
      LibraryUserPriorityGate.instance.whenIdle(() {
        unawaited(_enqueueSilentCatalogPull(untilRevision: untilRevision));
      });
      return Future<void>.value();
    }
    _catalogPullChain = (_catalogPullChain ?? Future<void>.value()).then((_) async {
      await _silentPullCatalogFromServer(untilRevision: untilRevision);
    });
    return _catalogPullChain!;
  }

  Future<void> _applyThinChangelogSync(Map<String, dynamic> changes) async {
    if (changes['unchanged'] == true) {
      final nr = (changes['catalogRevision'] as num?)?.toInt();
      if (nr != null && mounted) {
        setState(() {
          _localCatalogRevision = nr;
          _sessionState.catalogRevision = nr;
        });
      }
      return;
    }
    if (changes['reset'] == true) {
      final nr = (changes['catalogRevision'] as num?)?.toInt();
      if (nr != null && mounted) {
        setState(() => _localCatalogRevision = nr);
      }
      _reloadBrowseForCurrentTab();
      return;
    }
    for (final key in ['added', 'updated']) {
      final list = changes[key];
      if (list is! List) continue;
      for (final e in list) {
        if (e is Map) {
          final row = Map<String, dynamic>.from(e);
          final root = (row['root'] as num?)?.toInt();
          final path = row['path'] as String?;
          if (root != null && path != null && path.isNotEmpty) {
            _sessionState.detailRows.put(root, path, row);
          }
        }
      }
    }
    final nr = (changes['catalogRevision'] as num?)?.toInt();
    if (nr != null && mounted) {
      setState(() {
        _localCatalogRevision = nr;
        _sessionState.catalogRevision = nr;
      });
    }
    final addedCount = (changes['added'] is List) ? (changes['added'] as List).length : 0;
    final removedCount =
        (changes['removed'] is List) ? (changes['removed'] as List).length : 0;
    if (_thinCatalogClient && (addedCount > 0 || removedCount > 0)) {
      unawaited(_refreshThinCategoryCounts());
    }
    _reloadBrowseForCurrentTab();
  }

  /// Re-fetch server per-category counts for Home-hub tiles (thin mode) after
  /// the catalog gains or loses items.
  Future<void> _refreshThinCategoryCounts() async {
    if (!_thinCatalogClient) return;
    try {
      final m = await widget.client.libraryCatalogMeta();
      if (!mounted || m['ok'] != true) return;
      final raw = m['categoryCounts'];
      if (raw is! Map) return;
      final counts = <String, int>{};
      raw.forEach((k, v) {
        final n = (v is num) ? v.toInt() : int.tryParse('$v');
        if (n != null) counts['$k'] = n;
      });
      if (counts.isNotEmpty) {
        setState(() => _thinCategoryCounts = counts);
      }
    } catch (_) {
      /* offline — keep prior counts */
    }
  }

  Future<void> _silentPullCatalogFromServer({int? untilRevision}) async {
    if (!mounted) return;
    if (_catalogLoadInFlight) return;
    if (_loading && _items.isEmpty) return;
    if (_blocksBackgroundCatalogMerge()) return;
    if (!LibraryUserPriorityGate.instance.canRunHeavyBackgroundWork) {
      LibraryUserPriorityGate.instance.whenIdle(() {
        unawaited(_enqueueSilentCatalogPull(untilRevision: untilRevision));
      });
      return;
    }
    final pullGen = _silentCatalogPullGen;

    final maxAttempts = untilRevision != null ? 12 : 1;
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      if (!mounted) return;
      if (pullGen != _silentCatalogPullGen ||
          !LibraryUserPriorityGate.instance.canRunHeavyBackgroundWork) {
        LibraryUserPriorityGate.instance.whenIdle(() {
          unawaited(_enqueueSilentCatalogPull(untilRevision: untilRevision));
        });
        return;
      }
      try {
        Map<String, dynamic> raw;
        final localRev = _localCatalogRevision;
        if (localRev != null && _thinCatalogClient) {
          final changes = await widget.client.libraryCatalogChangesSince(
            sinceRevision: localRev,
          );
          if (!mounted) return;
          if (pullGen != _silentCatalogPullGen ||
              !LibraryUserPriorityGate.instance.canRunHeavyBackgroundWork) {
            LibraryUserPriorityGate.instance.whenIdle(() {
              unawaited(_enqueueSilentCatalogPull(untilRevision: untilRevision));
            });
            return;
          }
          await _applyThinChangelogSync(changes);
          if (untilRevision != null &&
              (_localCatalogRevision ?? 0) < untilRevision &&
              attempt + 1 < maxAttempts) {
            await Future<void>.delayed(
              Duration(milliseconds: 250 + attempt * 200),
            );
            continue;
          }
          return;
        }
        if (localRev != null) {
          try {
            final changes = await widget.client.libraryCatalogChangesSince(
              sinceRevision: localRev,
            );
            if (changes['unchanged'] == true) {
              final nr = (changes['catalogRevision'] as num?)?.toInt();
              final revisionAdvanced = nr != null && nr > localRev;
              final profilesPortraitSync =
                  _refreshCoordinator.musicArtistProfiles.isActive ||
                  '${_catalogStatus?['phase'] ?? ''}'.toLowerCase() ==
                      'portraits';
              if (nr != null && mounted) {
                setState(() => _localCatalogRevision = nr);
              }
              if (!(revisionAdvanced && profilesPortraitSync)) {
                if (untilRevision != null &&
                    (_localCatalogRevision ?? 0) < untilRevision &&
                    attempt + 1 < maxAttempts) {
                  await Future<void>.delayed(
                    Duration(milliseconds: 250 + attempt * 200),
                  );
                  continue;
                }
                return;
              }
              // Revision moved but changelog missed item fields — delta below.
            } else if (changes['reset'] != true &&
                (changes.containsKey('added') ||
                    changes.containsKey('updated') ||
                    changes.containsKey('removed'))) {
              final fallbackSnap = _items.isNotEmpty
                  ? <String, dynamic>{
                      'version': 3,
                      'items': _items,
                      if (_localCatalogRevision != null)
                        'catalogRevision': _localCatalogRevision,
                      if (_generatedAt != null) 'generatedAt': _generatedAt,
                    }
                  : null;
              final snap =
                  await _catalogStore.readSnapshot() ?? fallbackSnap;
              if (snap != null) {
                final merged = await _catalogStore.applyCatalogChanges(
                  changes,
                  fallbackSnapshot: snap,
                );
                if (merged != null && mounted) {
                  final fromServer = parseCatalogPayload(merged);
                  if (fromServer.items.isEmpty && _items.isNotEmpty) {
                    return;
                  }
                  if (pullGen != _silentCatalogPullGen ||
                      !LibraryUserPriorityGate
                          .instance.canRunHeavyBackgroundWork) {
                    LibraryUserPriorityGate.instance.whenIdle(() {
                      unawaited(
                        _enqueueSilentCatalogPull(untilRevision: untilRevision),
                      );
                    });
                    return;
                  }
                  await yieldToMain();
                  if (!mounted ||
                      pullGen != _silentCatalogPullGen ||
                      !LibraryUserPriorityGate
                          .instance.canRunHeavyBackgroundWork) {
                    LibraryUserPriorityGate.instance.whenIdle(() {
                      unawaited(
                        _enqueueSilentCatalogPull(untilRevision: untilRevision),
                      );
                    });
                    return;
                  }
                  setState(() {
                    _applyCatalogPayload(merged);
                    _libraryStatusNote = null;
                  });
                  await yieldToMain();
                  _schedulePosterPrefetch();
                  if (_tabs.index == 0) unawaited(_loadPlaybackProgress());
                  if (untilRevision != null &&
                      (_localCatalogRevision ?? 0) < untilRevision &&
                      attempt + 1 < maxAttempts) {
                    await Future<void>.delayed(
                      Duration(milliseconds: 250 + attempt * 200),
                    );
                    continue;
                  }
                  return;
                }
              }
            }
          } catch (_) {
            /* fall back to revision-gated full delta */
          }
          raw = await widget.client.libraryCatalogDeltaSince(
            sinceRevision: localRev,
          );
          if (raw['unchanged'] == true) {
            final nr = (raw['catalogRevision'] as num?)?.toInt();
            if (nr != null && mounted) {
              setState(() => _localCatalogRevision = nr);
            }
            if (untilRevision != null &&
                (_localCatalogRevision ?? 0) < untilRevision &&
                attempt + 1 < maxAttempts) {
              await Future<void>.delayed(
                Duration(milliseconds: 250 + attempt * 200),
              );
              continue;
            }
            return;
          }
        } else {
          raw = await widget.client.libraryCatalog(refresh: false);
        }
        if (!mounted) return;
        final fromServer = parseCatalogPayload(raw);
        if (fromServer.items.isEmpty && _items.isNotEmpty) return;
        await _catalogStore.writeSnapshot(raw);
        if (!mounted) return;
        if (pullGen != _silentCatalogPullGen ||
            !LibraryUserPriorityGate.instance.canRunHeavyBackgroundWork) {
          LibraryUserPriorityGate.instance.whenIdle(() {
            unawaited(_enqueueSilentCatalogPull(untilRevision: untilRevision));
          });
          return;
        }
        await yieldToMain();
        if (!mounted ||
            pullGen != _silentCatalogPullGen ||
            !LibraryUserPriorityGate.instance.canRunHeavyBackgroundWork) {
          LibraryUserPriorityGate.instance.whenIdle(() {
            unawaited(_enqueueSilentCatalogPull(untilRevision: untilRevision));
          });
          return;
        }
        setState(() {
          _applyCatalogPayload(raw);
          _libraryStatusNote = null;
        });
        await yieldToMain();
        _schedulePosterPrefetch();
        if (_tabs.index == 0) unawaited(_loadPlaybackProgress());

        if (untilRevision != null &&
            (_localCatalogRevision ?? 0) < untilRevision &&
            attempt + 1 < maxAttempts) {
          await Future<void>.delayed(
            Duration(milliseconds: 250 + attempt * 200),
          );
          continue;
        }
        return;
      } catch (_) {
        if (untilRevision != null && attempt + 1 < maxAttempts) {
          await Future<void>.delayed(
            Duration(milliseconds: 400 + attempt * 250),
          );
          continue;
        }
        return;
      }
    }
  }

  /// Timer tick; actual HTTP to [libraryCatalogStatus] is throttled when idle (see skip ticks below).
  static const Duration _catalogStatusPollPeriod = Duration(seconds: 5);
  /// When catalog is not building/enriching: one status request every [period × ticks] ≈ 5 min.
  /// (SSE + [libraryCatalogMeta] still catch catalogRevision bumps.)
  static const int _catalogStatusIdleSkipTicks = 60;
  /// Server background scans paused: poll even less often (~10 min).
  static const int _catalogStatusIdleSkipTicksPaused = 120;

  void _clearAllCategoryRefreshSessions() {
    _refreshCoordinator.clearAll();
    _musicRefreshLastArtistsDone = 0;
    _musicRefreshSavedRevisionByArtist.clear();
    _catalogPullChain = null;
  }

  void _abortUserRefreshSession({bool clearAbortedFlag = false}) {
    _refreshAbortedByUser = !clearAbortedFlag;
    _clearAllCategoryRefreshSessions();
    _stopFastCatalogStatusPolling();
  }

  Future<void> _onCancelCurrentCatalogScan() async {
    final messenger = ScaffoldMessenger.of(context);
    _catalogLoadGen++;
    setState(_abortUserRefreshSession);
    _forceNextCatalogStatusPoll = true;
    if (_catalogLoadInFlight || (_loading && _items.isNotEmpty)) {
      setState(() {
        _loading = false;
        _catalogLoadInFlight = false;
      });
      _schedulePosterPrefetch();
    } else if (_catalogLoadInFlight || _loading) {
      final snap = CatalogSessionCache.instance.readSnapshot();
      if (snap != null && parseCatalogPayload(snap).items.isNotEmpty) {
        setState(() {
          _applyCatalogPayload(snap);
          _loading = false;
          _catalogLoadInFlight = false;
          _error = null;
        });
        _schedulePosterPrefetch();
      } else {
        setState(() {
          _loading = false;
          _catalogLoadInFlight = false;
          if (_items.isEmpty) {
            _error = Exception(
              'Scan cancelled before the library finished loading.',
            );
          }
        });
      }
    }
    try {
      await widget.client.libraryCatalogCancel();
      await _waitForCatalogPumpIdle();
      if (!mounted) return;
      messenger.showSnackBar(
        const SnackBar(content: Text('Scan cancelled.')),
      );
      unawaited(_fetchCatalogStatus(respectIdleThrottle: false));
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(content: Text('Cancel failed.\n$e')),
      );
    }
  }

  /// After cancel, the server must release mutationPumpRunning before another refresh.
  Future<void> _waitForCatalogPumpIdle({
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      if (!mounted) return;
      await _fetchCatalogStatus(respectIdleThrottle: false);
      final s = _catalogStatus;
      final pumpBusy = s?['mutationPumpRunning'] == true;
      final queueLen = (s?['mutationQueueLength'] as num?)?.toInt() ?? 0;
      if (!pumpBusy && queueLen == 0) return;
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
  }

  bool _catalogStatusCancelled() =>
      '${_catalogStatus?['phase'] ?? ''}'.toLowerCase() == 'cancelled';

  bool _catalogStatusMatchesKind(String kind) {
    final s = _catalogStatus;
    if (s == null) return false;
    final cat =
        '${s['refreshCategory'] ?? s['categoryRefresh'] ?? ''}'.trim();
    return cat == kind && s['running'] == true;
  }

  Widget _buildCategoryRefreshButton(String kind) {
    final ctrl = _refreshCoordinator.forKind(kind);
    if (_tabs.index != CategoryRefreshController.tabIndexForKind(kind)) {
      return const SizedBox.shrink();
    }
    return OutlinedButton(
      onPressed: ctrl.buttonDisabled
          ? null
          : () => unawaited(_refreshLibraryCategory(kind)),
      child: Text(CategoryRefreshController.refreshButtonLabel(kind)),
    );
  }

  String? _activeRefreshKindForFootnote() {
    for (final c in _refreshCoordinator.activeControllers) {
      if (c.isActive) return c.kind;
    }
    return null;
  }

  bool _musicServerPhaseIsMusicScan(String phase) {
    return phase == 'queued' ||
        phase == 'starting' ||
        phase == 'artist' ||
        phase == 'portraits' ||
        phase == 'music_local' ||
        phase == 'music_remote' ||
        phase == 'write';
  }

  bool _musicRefreshServerCountsComplete(Map<String, dynamic>? s) {
    if (s == null) return false;
    final total = s['totalToEnrich'];
    final doneRaw = s['musicArtistsCompleted'] ?? s['enrichedCount'];
    if (total is! num || doneRaw is! num) return false;
    if (total <= 0) return false;
    return doneRaw >= total;
  }

  bool _musicCategoryRefreshActive() {
    final ctrl = _refreshCoordinator.forKind('music');
    if (!ctrl.isActive) return false;
    final s = _catalogStatus;
    final serverPhase = '${s?['phase'] ?? ''}'.toLowerCase();
    final serverCat =
        '${s?['refreshCategory'] ?? s?['categoryRefresh'] ?? ''}'.trim();
    final serverRunning = s?['running'] == true;

    if (serverRunning && serverCat == 'music') {
      return _musicServerPhaseIsMusicScan(serverPhase);
    }

    if (ctrl.kickoffGraceActive()) {
      if (serverRunning &&
          serverCat != 'music' &&
          (serverPhase == 'enrich' || serverPhase == 'discover')) {
        return false;
      }
      return true;
    }
    if (serverRunning && serverCat == 'music') {
      return _musicServerPhaseIsMusicScan(serverPhase);
    }
    return ctrl.isActive;
  }

  String? _musicRefreshStatusDetail() {
    final s = _catalogStatus;
    if (s == null) return null;
    final detail = s['statusDetail'];
    if (detail is String && detail.trim().isNotEmpty) return detail.trim();
    return null;
  }

  String _musicRefreshBannerHint() {
    final phase =
        '${_catalogStatus?['phase'] ?? ''}'.trim().toLowerCase();
    if (phase == 'write') {
      return 'Writing updated catalog to disk — this can take a moment for large libraries.';
    }
    if (phase == 'enrich') {
      final total = _catalogStatus?['totalToEnrich'];
      final done = _catalogStatus?['enrichedCount'];
      if (total is num && done is num && total > 0 && done >= total) {
        return 'Track metadata pass finished — saving catalog, then MusicBrainz artist enrichment if needed.';
      }
      return 'Updating track metadata before the music library scan continues.';
    }
    if (phase == 'portraits') {
      return 'Refreshing Fanart.tv portraits and Wikidata bios for each folder artist.';
    }
    if (phase == 'music_remote') {
      return 'MusicBrainz enrichment: matching artists, albums, and tracks. '
          'Completed artists update below.';
    }
    if (phase == 'music_local' || !_musicLocalPassComplete) {
      return 'Pass 1: reading embedded tags and folder art from NAS. '
          'MusicBrainz enrichment follows when local pass completes.';
    }
    return 'Refreshing music metadata from the server catalog.';
  }

  bool _serverReportsMusicScanActive() {
    final s = _catalogStatus;
    if (s?['running'] != true) return false;
    if ('${s?['categoryRefresh'] ?? ''}'.trim() != 'music') return false;
    final phase = '${s?['phase'] ?? ''}'.trim().toLowerCase();
    return phase == 'queued' ||
        phase == 'starting' ||
        phase == 'discover' ||
        phase == 'music_local' ||
        phase == 'music_remote' ||
        phase == 'enrich' ||
        phase == 'write';
  }

  /// POST music scan (202 handshake). Under heavy catalog writes the server may not
  /// answer immediately; poll status before treating a timeout as failure.
  Future<void> _kickArtistProfilesHandshake() async {
    try {
      await widget.client.libraryMusicArtistProfilesRefreshAsync();
      return;
    } on TimeoutException {
      /* server may still have accepted the job */
    }
    for (var attempt = 0; attempt < 10; attempt++) {
      await Future<void>.delayed(const Duration(seconds: 2));
      if (!mounted) return;
      await _fetchCatalogStatus(respectIdleThrottle: false);
      final phase = '${_catalogStatus?['phase'] ?? ''}'.toLowerCase();
      if (_catalogStatus?['running'] == true &&
          '${_catalogStatus?['categoryRefresh'] ?? ''}' == 'music' &&
          phase == 'portraits') {
        return;
      }
    }
    throw TimeoutException(
      'Artist profiles handshake timed out and the server did not report a running job.',
      HomeCinemaClient.asyncMusicScanHandshake,
    );
  }

  Future<void> _refreshMusicArtistProfiles() async {
    final ctrl = _refreshCoordinator.musicArtistProfiles;
    if (ctrl.kickoffInFlight || _musicCategoryRefreshActive()) return;
    ctrl.start(message: 'Refreshing artist profiles…');
    try {
      final messenger = ScaffoldMessenger.of(context);
      setState(() {
        _error = null;
        _libraryStatusNote = null;
        _musicRefreshLastArtistsDone = 0;
      });
      _forceNextCatalogStatusPoll = true;
      _ensureFastCatalogStatusPolling();
      unawaited(_fetchCatalogStatus(respectIdleThrottle: false));
      await withUserMetadataPriority(
        widget.client,
        _kickArtistProfilesHandshake,
        serverAlreadyPaused: _serverBackgroundPaused,
        onPauseStateChanged: (paused) {
          if (mounted) _libraryStatus.setBackgroundPaused(paused);
        },
      );
      if (!mounted) return;
      try {
        final meta = await widget.client.libraryCatalogMeta();
        final serverRev = (meta['catalogRevision'] as num?)?.toInt();
        if (serverRev != null) {
          unawaited(_enqueueSilentCatalogPull(untilRevision: serverRev));
        } else {
          unawaited(_enqueueSilentCatalogPull());
        }
      } catch (_) {
        unawaited(_enqueueSilentCatalogPull());
      }
      _ensureFastCatalogStatusPolling();
      unawaited(_fetchCatalogStatus(respectIdleThrottle: false));
      messenger.showSnackBar(
        const SnackBar(
          content: Text(
            'Artist profile refresh started — Fanart.tv portraits and Wikidata bios.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(ctrl.clear);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Artist profiles refresh failed.\n$e')),
      );
    } finally {
      ctrl.finishKickoff();
      if (mounted) setState(() {});
    }
  }

  Future<void> _kickMusicScanHandshake({
    String? mode,
    List<String>? paths,
  }) async {
    try {
      await widget.client.libraryMusicScanAsync(mode: mode, paths: paths);
      return;
    } on TimeoutException {
      /* server may still have accepted the job */
    }
    for (var attempt = 0; attempt < 10; attempt++) {
      await Future<void>.delayed(const Duration(seconds: 2));
      if (!mounted) return;
      await _fetchCatalogStatus(respectIdleThrottle: false);
      if (_serverReportsMusicScanActive()) return;
    }
    throw TimeoutException(
      'Music scan handshake timed out and the server did not report a running music job.',
      HomeCinemaClient.asyncMusicScanHandshake,
    );
  }

  Future<void> _musicRescanLocalPaths(
    BuildContext context,
    List<String> paths,
  ) async {
    if (paths.isEmpty) return;
    await _withUserMetadataPriority(() async {
      await _kickMusicScanHandshake(mode: 'local', paths: paths);
      if (!context.mounted) return;
      _ensureFastCatalogStatusPolling();
      unawaited(_fetchCatalogStatus(respectIdleThrottle: false));
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Local metadata re-scan started (Pass 1) for selected tracks.',
          ),
        ),
      );
    });
  }

  String? _musicRefreshCurrentArtistName() {
    final detail = _musicRefreshStatusDetail();
    if (detail == null) return null;
    final parts = detail.split('·').map((p) => p.trim()).toList();
    if (parts.length < 2) return null;
    final second = parts[1];
    if (second.isEmpty || second.toLowerCase() == 'portrait') return null;
    return second;
  }

  void _trackMusicRefreshSavedRevision() {
    final s = _catalogStatus;
    if (s == null) return;
    if ('${s['phase'] ?? ''}'.toLowerCase() != 'artist') return;
    final done = s['enrichedCount'];
    final rev = s['savedCatalogRevision'];
    if (done is num && rev is num && done.round() > 0) {
      _musicRefreshSavedRevisionByArtist[done.round() - 1] = rev.round();
    }
  }

  int? _musicRefreshSavedRevisionForArtist(int index) =>
      _musicRefreshSavedRevisionByArtist[index];

  bool _musicArtistRevisionCaughtUp(int index) {
    final savedRev = _musicRefreshSavedRevisionForArtist(index);
    if (savedRev == null) return true;
    return (_localCatalogRevision ?? 0) >= savedRev;
  }

  bool _musicArtistHasPortraitInCatalog(List<Map<String, dynamic>> tracks) {
    return musicArtistPortraitLocalKeyForTrackGroup(tracks).isNotEmpty;
  }

  bool _musicArtistHasVerifiedArt(
    List<Map<String, dynamic>> tracks,
    String artistMbid,
  ) {
    if (_musicArtistHasPortraitInCatalog(tracks)) return true;
    if (!_musicCategoryRefreshActive()) return false;
    final phase = '${_catalogStatus?['phase'] ?? ''}'.toLowerCase();
    if (phase == 'portraits') return false;
    final serverDone = _musicRefreshArtistsCompleted();
    final items = _filteredMusicItems();
    final byArtist = <String, List<Map<String, dynamic>>>{};
    for (final r in items) {
      byArtist.putIfAbsent(_musicArtistKey(r), () => []).add(r);
    }
    final artists = byArtist.keys.toList()..sort(compareLibrarySortTitleStrings);
    final artistName = tracks.isNotEmpty ? _musicArtistKey(tracks.first) : '';
    final idx = artists.indexOf(artistName);
    if (idx < 0) return false;
    return idx < serverDone;
  }

  bool _musicArtistGridHasVerifiedArt(int artistIndex) {
    final items = _filteredMusicItems();
    final byArtist = <String, List<Map<String, dynamic>>>{};
    for (final r in items) {
      byArtist.putIfAbsent(_musicArtistKey(r), () => []).add(r);
    }
    final artists = byArtist.keys.toList()..sort(compareLibrarySortTitleStrings);
    if (artistIndex < 0 || artistIndex >= artists.length) return false;
    final tracks = byArtist[artists[artistIndex]]!;
    var artistMbid = '';
    for (final t in tracks) {
      final m = '${t['musicArtistMbid'] ?? ''}'.trim();
      if (m.isNotEmpty) {
        artistMbid = m;
        break;
      }
    }
    return _musicArtistHasVerifiedArt(tracks, artistMbid);
  }

  int _musicRefreshArtistsCompletedFromStatus(Map<String, dynamic>? s) {
    if (s == null) return 0;
    final mc = s['musicArtistsCompleted'];
    if (mc is num) return mc.round().clamp(0, 1 << 30);
    final done = s['enrichedCount'];
    if (done is num) return done.round().clamp(0, 1 << 30);
    return 0;
  }

  int _musicRefreshCurrentArtistIndex() {
    final s = _catalogStatus;
    if (s == null) return 0;
    final idx = s['musicCurrentArtistIndex'];
    if (idx is num && idx > 0) return idx.round();
    final done = s['enrichedCount'];
    if (done is num && done > 0) return done.round() + 1;
    return 0;
  }

  /// `done` = local catalog + portraits synced, `syncing` = server done but client catching up.
  String _musicRefreshArtistTileState(int index, String artistName) {
    if (!_musicCategoryRefreshActive()) return 'idle';
    if (_musicRefreshObserveOnly()) {
      final current = _musicRefreshCurrentArtistIndex();
      if (current > 0 && index + 1 == current) return 'active';
      return 'pending';
    }
    final s = _catalogStatus;
    final phase = '${s?['phase'] ?? ''}'.toLowerCase();
    if (phase == 'queued') return 'pending';
    final serverDone = _musicRefreshArtistsCompleted();
    if (index < serverDone) {
      if (!_musicArtistRevisionCaughtUp(index)) return 'syncing';
      if (index < _musicRefreshLastArtistsDone) return 'done';
      return 'syncing';
    }
    final current = _musicRefreshCurrentArtistName();
    if (current != null &&
        compareLibrarySortTitleStrings(current, artistName) == 0) {
      return 'active';
    }
    if (index == serverDone && phase == 'artist') return 'active';
    return 'pending';
  }

  int _musicRefreshArtistsCompleted() {
    final s = _catalogStatus;
    if (s == null) return 0;
    final phase = '${s['phase'] ?? ''}'.toLowerCase();
    if (phase != 'artist' &&
        phase != 'portraits' &&
        phase != 'music_local' &&
        phase != 'music_remote' &&
        phase != 'done') {
      return 0;
    }
    return _musicRefreshArtistsCompletedFromStatus(s);
  }

  /// Artist grid thumbnail: catalog key, then artist-meta cache (same as artist page).
  Widget _musicArtistTilePortrait({
    required List<Map<String, dynamic>> tracks,
    required int artistIndex,
  }) {
    return ValueListenableBuilder<int>(
      valueListenable: _musicArtistPortraitWarmup,
      builder: (context, warmupToken, _) {
        return MusicArtistPortraitTile(
          key: ValueKey<String>(
            'artistPortraitTile|${tracks.isNotEmpty ? _musicArtistKey(tracks.first) : 'idx$artistIndex'}',
          ),
          client: widget.client,
          tracks: tracks,
          warmupToken: warmupToken,
          prefetchMbids: _musicArtistPortraitWarmupMbids,
          placeholder: _placeholder('music'),
        );
      },
    );
  }

  List<String> _musicArtistMbidsForWarmup(
    Map<String, List<Map<String, dynamic>>> byArtist,
    List<String> artistNames, {
    int? maxArtists,
  }) {
    final cap = maxArtists ?? _musicPortraitWarmupMaxArtists;
    final mbids = <String>[];
    for (final name in artistNames.take(cap)) {
      final tracks = byArtist[name] ?? const [];
      if (tracks.isEmpty) continue;
      if (musicArtistPortraitLocalKeyForTrackGroup(tracks).isNotEmpty) continue;
      final mbid = musicArtistMbidForTrackGroup(tracks);
      if (mbid.isEmpty || _musicArtistPortraitWarmupMbids.contains(mbid)) continue;
      mbids.add(mbid);
    }
    return mbids;
  }

  void _registerMusicPortraitWarmupMbids(
    Map<String, List<Map<String, dynamic>>> byArtist,
    List<String> artistNames,
  ) {
    final mbids = _musicArtistMbidsForWarmup(byArtist, artistNames);
    if (mbids.isNotEmpty) {
      _musicArtistPortraitWarmupMbids.addAll(mbids);
    }
  }

  void _primeMusicPortraitWarmupWindow(
    Map<String, List<Map<String, dynamic>>> byArtist,
    List<String> artistNames,
  ) {
    final rev = _localCatalogRevision ?? -1;
    final letter = _musicLetterFilter ?? '';
    if (_musicPortraitWarmupDoneRevision == rev &&
        _musicPortraitWarmupDoneLetter == letter) {
      return;
    }
    final mbids = _musicArtistMbidsForWarmup(byArtist, artistNames);
    if (mbids.isEmpty) return;
    _musicArtistPortraitWarmupMbids.addAll(mbids);
    if (_musicPortraitWarmupPassScheduled) return;
    _musicPortraitWarmupPassScheduled = true;
    _scheduleMusicArtistPortraitWarmup(mbids);
  }

  void _scheduleMusicArtistPortraitWarmup(List<String> mbids) {
    if (_tabs.index != 4 || mbids.isEmpty) return;
    final rev = _localCatalogRevision ?? -1;
    final letter = _musicLetterFilter ?? '';
    if (_musicPortraitWarmupDoneRevision == rev &&
        _musicPortraitWarmupDoneLetter == letter) {
      return;
    }
    _musicPortraitWarmupDebounce?.cancel();
    _musicPortraitWarmupDebounce = Timer(const Duration(milliseconds: 700), () {
      if (!mounted || _isDrawerOpen || _tabs.index != 4) return;
      if (!LibraryUserPriorityGate.instance.canRunHeavyBackgroundWork) {
        LibraryUserPriorityGate.instance.whenIdle(
          () => _scheduleMusicArtistPortraitWarmup(mbids),
        );
        return;
      }
      final currentRev = _localCatalogRevision ?? -1;
      final currentLetter = _musicLetterFilter ?? '';
      if (_musicPortraitWarmupDoneRevision == currentRev &&
          _musicPortraitWarmupDoneLetter == currentLetter) {
        return;
      }
      unawaited(
        _warmMusicArtistPortraitMeta(mbids).whenComplete(() {
          if (!mounted) return;
          _musicPortraitWarmupDoneRevision = currentRev;
          _musicPortraitWarmupDoneLetter = currentLetter;
        }),
      );
    });
  }

  Future<void> _warmMusicArtistPortraitMeta(List<String> mbids) async {
    if (mbids.isEmpty) return;
    try {
      for (var i = 0; i < mbids.length; i += _musicPortraitWarmupChunk) {
        if (!mounted ||
            _tabs.index != 4 ||
            !LibraryUserPriorityGate.instance.canRunHeavyBackgroundWork) {
          return;
        }
        final end = (i + _musicPortraitWarmupChunk).clamp(0, mbids.length);
        final chunk = mbids.sublist(i, end);
        await widget.client.libraryMusicArtistMetaPrefetch(
          artistMbids: chunk,
        );
      }
      if (!mounted) return;
      _musicArtistPortraitWarmup.value++;
    } catch (_) {
      if (mounted) {
        // Unblock tiles so they can fall back to per-artist meta lookups.
        _musicArtistPortraitWarmup.value++;
      }
    }
  }

  void _pushMusicArtistScreen(
    BuildContext context, {
    required String artistName,
    required List<Map<String, dynamic>> tracks,
  }) {
    deferLibraryAction(() {
      if (!mounted) return;
      unawaited(_openMusicArtistScreen(context, artistName, tracks));
    });
  }

  Future<void> _openMusicArtistScreen(
    BuildContext context,
    String artistName,
    List<Map<String, dynamic>> seedTracks,
  ) async {
    var tracks = seedTracks;
    final looksLikeStub = tracks.length == 1 &&
        '${tracks.first['path'] ?? ''}'.startsWith('__artist__/');
    if (looksLikeStub || tracks.isEmpty) {
      try {
        final raw = await widget.client.libraryMusicArtistTracks(artistName);
        final items = raw['items'];
        if (items is List && items.isNotEmpty) {
          tracks = items
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
        }
      } catch (_) {
        /* keep seed stubs */
      }
    }
    if (!mounted) return;
    await pushHomeCinemaLibraryRoute<void>(
      context: context,
      destinationBuilder: (ctx) => MusicArtistScreen(
        client: widget.client,
        artistName: artistName,
        tracks: tracks,
        libraryRootId: tracks.isNotEmpty
            ? _coerceRootId(tracks.first['root'])
            : 0,
        catalogRevisionWhenOpened: _localCatalogRevision ?? 0,
        extensionFilter: _musicExtFilter,
      ),
    );
  }

  String _musicRefreshSubPhaseLabel(String subPhase) {
    switch (subPhase) {
      case 'portrait_mbid':
        return 'Artist ID (MusicBrainz)';
      case 'portrait_fanart':
        return 'Portrait (Fanart)';
      case 'album_prefetch':
        return 'Album queries (MusicBrainz)';
      case 'album_tracks':
        return 'Album tracks';
      default:
        return subPhase;
    }
  }

  double? _musicRefreshRatio(num? done, num? total) {
    if (done is! num || total is! num || total <= 0) return null;
    return (done / total).clamp(0.0, 1.0).toDouble();
  }

  String _musicRefreshPercentLabel(num? done, num? total) {
    final ratio = _musicRefreshRatio(done, total);
    if (ratio == null) return '…';
    return '${(ratio * 100).round()}%';
  }

  Widget _musicRefreshMiniProgressRow({
    required String label,
    required num? done,
    required num? total,
    required Color onColor,
  }) {
    final ratio = _musicRefreshRatio(done, total);
    final countText = (done is num && total is num && total > 0)
        ? '${done.round()} / ${total.round()}'
        : null;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: onColor.withValues(alpha: 0.92),
                  ),
                ),
              ),
              if (countText != null)
                Text(
                  countText,
                  style: TextStyle(
                    fontSize: 10,
                    color: onColor.withValues(alpha: 0.85),
                  ),
                ),
              if (countText != null) const SizedBox(width: 6),
              if (countText != null)
                Text(
                  _musicRefreshPercentLabel(done, total),
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: onColor,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 3),
          LinearProgressIndicator(
            value: ratio,
            minHeight: 4,
            borderRadius: BorderRadius.circular(2),
          ),
        ],
      ),
    );
  }

  List<Widget> _musicRefreshSubProgressRows(Color onColor) {
    final s = _catalogStatus;
    if (s == null) {
      if (_refreshCoordinator.forKind('music').isActive) {
        return [
          _musicRefreshMiniProgressRow(
            label: 'Connecting to server…',
            done: null,
            total: null,
            onColor: onColor,
          ),
        ];
      }
      return const [];
    }
    final phase = '${s['phase'] ?? ''}'.toLowerCase();
    final artistTotal = s['totalToEnrich'];
    final artistInProgress = s['musicCurrentArtistIndex'];
    final artistDone = artistInProgress is num && artistInProgress > 0
        ? artistInProgress
        : (s['enrichedCount'] is num ? s['enrichedCount'] as num : 0);
    if (phase == 'music_local' ||
        phase == 'music_remote' ||
        phase == 'starting') {
      if (artistTotal is num && artistTotal > 0) {
        return [
          _musicRefreshMiniProgressRow(
            label: phase == 'starting'
                ? 'Starting music scan'
                : 'Artists (A→Z)',
            done: artistDone,
            total: artistTotal,
            onColor: onColor,
          ),
        ];
      }
      return [
        _musicRefreshMiniProgressRow(
          label: phase == 'starting'
              ? 'Starting music scan…'
              : 'MusicBrainz enrichment',
          done: null,
          total: null,
          onColor: onColor,
        ),
      ];
    }
    if (phase == 'queued') {
      return [
        _musicRefreshMiniProgressRow(
          label: 'Waiting for server queue',
          done: null,
          total: null,
          onColor: onColor,
        ),
      ];
    }
    if (phase == 'write') {
      return [
        _musicRefreshMiniProgressRow(
          label: 'Saving catalog to disk',
          done: null,
          total: null,
          onColor: onColor,
        ),
      ];
    }
    if (phase == 'portraits') {
      if (artistTotal is num && artistTotal > 0) {
        return [
          _musicRefreshMiniProgressRow(
            label: 'Artist portraits (A→Z)',
            done: artistDone,
            total: artistTotal,
            onColor: onColor,
          ),
        ];
      }
      return [
        _musicRefreshMiniProgressRow(
          label: 'Refreshing artist portraits…',
          done: null,
          total: null,
          onColor: onColor,
        ),
      ];
    }
    if (phase == 'enrich') {
      final total = s['totalToEnrich'];
      final done = s['enrichedCount'];
      return [
        _musicRefreshMiniProgressRow(
          label: total is num && done is num && total > 0 && done >= total
              ? 'Track metadata complete — saving…'
              : 'Updating track metadata',
          done: done is num ? done : null,
          total: total is num ? total : null,
          onColor: onColor,
        ),
      ];
    }
    if (phase != 'music_local' &&
        phase != 'music_remote' &&
        phase != 'artist') {
      if (_refreshCoordinator.forKind('music').isActive) {
        return [
          _musicRefreshMiniProgressRow(
            label: 'Starting music scan…',
            done: null,
            total: null,
            onColor: onColor,
          ),
        ];
      }
      return const [];
    }

    final rows = <Widget>[];
    if (artistTotal is num && artistTotal > 0) {
      rows.add(
        _musicRefreshMiniProgressRow(
          label: 'Artists (A→Z)',
          done: artistDone,
          total: artistTotal,
          onColor: onColor,
        ),
      );
    }

    final albumIdx = s['musicAlbumIndex'];
    final albumTotal = s['musicAlbumTotal'];
    if (albumIdx is num && albumTotal is num && albumTotal > 0) {
      rows.add(
        _musicRefreshMiniProgressRow(
          label: 'Albums (this artist)',
          done: albumIdx,
          total: albumTotal,
          onColor: onColor,
        ),
      );
    }

    final subPhase = '${s['musicSubPhase'] ?? ''}'.trim();
    if (subPhase.isNotEmpty) {
      rows.add(
        _musicRefreshMiniProgressRow(
          label: _musicRefreshSubPhaseLabel(subPhase),
          done: s['subEnrichedCount'] is num ? s['subEnrichedCount'] as num : null,
          total: s['subTotalToEnrich'] is num ? s['subTotalToEnrich'] as num : null,
          onColor: onColor,
        ),
      );
    }

    return rows;
  }

  Widget? _musicRefreshActiveTileProgressOverlay(String tileState) {
    if (tileState != 'active') return null;
    final s = _catalogStatus;
    if (s == null) return null;
    final subPhase = '${s['musicSubPhase'] ?? ''}'.trim();
    if (subPhase.isEmpty) return null;

    final done = s['subEnrichedCount'];
    final total = s['subTotalToEnrich'];
    final ratio = _musicRefreshRatio(
      done is num ? done : null,
      total is num ? total : null,
    );
    final label = _musicRefreshSubPhaseLabel(subPhase);

    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            colors: [Color(0xE6000000), Color(0x00000000)],
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(6, 10, 6, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 3),
              ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(
                  value: ratio,
                  minHeight: 5,
                  backgroundColor: Color(0x55FFFFFF),
                ),
              ),
              if (ratio != null) ...[
                const SizedBox(height: 2),
                Text(
                  _musicRefreshPercentLabel(
                    done is num ? done : null,
                    total is num ? total : null,
                  ),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _finalizeMusicRefreshFromServer(Map<String, dynamic> s) async {
    await _enqueueSilentCatalogPull();
    if (!mounted) return;
    _schedulePosterPrefetch();
    final done = _musicRefreshArtistsCompletedFromStatus(s);
    setState(() => _musicRefreshLastArtistsDone = done);
  }

  Future<void> _maybePrefetchMusicArtistPortraitsOnCheckpoint() async {
    if (!_musicCategoryRefreshActive()) return;
    if (_musicArtistPortraitCheckpointInFlight) return;
    final done = _musicRefreshArtistsCompleted();
    if (done <= _musicRefreshLastArtistsDone) return;
    _musicArtistPortraitCheckpointInFlight = true;
    try {
      await _enqueueSilentCatalogPull();
      if (!mounted) return;
      setState(() {
        if (done > _musicRefreshLastArtistsDone) {
          _musicRefreshLastArtistsDone = done;
        }
      });
    } finally {
      _musicArtistPortraitCheckpointInFlight = false;
    }
  }

  void _maybeFinishAllCategoryRefreshes(Map<String, dynamic> s) {
    for (final ctrl in _refreshCoordinator.activeControllers.toList()) {
      ctrl.syncBannerFromStatus(s);
      final action = ctrl.evaluateFinish(s);
      if (action == null) continue;
      final kind = ctrl.kind;
      switch (action) {
        case CategoryRefreshFinishAction.clearSession:
          ctrl.clear();
          break;
        case CategoryRefreshFinishAction.finalizeAndClear:
          unawaited(_finalizeCategoryRefreshFromServer(kind));
          ctrl.clear();
          break;
        case CategoryRefreshFinishAction.finalizeMusicAndClear:
          unawaited(_finalizeMusicRefreshFromServer(s));
          ctrl.clear();
          break;
        case CategoryRefreshFinishAction.stuckAndClear:
          unawaited(_finalizeCategoryRefreshFromServer(kind));
          ctrl.clear();
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  '${CategoryRefreshController.collectionLabel(kind)} refresh stalled on the server — tap Refresh again.',
                ),
                duration: const Duration(seconds: 6),
              ),
            );
          }
          break;
      }
    }
  }

  Future<void> _finalizeCategoryRefreshFromServer(String kind) async {
    await _enqueueSilentCatalogPull();
    if (!mounted) return;
    _schedulePosterPrefetch();
    _reloadBrowseForCurrentTab(resetOffset: true);
    if (_tabs.index == 0) unawaited(_loadPlaybackProgress());
  }

  bool _catalogStatusShowsProgressBar() {
    if (_catalogStatusCancelled() && !_refreshCoordinator.anyActive) {
      return false;
    }
    if (_loading && _catalogStatusCancelled()) return false;
    if (_refreshCoordinator.anyActive && !_catalogStatusCancelled()) return true;
    return _catalogStatus != null && _catalogStatus!['running'] == true;
  }

  void _stopFastCatalogStatusPolling() {
    _catalogSyncService?.stopFastStatusPolling();
  }

  void _ensureFastCatalogStatusPolling() {
    _catalogSyncService?.ensureFastStatusPolling();
  }

  String? _incrementalReconcileSkipMessage(Map<String, dynamic> raw) {
    if (raw['skippedForUserApplyQueue'] == true) {
      return 'Fix metadata apply is in progress — filesystem scan was skipped. Try again when the queue is empty.';
    }
    if (raw['deferredForUserSession'] == true) {
      return 'Catalog scan deferred while another metadata session is active. Try again shortly.';
    }
    return null;
  }

  Future<void> _applyIncrementalCatalogIfChanged(
    Map<String, dynamic> raw,
  ) async {
    if (raw['unchanged'] == true) {
      final nr = (raw['catalogRevision'] as num?)?.toInt();
      if (nr != null && mounted) {
        setState(() => _localCatalogRevision = nr);
      }
      return;
    }
    if (InteractionPauseController.instance.isPaused ||
        !LibraryUserPriorityGate.instance.canRunHeavyBackgroundWork) {
      LibraryUserPriorityGate.instance.whenIdle(() {
        unawaited(_applyIncrementalCatalogIfChanged(raw));
      });
      return;
    }
    final refreshed = parseCatalogPayload(raw);
    if (refreshed.items.isEmpty && _items.isNotEmpty) return;
    await yieldToMain();
    if (!mounted ||
        InteractionPauseController.instance.isPaused ||
        !LibraryUserPriorityGate.instance.canRunHeavyBackgroundWork) {
      return;
    }
    await _catalogStore.writeSnapshot(raw);
    await yieldToMain();
    if (!mounted) return;
    setState(() {
      _applyCatalogPayload(raw);
      _libraryStatusNote = null;
    });
    await yieldToMain();
    _schedulePosterPrefetch();
    if (_tabs.index == 0) unawaited(_loadPlaybackProgress());
  }

  Future<void> _fetchCatalogStatus({required bool respectIdleThrottle}) async {
    if (!mounted || _libraryBackgroundPaused) return;
    if (respectIdleThrottle &&
        !LibraryUserPriorityGate.instance.canRunHeavyBackgroundWork) {
      return;
    }
    if (_catalogStatusHttpInFlight) return;

    if (respectIdleThrottle) {
      final prevRunning = _catalogStatus?['running'] == true;
      final busy = _loading ||
          prevRunning ||
          _refreshCoordinator.anyActive;
      final forcePoll = _forceNextCatalogStatusPoll;
      if (forcePoll) {
        _forceNextCatalogStatusPoll = false;
      } else if (!busy && _catalogStatus != null) {
        _idleCatalogStatusSkips++;
        final needSkips = _serverBackgroundPaused
            ? _catalogStatusIdleSkipTicksPaused
            : _catalogStatusIdleSkipTicks;
        if (_idleCatalogStatusSkips < needSkips) return;
        _idleCatalogStatusSkips = 0;
      } else {
        _idleCatalogStatusSkips = 0;
      }
    } else {
      _idleCatalogStatusSkips = 0;
    }

    _catalogStatusHttpInFlight = true;
    try {
      final prevRunning = _catalogStatus?['running'] == true;
      final s = await widget.client.libraryCatalogStatus();
      if (!mounted) return;
      final bp = s['backgroundPaused'] == true;
      _libraryStatus.applyStatus(status: s, backgroundPaused: bp);
      _maybeFinishAllCategoryRefreshes(s);
      // Status polls only run during user-initiated jobs — finalize with one pull.
      if (prevRunning && s['running'] != true) {
        LibraryUserPriorityGate.instance.whenIdle(
          () => unawaited(_enqueueSilentCatalogPull()),
        );
      }
      LibraryUserPriorityGate.instance.whenIdle(
        () => unawaited(_maybePrefetchMusicArtistPortraitsOnCheckpoint()),
      );
      if (s['running'] == true || _refreshCoordinator.anyActive) {
        _ensureFastCatalogStatusPolling();
      } else {
        _stopFastCatalogStatusPolling();
      }
      final saved = s['savedCatalog'];
      if (saved is Map<String, dynamic>) {
        _musicLocalPassComplete = saved['musicLocalPassComplete'] == true;
      }
    } catch (_) {
      /* offline — ignore */
    } finally {
      _catalogStatusHttpInFlight = false;
    }
  }

  /// Enqueue server stale-metadata refresh — **user Sync/Refresh only**.
  Future<void> _kickMetadataRefresh() async {
    if (_serverBackgroundPaused || _refreshCoordinator.anyActive) {
      return;
    }
    if (_items.isEmpty && !_thinCatalogClient) return;
    _forceNextCatalogStatusPoll = true;
    try {
      await widget.client.libraryCatalogStaleMetadataRefreshEnqueue();
      if (mounted) {
        _catalogSyncService?.ensureFastStatusPolling();
        unawaited(_fetchCatalogStatus(respectIdleThrottle: false));
      }
    } catch (_) {
      /* server offline or busy — ignore */
    }
  }

  String _libraryKindUserLabel(String kind) {
    switch (kind) {
      case 'movie':
        return 'Movies';
      case 'tv':
        return 'TV';
      case 'music':
        return 'Music';
      case 'music_video':
        return 'Music videos';
      default:
        return kind;
    }
  }

  /// Per-tab refresh: full metadata re-fetch (TMDB / TVDB / MusicBrainz / IMVDb) for
  /// every row in the tab. Does not block on filesystem incremental reconcile (use Sync on
  /// a row or wait for the background timer to pick up new files on disk).
  Future<void> _refreshLibraryCategory(String kind) async {
    final ctrl = _refreshCoordinator.forKind(kind);
    if (ctrl.kickoffInFlight) return;
    if (ctrl.isActive) {
      try {
        await widget.client.libraryCatalogPreemptUserPriority();
        await widget.client.libraryCatalogCancel();
        await _waitForCatalogPumpIdle();
      } catch (_) {
        /* server offline or nothing to cancel */
      }
      if (!mounted) return;
      setState(ctrl.clear);
    }
    _refreshAbortedByUser = false;
    ctrl.start(
      message:
          'Refreshing ${CategoryRefreshController.collectionLabel(kind)} collection…',
    );
    _forceNextCatalogStatusPoll = true;
    _ensureFastCatalogStatusPolling();
    unawaited(_fetchCatalogStatus(respectIdleThrottle: false));
    try {
      final messenger = ScaffoldMessenger.of(context);
      setState(() {
        _error = null;
        _libraryStatusNote = null;
        if (kind == 'music') {
          _musicRefreshLastArtistsDone = 0;
          _musicRefreshSavedRevisionByArtist.clear();
        }
      });
      _forceNextCatalogStatusPoll = true;
      _ensureFastCatalogStatusPolling();
      unawaited(_fetchCatalogStatus(respectIdleThrottle: false));

      if (kind == 'tv') {
        final hasErroredTv = _items.any(
          (it) =>
              '${it['category'] ?? ''}' == 'tv' && _isCatalogItemErrored(it),
        );
        if (hasErroredTv && mounted) {
          messenger.showSnackBar(
            const SnackBar(
              content: Text(
                'Some TV files are marked missing on disk — use Sync filename from disk on those rows before refreshing the collection.',
              ),
              duration: Duration(seconds: 6),
            ),
          );
        }
      }

      // Discover new files on disk before re-enriching metadata for the tab.
      if (kind == 'movie' || kind == 'tv' || kind == 'music_video') {
        await _incrementalRefresh(
          libraryCategory: kind,
          showGlobalLoading: false,
        );
        if (!mounted || _refreshAbortedByUser || !ctrl.isActive) return;
      }

      await withUserMetadataPriority(
        widget.client,
        () async {
          if (kind == 'music') {
            await _kickMusicScanHandshake();
          } else {
            await widget.client.libraryCatalogMetadataRefreshForCategoryAsync(
              catalogCategory: kind,
            );
          }
        },
        serverAlreadyPaused: _serverBackgroundPaused,
        onPauseStateChanged: (paused) {
          if (mounted) _libraryStatus.setBackgroundPaused(paused);
        },
      );

      if (!mounted || _refreshAbortedByUser || !ctrl.isActive) return;
      _ensureFastCatalogStatusPolling();
      unawaited(_fetchCatalogStatus(respectIdleThrottle: false));
      Future<void>.delayed(const Duration(milliseconds: 1200), () {
        if (!mounted || !ctrl.isActive) return;
        unawaited(_fetchCatalogStatus(respectIdleThrottle: false));
      });
    } catch (e) {
      var msg = '$e';
      if (e is HomeCinemaHttpException && e.statusCode == 400) {
        try {
          final j = jsonDecode(e.body);
          if (j is Map<String, dynamic> && j['message'] is String) {
            msg = '${j['message']}';
          }
        } catch (_) {}
      }
      if (mounted) {
        setState(() {
          if (_refreshAbortedByUser || _catalogStatusCancelled()) {
            _abortUserRefreshSession();
          } else {
            ctrl.clear();
          }
          if (_items.isEmpty) {
            _error = e;
          } else {
            _error = null;
            _libraryStatusNote = 'Refresh failed — showing saved library.\n$msg';
          }
        });
        _schedulePosterPrefetch();
        if (_items.isNotEmpty) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Refresh failed.\n$msg')),
          );
        }
      }
    } finally {
      ctrl.finishKickoff();
      if (mounted) setState(() {});
    }
  }

  int _compareTitle(Map<String, dynamic> a, Map<String, dynamic> b) =>
      compareCatalogItemsByListingTitle(a, b);

  int _compareMusicTracksInAlbum(Map<String, dynamic> a, Map<String, dynamic> b) =>
      compareCatalogItemsByMusicTrackOrder(a, b);

  bool _isImvdbMusicVideoRow(Map<String, dynamic> e) =>
      isImvdbMusicVideoRow(e);

  List<Map<String, dynamic>> _byCategory(String cat) {
    final list = _items.where((e) {
      final c = '${e['category']}'.toLowerCase();
      if (cat == 'movie') {
        if (_isImvdbMusicVideoRow(e)) return false;
        return c == 'movie';
      }
      if (cat == 'music_video') {
        return c == 'music_video' || _isImvdbMusicVideoRow(e);
      }
      return c == cat;
    }).toList();
    list.sort(_compareTitle);
    return list;
  }

  bool _matchesSearchQuery(String q, Map<String, dynamic> item) {
    if (q.isEmpty) return true;
    final hay = [
      item['title'],
      item['fileName'],
      item['path'],
      item['tvShowTitle'],
      item['episodeTitle'],
      item['artist'],
      item['album'],
    ].whereType<String>().join(' ').toLowerCase();
    return hay.contains(q);
  }

  bool _matchesSearch(Map<String, dynamic> item) =>
      _matchesSearchQuery(_searchFilter.value, item);

  void _ensureCategoryFilterCacheFor(String cat) {
    final rev = _localCatalogRevision ?? -1;
    final q = _searchFilter.value;
    if (_categoryFilterCacheRevision == rev &&
        _categoryFilterSearch == q &&
        _categoryFilterCache.containsKey(cat)) {
      return;
    }
    if (_categoryFilterCacheRevision != rev || _categoryFilterSearch != q) {
      _categoryFilterCache.clear();
      _categoryFilterCacheRevision = rev;
      _categoryFilterSearch = q;
    }
    _categoryFilterCache[cat] = _byCategory(cat)
        .where((e) => _matchesSearchQuery(q, e))
        .toList();
  }

  List<Map<String, dynamic>> _filteredForTab(String cat) {
    _ensureCategoryFilterCacheFor(cat);
    return _categoryFilterCache[cat] ?? [];
  }

  List<String> _musicExtensionsPresent() {
    final set = <String>{};
    for (final e in _byCategory('music')) {
      final x = e['fileExtension'];
      if (x is String && x.trim().isNotEmpty) set.add(x.trim().toLowerCase());
    }
    final list = set.toList()..sort();
    return list;
  }

  List<Map<String, dynamic>> _filteredMusicItems() {
    // Thin album index stubs live outside the artist-stub `_items` list so
    // Artists mode stays one-row-per-artist while Albums can browse properly.
    if (_musicBrowseMode == _MusicBrowseMode.albums &&
        _musicAlbumStubItems.isNotEmpty) {
      final list = _musicAlbumStubItems;
      final f = _musicExtFilter;
      if (f == null || f.isEmpty) return list;
      return list
          .where((e) => musicTrackMatchesExtensionFilter(e, f))
          .toList();
    }
    final list = _filteredForTab('music');
    final f = _musicExtFilter;
    if (f == null || f.isEmpty) return list;
    return list
        .where((e) => musicTrackMatchesExtensionFilter(e, f))
        .toList();
  }

  String _musicGenreKey(Map<String, dynamic> item) {
    final g = item['genre'];
    if (g is String && g.trim().isNotEmpty) return g.trim();
    return 'Unknown genre';
  }

  String _musicArtistKey(Map<String, dynamic> item) => musicArtistKeyFromItem(item);

  String _musicAlbumKey(Map<String, dynamic> item) {
    for (final k in ['pathAlbum', 'album']) {
      final v = item[k];
      if (v is String && v.trim().isNotEmpty) return v.trim();
    }
    return 'Unknown album';
  }

  void _ensureMusicGroupingCache(List<Map<String, dynamic>> items) {
    final rev = _localCatalogRevision ?? -1;
    final ext = _musicExtFilter ?? '';
    if (_musicGroupingCacheRevision == rev &&
        _musicGroupingCacheExtFilter == ext &&
        _musicByArtistCache != null &&
        _musicByCompositeAlbumCache != null) {
      return;
    }
    final byArtist = <String, List<Map<String, dynamic>>>{};
    final byAlbum = <String, List<Map<String, dynamic>>>{};
    for (final r in items) {
      final artist = _musicArtistKey(r);
      byArtist.putIfAbsent(artist, () => []).add(r);
      final composite = musicCompositeAlbumKey(artist, _musicAlbumKey(r));
      byAlbum.putIfAbsent(composite, () => []).add(r);
    }
    _musicByArtistCache = byArtist;
    _musicByCompositeAlbumCache = byAlbum;
    _musicGroupingCacheRevision = rev;
    _musicGroupingCacheExtFilter = ext;
  }

  bool _isMusicTrackErrored(Map<String, dynamic> track) {
    return _isCatalogItemErrored(track);
  }

  bool _isCatalogItemErrored(Map<String, dynamic> row) {
    final root = _coerceRootId(row['root']);
    final p = normalizeCatalogRelPath('${row['path'] ?? ''}');
    if (p.isEmpty) return false;
    return catalogErroredItemsStoreFor(widget.client.base).isErrored(root, p);
  }

  Future<void> _removeMusicTrack(
    BuildContext context,
    Map<String, dynamic> track,
  ) async {
    await confirmAndRemoveMusicTrack(
      context: context,
      client: widget.client,
      track: track,
      isErrored: _isMusicTrackErrored(track),
      catalogStore: _catalogStore,
      onCatalogApplied: (raw) {
        if (!mounted) return;
        setState(() {
          _applyCatalogPayload(raw);
          _libraryStatusNote = null;
        });
        _schedulePosterPrefetch();
        unawaited(_loadPlaybackProgress());
      },
    );
  }

  void _applyCatalogPayload(Map<String, dynamic> raw) {
    final p = parseCatalogPayload(raw);
    final prevRev = _localCatalogRevision;
    final deferBrowseReload = _deferBrowseGridReload();
    final metadataApplyActive = _metadataApplyUiActive();
    _items = p.items
        .map(repairMusicCatalogItem)
        .map(repairTvCatalogItem)
        .toList();
    _generatedAt = p.generatedAt;
    _localCatalogRevision = p.catalogRevision;
    if (prevRev != p.catalogRevision &&
        !deferBrowseReload &&
        !metadataApplyActive) {
      _movieBrowseGroupedAll = [];
      _tvBrowseGroupedAll = [];
      _moviesBrowseController.clearGroupedAll();
      _tvBrowseController.clearGroupedAll();
    }
    _catalogSync.applyCatalogPayload(
      nextItems: _items,
      revision: p.catalogRevision,
      generated: p.generatedAt,
      warnings: p.scanWarnings,
    );
    _posterPrefetch?.invalidateCache();
    _categoryFilterCacheRevision = null;
    _categoryFilterCache.clear();
    _musicGroupingCacheRevision = null;
    _musicGroupingCacheExtFilter = null;
    _musicByArtistCache = null;
    _musicByCompositeAlbumCache = null;
    _musicPortraitWarmupDoneRevision = null;
    _musicPortraitWarmupDoneLetter = null;
    if (_musicCategoryRefreshActive() && !_musicRefreshBlocksCatalogMerge()) {
      _trackMusicRefreshSavedRevision();
      final done = _musicRefreshArtistsCompleted();
      if (done > _musicRefreshLastArtistsDone) {
        final savedRev = _musicRefreshSavedRevisionForArtist(done - 1);
        final localRev = _localCatalogRevision ?? 0;
        if (savedRev == null || localRev >= savedRev) {
          final lastIdx = done - 1;
          if (lastIdx < 0 || _musicArtistGridHasVerifiedArt(lastIdx)) {
            _musicRefreshLastArtistsDone = done;
          }
        }
      }
    }
    _reconcileMovieBrowsePageSize();
    if (_libraryBackgroundPaused) return;
    final revChanged = prevRev != p.catalogRevision;
    if (deferBrowseReload || metadataApplyActive) {
      if (!metadataApplyActive && _tabs.index == 2 && _tvBrowseController.fetchedOnce) {
        _refreshTvBrowseFromLocalCatalog();
      }
      if (!metadataApplyActive &&
          _tabs.index == 1 &&
          _movieBrowseMode == _MovieBrowseMode.flat &&
          _moviesBrowseController.fetchedOnce &&
          revChanged) {
        _refreshMovieBrowseFromLocalCatalog();
      }
      return;
    }
    final movieRefreshing = _refreshCoordinator.forKind('movie').isActive;
    final tvRefreshing = _refreshCoordinator.forKind('tv').isActive;
    if (_tabs.index == 1 && _movieBrowseMode == _MovieBrowseMode.flat) {
      if (_moviesBrowseController.fetchedOnce) {
        if (revChanged) {
          _refreshMovieBrowseFromLocalCatalog();
        }
      } else {
        unawaited(_loadMovieBrowse(
          resetOffset: !movieRefreshing,
          soft: movieRefreshing,
        ));
      }
    }
    if (_tabs.index == 2) {
      unawaited(_loadTvBrowse(resetOffset: !tvRefreshing));
    }
  }

  void _refreshCachedRoots() {
    unawaited(_playResolver.refreshRootsFromServer(widget.client));
  }

  List<Map<String, dynamic>> _itemsForPosterPrefetch() {
    final tab = _tabs.index;
    // These tabs use their own image pipelines (grid on demand, Immich, artist portraits).
    if (tab == 3 || tab == 4 || tab == 6) return const [];

    final cols = _posterPrefetchCols;
    final visible = _posterPrefetchVisibleRows * cols;
    final lookahead = _posterPrefetchLookaheadRows * cols;
    final List<Map<String, dynamic>> rows;
    if (tab == 0) {
      rows = _items.where(_matchesSearch).toList();
    } else if (tab == 1) {
      rows = _moviesBrowseController.rows.isNotEmpty
          ? _moviesBrowseController.rows
          : _groupMovieCatalogRows(_filteredForTab('movie'));
    } else if (tab == 2) {
      rows = _tvBrowseController.rows.isNotEmpty
          ? _tvBrowseController.rows
          : _groupTvShowCatalogRows(_filteredForTab('tv'));
    } else if (tab == 3) {
      rows = _filteredForTab('music_video');
    } else if (tab == 4) {
      rows = _filteredMusicItems();
    } else if (tab == 5) {
      rows = _filteredGames()
          .map(
            (g) => <String, dynamic>{
              'title': g.title,
              'posterUrl': g.coverUrl,
              'posterLocalKey': g.posterLocalKey,
            },
          )
          .toList();
    } else {
      rows = _items;
    }
    if (rows.isEmpty) return const [];
    final scrollRow = _posterPrefetch?.scrollRow ?? 0;
    final start = (scrollRow * cols).clamp(0, rows.length);
    final end = (start + visible + lookahead).clamp(0, rows.length);
    if (start >= end) {
      return rows.take(visible + lookahead).toList();
    }
    return rows.sublist(start, end);
  }

  bool _onLibraryScrollNotification(ScrollNotification n) {
    if (n is ScrollStartNotification) {
      _cancelScrollSettleResume?.call();
      _cancelScrollSettleResume = null;
      if (!_scrollInteractionPaused) {
        _scrollInteractionPaused = true;
        InteractionPauseController.instance.pause(InteractionKind.user);
      }
      LibraryUserPriorityGate.instance.bumpInteraction();
      _pauseDeferrableBackgroundWork();
    }
    final prefetch = _posterPrefetch;
    if (n is ScrollStartNotification || n is ScrollUpdateNotification) {
      prefetch?.onScrollStart();
    }
    if (n is ScrollUpdateNotification) {
      // Keep idle armed for the whole fling — ScrollStart alone is not enough.
      if (!_scrollBumpScheduled) {
        _scrollBumpScheduled = true;
        LibraryUserPriorityGate.instance.bumpInteraction();
        SchedulerBinding.instance.addPostFrameCallback((_) {
          _scrollBumpScheduled = false;
        });
      }
      final m = n.metrics;
      if (!m.hasPixels || !m.hasViewportDimension) return false;
      const estRowHeight = 280.0;
      final row = (m.pixels / estRowHeight).floor().clamp(0, 1 << 20);
      if (row != (prefetch?.scrollRow ?? 0)) {
        prefetch?.onScrollRowChanged(row);
      }
      return false;
    }
    if (n is ScrollEndNotification) {
      prefetch?.onScrollEnd(() {
        LibraryUserPriorityGate.instance.whenIdle(_schedulePosterPrefetch);
      });
      _cancelScrollSettleResume?.call();
      _cancelScrollSettleResume =
          LibraryUiScheduler.instance.afterSelectionTransition(() {
        _cancelScrollSettleResume = null;
        if (!mounted) return;
        if (_scrollInteractionPaused) {
          _scrollInteractionPaused = false;
          InteractionPauseController.instance.resume();
        }
        LibraryUserPriorityGate.instance.whenIdle(_resumeDeferrableBackgroundWork);
      });
    }
    return false;
  }

  void _schedulePosterPrefetch() {
    if (_libraryBackgroundPaused) return;
    final tab = _tabs.index;
    if (tab == 3 || tab == 4 || tab == 6) return;
    _posterPrefetch?.schedule(_itemsForPosterPrefetch);
  }

  /// Incremental library scan after in-app rename; user-facing snackbars (see rename dialog action).
  Future<void> _refreshLibraryListingAfterRenameFromServer() async {
    if (!mounted ||
        _libraryBackgroundPaused ||
        _catalogLoadInFlight ||
        _serverBackgroundPaused) {
      return;
    }
    try {
      final raw = await widget.client.libraryCatalogIncremental();
      if (!mounted) return;
      if (raw['unchanged'] == true) {
        final nr = (raw['catalogRevision'] as num?)?.toInt();
        if (nr != null && mounted) {
          setState(() => _localCatalogRevision = nr);
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              raw['backgroundPaused'] == true
                  ? 'Server catalog scans are paused — listing was not checked against the share.'
                  : 'Listing is already up to date with the share.',
            ),
          ),
        );
        _reloadVisibleAfterServerRevision();
        return;
      }
      final refreshed = parseCatalogPayload(raw);
      if (refreshed.items.isEmpty && _items.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Scan returned no titles; kept your current library.'),
          ),
        );
        return;
      }
      await _catalogStore.writeSnapshot(raw);
      if (!mounted) return;
      setState(() {
        _applyCatalogPayload(raw);
        _libraryStatusNote = null;
      });
      _schedulePosterPrefetch();
      if (_tabs.index == 0) unawaited(_loadPlaybackProgress());
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Library listing refreshed from the share.'),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not refresh listing: $e')),
        );
      }
    }
  }

  String _syncPanelSyncTooltip() {
    if (_tabs.index == 0) {
      return 'Check for updates (incremental). Long-press: sync watched flags from Jellyfin.';
    }
    if (_tabs.index == 4) {
      return 'Check NAS for new music files';
    }
    return 'Check NAS for new files in this collection';
  }

  String _syncPanelRefreshTooltip() {
    if (_tabs.index == 0) {
      return 'Rebuild library index (can take a while)';
    }
    if (_tabs.index == 4) {
      return 'Refresh Music metadata (MusicBrainz)';
    }
    return _refreshCollectionButtonLabel();
  }

  Future<void> _incrementalRefresh({
    String? libraryCategory,
    int? scopeRoot,
    String? scopePrefix,
    // Silent by default — never replace the whole library body on incremental sync.
    bool showGlobalLoading = false,
  }) async {
    if (showGlobalLoading) {
      setState(() {
        _loading = true;
        _error = null;
        _libraryStatus.clearCatalogStatus();
        _libraryStatusNote = null;
      });
    }
    try {
      final raw = await widget.client.libraryCatalogIncremental(
        libraryCategory: libraryCategory,
        scopeRoot: scopeRoot,
        scopePrefix: scopePrefix,
      );
      if (!mounted) return;
      if (raw['unchanged'] == true) {
        final nr = (raw['catalogRevision'] as num?)?.toInt();
        if (showGlobalLoading && mounted) {
          setState(() {
            _loading = false;
            _error = null;
            if (nr != null) _localCatalogRevision = nr;
          });
        } else if (nr != null && mounted) {
          setState(() => _localCatalogRevision = nr);
        }
        if (!mounted) return;
        if (raw['backgroundPaused'] != true && showGlobalLoading) {
          unawaited(_kickMetadataRefresh());
        }
        if (showGlobalLoading) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                raw['backgroundPaused'] == true
                    ? 'Background catalog work is paused on the server — no incremental scan was run.'
                    : scopePrefix != null
                        ? 'No new files found in this artist folder.'
                        : libraryCategory != null
                            ? 'No new files found on the server for this collection.'
                            : 'Library is up to date with the server.',
              ),
            ),
          );
        } else if (scopePrefix != null) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                raw['backgroundPaused'] == true
                    ? 'Background catalog work is paused on the server — no folder scan was run.'
                    : raw['skippedForUserApplyQueue'] == true
                        ? 'Catalog is busy applying metadata — try again in a moment.'
                        : 'No new files found in this artist folder.',
              ),
            ),
          );
        }
        return;
      }
      final refreshed = parseCatalogPayload(raw);
      if (refreshed.items.isEmpty && _items.isNotEmpty) {
        if (mounted && showGlobalLoading) {
          setState(() {
            _loading = false;
            _error = null;
            _libraryStatusNote =
                'Incremental sync returned no titles — keeping your saved library.';
          });
          _schedulePosterPrefetch();
        }
        return;
      }
      await _catalogStore.writeSnapshot(raw);
      if (mounted) {
        setState(() {
          _applyCatalogPayload(raw);
          if (showGlobalLoading) {
            _loading = false;
            _error = null;
          }
        });
        _schedulePosterPrefetch();
        if (showGlobalLoading) {
          unawaited(_kickMetadataRefresh());
          unawaited(_loadPlaybackProgress());
          _reloadBrowseForCurrentTab(resetOffset: true);
        }
      }
      if (!mounted) return;
      if (showGlobalLoading) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              scopePrefix != null
                  ? 'Artist folder updated from NAS.'
                  : 'Library updated from server.',
            ),
          ),
        );
      } else if (scopePrefix != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Artist folder updated from NAS.')),
        );
      }
    } catch (e) {
      if (mounted) {
        if (showGlobalLoading) {
          setState(() {
            _loading = false;
            if (_items.isEmpty) {
              _error = e;
            } else {
              _error = null;
              _libraryStatusNote =
                  'Incremental sync failed — showing saved library.\n$e';
            }
          });
          _schedulePosterPrefetch();
          if (_items.isNotEmpty) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Incremental sync failed.\n$e')),
            );
          }
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Could not scan artist folder.\n$e')),
          );
        }
      }
    }
  }

  Future<void> _checkArtistFolderForNewFiles(
    BuildContext context,
    List<Map<String, dynamic>> tracks,
  ) async {
    final scope = musicArtistFolderScopeFromTracks(tracks);
    if (scope == null) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not determine this artist’s folder on the NAS.'),
        ),
      );
      return;
    }
    await _incrementalRefresh(
      libraryCategory: 'music',
      scopeRoot: scope.root,
      scopePrefix: scope.prefix,
      showGlobalLoading: false,
    );
  }

  bool _musicCatalogLazyLoadInFlight = false;
  bool _musicCatalogLazyLoaded = false;
  bool _musicAlbumIndexLoadInFlight = false;
  bool _musicAlbumIndexLoaded = false;
  List<Map<String, dynamic>> _musicAlbumStubItems = [];

  /// Thin client: load music artist index (and music-video rows) on demand.
  /// Prefer server artist index over paging the full 9k-track catalog.
  /// Commits artists as soon as the index returns so the Music tab is usable
  /// without waiting on a full-catalog music-video walk.
  Future<void> _loadMusicCatalogLazy() async {
    if (!_thinCatalogClient ||
        _musicCatalogLazyLoadInFlight ||
        _musicCatalogLazyLoaded) {
      return;
    }
    setState(() => _musicCatalogLazyLoadInFlight = true);
    try {
      final musicItems = <Map<String, dynamic>>[];
      try {
        var offset = 0;
        const pageSize = 500;
        for (;;) {
          final page = await widget.client.libraryMusicArtists(
            offset: offset,
            limit: pageSize,
          );
          final artists = page['artists'];
          if (artists is! List || artists.isEmpty) break;
          for (final e in artists) {
            if (e is! Map) continue;
            final name = '${e['name'] ?? ''}'.trim();
            if (name.isEmpty) continue;
            final trackCount = (e['trackCount'] as num?)?.toInt() ?? 1;
            final portrait = e['portraitLocalKey'];
            final mbid = e['musicArtistMbid'];
            // One stub row per artist so grouping/portrait UI keeps working;
            // real tracks load when the artist screen opens.
            musicItems.add({
              'category': 'music',
              'pathArtist': name,
              'artist': name,
              'title': name,
              'path': '__artist__/$name',
              'artistPortraitLocalKey': portrait is String ? portrait : null,
              'musicArtistMbid': mbid is String ? mbid : null,
              'trackCountHint': trackCount,
            });
          }
          if (page['hasMore'] != true) break;
          offset += artists.length;
        }
      } catch (_) {
        /* fall through to catalog page walk */
      }

      if (musicItems.isEmpty) {
        final meta = await widget.client.libraryCatalogMeta();
        final total = (meta['itemCount'] as num?)?.toInt() ?? 0;
        if (total <= 0) return;
        const pageSize = 2000;
        var offset = 0;
        while (offset < total) {
          final page = await widget.client.libraryCatalogPage(
            offset: offset,
            limit: pageSize,
          );
          final slice = page['items'];
          if (slice is! List || slice.isEmpty) break;
          for (final e in slice) {
            if (e is! Map) continue;
            final m = Map<String, dynamic>.from(e);
            final cat = '${m['category']}'.toLowerCase();
            if (cat == 'music' || cat == 'music_video') {
              musicItems.add(m);
            }
          }
          if (page['hasMore'] != true) break;
          offset += slice.length;
        }
      }

      if (!mounted) return;
      _musicCatalogLazyLoaded = true;
      if (musicItems.isNotEmpty) {
        setState(() {
          _items = [..._items, ...musicItems];
          _categoryFilterCacheRevision = null;
          _categoryFilterCache.clear();
          _musicGroupingCacheRevision = null;
          _musicByArtistCache = null;
          _musicByCompositeAlbumCache = null;
        });
      }

      // Music videos are a tiny silo — fetch after artists paint so Music isn't
      // blocked on walking the full catalog just for ~20 rows.
      if (musicItems.every((m) => '${m['category']}'.toLowerCase() != 'music_video')) {
        unawaited(_loadMusicVideoRowsLazy());
      }
    } catch (_) {
      /* best-effort */
    } finally {
      if (mounted) {
        setState(() => _musicCatalogLazyLoadInFlight = false);
      } else {
        _musicCatalogLazyLoadInFlight = false;
      }
    }
  }

  Future<void> _loadMusicVideoRowsLazy() async {
    if (!_thinCatalogClient || !mounted) return;
    try {
      final meta = await widget.client.libraryCatalogMeta();
      final counts = meta['categoryCounts'];
      final mvCount = counts is Map
          ? ((counts['music_video'] as num?)?.toInt() ?? 0)
          : 0;
      if (mvCount <= 0) return;
      final total = (meta['itemCount'] as num?)?.toInt() ?? 0;
      if (total <= 0) return;
      final already = _items
          .where((m) => '${m['category']}'.toLowerCase() == 'music_video')
          .length;
      if (already >= mvCount) return;

      final found = <Map<String, dynamic>>[];
      const pageSize = 2000;
      var offset = 0;
      while (offset < total) {
        final page = await widget.client.libraryCatalogPage(
          offset: offset,
          limit: pageSize,
        );
        final slice = page['items'];
        if (slice is! List || slice.isEmpty) break;
        for (final e in slice) {
          if (e is! Map) continue;
          final m = Map<String, dynamic>.from(e);
          if ('${m['category']}'.toLowerCase() == 'music_video') {
            found.add(m);
          }
        }
        if (page['hasMore'] != true) break;
        offset += slice.length;
      }
      if (!mounted || found.isEmpty) return;
      final existingPaths = {
        for (final m in _items)
          if ('${m['category']}'.toLowerCase() == 'music_video')
            '${m['path']}',
      };
      final fresh = found
          .where((m) => !existingPaths.contains('${m['path']}'))
          .toList();
      if (fresh.isEmpty) return;
      setState(() {
        _items = [..._items, ...fresh];
        _categoryFilterCacheRevision = null;
        _categoryFilterCache.clear();
      });
    } catch (_) {
      /* best-effort */
    }
  }

  /// Thin client: album index for Albums browse mode (separate from artist stubs).
  Future<void> _loadMusicAlbumIndexLazy() async {
    if (!_thinCatalogClient ||
        _musicAlbumIndexLoadInFlight ||
        _musicAlbumIndexLoaded) {
      return;
    }
    setState(() => _musicAlbumIndexLoadInFlight = true);
    try {
      final stubs = <Map<String, dynamic>>[];
      var offset = 0;
      const pageSize = 500;
      for (;;) {
        final page = await widget.client.libraryMusicAlbums(
          offset: offset,
          limit: pageSize,
        );
        final albums = page['albums'];
        if (albums is! List || albums.isEmpty) break;
        for (final e in albums) {
          if (e is! Map) continue;
          final artist = '${e['artist'] ?? ''}'.trim();
          final album = '${e['album'] ?? ''}'.trim();
          if (artist.isEmpty || album.isEmpty) continue;
          final trackCount = (e['trackCount'] as num?)?.toInt() ?? 1;
          final poster = e['posterLocalKey'];
          // Parseable Music/Artist/Album layout so grouping keys stay correct.
          stubs.add({
            'category': 'music',
            'musicIndexStub': 'album',
            'pathArtist': artist,
            'artist': artist,
            'pathAlbum': album,
            'album': album,
            'title': album,
            'path': 'Music/$artist/$album/__.flac',
            'fileName': '__.flac',
            'posterLocalKey': poster is String ? poster : null,
            'trackCountHint': trackCount,
          });
        }
        if (page['hasMore'] != true) break;
        offset += albums.length;
      }
      if (!mounted) return;
      _musicAlbumIndexLoaded = true;
      setState(() {
        _musicAlbumStubItems = stubs;
        _musicGroupingCacheRevision = null;
        _musicByArtistCache = null;
        _musicByCompositeAlbumCache = null;
      });
    } catch (_) {
      /* best-effort — albums mode may stay empty until server redeploy */
    } finally {
      if (mounted) {
        setState(() => _musicAlbumIndexLoadInFlight = false);
      } else {
        _musicAlbumIndexLoadInFlight = false;
      }
    }
  }

  Future<List<Map<String, dynamic>>> _expandMusicAlbumStubTracks(
    List<Map<String, dynamic>> seed,
  ) async {
    if (seed.isEmpty) return seed;
    final first = seed.first;
    if (!musicIsThinAlbumIndexStub(first) && seed.length > 1) return seed;
    final artist =
        '${first['pathArtist'] ?? first['artist'] ?? ''}'.trim();
    final album =
        '${first['pathAlbum'] ?? first['album'] ?? ''}'.trim();
    if (artist.isEmpty || album.isEmpty) return seed;
    try {
      final raw = await widget.client.libraryMusicAlbumTracks(
        artist: artist,
        album: album,
      );
      final items = raw['items'];
      if (items is! List || items.isEmpty) return seed;
      return items
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    } catch (_) {
      return seed;
    }
  }

  Future<void> _load({required bool refresh}) async {
    if (refresh) {
      final blankShell = _items.isEmpty;
      setState(() {
        if (blankShell) _loading = true;
        _error = null;
        _libraryStatus.clearCatalogStatus();
        _libraryStatusNote = null;
      });
      try {
        final raw = await widget.client.libraryCatalog(refresh: true);
        final refreshed = parseCatalogPayload(raw);
        if (refreshed.items.isEmpty && _items.isNotEmpty) {
          if (mounted) {
            setState(() {
              _loading = false;
              _error = null;
              _libraryStatusNote =
                  'Library rebuild returned no titles — keeping your saved library. Check library paths and scan warnings.';
            });
            _schedulePosterPrefetch();
          }
        } else {
          await _catalogStore.writeSnapshot(raw);
          if (mounted) {
            setState(() {
              _applyCatalogPayload(raw);
              _loading = false;
              _error = null;
            });
            _schedulePosterPrefetch();
            unawaited(_kickMetadataRefresh());
            unawaited(_loadPlaybackProgress());
          }
        }
      } catch (e) {
        if (mounted) {
          setState(() {
            _loading = false;
            if (_items.isEmpty) {
              _error = e;
            } else {
              _error = null;
              _libraryStatusNote =
                  'Could not rebuild from server — showing saved library on this device.';
            }
          });
          _schedulePosterPrefetch();
        }
      }
      return;
    }

    setState(() {
      if (_items.isEmpty) _loading = true;
      _error = null;
    });

    final gen = ++_catalogLoadGen;
    _catalogLoadInFlight = true;
    _refreshCachedRoots();
    try {
      final thin = await fetchThinSplashBootstrap(
        widget.client,
        onProgress: (_, __) {
          if (mounted && gen == _catalogLoadGen) {
            _forceNextCatalogStatusPoll = true;
            unawaited(_fetchCatalogStatus(respectIdleThrottle: false));
          }
        },
      );
      if (!mounted || gen != _catalogLoadGen) return;
      if (thin == null || thin.itemCount <= 0) {
        setState(() {
          _loading = false;
          _error = Exception('Could not load library from server.');
          _libraryStatusNote = null;
        });
        return;
      }
      if (!mounted || gen != _catalogLoadGen) return;
      setState(() {
        _thinModeActive = true;
        _thinCategoryCounts = thin.categoryCounts;
        _localCatalogRevision = thin.catalogRevision;
        _sessionState.catalogRevision = thin.catalogRevision;
        _generatedAt = thin.generatedAt;
        _movieBrowseGroupedAll = List<Map<String, dynamic>>.from(thin.movieBrowseRows);
        _tvBrowseGroupedAll = List<Map<String, dynamic>>.from(thin.tvBrowseRows);
        _musicBrowseGroupedAll = const [];
        _musicVideoBrowseGroupedAll = const [];
        _moviesBrowseController.seedGroupedAll(thin.movieBrowseRows);
        _tvBrowseController.seedGroupedAll(thin.tvBrowseRows);
        if (thin.movieBrowseRows.isNotEmpty) {
          _moviesBrowseController.applyClientPage(asFallback: false);
        }
        if (thin.tvBrowseRows.isNotEmpty) {
          _tvBrowseController.applyClientPage(asFallback: false);
        }
        _loading = false;
        _error = null;
        _libraryStatusNote = null;
      });
      _schedulePosterPrefetch();
      unawaited(_loadPlaybackProgress());
      unawaited(_loadHomeCollageSamples());
    } catch (e) {
      if (!mounted || gen != _catalogLoadGen) return;
      final snap = CatalogSessionCache.instance.readSnapshot();
      if (snap != null && parseCatalogPayload(snap).items.isNotEmpty) {
        setState(() {
          _thinModeActive = false;
          _applyCatalogPayload(snap);
          _loading = false;
          _error = null;
          _libraryStatusNote = null;
        });
        _schedulePosterPrefetch();
      } else {
        setState(() {
          _loading = false;
          _error = e;
          _libraryStatusNote = null;
        });
      }
    } finally {
      if (mounted && gen == _catalogLoadGen) {
        _catalogLoadInFlight = false;
      }
    }
  }

  double? _statusProgressValue() {
    final s = _catalogStatus;
    if (s == null) return null;
    final phase = '${s['phase'] ?? ''}'.toLowerCase();
    final total = s['totalToEnrich'];
    num? done = s['enrichedCount'];
    if (phase == 'music_local' || phase == 'music_remote') {
      final idx = s['musicCurrentArtistIndex'];
      final completed = s['musicArtistsCompleted'];
      if (idx is num && idx > 0) {
        done = idx;
      } else if (completed is num && completed > 0) {
        done = completed;
      }
    }
    if (total is num && done is num && total > 0) {
      final v = done / total;
      if (v.isFinite) return v.clamp(0.0, 1.0).toDouble();
    }
    return null;
  }

  String? _statusProgressLabel() {
    final s = _catalogStatus;
    if (s == null) return null;
    final detail = s['statusDetail'];
    String? label;
    if (detail is String && detail.trim().isNotEmpty) {
      label = detail.trim();
    } else {
      final total = s['totalToEnrich'];
      final done = s['enrichedCount'];
      final phase = '${s['phase'] ?? ''}'.toLowerCase();
      if (total is! num || done is! num || total <= 0) {
        if (_refreshCoordinator.anyActive) {
          if (phase == 'queued') {
            label = 'Queued on server…';
          } else {
            label = 'Starting…';
          }
        }
      } else {
        final d = done.round();
        final t = total.round();
        if (phase == 'prefetch') {
          label = 'queries $d / $t';
        } else if (phase == 'portraits') {
          label = 'artist portraits $d / $t';
        } else if (phase == 'artist') {
          label = 'artist $d / $t';
        } else {
          label = '$d / $t';
        }
      }
    }
    return label;
  }

  /// True while the server is enriching this catalog row ([currentPath] matches).
  bool _deferBrowseGridReload() {
    if (_refreshCoordinator.forKind('movie').isActive ||
        _refreshCoordinator.forKind('tv').isActive) {
      return true;
    }
    final s = _catalogStatus;
    return s != null && s['running'] == true;
  }

  void _refreshTvBrowseFromLocalCatalog() {
    final grouped = _groupTvShowCatalogRows(_filteredForTab('tv'))
        .map(repairTvBrowseHubRow)
        .toList();
    _tvBrowseGroupedAll = grouped;
    _tvBrowseController.seedGroupedAll(grouped);
    _tvBrowseController.applyClientPage(asFallback: false);
    _patchTvBrowseVisibleRowsFromGrouped(grouped);
  }

  /// Update only TV hub tiles touched by Fix metadata — leave the rest of the grid alone.
  void _patchTvBrowseHubsAfterMetadataApply({
    Iterable<({int root, String path})>? detailPaths,
    List<Map<String, dynamic>>? updatedItems,
  }) {
    if (!_tvBrowseController.fetchedOnce || _tvBrowseController.rows.isEmpty) {
      return;
    }
    final touchedPaths = <String>{};
    if (detailPaths != null) {
      for (final t in detailPaths) {
        final n = normalizeCatalogRelPath(t.path);
        if (n.isNotEmpty) touchedPaths.add(n);
      }
    }
    if (touchedPaths.isEmpty && updatedItems != null) {
      for (final e in updatedItems) {
        final n = normalizeCatalogRelPath('${e['path'] ?? ''}');
        if (n.isNotEmpty) touchedPaths.add(n);
      }
    }
    if (touchedPaths.isEmpty) return;

    final patched = <Map<String, dynamic>>[];
    var changed = false;
    for (final row in _tvBrowseController.rows) {
      final hubPaths = row['_tvHubPaths'];
      if (hubPaths is! List) {
        patched.add(row);
        continue;
      }
      final hubNorms = hubPaths
          .whereType<String>()
          .map(normalizeCatalogRelPath)
          .where((p) => p.isNotEmpty)
          .toSet();
      if (!hubNorms.any(touchedPaths.contains)) {
        patched.add(row);
        continue;
      }
      final showTitle = '${row['title'] ?? ''}'.trim();
      final eps = _items
          .where((it) {
            if ('${it['category']}'.toLowerCase() != 'tv') return false;
            final p = normalizeCatalogRelPath('${it['path'] ?? ''}');
            return hubNorms.contains(p);
          })
          .map((e) => repairTvCatalogItem(Map<String, dynamic>.from(e)))
          .toList();
      final deduped = dedupeTvHubEpisodes(eps);
      if (deduped.isEmpty) {
        patched.add(row);
        continue;
      }
      final hubTitle = showTitle.isNotEmpty
          ? showTitle
          : _tvShowGroupingKey(deduped.first);
      final rebuilt = repairTvBrowseHubRow(
        buildTvHubRow(hubTitle, deduped),
      );
      changed = true;
      patched.add(rebuilt);
      _tvHubEpisodeFetchCache.remove(_tvHubCacheKey(row));
    }
    if (changed) {
      _tvBrowseController.rows = patched;
      _tvBrowseController.notifyListeners();
    }
  }

  void _patchTvBrowseVisibleRowsFromGrouped(
    List<Map<String, dynamic>> grouped,
  ) {
    if (!_tvBrowseController.fetchedOnce || _tvBrowseController.rows.isEmpty) {
      return;
    }
    final byTitle = <String, Map<String, dynamic>>{};
    for (final row in grouped) {
      final t = '${row['title'] ?? ''}'.trim().toLowerCase();
      if (t.isNotEmpty) byTitle[t] = row;
    }
    var changed = false;
    final patched = <Map<String, dynamic>>[];
    for (final row in _tvBrowseController.rows) {
      final t = '${row['title'] ?? ''}'.trim().toLowerCase();
      final src = byTitle[t];
      if (src == null) {
        patched.add(row);
        continue;
      }
      final next = Map<String, dynamic>.from(row);
      for (final k in [
        'posterUrl',
        'posterLocalKey',
        'gridSubtitle',
        '_tvHubEpisodes',
        '_tvHubPaths',
        '_tvHubRoot',
      ]) {
        final v = src[k];
        if (v != null) next[k] = v;
      }
      final repaired = repairTvBrowseHubRow(next);
      changed = true;
      patched.add(repaired);
    }
    if (changed) {
      _tvBrowseController.rows = patched;
      _tvBrowseController.notifyListeners();
    }
  }

  void _refreshMovieBrowseFromLocalCatalog() {
    final grouped = _groupMovieCatalogRows(_filteredForTab('movie'));
    _movieBrowseGroupedAll = grouped;
    _moviesBrowseController.seedGroupedAll(grouped);
    _moviesBrowseController.applyClientPage(asFallback: false);
  }

  bool _catalogEnrichTargetsItem(Map<String, dynamic> item) {
    if (_musicCategoryRefreshActive()) return false;
    final s = _catalogStatus;
    if (s == null || s['running'] != true) return false;
    final phase = '${s['phase'] ?? ''}'.toLowerCase();
    if (phase != 'enrich') return false;
    final cur = normalizeCatalogRelPath('${s['currentPath'] ?? ''}');
    if (cur.isEmpty) return false;
    final hub = item['_tvHubPaths'];
    if (hub is List<dynamic>) {
      for (final p in hub) {
        if (p is! String) continue;
        final n = normalizeCatalogRelPath(p);
        if (n.isNotEmpty && n == cur) return true;
      }
      return false;
    }
    final variants = item['_movieVariants'];
    if (variants is List) {
      for (final v in variants) {
        if (v is! Map) continue;
        final n = normalizeCatalogRelPath('${v['path'] ?? ''}');
        if (n.isNotEmpty && n == cur) return true;
      }
    }
    final n = normalizeCatalogRelPath('${item['path'] ?? ''}');
    return n.isNotEmpty && n == cur;
  }

  bool _catalogEnrichTargetsAnyTrack(Iterable<Map<String, dynamic>> tracks) {
    for (final t in tracks) {
      if (_catalogEnrichTargetsItem(t)) return true;
    }
    return false;
  }

  Widget _catalogEnrichBusyOverlay() {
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

  /// Server-reported phase/path (not the same as [_blockingOperationMessage], so the
  /// loading overlay can show headline + detail without duplicating text).
  String _statusLine() {
    final s = _catalogStatus;
    if (s == null) return 'Preparing scan…';
    final phase = '${s['phase'] ?? ''}'.trim();
    final phaseLc = phase.toLowerCase();
    final root = '${s['rootLabel'] ?? ''}'.trim();
    final p = '${s['currentPath'] ?? ''}'.trim();
    final f = '${s['currentFile'] ?? ''}'.trim();
    final dc = s['discoveredCount'];
    final detail = s['statusDetail'];
    if (phaseLc == 'music_remote' ||
        phaseLc == 'music_local' ||
        phaseLc == 'starting') {
      if (detail is String &&
          detail.trim().isNotEmpty &&
          !detail.toLowerCase().contains('queued')) {
        return detail.trim();
      }
      final total = s['totalToEnrich'];
      final idx = s['musicCurrentArtistIndex'];
      if (total is num && idx is num && total > 0) {
        return '$phase · artist $idx / $total';
      }
      if (phaseLc == 'starting') return 'starting · loading catalog for music scan';
      return '$phase · MusicBrainz enrichment in progress';
    }
    if (detail is String && detail.trim().isNotEmpty) {
      return detail.trim();
    }
    if (phase == 'queued') {
      return 'queued · waiting for the server catalog queue';
    }
    if (phase == 'prefetch') {
      return 'prefetch · batching MusicBrainz recording lookups (deduped queries before per-file work)';
    }
    if (phase == 'artist') {
      return 'artist · portrait first per artist, then albums A→Z (tiles update after each artist checkpoint)';
    }
    if (phase == 'portraits') {
      return 'portraits · Fanart.tv portraits + Wikidata bios for folder artists';
    }
    if (phase == 'write') {
      return 'write · caching artwork to local poster store';
    }
    if (_refreshCoordinator.forKind('music_video').isActive &&
        phase == 'discover' &&
        root.isEmpty &&
        p.isEmpty &&
        f.isEmpty) {
      if (dc is num) {
        return 'discover · $dc media path(s) checked across library roots (per-folder paths '
            'from Movies/TV are hidden during this step)';
      }
      return 'discover · scanning library for music video files…';
    }
    final parts = <String>[];
    if (phase.isNotEmpty) parts.add(phase);
    if (root.isNotEmpty) parts.add(root);
    if (p.isNotEmpty) parts.add(p);
    if (f.isNotEmpty) parts.add(f);
    return parts.isEmpty ? 'Scanning…' : parts.join(' · ');
  }

  static const _appBarDividerColor = Color(0x1AFFFFFF);

  double _libraryBodyTopInset() {
    final toolbarHeight =
        Theme.of(context).appBarTheme.toolbarHeight ?? kToolbarHeight;
    const dividerHeight = 1.0;
    return MediaQuery.paddingOf(context).top + toolbarHeight + dividerHeight;
  }

  double _libraryActivityDockBottomInset() {
    const base = 16.0;
    const pagerFooter = 72.0;
    if (_tabs.index == 1 || _tabs.index == 2) {
      return base + pagerFooter;
    }
    return base;
  }

  List<LibraryActivityItem> _buildLibraryActivityItems() {
    return buildLibraryActivityItems(
      LibraryActivityInputs(
        coordinator: _refreshCoordinator,
        catalogStatus: _catalogStatus,
        catalogProgressVisible: _catalogStatusShowsProgressBar(),
        catalogProgress: _statusProgressValue(),
        catalogProgressLabel: _statusProgressLabel(),
        catalogIndexLabel: _generatedAt != null
            ? '${_items.length} titles · index $_generatedAt'
            : null,
        metadataQueueDepth: MetadataApplyCoordinator.instance.queueDepth.value,
        metadataPendingPaths: _pendingMetaNormPaths.length,
        gamesRefreshBusy: _gamesRefreshBusy,
        gamesRefreshProgress: _gamesRefreshProgress,
        gamesRefreshLabel: _gamesRefreshLabel,
        onCancelCatalog: () => unawaited(_onCancelCurrentCatalogScan()),
      ),
    );
  }

  PreferredSizeWidget _libraryAppBarBottom() {
    const dividerHeight = 1.0;
    return PreferredSize(
      preferredSize: const Size.fromHeight(dividerHeight),
      child: const Divider(
        height: dividerHeight,
        thickness: dividerHeight,
        color: _appBarDividerColor,
      ),
    );
  }

  String? _activeRefreshOperationMessage() {
    for (final c in _refreshCoordinator.activeControllers) {
      if (c.isActive && (c.operationMessage?.isNotEmpty ?? false)) {
        return c.operationMessage;
      }
    }
    return null;
  }

  String _metadataRefreshFootnote() {
    switch (_activeRefreshKindForFootnote()) {
      case 'music_video':
        return 'The server queries IMVDb per file (each lookup can take 15–40s on a slow '
            'network). The progress bar uses enriched / total counts from the server.';
      case 'music':
        return 'The server walks artists A→Z: portrait first (Fanart.tv / Wikidata), then each '
            'album\'s tracks. Progress shows artist N / total and the current artist or album. '
            'Tiles update after each artist checkpoint.';
      case 'tv':
        return 'The server queries TheTVDB per file. Progress uses enriched / total counts '
            'from the server when available.';
      case 'movie':
        return 'The server queries TMDB per title. Progress uses enriched / total counts '
            'from the server when available.';
      default:
        return 'Progress uses enriched / total counts from the server when available.';
    }
  }

  void _publishSyncPanelToBridge() {
    LibrarySyncPanelBridge.instance.publish(
      itemsBuilder: _buildLibraryActivityItems,
      controls: LibrarySyncPanelControls(
        loading: _loading,
        refreshDisabled: _appBarRefreshDisabled(),
        serverStatus: _libraryStatus,
        syncTooltip: _syncPanelSyncTooltip(),
        refreshTooltip: _syncPanelRefreshTooltip(),
        onTogglePause: () =>
            deferLibraryAction(_toggleServerBackgroundPause),
        onSync: () => deferLibraryAction(
          () => unawaited(_onAppBarSyncPressed()),
        ),
        onJellyfinSync: _jellyfinImportReady
            ? () => deferLibraryAction(
                  () => unawaited(_syncFromJellyfin(replace: false)),
                )
            : null,
        onRefresh: () => deferLibraryAction(
          () => unawaited(_onDockRefreshPressed()),
        ),
        statusLabel:
            _libraryStatusNote != null ? 'Saved library' : 'LAN · library',
      ),
      bottomInset: _libraryActivityDockBottomInset(),
      rebuildListenables: [
        _libraryStatus,
        MetadataApplyCoordinator.instance.queueDepth,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final onHome = _tabs.index == 0;
    final bodyTopInset = _libraryBodyTopInset();
    final grid = _activeGridController();
    return BrowseFocusScope(
      gridController: grid,
      onTabNext: _onTabNext,
      onTabPrev: _onTabPrev,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) =>
            LibraryUserPriorityGate.instance.bumpInteraction(),
        child: HomeCinemaInputHost(
        onSectionJump: _jumpToSection,
        gridController: grid,
        onTabNext: _onTabNext,
        onTabPrev: _onTabPrev,
        child: Scaffold(
      // Opaque fill — FlView clear is transparent so VAAPI can show through
      // the player; browse UI must not punch holes to the desktop.
      backgroundColor: Theme.of(context).colorScheme.surface,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        forceMaterialTransparency: true,
        elevation: 0,
        scrolledUnderElevation: 0,
        shadowColor: Colors.transparent,
        leading: IconButton(
          tooltip: 'Menu',
          icon: const Icon(Icons.menu),
          onPressed: _openLibraryDrawer,
        ),
        title: ListenableBuilder(
          listenable: _tabs,
          builder: (context, _) => Text(
            librarySectionTitle(_tabs.index),
            style: homeCinemaDisplayStyle(
              fontSize: 16,
              color: Theme.of(context).colorScheme.onSurface,
            ),
          ),
        ),
        bottom: _libraryAppBarBottom(),
      ),
      body: LibraryOverlayDrawerHost(
          key: _overlayDrawerKey,
          tabController: _tabs,
          showPhotosLink: true,
          onDrawerOpenChanged: _onDrawerOpenChanged,
          onAccountSettings: widget.auth == null
              ? null
              : () {
                  unawaited(
                    showAccountSettingsSheet(
                      context: context,
                      auth: widget.auth!,
                      client: widget.client,
                    ),
                  );
                },
          onSectionSelected: (_) {
            _focusActiveGridFirst();
            deferAfterDrawerSettled(() {
              if (!mounted) return;
              if (_tabs.index == 1 && _movieBrowseMode == _MovieBrowseMode.flat) {
                unawaited(_loadMovieBrowse());
              } else if (_tabs.index == 2) {
                unawaited(_loadTvBrowse());
              } else if (_tabs.index == 5) {
                unawaited(_loadGames());
              } else if (_tabs.index == 6) {
                unawaited(_ensurePhotosTabReady());
              }
            });
          },
          child: LibraryShell(
            bodyTopInset: bodyTopInset,
            body: _buildLibraryBody(
              context,
              onHome: onHome,
            ),
          ),
        ),
      ),
        ),
      ),
    );
  }

  Widget _buildLibraryBody(
    BuildContext context, {
    required bool onHome,
  }) {
    return ListenableBuilder(
      listenable: _catalogSync,
      builder: (context, _) {
        if (_loading) {
          return LibraryCatalogLoadingPanel(
            headline: _activeRefreshOperationMessage() ??
                'Loading your library…',
            statusLine: _statusLine(),
            progressValue: _statusProgressValue(),
            footnote: _activeRefreshOperationMessage() == null
                ? 'First run scans all library folders and may take several minutes.'
                : _metadataRefreshFootnote(),
          );
        }
        if (_error != null) {
          return LibraryCatalogErrorPanel(
            error: _error!,
            onRetry: () => _load(refresh: false),
          );
        }
        return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_libraryStatusNote != null)
                      Material(
                        color: Theme.of(context).colorScheme.secondaryContainer,
                        child: Padding(
                          padding: AppSpacing.banner,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                Icons.storage_outlined,
                                size: 22,
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSecondaryContainer,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  _libraryStatusNote!,
                                  style: TextStyle(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSecondaryContainer,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    if (_scanWarnings.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          AppSpacing.chromeH,
                          AppSpacing.pageV,
                          AppSpacing.chromeH,
                          0,
                        ),
                        child: Material(
                          color: const Color(0xFF3D2914),
                          borderRadius: BorderRadius.circular(8),
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Library: ${_scanWarnings.length} scan issue(s) — check SSH host, credentials, and paths.',
                                  style: TextStyle(
                                    color: Theme.of(context).colorScheme.onSurface,
                                    fontWeight: FontWeight.w600,
                                    fontSize: 13,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                ..._scanWarnings
                                    .take(6)
                                    .map(
                                      (s) => Padding(
                                        padding: const EdgeInsets.only(bottom: 4),
                                        child: Text(
                                          s,
                                          style: TextStyle(
                                            color: Theme.of(context)
                                                .colorScheme
                                                .onSurfaceVariant,
                                            fontSize: 11,
                                          ),
                                        ),
                                      ),
                                    ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    if (!onHome)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          AppSpacing.chromeH,
                          0,
                          AppSpacing.chromeH,
                          8,
                        ),
                        child: Builder(
                          builder: (context) {
                            final accent =
                                LibrarySectionIndex.fromTabIndex(_tabs.index)
                                    .accent;
                            return Focus(
                              onKeyEvent: (node, event) {
                                if (_searchArrowRedirectsToGrid(event)) {
                                  return KeyEventResult.handled;
                                }
                                return KeyEventResult.ignored;
                              },
                              child: TextField(
                              focusNode: _searchFocusNode,
                              controller: _search,
                              onChanged: _onSearchChanged,
                              decoration: InputDecoration(
                                hintText: 'Filter by title or filename…',
                                prefixIcon: Icon(
                                  Icons.search,
                                  color: accent.withValues(alpha: 0.75),
                                ),
                                isDense: true,
                                filled: true,
                                fillColor: const Color(0x66141820),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(24),
                                  borderSide: BorderSide(
                                    color: accent.withValues(alpha: 0.28),
                                  ),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(24),
                                  borderSide: BorderSide(
                                    color: accent.withValues(alpha: 0.28),
                                  ),
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(24),
                                  borderSide: BorderSide(
                                    color: accent.withValues(alpha: 0.65),
                                  ),
                                ),
                              ),
                            ),
                            );
                          },
                        ),
                      ),
                    Expanded(
                      child: ListenableBuilder(
                        listenable: _tabs,
                        builder: (context, _) {
                          return NotificationListener<ScrollNotification>(
                            onNotification: _onLibraryScrollNotification,
                            child: LibraryTabFadeShell(
                              tabIndex: _tabs.index,
                              child: IndexedStack(
                                index: _tabs.index,
                                children: [
                            LibraryHomeTab(
                              tabs: _tabs,
                              child: ListenableBuilder(
                                listenable: _searchFilter,
                                builder: (context, _) =>
                                    _homeTabBody(context),
                              ),
                            ),
                            LibraryMoviesTab(
                              tabs: _tabs,
                              child: ListenableBuilder(
                                listenable: _searchFilter,
                                builder: (context, _) => Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    _movieBrowseToolbar(context),
                                    Expanded(child: _moviesTabBody()),
                                  ],
                                ),
                              ),
                            ),
                            LibraryTvTab(
                              tabs: _tabs,
                              child: ListenableBuilder(
                                listenable: _searchFilter,
                                builder: (context, _) =>
                                    _tvShowsGridScreen(),
                              ),
                            ),
                            LibraryMusicVideosTab(
                              tabs: _tabs,
                              child: ListenableBuilder(
                                listenable: _searchFilter,
                                builder: (context, _) =>
                                    _musicVideosGrid(),
                              ),
                            ),
                            LibraryMusicTab(
                              tabs: _tabs,
                              child: ListenableBuilder(
                                listenable: _searchFilter,
                                builder: (context, _) => Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    _musicBrowseToolbar(context),
                                    Expanded(child: _musicTabBody()),
                                  ],
                                ),
                              ),
                            ),
                            LibraryGamesTab(
                              tabs: _tabs,
                              child: Column(
                                crossAxisAlignment:
                                    CrossAxisAlignment.stretch,
                                children: [
                                  _gamesBrowseToolbar(context),
                                  Expanded(child: _gamesTabBody()),
                                ],
                              ),
                            ),
                            LibraryPhotosTab(
                              tabs: _tabs,
                              child: Column(
                                crossAxisAlignment:
                                    CrossAxisAlignment.stretch,
                                children: [
                                  _photosBrowseToolbar(context),
                                  Expanded(child: _photosTabBody()),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                        },
                      ),
                    ),
                ],
              );
      },
    );
  }

  int _seasonSortKey(Map<String, dynamic> item) =>
      tvSeasonSortKeyFromItem(item);

  int? _episodeNum(Map<String, dynamic> item) =>
      tvEpisodeNumberFromItem(item);

  String _tvShowGroupingKey(Map<String, dynamic> r) =>
      tvShowGroupingKeyFromItem(r);

  /// TV: same poster grid as movies → hub (seasons) → episodes ([TvShowHubScreen]).
  Widget _tvShowsGridScreen() {
    final accent = LibrarySection.tv.accent;
    return ListenableBuilder(
      listenable: _tvBrowseController,
      builder: (context, _) {
        final gridRows = filterBrowseRowsBySearch(
          _tvBrowseController.rows,
          _searchFilter.value,
        );
        final metadataApplyBusy = _metadataApplyUiActive();
        if (!_tvBrowseController.loading &&
            gridRows.isNotEmpty &&
            !metadataApplyBusy) {
          final gen = (
            _tvBrowseController.offset,
            _tvBrowseController.letter,
            gridRows.length,
            _searchFilter.value,
          );
          if (gen != _tvCascadeGeneration) {
            _tvCascadeGeneration = gen;
            _tvGridCascade.restart(
              gridRows.length,
              columnCount: _tvBrowseColumnCount(context),
            );
          }
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.chromeH,
                0,
                AppSpacing.chromeH,
                8,
              ),
              child: Align(
                alignment: Alignment.centerLeft,
                child: _buildCategoryRefreshButton('tv'),
              ),
            ),
            if (_tvBrowseController.usingFallback &&
                _tvBrowseController.error != null)
              BrowseFallbackBanner(error: _tvBrowseController.error!),
            AlphabetIndexBar(
              selectedLetter: _tvBrowseController.letter,
              accentColor: accent,
              onSelected: _tvBrowseController.setLetter,
            ),
            Expanded(
              child: !_tvBrowseController.fetchedOnce &&
                      _tvBrowseController.loading &&
                      gridRows.isEmpty
                  ? const Center(child: CircularProgressIndicator())
                  : _tvBrowseController.error != null && gridRows.isEmpty
                      ? BrowseErrorPanel(
                          error: _tvBrowseController.error!,
                          onRetry: () => _tvBrowseController.load(
                            resetOffset: true,
                          ),
                        )
                      : gridRows.isEmpty
                          ? BrowseLetterEmptyHint(
                              letter: _tvBrowseController.letter,
                              category: 'tv',
                            )
                          : ListenableBuilder(
                              listenable: _tvGridCascade,
                              builder: (context, _) => _trackGrid(
                                gridRows,
                                category: 'tv',
                                emptyForCategory: 'tv',
                                sectionAccent: accent,
                                pendingRelPaths: _pendingMetaNormPaths,
                                gridController: _tvGridController,
                                cascadeVisibleCount: metadataApplyBusy
                                    ? null
                                    : _tvGridCascade.visibleCount,
                                onItemSecondaryTap: _onTvHubSecondaryTap,
                                onItemPlayTap: (ctx, item) => unawaited(
                                  _quickPlayTvShowFromGrid(ctx, item),
                                ),
                                onItemTap: (ctx, item) =>
                                    unawaited(_openTvShowHub(ctx, item)),
                              ),
                            ),
            ),
            BrowsePagerFooter(
              offset: _tvBrowseController.offset,
              pageCount: gridRows.length,
              total: _tvBrowseController.total,
              hasMore: _tvBrowseController.hasMore,
              loading: _tvBrowseController.loading &&
                  !_tvBrowseController.fetchedOnce,
              pageStep: _tvBrowseController.limit,
              accentColor: accent,
              onPrev: _tvBrowseController.pagePrev,
              onNext: _tvBrowseController.pageNext,
            ),
          ],
        );
      },
    );
  }

  /// IMVDb-backed rows
  Widget _musicVideosGrid() {
    final rows = _filteredForTab('music_video');
    if (rows.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.chromeH,
              AppSpacing.pageV,
              AppSpacing.chromeH,
              8,
            ),
            child: Align(
              alignment: Alignment.centerLeft,
              child: _buildCategoryRefreshButton('music_video'),
            ),
          ),
          Expanded(child: _emptyCategoryMessage('music_video')),
        ],
      );
    }
    final gridPad = 14.0 * kLibraryPosterGridCaptionScale;
    final gutter = 12.0 * kLibraryPosterGridCaptionScale;
    final titleSize = (14.0 * kLibraryPosterGridCaptionScale - 5.0)
        .clamp(9.0, double.infinity);
    final subtitleSize = (12.0 * kLibraryPosterGridCaptionScale - 5.0)
        .clamp(8.0, double.infinity);
    final maxTileCross = 300 * kLibraryPosterGridCaptionScale;
    // Fixed row height: 16:9 still + caption block. `childAspectRatio` underestimated
    // theme line metrics for 2+2 lines and caused small bottom overflows.
    final captionBlockH =
        8.0 + titleSize * 2.5 + 2.0 + subtitleSize * 2.5 + 12.0;
    final mainAxisExtent = maxTileCross * 9 / 16 + captionBlockH;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.chromeH,
            0,
            AppSpacing.chromeH,
            8,
          ),
          child: Align(
            alignment: Alignment.centerLeft,
            child: _buildCategoryRefreshButton('music_video'),
          ),
        ),
        Expanded(
          child: LayoutBuilder(
      builder: (context, constraints) {
        final cols = browseGridColumnCount(
          maxWidth: constraints.maxWidth,
          maxCrossAxisExtent: maxTileCross,
          crossAxisSpacing: gutter,
          horizontalPadding: AppSpacing.chromeH,
        );
        _videosGridController.updateLayout(
          itemCount: rows.length,
          columnCount: cols,
        );
        return GridView.builder(
      cacheExtent: mainAxisExtent * 3,
      padding: EdgeInsets.fromLTRB(
        AppSpacing.chromeH,
        gridPad,
        AppSpacing.chromeH,
        gridPad + 8,
      ),
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: maxTileCross,
        mainAxisExtent: mainAxisExtent,
        crossAxisSpacing: gutter,
        mainAxisSpacing: gutter,
      ),
      itemCount: rows.length,
      itemBuilder: (context, i) {
        final item = rows[i];
        final title = '${item['title'] ?? item['fileName'] ?? '?'}';
        final artist = '${item['artist'] ?? ''}'.trim();
        final album = '${item['album'] ?? ''}'.trim();
        String? sub;
        if (artist.isNotEmpty && album.isNotEmpty) {
          sub = '$artist · $album';
        } else if (artist.isNotEmpty) {
          sub = artist;
        } else if (album.isNotEmpty) {
          sub = album;
        }
        final p = normalizeCatalogRelPath('${item['path'] ?? ''}');
        final showPending = _pendingMetaNormPaths.isNotEmpty &&
            p.isNotEmpty &&
            _pendingMetaNormPaths.contains(p);
        final showEnrichBusy = _catalogEnrichTargetsItem(item);
        Widget tile = InkWell(
          onTap: () {
            _deferPushCatalogDetail(context, item);
          },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Positioned.fill(
                        child: resolveCatalogPosterUri(widget.client, item) !=
                                null
                            ? CatalogPosterImage(
                                key: ValueKey<String>(
                                  catalogPosterStableWidgetKey(item),
                                ),
                                client: widget.client,
                                item: item,
                                fit: BoxFit.cover,
                                placeholder: _placeholder('music_video'),
                                errorPlaceholder: _placeholder('music_video'),
                              )
                            : _placeholder('music_video'),
                      ),
                      if (showPending || showEnrichBusy)
                        Positioned.fill(child: _catalogEnrichBusyOverlay()),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: titleSize,
                        height: 1.2,
                        fontWeight: FontWeight.w600,
                      ),
                      strutStyle: StrutStyle(
                        fontSize: titleSize,
                        height: 1.2,
                        forceStrutHeight: true,
                      ),
                    ),
                    if (sub != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        sub,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: subtitleSize,
                          height: 1.2,
                          color: Theme.of(context)
                              .colorScheme
                              .onSurfaceVariant,
                        ),
                        strutStyle: StrutStyle(
                          fontSize: subtitleSize,
                          height: 1.2,
                          forceStrutHeight: true,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
        tile = GestureDetector(
          onSecondaryTapUp: (details) =>
              _onMusicVideoSecondaryTap(context, details, item),
          behavior: HitTestBehavior.deferToChild,
          child: tile,
        );
        return BrowseGridCell(
          controller: _videosGridController,
          index: i,
          autofocus: i == 0,
          onActivate: () => _deferPushCatalogDetail(context, item),
          child: RepaintBoundary(
            child: Card(
              clipBehavior: Clip.antiAlias,
              child: tile,
            ),
          ),
        );
      },
    );
      },
    ),
        ),
      ],
    );
  }

  /// Shallow row copies for reverting an optimistic catalog patch.
  List<Map<String, dynamic>> _snapshotCatalogItems(
    List<Map<String, dynamic>> src,
  ) {
    return src.map((e) => Map<String, dynamic>.from(e)).toList();
  }

  /// Move matching rows to the Music videos tab in-memory before the server responds.
  void _applyOptimisticMusicVideoPin({
    required int root,
    required List<String> paths,
  }) {
    final want = paths
        .map((p) => normalizeCatalogRelPath(p.trim()))
        .where((s) => s.isNotEmpty)
        .toSet();
    if (want.isEmpty) return;

    final next = <Map<String, dynamic>>[];
    for (final raw in _items) {
      final row = Map<String, dynamic>.from(raw);
      final p = normalizeCatalogRelPath('${row['path'] ?? ''}');
      if (want.contains(p) && _coerceRootId(row['root']) == root) {
        row['category'] = 'music_video';
        row['kind'] = 'music_video';
        row['pinnedMusicVideo'] = true;
      }
      next.add(row);
    }
    _items = next;
  }

  Future<void> _pinPathsAsMusicVideo(
    BuildContext context, {
    required int root,
    required List<String> paths,
  }) async {
    if (paths.isEmpty) return;
    final prev = _snapshotCatalogItems(_items);
    if (!mounted) return;
    setState(() {
      _applyOptimisticMusicVideoPin(root: root, paths: paths);
      _libraryStatusNote = null;
    });
    _schedulePosterPrefetch();

    try {
      final raw = await widget.client.pinMusicVideoPaths(
        root: root,
        paths: paths,
      );
      await _catalogStore.writeSnapshot(raw);
      final detailCache = DetailBundleCache(widget.client.base);
      for (final p in paths) {
        await detailCache.delete(root: root, path: p);
      }
      if (!mounted) return;
      setState(() {
        _applyCatalogPayload(raw);
        _libraryStatusNote = null;
      });
      _schedulePosterPrefetch();
      unawaited(_loadPlaybackProgress());
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _items = prev;
      });
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            rematchUserFacingApiError(widget.client.base, e),
          ),
        ),
      );
    }
  }

  Future<void> _onMusicVideoSecondaryTap(
    BuildContext context,
    TapUpDetails details,
    Map<String, dynamic> item,
  ) async {
    final p = '${item['path'] ?? ''}'.trim();
    if (p.isEmpty) return;
    final root = _coerceRootId(item['root']);
    final anchor = _secondaryTapMenuAnchor(context, details);
    if (anchor == null) return;
    final choice = await showMenu<String>(
      context: context,
      position: anchor,
      items: [
        const PopupMenuItem<String>(value: 'fix', child: Text('Fix metadata')),
        const PopupMenuItem<String>(
          value: 'pin_mv',
          child: Text('Keep in Music Videos'),
        ),
        const PopupMenuItem<String>(
          value: 'rename',
          child: Text('Rename file…'),
        ),
        PopupMenuItem<String>(
          value: 'delete',
          child: Text(
            _isCatalogItemErrored(item)
                ? 'Remove from library…'
                : 'Delete file…',
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
      ],
    );
    if (!context.mounted) return;
    if (choice == 'fix') {
      unawaited(
        openMetadataRematchFlow(
          context,
          client: widget.client,
          root: root,
          paths: [p],
          candidatePath: p,
          metadataSilo: 'music_video',
          serverBackgroundAlreadyPaused: _serverBackgroundPaused,
          onCatalogUpdated: (raw) async {
            await _commitMetadataApplyCatalog(
              raw,
              detailPaths: [(root: root, path: p)],
            );
          },
          onPathsMetadataBusy: _onPathsMetadataBusy,
          libraryRoots: _libraryRoots,
        ),
      );
    } else if (choice == 'pin_mv') {
      unawaited(_pinPathsAsMusicVideo(context, root: root, paths: [p]));
    } else if (choice == 'rename') {
      final fn = item['fileName'];
      final baseName = fn is String && fn.trim().isNotEmpty
          ? fn.trim()
          : normalizeCatalogRelPath(p).split('/').last;
      unawaited(
        openRenameFileDialog(
          context,
          client: widget.client,
          root: root,
          catalogPath: p,
          currentFileName: baseName,
          onRenamed: (raw, _) async {
            await _catalogStore.writeSnapshot(raw);
            if (!mounted) return;
            setState(() {
              _applyCatalogPayload(raw);
              _libraryStatusNote = null;
            });
            _schedulePosterPrefetch();
            unawaited(_loadPlaybackProgress());
          },
          refreshLibraryListing: _refreshLibraryListingAfterRenameFromServer,
        ),
      );
    } else if (choice == 'delete') {
      unawaited(_confirmDeleteCatalogItem(context, item));
    }
  }

  Future<void> _loadGames({bool showSpinner = true}) async {
    if (_gamesLoading) return;
    if (showSpinner) {
      setState(() {
        _gamesLoading = true;
        _gamesError = null;
        _gamesStatusNote = null;
      });
    }
    try {
      final list = await _gamesLibrary.refreshFromServer();
      if (!mounted) return;
      setState(() {
        _games = list;
        _gamesLoading = false;
        _gamesError = _gamesLibrary.lastError;
        _gamesStatusNote = _gamesLibrary.statusNote;
      });
      if (_tabs.index == 5) _schedulePosterPrefetch();
      unawaited(_pollGamesBackgroundEnrich());
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _gamesLoading = false;
        _gamesError = e;
        _gamesStatusNote = null;
      });
    }
  }

  List<GameLibraryItem> _filteredGames() {
    final q = _gamesSearch.trim().toLowerCase();
    if (q.isEmpty) return _games;
    return _games
        .where(
          (g) =>
              g.title.toLowerCase().contains(q) ||
              g.name.toLowerCase().contains(q) ||
              g.steamAppId.contains(q),
        )
        .toList();
  }

  Future<void> _rescanSteamGames() async {
    final ctrl = _refreshCoordinator.forKind('games');
    if (ctrl.kickoffInFlight) return;
    ctrl.start(message: 'Scanning Steam library…');
    setState(ctrl.finishKickoff);
    try {
      final result = await _gamesLibrary.rescanAndSync();
      if (!mounted) return;
      setState(() {
        _games = result.games;
        _gamesError = _gamesLibrary.lastError;
        _gamesStatusNote = _gamesLibrary.statusNote;
      });
      final s = result.summary;
      final offline = _gamesStatusNote != null;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            offline
                ? 'Steam scan: ${s.manifestsParsed} games (local only — server needs rebuild)'
                : 'Steam scan: ${s.manifestsParsed} games synced '
                    '(${s.errors.length} warnings)',
          ),
          duration: Duration(seconds: offline ? 8 : 4),
        ),
      );
      unawaited(_pollGamesBackgroundEnrich());
    } catch (e) {
      if (!mounted) return;
      setState(() => _gamesError = e);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Steam scan failed: $e')),
      );
    } finally {
      if (mounted) setState(ctrl.clear);
    }
  }

  Future<void> _refreshGamesMetadata() async {
    final ctrl = _refreshCoordinator.forKind('games');
    if (ctrl.kickoffInFlight || ctrl.isActive) return;
    ctrl.start(message: 'Refreshing games metadata…');
    if (mounted) {
      setState(() {
        _gamesRefreshBusy = true;
        _gamesRefreshProgress = null;
        _gamesRefreshLabel = ctrl.operationMessage;
      });
    }
    try {
      await widget.client.gamesRefreshMetadataAsync();
      if (!mounted || !ctrl.isActive) return;
      ctrl.finishKickoff();
      ctrl.sawServerJob = true;
      while (mounted && ctrl.isActive) {
        final st = await widget.client.gamesStatus();
        final refresh = st['refresh'];
        if (refresh is Map) {
          final busy = refresh['busy'] == true;
          final done = (refresh['done'] as num?)?.toInt();
          final total = (refresh['total'] as num?)?.toInt();
          String? label = 'Refreshing games metadata…';
          double? progress;
          if (done != null && total != null && total > 0) {
            label = 'Refreshing games metadata ($done / $total)…';
            progress = done / total;
            ctrl.operationMessage = label;
          }
          if (mounted) {
            setState(() {
              _gamesRefreshBusy = busy;
              _gamesRefreshProgress = progress;
              _gamesRefreshLabel = label;
            });
          }
          if (!busy) break;
        } else {
          break;
        }
        await Future<void>.delayed(const Duration(seconds: 2));
      }
      await _loadGames(showSpinner: false);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Games metadata refresh failed: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          ctrl.clear();
          _gamesRefreshBusy = false;
          _gamesRefreshProgress = null;
          _gamesRefreshLabel = null;
        });
      }
    }
  }

  Future<void> _pollGamesBackgroundEnrich() async {
    try {
      final st = await widget.client.gamesStatus();
      final bg = st['backgroundEnrich'];
      if (bg is! Map || bg['busy'] != true) return;
      if (mounted) {
        setState(() {
          _gamesRefreshBusy = true;
          _gamesRefreshProgress = null;
          _gamesRefreshLabel = 'Enriching games metadata…';
        });
      }
    } catch (_) {
      return;
    }
    const maxPolls = 90;
    for (var i = 0; i < maxPolls && mounted; i++) {
      try {
        final st = await widget.client.gamesStatus();
        final bg = st['backgroundEnrich'];
        if (bg is! Map || bg['busy'] != true) {
          if (mounted) {
            setState(() {
              _gamesRefreshBusy = false;
              _gamesRefreshProgress = null;
              _gamesRefreshLabel = null;
            });
          }
          await _loadGames(showSpinner: false);
          if (mounted) _schedulePosterPrefetch();
          return;
        }
      } catch (_) {
        if (mounted) {
          setState(() {
            _gamesRefreshBusy = false;
            _gamesRefreshProgress = null;
            _gamesRefreshLabel = null;
          });
        }
        return;
      }
      await Future<void>.delayed(const Duration(seconds: 2));
    }
  }

  void _replaceGameInList(GameLibraryItem updated) {
    setState(() {
      _games = [
        for (final g in _games)
          g.steamAppId == updated.steamAppId ? updated : g,
      ];
    });
    _schedulePosterPrefetch();
  }

  Future<void> _refreshOneGameMetadata(
    BuildContext context,
    GameLibraryItem game,
  ) async {
    try {
      final raw = await widget.client.gamesRefreshOne(game.steamAppId);
      final row = raw['game'];
      if (row is Map<String, dynamic> && mounted) {
        _replaceGameInList(GameLibraryItem.fromJson(row));
      } else {
        await _loadGames(showSpinner: false);
      }
      if (!context.mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('Metadata refreshed for ${game.title}.')),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('Refresh metadata failed: $e')),
      );
    }
  }

  Future<bool> _confirmResetGameMetadataCache(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reset metadata cache?'),
        content: const Text(
          'Clears cached IGDB metadata for this game. '
          'Use Fix metadata or Refresh metadata to match again.',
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
    return ok == true;
  }

  Future<void> _openGameFixMetadata(
    BuildContext context,
    GameLibraryItem game,
  ) async {
    await openGameMetadataFixFlow(
      context,
      client: widget.client,
      game: game,
      onGameUpdated: (updated) {
        if (!mounted) return;
        _replaceGameInList(updated);
      },
    );
  }

  Future<void> _flushGameMetadataCache(
    BuildContext context,
    GameLibraryItem game,
  ) async {
    if (!await _confirmResetGameMetadataCache(context)) return;
    if (!context.mounted) return;
    try {
      final raw = await widget.client.gamesFlushMetadataCache(game.steamAppId);
      final row = raw['game'];
      if (row is Map<String, dynamic> && mounted) {
        final updated = GameLibraryItem.fromJson(row);
        setState(() {
          _games = [
            for (final g in _games)
              g.steamAppId == updated.steamAppId ? updated : g,
          ];
        });
      } else {
        await _loadGames(showSpinner: false);
      }
      if (!context.mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('Metadata cache reset.')),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('Reset metadata cache failed: $e')),
      );
    }
  }

  Future<void> _onGameSecondaryTap(
    BuildContext context,
    TapUpDetails details,
    GameLibraryItem game,
  ) async {
    final anchor = _secondaryTapMenuAnchor(context, details);
    if (anchor == null) return;
    final choice = await showMenu<String>(
      context: context,
      position: anchor,
      items: [
        const PopupMenuItem<String>(
          value: 'fix',
          child: Text('Fix metadata'),
        ),
        const PopupMenuItem<String>(
          value: 'refresh_meta',
          child: Text('Refresh metadata'),
        ),
        const PopupMenuItem<String>(
          value: 'flush_cache',
          child: Text('Reset metadata cache'),
        ),
        const PopupMenuItem<String>(
          value: 'play',
          child: Text('Play in Steam'),
        ),
        PopupMenuItem<String>(
          value: 'favorite',
          child: Text(game.favorite ? 'Remove favorite' : 'Favorite'),
        ),
      ],
    );
    if (!context.mounted) return;
    if (choice == 'fix') {
      unawaited(_openGameFixMetadata(context, game));
    } else if (choice == 'refresh_meta') {
      unawaited(_refreshOneGameMetadata(context, game));
    } else if (choice == 'flush_cache') {
      unawaited(_flushGameMetadataCache(context, game));
    } else if (choice == 'play') {
      final ok = await GameLaunchService(widget.client).launch(game.steamAppId);
      if (!context.mounted) return;
      if (!ok) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not start Steam')),
        );
      } else {
        await _loadGames(showSpinner: false);
      }
    } else if (choice == 'favorite') {
      try {
        final j = await widget.client.gamesSetFavorite(
          game.steamAppId,
          favorite: !game.favorite,
        );
        if (!mounted) return;
        final updated = GameLibraryItem.fromJson(j);
        setState(() {
          _games = [
            for (final g in _games)
              g.steamAppId == updated.steamAppId ? updated : g,
          ];
        });
      } catch (e) {
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$e')),
        );
      }
    }
  }

  Widget _gamesBrowseToolbar(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.chromeH,
        8,
        AppSpacing.chromeH,
        6,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_gamesStatusNote != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Material(
                color: Theme.of(context).colorScheme.secondaryContainer,
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                  child: Text(
                    _gamesStatusNote!,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Theme.of(context).colorScheme.onSecondaryContainer,
                    ),
                  ),
                ),
              ),
            ),
          Row(
            children: [
              OutlinedButton(
                onPressed: _refreshCoordinator.forKind('games').buttonDisabled
                    ? null
                    : () => unawaited(_rescanSteamGames()),
                child: const Text('Rescan Steam'),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: _refreshCoordinator.forKind('games').buttonDisabled
                    ? null
                    : () => unawaited(_refreshGamesMetadata()),
                child: const Text('Refresh all metadata'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            decoration: const InputDecoration(
              hintText: 'Search games',
              prefixIcon: Icon(Icons.search),
              isDense: true,
              border: OutlineInputBorder(),
            ),
            onChanged: (v) => setState(() => _gamesSearch = v),
          ),
        ],
      ),
    );
  }

  Widget _gamesTabBody() {
    if (_gamesLoading && _games.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_gamesError != null && _games.isEmpty) {
      return BrowseErrorPanel(
        error: _gamesError!,
        onRetry: () => unawaited(_loadGames()),
      );
    }
    final rows = _filteredGames();
    final accent = LibrarySection.games.accent;
    return GameCatalogGrid(
      client: widget.client,
      games: rows,
      sectionAccent: accent,
      gridController: _gamesGridController,
      empty: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.pageH),
          child: Text(
            _games.isEmpty
                ? 'No Steam games synced yet. Tap Rescan Steam to scan your library.'
                : 'No matches for this filter.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
      onGameTap: (ctx, game) => openGameDetail(
        ctx,
        client: widget.client,
        game: game,
      ),
      onGameSecondaryTap: _onGameSecondaryTap,
    );
  }

  Future<void> _initPhotos() async {
    await _ensurePhotosTabReady();
  }

  /// Load Immich settings from secure storage / env and fetch photos when empty.
  Future<void> _ensurePhotosTabReady() async {
    await widget.photos.refreshConfiguration();
    if (!mounted) return;
    final configured = widget.photos.isConfigured;
    if (configured != _photosConfigured) {
      setState(() => _photosConfigured = configured);
    }
    if (!configured || _photosLoading) return;
    final needsTimeline = _photosBrowseMode == _PhotosBrowseMode.timeline &&
        widget.photos.timeline.isEmpty;
    final needsAlbums = _photosBrowseMode == _PhotosBrowseMode.albums &&
        widget.photos.albums.isEmpty;
    if (needsTimeline) {
      await _loadPhotosTimeline(reset: true);
    } else if (needsAlbums) {
      await _loadPhotosAlbums();
    }
  }

  Future<void> _onPhotosSettingsSaved() async {
    await widget.photos.refreshConfiguration();
    if (!mounted) return;
    setState(() => _photosConfigured = widget.photos.isConfigured);
    await _refreshPhotos();
  }

  void _openPhotosSettings() {
    unawaited(
      showPhotosSettingsSheet(
        context,
        photos: widget.photos,
        onSaved: () => unawaited(_onPhotosSettingsSaved()),
      ),
    );
  }

  Future<void> _refreshPhotos() async {
    await widget.photos.refreshConfiguration();
    if (!mounted) return;
    setState(() => _photosConfigured = widget.photos.isConfigured);
    if (!_photosConfigured) return;
    if (_photosBrowseMode == _PhotosBrowseMode.timeline) {
      await _loadPhotosTimeline(reset: true);
    } else {
      await _loadPhotosAlbums();
    }
  }

  Future<void> _loadPhotosTimeline({bool reset = false}) async {
    if (_photosLoading) return;
    setState(() {
      _photosLoading = true;
      _photosError = null;
      _photosStatusNote = widget.photos.statusNote;
    });
    try {
      await widget.photos.loadTimeline(reset: reset);
      if (!mounted) return;
      setState(() {
        _photosLoading = false;
        _photosError = widget.photos.lastError;
        _photosStatusNote = widget.photos.statusNote;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _photosLoading = false;
        _photosError = e;
        _photosStatusNote = widget.photos.statusNote;
      });
    }
  }

  Future<void> _loadMorePhotosTimeline() async {
    if (_photosLoading || widget.photos.timelineNextPage == null) return;
    setState(() {
      _photosLoading = true;
      _photosError = null;
    });
    try {
      await widget.photos.loadMoreTimeline();
      if (!mounted) return;
      setState(() {
        _photosLoading = false;
        _photosError = widget.photos.lastError;
        _photosStatusNote = widget.photos.statusNote;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _photosLoading = false;
        _photosError = e;
        _photosStatusNote = widget.photos.statusNote;
      });
    }
  }

  Future<void> _loadPhotosAlbums() async {
    if (_photosLoading) return;
    setState(() {
      _photosLoading = true;
      _photosError = null;
      _photosStatusNote = widget.photos.statusNote;
    });
    try {
      await widget.photos.loadAlbums();
      if (!mounted) return;
      setState(() {
        _photosLoading = false;
        _photosError = widget.photos.lastError;
        _photosStatusNote = widget.photos.statusNote;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _photosLoading = false;
        _photosError = e;
        _photosStatusNote = widget.photos.statusNote;
      });
    }
  }

  Widget _photosBrowseToolbar(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.chromeH,
        8,
        AppSpacing.chromeH,
        6,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_photosStatusNote != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Material(
                color: Theme.of(context).colorScheme.secondaryContainer,
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      Expanded(child: Text(_photosStatusNote!)),
                      TextButton(
                        onPressed: _openPhotosSettings,
                        child: const Text('Settings'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          Row(
            children: [
              IconButton(
                tooltip: 'Refresh Photos',
                onPressed: _photosLoading
                    ? null
                    : () => unawaited(_refreshPhotos()),
                icon: const Icon(Icons.refresh),
              ),
              IconButton(
                tooltip: 'Photos settings',
                onPressed: _openPhotosSettings,
                icon: const Icon(Icons.settings),
              ),
              const SizedBox(width: 8),
              if (_photosConfigured)
                SegmentedButton<_PhotosBrowseMode>(
                  segments: const [
                    ButtonSegment(
                      value: _PhotosBrowseMode.timeline,
                      label: Text('Timeline'),
                    ),
                    ButtonSegment(
                      value: _PhotosBrowseMode.albums,
                      label: Text('Albums'),
                    ),
                  ],
                  selected: {_photosBrowseMode},
                  onSelectionChanged: (s) {
                    setState(() => _photosBrowseMode = s.first);
                    if (s.first == _PhotosBrowseMode.timeline) {
                      unawaited(_loadPhotosTimeline(reset: true));
                    } else {
                      unawaited(_loadPhotosAlbums());
                    }
                  },
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _photosTabBody() {
    if (!_photosConfigured) {
      return PhotosSetupPanel(onOpenSettings: _openPhotosSettings);
    }
    if (_photosLoading &&
        widget.photos.timeline.isEmpty &&
        widget.photos.albums.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    final err = _photosError;
    if (err != null &&
        widget.photos.timeline.isEmpty &&
        widget.photos.albums.isEmpty) {
      return BrowseErrorPanel(
        error: err,
        onRetry: () => unawaited(_refreshPhotos()),
      );
    }
    if (_photosBrowseMode == _PhotosBrowseMode.albums) {
      return PhotosAlbumList(
        client: widget.immich,
        albums: widget.photos.albums,
        onAlbumTap: (album) {
          deferLibraryAction(
            () => openPhotosAlbumScreen(
              context,
              client: widget.immich,
              photos: widget.photos,
              album: album,
            ),
          );
        },
      );
    }
    final assets = widget.photos.timeline;
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n.metrics.pixels >= n.metrics.maxScrollExtent - 600) {
          unawaited(_loadMorePhotosTimeline());
        }
        return false;
      },
      child: PhotoTimelineGrid(
        client: widget.immich,
        assets: assets,
        sectionAccent: LibrarySection.photos.accent,
        gridController: _photosGridController,
        empty: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.pageH),
            child: Text(
              assets.isEmpty && !_photosLoading
                  ? (widget.photos.sharedPartnerUserIds.isEmpty
                      ? 'No partner libraries shared with you yet.'
                      : 'No shared photos found yet.')
                  : 'No matches for this filter.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
        onAssetTap: (ctx, asset, index) {
          deferLibraryAction(
            () => openPhotoAssetViewer(
              ctx,
              client: widget.immich,
              photos: widget.photos,
              assets: assets,
              initialIndex: index,
            ),
          );
        },
      ),
    );
  }

  Widget _emptyCategoryMessage(String category) {
    final hasAny = _byCategory(category).isNotEmpty;
    final emptyHint = category == 'music_video' && !hasAny
        ? 'Nothing here yet. Use Fix metadata on a likely music video file '
            '(filename hints such as “official video” / “music video”) while IMVDb is configured.'
        : 'Nothing in this category yet.';
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.pageH),
        child: Text(
          hasAny
              ? 'No matches for this filter.'
              : emptyHint,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }

  Widget _musicBrowseToolbar(BuildContext context) {
    final exts = _musicExtensionsPresent();
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.chromeH,
        8,
        AppSpacing.chromeH,
        6,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              _buildCategoryRefreshButton('music'),
              const SizedBox(width: 8),
              if (_tabs.index == 4)
                OutlinedButton(
                  onPressed: _refreshCoordinator.musicArtistProfiles
                          .buttonDisabled
                      ? null
                      : () => unawaited(_refreshMusicArtistProfiles()),
                  child: const Text('Refresh Artist Profiles'),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              SegmentedButton<_MusicBrowseMode>(
                segments: const [
                  ButtonSegment(
                    value: _MusicBrowseMode.artists,
                    label: Text('Artists'),
                  ),
                  ButtonSegment(
                    value: _MusicBrowseMode.albums,
                    label: Text('Albums'),
                  ),
                ],
                selected: {_musicBrowseMode},
                onSelectionChanged: (s) {
                  setState(() {
                    _musicBrowseMode = s.first;
                    _selectedMusicAlbum = null;
                    _musicGroupingCacheRevision = null;
                    _musicByArtistCache = null;
                    _musicByCompositeAlbumCache = null;
                  });
                  if (s.first == _MusicBrowseMode.albums &&
                      _thinCatalogClient) {
                    unawaited(_loadMusicAlbumIndexLazy());
                  }
                },
              ),
              const SizedBox(width: 12),
              SizedBox(
                width: 128,
                child: DropdownButtonFormField<String?>(
                  // ignore: deprecated_member_use
                  value: _musicExtFilter,
                  decoration: const InputDecoration(
                    labelText: 'Type',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    const DropdownMenuItem<String?>(
                      value: null,
                      child: Text('All'),
                    ),
                    ...exts.map(
                      (e) => DropdownMenuItem<String?>(
                        value: e,
                        child: Text(e),
                      ),
                    ),
                  ],
                  onChanged: (v) => setState(() {
                    _musicExtFilter = v;
                    _selectedMusicAlbum = null;
                    _musicGroupingCacheRevision = null;
                    _musicGroupingCacheExtFilter = null;
                    _musicByArtistCache = null;
                    _musicByCompositeAlbumCache = null;
                  }),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          MusicAlphabetIndexBar(
            selectedLetter: _musicLetterFilter,
            onSelected: (v) => setState(() => _musicLetterFilter = v),
          ),
        ],
      ),
    );
  }

  Widget _musicTabBody() {
    if (_thinCatalogClient &&
        _musicBrowseMode == _MusicBrowseMode.artists &&
        _musicCatalogLazyLoadInFlight &&
        _byCategory('music').isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_thinCatalogClient &&
        _musicBrowseMode == _MusicBrowseMode.albums &&
        _musicAlbumIndexLoadInFlight &&
        _musicAlbumStubItems.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    switch (_musicBrowseMode) {
      case _MusicBrowseMode.artists:
        return _musicArtistsGrid();
      case _MusicBrowseMode.albums:
        return _musicAlbumsGridOnly();
    }
  }

  /// Artist-first browse: square tiles, tap → artist page.
  Widget _musicArtistsGrid() {
    final items = _filteredMusicItems();
    if (items.isEmpty) return _emptyCategoryMessage('music');

    _ensureMusicGroupingCache(items);
    final byArtist = _musicByArtistCache!;
    var artists = byArtist.keys.toList()
      ..sort(compareLibrarySortTitleStrings);
    artists = artists
        .where((a) => musicLetterMatchesName(a, _musicLetterFilter))
        .toList();
    if (artists.isEmpty) return _emptyCategoryMessage('music');

    _registerMusicPortraitWarmupMbids(byArtist, artists);

    final gridPad = 14.0 * kLibraryPosterGridCaptionScale;
    final gutter = 12.0 * kLibraryPosterGridCaptionScale;
    final titleSize = (14.0 * kLibraryPosterGridCaptionScale - 5.0)
        .clamp(9.0, double.infinity);
    final subtitleSize = (12.0 * kLibraryPosterGridCaptionScale - 5.0)
        .clamp(8.0, double.infinity);
    final maxTileCross = 240 * kLibraryPosterGridCaptionScale;
    final captionBlockH =
        8.0 + titleSize * 2.2 + 2.0 + subtitleSize * 1.3 + 10.0;
    final mainAxisExtent = maxTileCross + captionBlockH;
    final musicRefreshActive = _musicCategoryRefreshActive();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final cols = browseGridColumnCount(
                maxWidth: constraints.maxWidth,
                maxCrossAxisExtent: maxTileCross,
                crossAxisSpacing: gutter,
                horizontalPadding: AppSpacing.chromeH,
              );
              _musicGridController.updateLayout(
                itemCount: artists.length,
                columnCount: cols,
              );
              return GridView.builder(
      cacheExtent: mainAxisExtent * 3,
      padding: EdgeInsets.fromLTRB(
        AppSpacing.chromeH,
        musicRefreshActive ? 0 : gridPad,
        AppSpacing.chromeH,
        gridPad + 8,
      ),
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: maxTileCross,
        mainAxisExtent: mainAxisExtent,
        crossAxisSpacing: gutter,
        mainAxisSpacing: gutter,
      ),
      itemCount: artists.length,
      itemBuilder: (context, i) {
        final artistName = artists[i];
        final tracks = List<Map<String, dynamic>>.from(byArtist[artistName]!);
        tracks.sort(_compareMusicTracksInAlbum);
        final hint = tracks.isNotEmpty
            ? (tracks.first['trackCountHint'] as num?)?.toInt()
            : null;
        final trackCount = hint ?? tracks.length;
        final subtitle = '$trackCount track${trackCount == 1 ? '' : 's'}';

        final tileState = _musicRefreshArtistTileState(i, artistName);
        final tileStackChild = _musicArtistTilePortrait(
          tracks: tracks,
          artistIndex: i,
        );
        final tileSubProgress = _musicRefreshActiveTileProgressOverlay(tileState);
        final cs = Theme.of(context).colorScheme;

        return BrowseGridCell(
          controller: _musicGridController,
          index: i,
          autofocus: i == 0,
          onActivate: () => _pushMusicArtistScreen(
            context,
            artistName: artistName,
            tracks: tracks,
          ),
          child: RepaintBoundary(
          child: GestureDetector(
          onSecondaryTapUp: (d) => unawaited(
            _onMusicArtistGridSecondaryTap(context, d, artistName, tracks),
          ),
          behavior: HitTestBehavior.deferToChild,
          child: InkWell(
            onTap: () => _pushMusicArtistScreen(
              context,
              artistName: artistName,
              tracks: tracks,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      border: tileState == 'active'
                          ? Border.all(color: cs.primary, width: 2.5)
                          : tileState == 'done'
                              ? Border.all(
                                  color: cs.tertiary.withValues(alpha: 0.85),
                                  width: 1.5,
                                )
                              : null,
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Positioned.fill(child: tileStackChild),
                          if (tileSubProgress != null) tileSubProgress,
                          if (tileState == 'active' && tileSubProgress == null)
                            Positioned.fill(child: _catalogEnrichBusyOverlay()),
                          if (tileState == 'syncing')
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom: 0,
                              child: DecoratedBox(
                                decoration: const BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.bottomCenter,
                                    end: Alignment.topCenter,
                                    colors: [
                                      Color(0xCC000000),
                                      Color(0x00000000),
                                    ],
                                  ),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    6,
                                    8,
                                    6,
                                    6,
                                  ),
                                  child: Text(
                                    'Syncing…',
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      fontSize: 9,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          if (tileState == 'done')
                            Positioned(
                              top: 6,
                              right: 6,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: cs.tertiary.withValues(alpha: 0.92),
                                  shape: BoxShape.circle,
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.all(3),
                                  child: Icon(
                                    Icons.check_rounded,
                                    size: 14,
                                    color: cs.onTertiary,
                                  ),
                                ),
                              ),
                            ),
                          if (_catalogEnrichTargetsAnyTrack(tracks))
                            Positioned.fill(child: _catalogEnrichBusyOverlay()),
                        ],
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        artistName,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: titleSize,
                          height: 1.2,
                          fontWeight: FontWeight.w600,
                        ),
                        strutStyle: StrutStyle(
                          fontSize: titleSize,
                          height: 1.2,
                          forceStrutHeight: true,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: subtitleSize,
                          height: 1.2,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                        strutStyle: StrutStyle(
                          fontSize: subtitleSize,
                          height: 1.2,
                          forceStrutHeight: true,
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
      },
    );
            },
          ),
        ),
      ],
    );
  }

  List<Widget> _musicArtistAlbumExpansionTiles(
    String topName,
    List<Map<String, dynamic>> topItems,
  ) {
    final byArtist = <String, List<Map<String, dynamic>>>{};
    for (final r in topItems) {
      byArtist.putIfAbsent(_musicArtistKey(r), () => []).add(r);
    }
    final artists = byArtist.keys.toList()
      ..sort(compareLibrarySortTitleStrings);

    return artists.map((artistName) {
      final aItems = byArtist[artistName]!;
      final byAlbum = <String, List<Map<String, dynamic>>>{};
      for (final r in aItems) {
        byAlbum.putIfAbsent(_musicAlbumKey(r), () => []).add(r);
      }
      final albums = byAlbum.keys.toList()
        ..sort(compareLibrarySortTitleStrings);
      return ExpansionTile(
        key: PageStorageKey<String>('m-art-$topName-$artistName'),
        title: Text(artistName),
        subtitle: Text('${aItems.length} track${aItems.length == 1 ? '' : 's'}'),
        children: [
          for (final alb in albums) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.pageH,
                AppSpacing.pageV,
                AppSpacing.pageH,
                8,
              ),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Builder(
                  builder: (ctx) {
                    final yearForAlbum = musicAlbumDisplayYear(byAlbum[alb]!);
                    final albTracks =
                        List<Map<String, dynamic>>.from(byAlbum[alb]!);
                    return GestureDetector(
                      onSecondaryTapUp: (d) => unawaited(
                        _onMusicAlbumCardSecondaryTap(ctx, d, alb, albTracks),
                      ),
                      behavior: HitTestBehavior.deferToChild,
                      child: MusicAlbumTitleBlock(
                        albumName: alb,
                        year: yearForAlbum,
                        titleStyle: TextStyle(
                          color: Theme.of(ctx).colorScheme.primary,
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                        yearStyle: TextStyle(
                          color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
            ...(() {
              final ts = List<Map<String, dynamic>>.from(byAlbum[alb]!);
              ts.sort(_compareMusicTracksInAlbum);
              return [
                musicTrackTableHeader(context),
                ...ts.asMap().entries.map(
                  (entry) {
                    final trackIndex = entry.key;
                    final track = entry.value;
                    final errored = _isMusicTrackErrored(track);
                    return MusicTrackTableRow(
                    track: track,
                    isErrored: errored,
                    onRemoveErrored: errored
                        ? () => unawaited(_removeMusicTrack(context, track))
                        : null,
                    onTap: () {
                      unawaited(
                        musicPlaybackController.playAlbum(
                          widget.client,
                          tracks: ts,
                          albumName: alb,
                          artistName: artistName,
                          startIndex: trackIndex,
                          rootId: _coerceRootId(track['root']),
                        ),
                      );
                    },
                    onSecondaryTapUp: (d) => unawaited(
                      _onMusicTrackRowSecondaryTap(context, d, track),
                    ),
                    trailing: IconButton(
                      tooltip: 'Details',
                      onPressed: () {
                        _deferPushCatalogDetail(context, track);
                      },
                      icon: const Icon(Icons.info_outline),
                    ),
                  );
                  },
                ),
              ];
            }()),
          ],
        ],
      );
    }).toList();
  }

  Widget _musicNestedGroup({required bool byGenreFirst}) {
    final items = _filteredMusicItems();
    if (items.isEmpty) return _emptyCategoryMessage('music');

    if (!byGenreFirst) {
      return ListView(
        padding: const EdgeInsets.symmetric(vertical: 12),
        children: _musicArtistAlbumExpansionTiles('Library', items),
      );
    }

    final topKeys = <String, List<Map<String, dynamic>>>{};
    for (final r in items) {
      topKeys.putIfAbsent(_musicGenreKey(r), () => []).add(r);
    }
    final sortedTop = topKeys.keys.toList()
      ..sort(compareLibrarySortTitleStrings);

    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 12),
      itemCount: sortedTop.length,
      itemBuilder: (context, ti) {
        final topName = sortedTop[ti];
        final topItems = topKeys[topName]!;
        return ExpansionTile(
          key: PageStorageKey<String>('m-genre-$topName'),
          title: Text(topName),
          subtitle: Text('${topItems.length} track${topItems.length == 1 ? '' : 's'}'),
          children: _musicArtistAlbumExpansionTiles(topName, topItems),
        );
      },
    );
  }

  // (legacy) `_musicAlbumFlatList` was replaced by `_musicAlbumsGridOnly` for a
  // square, TV-like layout. Kept deleted to avoid unused warnings.

  Widget _musicAlbumsGridOnly() {
    final items = _filteredMusicItems();
    if (items.isEmpty) return _emptyCategoryMessage('music');

    _ensureMusicGroupingCache(items);
    final byAlbum = _musicByCompositeAlbumCache!;
    var albumKeys = byAlbum.keys.toList()
      ..sort(compareLibrarySortTitleStrings);
    albumKeys = albumKeys
        .where(
          (k) => musicLetterMatchesName(
            musicCompositeAlbumDisplayTitle(k),
            _musicLetterFilter,
          ),
        )
        .toList();
    if (albumKeys.isEmpty) return _emptyCategoryMessage('music');

    final selected = _selectedMusicAlbum;
    final gridPad = 14.0 * kLibraryPosterGridCaptionScale;

    return ListView.builder(
        cacheExtent: 480,
        padding: EdgeInsets.fromLTRB(
          AppSpacing.chromeH,
          gridPad,
          AppSpacing.chromeH,
          gridPad + 8,
        ),
        itemCount: albumKeys.length,
        itemBuilder: (context, index) {
          final compositeKey = albumKeys[index];
          final alb = musicCompositeAlbumDisplayTitle(compositeKey);
          final tracks = List<Map<String, dynamic>>.from(byAlbum[compositeKey]!)
            ..sort(_compareMusicTracksInAlbum);
          return Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: RepaintBoundary(
              child: _MusicAlbumCard(
                key: ValueKey<String>('alb-card-$compositeKey'),
                client: widget.client,
                albumName: alb,
                tracks: tracks,
                onSecondaryTapUp: (d) => unawaited(
                  _onMusicAlbumCardSecondaryTap(context, d, alb, tracks),
                ),
                selected: selected == compositeKey,
                onToggle: () {
                  final wasSelected = _selectedMusicAlbum == compositeKey;
                  unawaited(() async {
                    if (!wasSelected &&
                        tracks.length == 1 &&
                        musicIsThinAlbumIndexStub(tracks.first)) {
                      final expanded =
                          await _expandMusicAlbumStubTracks(tracks);
                      if (mounted &&
                          expanded.isNotEmpty &&
                          expanded != tracks) {
                        setState(() {
                          final artist = musicCompositeAlbumArtist(compositeKey);
                          final album =
                              musicCompositeAlbumDisplayTitle(compositeKey);
                          _musicAlbumStubItems = [
                            for (final s in _musicAlbumStubItems)
                              if (!('${s['pathArtist'] ?? s['artist']}' ==
                                      artist &&
                                  '${s['pathAlbum'] ?? s['album']}' == album))
                                s,
                            ...expanded,
                          ];
                          _musicGroupingCacheRevision = null;
                          _musicByArtistCache = null;
                          _musicByCompositeAlbumCache = null;
                          _selectedMusicAlbum = compositeKey;
                        });
                      } else if (mounted) {
                        setState(() => _selectedMusicAlbum = compositeKey);
                      }
                    } else if (mounted) {
                      setState(() {
                        _selectedMusicAlbum =
                            wasSelected ? null : compositeKey;
                      });
                    }
                    if (!wasSelected) {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        final ctx =
                            _selectedMusicAlbumTracksKey.currentContext;
                        if (ctx == null) return;
                        Scrollable.ensureVisible(
                          ctx,
                          alignment: 0.08,
                          duration: const Duration(milliseconds: 220),
                          curve: Curves.easeOutCubic,
                        );
                      });
                    }
                  }());
                },
                onPlay: (startIndex) {
                  unawaited(() async {
                    final expanded =
                        await _expandMusicAlbumStubTracks(tracks);
                    if (!mounted || expanded.isEmpty) return;
                    final artistName =
                        '${expanded.first['artist'] ?? expanded.first['pathArtist'] ?? ''}'
                            .trim();
                    await musicPlaybackController.playAlbum(
                      widget.client,
                      tracks: expanded,
                      albumName: alb,
                      artistName: artistName.isNotEmpty
                          ? artistName
                          : 'Unknown artist',
                      startIndex: startIndex.clamp(0, expanded.length - 1),
                      rootId: _coerceRootId(expanded.first['root']),
                    );
                  }());
                },
                onDetails: (track) => _deferPushCatalogDetail(context, track),
                onTrackSecondaryTapUp: (ctx, d, track) =>
                    unawaited(_onMusicTrackRowSecondaryTap(ctx, d, track)),
                tracksKey: selected == compositeKey
                    ? _selectedMusicAlbumTracksKey
                    : null,
                isTrackErrored: _isMusicTrackErrored,
                onRemoveTrack: (ctx, track) =>
                    unawaited(_removeMusicTrack(ctx, track)),
              ),
            ),
          );
        },
    );
  }

  int _coerceRootId(dynamic root) {
    if (root is int) return root;
    if (root is num) return root.toInt();
    return int.tryParse('$root') ?? 0;
  }

  Future<void> _pushCatalogDetail(
    BuildContext navContext,
    Map<String, dynamic> item,
  ) async {
    final refresh = await Navigator.of(navContext).push<bool?>(
      homeCinemaCatalogDetailRoute<bool?>(
        client: widget.client,
        item: item,
        destinationBuilder: (ctx) => CatalogDetailScreen(
          client: widget.client,
          item: item,
        ),
      ),
    );
    if (!mounted || refresh != true) return;
    final snap = await _catalogStore.readSnapshot();
    if (snap != null && mounted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() {
          _applyCatalogPayload(snap);
          _libraryStatusNote = null;
        });
        _schedulePosterPrefetch();
        unawaited(_loadPlaybackProgress());
      });
    }
  }

  void _deferPushCatalogDetail(
    BuildContext navContext,
    Map<String, dynamic> item,
  ) {
    deferLibraryAction(() {
      if (!mounted) return;
      unawaited(_pushCatalogDetail(navContext, item));
    });
  }

  Future<void> _confirmDeleteCatalogItem(
    BuildContext dialogContext,
    Map<String, dynamic> row,
  ) async {
    await confirmAndRemoveCatalogItem(
      context: dialogContext,
      client: widget.client,
      row: row,
      isErrored: _isCatalogItemErrored(row),
      catalogStore: _catalogStore,
      libraryRoots: _libraryRoots,
      onCatalogApplied: (raw) {
        if (!mounted) return;
        setState(() {
          _applyCatalogPayload(raw);
          _libraryStatusNote = null;
        });
        _schedulePosterPrefetch();
        unawaited(_loadPlaybackProgress());
      },
    );
  }

  RelativeRect? _secondaryTapMenuAnchor(
    BuildContext context,
    TapUpDetails details,
  ) {
    final overlayRo = Overlay.of(context).context.findRenderObject();
    if (overlayRo is! RenderBox) return null;
    final overlaySize = overlayRo.size;
    return RelativeRect.fromRect(
      Rect.fromPoints(
        details.globalPosition,
        details.globalPosition,
      ),
      Offset.zero & overlaySize,
    );
  }

  _RematchTarget? _tvHubRematchTarget(Map<String, dynamic> item) {
    final rawPaths = item['_tvHubPaths'];
    if (rawPaths is! List || rawPaths.isEmpty) return null;
    final paths =
        rawPaths.whereType<String>().where((p) => p.isNotEmpty).toList();
    if (paths.isEmpty) return null;
    final root = item['_tvHubRoot'];
    final r = root is int ? root : (root is num ? root.toInt() : 0);
    return _RematchTarget(root: r, paths: paths, candidatePath: paths.first);
  }

  Future<bool> _confirmResetMetadataCache(BuildContext context) async {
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
    return ok == true;
  }

  Future<void> _flushMetadataCache({
    required BuildContext context,
    required int root,
    required List<String> paths,
  }) async {
    if (!await _confirmResetMetadataCache(context)) return;
    if (!context.mounted) return;
    final pending = paths
        .map(normalizeCatalogRelPath)
        .where((s) => s.isNotEmpty)
        .toSet();
    if (pending.isNotEmpty && mounted) {
      setState(() => _pendingMetaNormPaths.addAll(pending));
    }
    try {
      var flushPaths = paths;
      try {
        final pre = await preflightTvPathFromDisk(
          widget.client,
          root: root,
          paths: paths,
          refreshMetadataAfterRename: false,
        );
        if (pre.catalogPayload != null) {
          await _commitMetadataApplyCatalog(
            pre.catalogPayload!,
            detailPaths: [
              for (final t in pre.resolvedPaths) (root: t.root, path: t.path),
            ],
          );
        }
        if (pre.resolvedPaths.isNotEmpty) {
          flushPaths = [for (final t in pre.resolvedPaths) t.path];
        }
      } catch (_) {
        /* offline */
      }
      final raw = await enqueueUserMetadataWork(
        widget.client,
        () => widget.client.libraryMetadataFlushCache(
          root: root,
          paths: flushPaths,
        ),
        serverAlreadyPaused: _serverBackgroundPaused,
        onPauseStateChanged: (paused) {
          if (mounted) _deferSetState(() => _libraryStatus.setBackgroundPaused(paused));
        },
      );
      await _commitMetadataApplyCatalog(
        raw,
        detailPaths: [
          for (final p in flushPaths) (root: root, path: p),
        ],
      );
      if (!context.mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('Metadata cache reset.')),
      );
    } catch (e, st) {
      debugPrint('libraryMetadataFlushCache: $e\n$st');
      if (!context.mounted) return;
      var msg = '$e';
      if (e is HomeCinemaHttpException) {
        if (e.statusCode == 404) {
          msg =
              'Reset metadata cache is not available on this server — deploy the latest home_cinema_server to the NAS.';
        } else {
          try {
            final j = jsonDecode(e.body);
            if (j is Map && j['message'] is String) {
              msg = j['message'] as String;
            }
          } catch (_) {
            /* use default */
          }
        }
      }
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('Reset metadata cache failed: $msg')),
      );
    } finally {
      if (pending.isNotEmpty && mounted) {
        setState(() => _pendingMetaNormPaths.removeAll(pending));
      }
    }
  }

  Future<void> _autoResolveMovieMetadata({
    required BuildContext context,
    required int root,
    required List<String> paths,
  }) async {
    if (!context.mounted) return;
    final pending = paths
        .map(normalizeCatalogRelPath)
        .where((s) => s.isNotEmpty)
        .toSet();
    if (pending.isNotEmpty && mounted) {
      setState(() => _pendingMetaNormPaths.addAll(pending));
    }
    try {
      var resolvePaths = paths;
      try {
        final pre = await preflightTvPathFromDisk(
          widget.client,
          root: root,
          paths: paths,
          refreshMetadataAfterRename: false,
        );
        if (pre.catalogPayload != null) {
          await _commitMetadataApplyCatalog(
            pre.catalogPayload!,
            detailPaths: [
              for (final t in pre.resolvedPaths) (root: t.root, path: t.path),
            ],
          );
        }
        if (pre.resolvedPaths.isNotEmpty) {
          resolvePaths = [for (final t in pre.resolvedPaths) t.path];
        }
      } catch (_) {
        /* offline */
      }
      final raw = await enqueueUserMetadataWork(
        widget.client,
        () => widget.client.libraryMetadataAutoResolve(
          root: root,
          paths: resolvePaths,
          metadataSilo: 'movie',
        ),
        serverAlreadyPaused: _serverBackgroundPaused,
        onPauseStateChanged: (paused) {
          if (mounted) _deferSetState(() => _libraryStatus.setBackgroundPaused(paused));
        },
      );
      await _commitMetadataApplyCatalog(
        raw,
        detailPaths: [
          for (final p in resolvePaths) (root: root, path: p),
        ],
      );
      if (!context.mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('Metadata re-fetched from filename.')),
      );
    } catch (e, st) {
      debugPrint('libraryMetadataAutoResolve (movie): $e\n$st');
      if (!context.mounted) return;
      var msg = '$e';
      if (e is HomeCinemaHttpException) {
        if (e.statusCode == 404) {
          msg =
              'Re-fetch from filename is not available on this server — deploy the latest home_cinema_server to the NAS.';
        } else {
          try {
            final j = jsonDecode(e.body);
            if (j is Map && j['message'] is String) {
              msg = j['message'] as String;
            }
          } catch (_) {
            /* use default */
          }
        }
      }
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('Re-fetch from filename failed: $msg')),
      );
    } finally {
      if (pending.isNotEmpty && mounted) {
        setState(() => _pendingMetaNormPaths.removeAll(pending));
      }
    }
  }

  Future<void> _syncFilenameFromDisk(
    BuildContext context, {
    required int root,
    required List<String> paths,
  }) async {
    final norms = paths
        .map(normalizeCatalogRelPath)
        .where((s) => s.isNotEmpty)
        .toList();
    if (norms.isEmpty) return;
    if (mounted) {
      setState(() => _pendingMetaNormPaths.addAll(norms));
    }
    try {
      final raw = await enqueueUserMetadataWork(
        widget.client,
        () => widget.client.libraryCatalogSyncPathFromDisk(
          root: root,
          paths: norms,
        ),
        serverAlreadyPaused: _serverBackgroundPaused,
        onPauseStateChanged: (paused) {
          if (mounted) _deferSetState(() => _libraryStatus.setBackgroundPaused(paused));
        },
      );
      final results = raw['results'];
      final erroredStore = catalogErroredItemsStoreFor(widget.client.base);
      if (results is List) {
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
      await clearErroredStateForPaths(
        widget.client,
        resolvedPathsFromSyncResult(root, norms, raw),
      );
      await _commitMetadataApplyCatalog(
        raw,
        detailPaths: [for (final p in norms) (root: root, path: p)],
      );
      if (!context.mounted) return;
      await showDiskSyncResultSnackBar(
        context,
        root: root,
        raw: raw,
        client: widget.client,
        catalogStore: _catalogStore,
        libraryRoots: _libraryRoots,
        catalogRows: _items,
        onCatalogApplied: (payload) {
          if (!mounted) return;
          setState(() => _applyCatalogPayload(payload));
        },
      );
    } catch (e, st) {
      debugPrint('libraryCatalogSyncPathFromDisk: $e\n$st');
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Sync filename from disk failed: $e')),
      );
    } finally {
      if (mounted) {
        setState(() => _pendingMetaNormPaths.removeAll(norms));
      }
    }
  }

  Future<void> _loadMovieSplitPrefs() async {
    final s = await _movieSplitStore.readPaths();
    if (!mounted) return;
    setState(() => _movieVersionSplitNormPaths = s);
  }

  Future<void> _loadMovieBrowsePageSizePref() async {
    final size = await _movieBrowsePrefsStore.readPageSize();
    if (!mounted) return;
    _moviesBrowseController.pageSize = _clampMovieBrowsePageSize(
      size ?? MovieBrowsePageSize.defaultChoice,
    );
  }

  bool _moviesAllBrowseAllowed() =>
      _items.length <= _moviesAllBrowseMaxTitles;

  Iterable<MovieBrowsePageSize> get _movieBrowsePageSizeChoices =>
      _moviesAllBrowseAllowed()
          ? MovieBrowsePageSize.values
          : MovieBrowsePageSize.values.where((s) => !s.showsAll);

  MovieBrowsePageSize _clampMovieBrowsePageSize(MovieBrowsePageSize size) {
    if (size.showsAll && !_moviesAllBrowseAllowed()) {
      return MovieBrowsePageSize.defaultChoice;
    }
    return size;
  }

  /// After catalog size changes, drop saved "All" when it exceeds the gate.
  void _reconcileMovieBrowsePageSize() {
    final clamped =
        _clampMovieBrowsePageSize(_moviesBrowseController.pageSize);
    if (clamped == _moviesBrowseController.pageSize) return;
    _moviesBrowseController.pageSize = clamped;
    unawaited(_movieBrowsePrefsStore.writePageSize(clamped));
  }

  Future<void> _setMovieBrowsePageSize(MovieBrowsePageSize size) async {
    size = _clampMovieBrowsePageSize(size);
    if (_moviesBrowseController.pageSize == size) return;
    await _movieBrowsePrefsStore.writePageSize(size);
    if (_tabs.index == 1 && _movieBrowseMode == _MovieBrowseMode.flat) {
      await _moviesBrowseController.setPageSize(size);
    } else {
      _moviesBrowseController.pageSize = size;
    }
  }

  void _onPathsMetadataBusy(List<String> paths, bool busy) {
    final norms = paths
        .map(normalizeCatalogRelPath)
        .where((s) => s.isNotEmpty)
        .toSet();
    if (norms.isEmpty || !mounted) return;
    _deferSetState(() {
      if (busy) {
        _pendingMetaNormPaths.addAll(norms);
        _tvGridCascade.cancel();
        _moviesGridCascade.cancel();
      } else {
        _pendingMetaNormPaths.removeAll(norms);
      }
    });
  }

  /// Library paths grouped by catalog root (multi-root libraries).
  Map<int, List<String>> _musicPathsGroupedByRoot(
    Iterable<Map<String, dynamic>> tracks,
  ) {
    final byRoot = <int, List<String>>{};
    for (final t in tracks) {
      final p = '${t['path'] ?? ''}'.trim();
      if (p.isEmpty) continue;
      final r = _coerceRootId(t['root']);
      byRoot.putIfAbsent(r, () => []).add(p);
    }
    return byRoot;
  }

  Future<void> _openMusicFixMetadataForPath(
    BuildContext context, {
    required int root,
    required String path,
  }) async {
    await openMetadataRematchFlow(
      context,
      client: widget.client,
      root: root,
      paths: [path],
      candidatePath: path,
      metadataSilo: 'music',
      serverBackgroundAlreadyPaused: _serverBackgroundPaused,
      onCatalogUpdated: (raw) async {
        await _commitMetadataApplyCatalog(
          raw,
          detailPaths: [(root: root, path: path)],
        );
      },
      onPathsMetadataBusy: _onPathsMetadataBusy,
      libraryRoots: _libraryRoots,
    );
  }

  Future<void> _onMusicAlbumOrGroupSecondaryTap(
    BuildContext context,
    TapUpDetails details, {
    required String menuTitle,
    required List<Map<String, dynamic>> tracks,
  }) async {
    if (tracks.isEmpty) return;
    final anchor = _secondaryTapMenuAnchor(context, details);
    if (anchor == null) return;
    final choice = await showMenu<String>(
      context: context,
      position: anchor,
      items: const [
        PopupMenuItem<String>(value: 'fix', child: Text('Fix metadata…')),
        PopupMenuItem<String>(
          value: 'discover_folder',
          child: Text('Check folder for new files'),
        ),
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
        ..sort(_compareMusicTracksInAlbum);
      final paths = sorted
          .map((t) => '${t['path'] ?? ''}'.trim())
          .where((p) => p.isNotEmpty)
          .toList();
      if (paths.isEmpty) return;
      final root = _coerceRootId(sorted.first['root']);
      await openMetadataRematchFlow(
        context,
        client: widget.client,
        root: root,
        paths: paths,
        candidatePath: paths.first,
        metadataSilo: 'music',
        musicAlbumReleaseContext: true,
        serverBackgroundAlreadyPaused: _serverBackgroundPaused,
        onCatalogUpdated: (raw) async {
          await _commitMetadataApplyCatalog(
            raw,
            detailPaths: [
              for (final p in paths) (root: root, path: p),
            ],
          );
        },
        onPathsMetadataBusy: _onPathsMetadataBusy,
        libraryRoots: _libraryRoots,
      );
    } else if (choice == 'discover_folder') {
      await _checkArtistFolderForNewFiles(context, tracks);
    } else if (choice == 'local_pass1') {
      final paths = tracks
          .map((t) => '${t['path'] ?? ''}'.trim())
          .where((p) => p.isNotEmpty)
          .toList();
      if (paths.isEmpty) return;
      await _musicRescanLocalPaths(context, paths);
    }
  }

  Future<void> _onMusicArtistGridSecondaryTap(
    BuildContext context,
    TapUpDetails details,
    String artistName,
    List<Map<String, dynamic>> tracks,
  ) async {
    if (tracks.isEmpty) return;
    final anchor = _secondaryTapMenuAnchor(context, details);
    if (anchor == null) return;
    final byAlbum = <String, List<Map<String, dynamic>>>{};
    for (final r in tracks) {
      byAlbum.putIfAbsent(_musicAlbumKey(r), () => []).add(r);
    }
    final albumNames = byAlbum.keys.toList()
      ..sort(compareLibrarySortTitleStrings);
    final choice = await showMenu<String>(
      context: context,
      position: anchor,
      items: [
        const PopupMenuItem<String>(
          value: 'fix_artist',
          child: Text('Fix artist metadata'),
        ),
        const PopupMenuItem<String>(
          value: 'retrieve_profile',
          child: Text('Retrieve artist profile…'),
        ),
        const PopupMenuItem<String>(
          value: 'discover_folder',
          child: Text('Check folder for new files'),
        ),
        const PopupMenuItem<String>(
          value: 'local_pass1',
          child: Text(
            'Re-scan tags for existing tracks (Pass 1)',
          ),
        ),
        const PopupMenuDivider(),
        for (final a in albumNames)
          PopupMenuItem<String>(
            value: 'alb:${Uri.encodeComponent(a)}',
            child: Text('Fix album · $a'),
          ),
      ],
    );
    if (!context.mounted) return;
    if (choice == 'fix_artist') {
      final paths = tracks
          .map((t) => '${t['path'] ?? ''}'.trim())
          .where((p) => p.isNotEmpty)
          .toList();
      if (paths.isEmpty) return;
      await openMetadataRematchFlow(
        context,
        client: widget.client,
        root: _coerceRootId(tracks.first['root']),
        paths: paths,
        candidatePath: paths.first,
        metadataSilo: 'music_artist',
        serverBackgroundAlreadyPaused: _serverBackgroundPaused,
        libraryRoots: _libraryRoots,
      );
      return;
    }
    if (choice == 'retrieve_profile') {
      final paths = tracks
          .map((t) => '${t['path'] ?? ''}'.trim())
          .where((p) => p.isNotEmpty)
          .toList();
      if (paths.isEmpty) return;
      await openMusicArtistProfilePickFlow(
        context,
        client: widget.client,
        root: _coerceRootId(tracks.first['root']),
        paths: paths,
        candidatePath: paths.first,
        pathArtist: artistName,
        serverBackgroundAlreadyPaused: _serverBackgroundPaused,
        onCatalogUpdated: (raw) async {
          await _commitMetadataApplyCatalog(raw);
        },
        onPathsMetadataBusy: _onPathsMetadataBusy,
        libraryRoots: _libraryRoots,
      );
      return;
    }
    if (choice == 'discover_folder') {
      await _checkArtistFolderForNewFiles(context, tracks);
      return;
    }
    if (choice == 'local_pass1') {
      final paths = tracks
          .map((t) => '${t['path'] ?? ''}'.trim())
          .where((p) => p.isNotEmpty)
          .toList();
      if (paths.isEmpty) return;
      await _musicRescanLocalPaths(context, paths);
      return;
    }
    if (choice != null && choice.startsWith('alb:')) {
      final alb = Uri.decodeComponent(choice.substring(4));
      final subset = byAlbum[alb];
      if (subset == null || subset.isEmpty) return;
      await _onMusicAlbumOrGroupSecondaryTap(
        context,
        details,
        menuTitle: alb,
        tracks: subset,
      );
    }
  }

  Future<void> _onMusicAlbumCardSecondaryTap(
    BuildContext context,
    TapUpDetails details,
    String albumName,
    List<Map<String, dynamic>> tracks,
  ) async {
    await _onMusicAlbumOrGroupSecondaryTap(
      context,
      details,
      menuTitle: 'Pick track · $albumName',
      tracks: tracks,
    );
  }

  Future<void> _onMusicTrackRowSecondaryTap(
    BuildContext context,
    TapUpDetails details,
    Map<String, dynamic> track,
  ) async {
    await _onMusicGridSecondaryTap(context, details, track);
  }

  bool _movieRowHasSplitPath(List<Map<String, dynamic>> variants) {
    for (final v in variants) {
      final n = normalizeCatalogRelPath('${v['path'] ?? ''}');
      if (n.isNotEmpty && _movieVersionSplitNormPaths.contains(n)) return true;
    }
    return false;
  }

  Future<void> _splitMovieVersionsApart(
    List<Map<String, dynamic>> variants,
  ) async {
    if (variants.length < 2) return;
    final next = Set<String>.from(_movieVersionSplitNormPaths);
    for (final v in variants) {
      final n = normalizeCatalogRelPath('${v['path'] ?? ''}');
      if (n.isNotEmpty) next.add(n);
    }
    if (!mounted) return;
    setState(() => _movieVersionSplitNormPaths = next);
    await _movieSplitStore.writePaths(next);
  }

  Future<void> _mergeSplitPathsForMovieGroup(
    List<Map<String, dynamic>> variants,
  ) async {
    if (variants.isEmpty) return;
    final r = _coerceRootId(variants.first['root']);
    final tid = variants.first['tmdbId'];
    final next = Set<String>.from(_movieVersionSplitNormPaths);
    if (tid is num && tid > 0) {
      final want = tid.toInt();
      for (final it in _items) {
        if ('${it['category']}'.toLowerCase() != 'movie') continue;
        if (_coerceRootId(it['root']) != r) continue;
        final id = it['tmdbId'];
        if (id is num && id.toInt() == want) {
          next.remove(normalizeCatalogRelPath('${it['path'] ?? ''}'));
        }
      }
    } else {
      var title =
          '${variants.first['title'] ?? variants.first['fileName'] ?? '?'}'
              .trim()
              .toLowerCase();
      title = title.replaceAll(RegExp(r'\s+'), ' ');
      for (final it in _items) {
        if ('${it['category']}'.toLowerCase() != 'movie') continue;
        if (_coerceRootId(it['root']) != r) continue;
        var t2 =
            '${it['title'] ?? it['fileName'] ?? '?'}'.trim().toLowerCase();
        t2 = t2.replaceAll(RegExp(r'\s+'), ' ');
        if (t2 == title) {
          next.remove(normalizeCatalogRelPath('${it['path'] ?? ''}'));
        }
      }
    }
    if (!mounted) return;
    setState(() => _movieVersionSplitNormPaths = next);
    await _movieSplitStore.writePaths(next);
  }

  void _onMusicSecondaryRename(
    BuildContext context,
    TapUpDetails details,
    Map<String, dynamic> item,
  ) {
    final p = '${item['path'] ?? ''}'.trim();
    if (p.isEmpty) return;
    final root = _coerceRootId(item['root']);
    final fn = item['fileName'];
    late final String baseName;
    if (fn is String && fn.trim().isNotEmpty) {
      baseName = fn.trim();
    } else {
      final s = p.replaceAll(r'\', '/');
      final i = s.lastIndexOf('/');
      baseName = i < 0 ? s : s.substring(i + 1);
    }
    unawaited(
      openRenameFileDialog(
        context,
        client: widget.client,
        root: root,
        catalogPath: p,
        currentFileName: baseName,
        onRenamed: (raw, _) async {
          await _catalogStore.writeSnapshot(raw);
          if (!mounted) return;
          setState(() {
            _applyCatalogPayload(raw);
            _libraryStatusNote = null;
          });
          _schedulePosterPrefetch();
          unawaited(_loadPlaybackProgress());
        },
        refreshLibraryListing: _refreshLibraryListingAfterRenameFromServer,
      ),
    );
  }

  Future<void> _onMusicGridSecondaryTap(
    BuildContext context,
    TapUpDetails details,
    Map<String, dynamic> item,
  ) async {
    final anchor = _secondaryTapMenuAnchor(context, details);
    if (anchor == null) return;
    final p = '${item['path'] ?? ''}'.trim();
    if (p.isEmpty) return;
    final root = _coerceRootId(item['root']);
    final errored = _isMusicTrackErrored(item);
    final choice = await showMusicTrackContextMenu(
      context: context,
      position: anchor,
      isErrored: errored,
    );
    if (!context.mounted) return;
    if (choice == 'remove') {
      await _removeMusicTrack(context, item);
    } else if (choice == 'rename') {
      _onMusicSecondaryRename(context, details, item);
    } else if (choice == 'fix') {
      unawaited(
        _openMusicFixMetadataForPath(context, root: root, path: p),
      );
    }
  }

  Future<void> _onTvHubSecondaryTap(
    BuildContext context,
    TapUpDetails details,
    Map<String, dynamic> item,
  ) async {
    final t = _tvHubRematchTarget(item);
    if (t == null) return;
    final anchor = _secondaryTapMenuAnchor(context, details);
    if (anchor == null) return;
    final choice = await showMenu<String>(
      context: context,
      position: anchor,
      items: [
        ...kWatchStatusMenuItems,
        PopupMenuItem<String>(
          value: 'fix',
          child: Text('Fix metadata'),
        ),
        PopupMenuItem<String>(
          value: 'flush_cache',
          child: Text('Reset metadata cache'),
        ),
        PopupMenuItem<String>(
          value: 'sync_disk',
          child: Text('Sync filename from disk'),
        ),
      ],
    );
    if (!context.mounted) return;
    if (choice == 'mark_played') {
      final eps = await _ensureTvHubEpisodes(item);
      if (!mounted) return;
      unawaited(
        runMarkAsPlayedAction(
          this.context,
          client: widget.client,
          layerLabel: '${item['title'] ?? 'this show'}',
          targets: markPlayedTargetsFromEpisodes(eps),
          onProgressChanged: () => unawaited(_loadPlaybackProgress()),
        ),
      );
      return;
    }
    if (choice == 'mark_unplayed') {
      final eps = await _ensureTvHubEpisodes(item);
      if (!mounted) return;
      unawaited(
        runMarkAsUnplayedAction(
          this.context,
          client: widget.client,
          layerLabel: '${item['title'] ?? 'this show'}',
          targets: markPlayedTargetsFromEpisodes(eps),
          onProgressChanged: () => unawaited(_loadPlaybackProgress()),
        ),
      );
      return;
    }
    if (choice == 'fix') {
      unawaited(
        openMetadataRematchFlow(
          context,
          client: widget.client,
          root: t.root,
          paths: t.paths,
          candidatePath: t.candidatePath,
          metadataSilo: 'tv',
          serverBackgroundAlreadyPaused: _serverBackgroundPaused,
          localEpisodeHints: buildLocalEpisodeHintsFromCatalog(
            root: t.root,
            paths: t.paths,
            catalogItems: _items,
          ),
          onCatalogUpdated: (raw) async {
            await _commitMetadataApplyCatalog(
              raw,
              detailPaths: [
                for (final p in t.paths) (root: t.root, path: p),
              ],
            );
          },
          onPathsMetadataBusy: _onPathsMetadataBusy,
          libraryRoots: _libraryRoots,
        ).catchError((Object e, StackTrace st) {
          debugPrint('openMetadataRematchFlow (tv hub): $e\n$st');
          if (!context.mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Fix metadata failed: $e')),
          );
        }),
      );
    } else if (choice == 'flush_cache') {
      unawaited(
        _flushMetadataCache(
          context: context,
          root: t.root,
          paths: t.paths,
        ),
      );
    } else if (choice == 'sync_disk') {
      unawaited(
        _syncFilenameFromDisk(
          context,
          root: t.root,
          paths: t.paths,
        ),
      );
    }
  }

  /// Same logical movie on one library root → one tile (multiple files = "versions").
  String _movieGroupKey(Map<String, dynamic> item) => movieGroupKey(
        item,
        versionSplitNormPaths: _movieVersionSplitNormPaths,
      );

  List<Map<String, dynamic>> _movieVariantsOf(Map<String, dynamic> item) =>
      movieVariantsOf(item);

  Map<String, dynamic> _buildMergedMovieGridRow(
    List<Map<String, dynamic>> variants,
  ) =>
      buildMergedMovieGridRow(variants);

  List<Map<String, dynamic>> _groupMovieCatalogRows(
    List<Map<String, dynamic>> items,
  ) =>
      groupMovieCatalogRows(
        items,
        versionSplitNormPaths: _movieVersionSplitNormPaths,
      );

  String _variantFileLabel(Map<String, dynamic> v) {
    final fn = v['fileName'];
    if (fn is String && fn.trim().isNotEmpty) return fn.trim();
    final p = '${v['path'] ?? ''}';
    final s = p.replaceAll(r'\', '/');
    final i = s.lastIndexOf('/');
    return i < 0 ? s : s.substring(i + 1);
  }

  String _variantMenuLabel(Map<String, dynamic> v) {
    final fn = _variantFileLabel(v);
    if (_libraryRoots.isEmpty) return fn;
    return '$fn\n${_physicalPathForRow(v)}';
  }

  bool _gridItemErrored(Map<String, dynamic> item, String category) {
    if (category == 'movie') {
      return _movieVariantsOf(item).any(_isCatalogItemErrored);
    }
    if (category == 'tv') {
      final eps = item['_tvHubEpisodes'];
      if (eps is List) {
        for (final e in eps) {
          if (e is Map && _isCatalogItemErrored(Map<String, dynamic>.from(e))) {
            return true;
          }
        }
      }
    }
    return _isCatalogItemErrored(item);
  }

  /// Mirrors server [fileNameLooksLikeMusicVideo]: MV-shaped basenames on the Movies tab
  /// should re-fetch via IMVDb, not TMDB-only.
  bool _fileNameLooksLikeMusicVideo(String fileName) {
    final s = fileName.toLowerCase();
    return RegExp(r'\bofficial\s*video\b').hasMatch(s) ||
        RegExp(r'\bmusic\s*video\b').hasMatch(s) ||
        RegExp(r'\blyric(s)?\s*video\b').hasMatch(s) ||
        RegExp(r'\bvideoclip\b').hasMatch(s) ||
        RegExp(r'\bpromo\s*video\b').hasMatch(s) ||
        RegExp(r'\bmv\b').hasMatch(s) ||
        RegExp(r'\[mv\]|\(mv\)').hasMatch(s);
  }

  _RematchTarget? _rematchTargetForMovieRow(Map<String, dynamic> item) {
    final variants = _movieVariantsOf(item);
    if (variants.isEmpty) return null;
    final paths = <String>[];
    int? root;
    for (final v in variants) {
      final p = v['path'];
      if (p is! String || p.trim().isEmpty) continue;
      paths.add(p.trim());
      root ??= _coerceRootId(v['root']);
    }
    if (paths.isEmpty || root == null) return null;
    return _RematchTarget(
      root: root,
      paths: paths,
      candidatePath: paths.first,
    );
  }

  Future<void> _onMovieSecondaryTap(
    BuildContext context,
    TapUpDetails details,
    Map<String, dynamic> item,
  ) async {
    final t = _rematchTargetForMovieRow(item);
    if (t == null) return;
    final variants = _movieVariantsOf(item);
    final anchor = _secondaryTapMenuAnchor(context, details);
    if (anchor == null) return;
    RelativeRect menuAnchor() => anchor;

    final choice = await showMenu<String>(
      context: context,
      position: menuAnchor(),
      items: [
        if (variants.length > 1)
          const PopupMenuItem<String>(
            value: 'versions',
            child: Text('Version…'),
          ),
        if (variants.length > 1)
          const PopupMenuItem<String>(
            value: 'split_versions',
            child: Text('List versions separately'),
          ),
        if (_movieRowHasSplitPath(variants))
          const PopupMenuItem<String>(
            value: 'merge_split',
            child: Text('Merge with same catalog match'),
          ),
        kMarkAsPlayedMenuItem,
        kMarkAsUnplayedMenuItem,
        const PopupMenuItem<String>(
          value: 'play_direct',
          child: Text('Play (direct SFTP)'),
        ),
        const PopupMenuItem<String>(
          value: 'play_server',
          child: Text('Play via server stream'),
        ),
        const PopupMenuItem<String>(
          value: 'fix',
          child: Text('Fix metadata'),
        ),
        const PopupMenuItem<String>(
          value: 'auto_resolve',
          child: Text('Re-fetch from filename'),
        ),
        const PopupMenuItem<String>(
          value: 'pin_mv',
          child: Text('Keep in Music Videos'),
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
            variants.any(_isCatalogItemErrored)
                ? 'Remove from library…'
                : 'Delete file…',
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
      ],
    );

    if (!context.mounted) return;
    if (choice == 'versions' && variants.length > 1) {
      await Future<void>.delayed(Duration.zero);
      if (!context.mounted) return;
      final idx = await showMenu<int>(
        context: context,
        position: menuAnchor(),
        items: [
          for (var i = 0; i < variants.length; i++)
            PopupMenuItem<int>(
              value: i,
              child: Text(
                _variantMenuLabel(variants[i]),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13),
              ),
            ),
        ],
      );
      if (idx != null && context.mounted) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!context.mounted) return;
          _deferPushCatalogDetail(context, variants[idx]);
        });
      }
    } else if (choice == 'split_versions' && variants.length > 1) {
      unawaited(_splitMovieVersionsApart(variants));
    } else if (choice == 'merge_split' && _movieRowHasSplitPath(variants)) {
      unawaited(_mergeSplitPathsForMovieGroup(variants));
    } else if (choice == 'mark_played' && context.mounted) {
      unawaited(
        runMarkAsPlayedAction(
          context,
          client: widget.client,
          layerLabel: '${item['title'] ?? 'this movie'}',
          targets: markPlayedTargetsFromMovieRow(item),
          onProgressChanged: () => unawaited(_loadPlaybackProgress()),
        ),
      );
    } else if (choice == 'mark_unplayed' && context.mounted) {
      unawaited(
        runMarkAsUnplayedAction(
          context,
          client: widget.client,
          layerLabel: '${item['title'] ?? 'this movie'}',
          targets: markPlayedTargetsFromMovieRow(item),
          onProgressChanged: () => unawaited(_loadPlaybackProgress()),
        ),
      );
    } else if ((choice == 'play_direct' || choice == 'play_server') &&
        context.mounted) {
      final row = variants.first;
      final path = '${row['path'] ?? ''}'.trim();
      final root = _coerceRootId(row['root']) ?? 0;
      if (path.isNotEmpty) {
        unawaited(
          openHomeCinemaPlayback(
            context,
            client: widget.client,
            root: root,
            relativePath: path,
            catalogSnapshot: row,
            playbackTransportHint: choice == 'play_server'
                ? PlaybackTransportHint.serverHttp
                : PlaybackTransportHint.direct,
          ),
        );
      }
    } else if (choice == 'fix' && context.mounted) {
      var fixPath = t.candidatePath;
      if (variants.length > 1) {
        await Future<void>.delayed(Duration.zero);
        if (!context.mounted) return;
        final idx = await showMenu<int>(
          context: context,
          position: menuAnchor(),
          items: [
            for (var i = 0; i < variants.length; i++)
              PopupMenuItem<int>(
                value: i,
                child: Text(
                  _variantMenuLabel(variants[i]),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13),
                ),
              ),
          ],
        );
        if (idx == null || !context.mounted) return;
        final row = variants[idx];
        final p = row['path'];
        if (p is! String || p.trim().isEmpty) return;
        fixPath = p.trim();
      }
      unawaited(
        openMetadataRematchFlow(
          context,
          client: widget.client,
          root: t.root,
          paths: [fixPath],
          candidatePath: fixPath,
          metadataSilo: 'movie',
          serverBackgroundAlreadyPaused: _serverBackgroundPaused,
          localEpisodeHints: buildLocalEpisodeHintsFromCatalog(
            root: t.root,
            paths: [fixPath],
            catalogItems: _items,
          ),
          onCatalogUpdated: (raw) async {
            await _commitMetadataApplyCatalog(
              raw,
              detailPaths: [
                (root: t.root, path: fixPath),
              ],
            );
          },
          onPathsMetadataBusy: _onPathsMetadataBusy,
          libraryRoots: _libraryRoots,
        ).catchError((Object e, StackTrace st) {
          debugPrint('openMetadataRematchFlow (movie): $e\n$st');
          if (!context.mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Fix metadata failed: $e')),
          );
        }),
      );
    } else if (choice == 'auto_resolve' && context.mounted) {
      unawaited(
        _autoResolveMovieMetadata(
          context: context,
          root: t.root,
          paths: t.paths,
        ),
      );
    } else if (choice == 'pin_mv' && context.mounted) {
      unawaited(
        _pinPathsAsMusicVideo(
          context,
          root: t.root,
          paths: t.paths,
        ),
      );
    } else if (choice == 'flush_cache' && context.mounted) {
      unawaited(
        _flushMetadataCache(
          context: context,
          root: t.root,
          paths: t.paths,
        ),
      );
    } else if (choice == 'sync_disk' && context.mounted) {
      unawaited(
        _syncFilenameFromDisk(
          context,
          root: t.root,
          paths: t.paths,
        ),
      );
    } else if (choice == 'rename' && context.mounted) {
      Map<String, dynamic>? row;
      if (variants.length == 1) {
        row = variants.single;
      } else {
        await Future<void>.delayed(Duration.zero);
        if (!context.mounted) return;
        final idx = await showMenu<int>(
          context: context,
          position: menuAnchor(),
          items: [
            for (var i = 0; i < variants.length; i++)
              PopupMenuItem<int>(
                value: i,
                child: Text(
                  _variantMenuLabel(variants[i]),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13),
                ),
              ),
          ],
        );
        if (idx != null && context.mounted) row = variants[idx];
      }
      if (row == null || !context.mounted) return;
      final p = '${row['path'] ?? ''}';
      final fn = row['fileName'];
      final baseName = fn is String && fn.trim().isNotEmpty
          ? fn.trim()
          : _variantFileLabel(row);
      if (p.isEmpty) return;
      unawaited(
        openRenameFileDialog(
          context,
          client: widget.client,
          root: t.root,
          catalogPath: p,
          currentFileName: baseName,
          onRenamed: (raw, _) async {
            await _catalogStore.writeSnapshot(raw);
            if (!mounted) return;
            setState(() {
              _applyCatalogPayload(raw);
              _libraryStatusNote = null;
            });
            _schedulePosterPrefetch();
            unawaited(_loadPlaybackProgress());
          },
          refreshLibraryListing: _refreshLibraryListingAfterRenameFromServer,
        ),
      );
    } else if (choice == 'delete' && context.mounted) {
      Map<String, dynamic>? row;
      if (variants.length == 1) {
        row = variants.single;
      } else {
        await Future<void>.delayed(Duration.zero);
        if (!context.mounted) return;
        final idx = await showMenu<int>(
          context: context,
          position: menuAnchor(),
          items: [
            for (var i = 0; i < variants.length; i++)
              PopupMenuItem<int>(
                value: i,
                child: Text(
                  _variantMenuLabel(variants[i]),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13),
                ),
              ),
          ],
        );
        if (idx != null && context.mounted) row = variants[idx];
      }
      if (row != null && context.mounted) {
        unawaited(_confirmDeleteCatalogItem(context, row));
      }
    }
  }

  int _movieSortYear(Map<String, dynamic> gridRow) {
    final w = _movieVariantsOf(gridRow).first;
    final y = w['year'];
    if (y is num) return y.toInt();
    final rd = w['releaseDate'];
    if (rd is String && rd.length >= 4) {
      return int.tryParse(rd.substring(0, 4)) ?? 9999;
    }
    return 9999;
  }

  List<Map<String, dynamic>> _sortMovieRowsInCollection(
    List<Map<String, dynamic>> rows, {
    required String collectionKey,
  }) {
    final manual = _movieCollectionOrderStore.readOrderSync(collectionKey);
    if (manual != null && manual.isNotEmpty) {
      return applyMovieCollectionOrder(rows, manual);
    }
    return defaultMovieCollectionReleaseOrder(rows);
  }

  String _tmdbCollectionLabelForItems(List<Map<String, dynamic>> items) {
    for (final m in items) {
      final n = m['tmdbCollectionName'];
      if (n is String && n.trim().isNotEmpty) return n.trim();
    }
    final cid = items.isNotEmpty ? items.first['tmdbCollectionId'] : null;
    if (cid is num) return 'Collection ${cid.toInt()}';
    return 'Collection';
  }

  Future<void> _loadMovieBrowse({
    bool resetOffset = false,
    bool soft = false,
  }) async {
    if (_movieBrowseMode != _MovieBrowseMode.flat) return;
    await _moviesBrowseController.load(
      resetOffset: resetOffset,
      soft: soft,
    );
  }

  Future<void> _loadMovieCollectionsBrowse({bool force = false}) async {
    if (_movieCollectionsLoading) return;
    if (_movieCollectionsLoadedOnce && !force) return;
    setState(() {
      _movieCollectionsLoading = true;
      _movieCollectionsError = null;
    });
    try {
      final rows = await fetchAllLibraryBrowseRows(
        widget.client,
        category: 'movie',
        slim: true,
      );
      if (!mounted) return;
      setState(() {
        _movieCollectionsRows = rows;
        _movieCollectionsLoading = false;
        _movieCollectionsLoadedOnce = true;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _movieCollectionsLoading = false;
        _movieCollectionsError = e;
        _movieCollectionsLoadedOnce = true;
      });
    }
  }

  Future<void> _loadTvBrowse({bool resetOffset = false}) async {
    await _tvBrowseController.load(resetOffset: resetOffset);
  }

  List<Map<String, dynamic>> _groupTvShowCatalogRows(
    List<Map<String, dynamic>> items,
  ) =>
      groupTvShowCatalogRows(items);

  Map<String, dynamic> _buildTvHubRow(
    String showName,
    List<Map<String, dynamic>> eps,
  ) =>
      buildTvHubRow(showName, eps);

  Widget _movieBrowseToolbar(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.chromeH,
        8,
        AppSpacing.chromeH,
        10,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: SegmentedButton<_MovieBrowseMode>(
                  segments: const [
                    ButtonSegment<_MovieBrowseMode>(
                      value: _MovieBrowseMode.flat,
                      label: Text('Flat'),
                      icon: Icon(Icons.grid_view_outlined, size: 18),
                    ),
                    ButtonSegment<_MovieBrowseMode>(
                      value: _MovieBrowseMode.collections,
                      label: Text('Collections'),
                      icon: Icon(Icons.collections_bookmark_outlined, size: 18),
                    ),
                  ],
                  selected: {_movieBrowseMode},
                  onSelectionChanged: (s) {
                    if (s.isEmpty) return;
                    setState(() => _movieBrowseMode = s.first);
                    if (s.first == _MovieBrowseMode.flat) {
                      unawaited(_loadMovieBrowse(resetOffset: true));
                    } else {
                      unawaited(_loadMovieCollectionsBrowse());
                    }
                  },
                ),
              ),
              if (_movieBrowseMode == _MovieBrowseMode.flat) ...[
                const SizedBox(width: 12),
                SizedBox(
                  width: 112,
                  child: DropdownButtonFormField<MovieBrowsePageSize>(
                    // ignore: deprecated_member_use
                    value: _clampMovieBrowsePageSize(
                      _moviesBrowseController.pageSize,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Per page',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    items: _movieBrowsePageSizeChoices
                        .map(
                          (size) => DropdownMenuItem<MovieBrowsePageSize>(
                            value: size,
                            child: Text(size.label),
                          ),
                        )
                        .toList(),
                    onChanged: (v) {
                      if (v == null) return;
                      unawaited(_setMovieBrowsePageSize(v));
                    },
                  ),
                ),
              ],
            ],
          ),
          if (_movieBrowseMode == _MovieBrowseMode.collections) ...[
            const SizedBox(height: 10),
            Text(
              'Groups use TMDB official sets (sequels, sagas) with at least two titles '
              'in your library. Reboots and remakes are often separate.',
              style: TextStyle(
                fontSize: 11,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _moviesTabBody() {
    switch (_movieBrowseMode) {
      case _MovieBrowseMode.flat:
        return LibraryMoviesFlatTab(
          client: widget.client,
          controller: _moviesBrowseController,
          searchQuery: _searchFilter.value,
          catalogRevision: _localCatalogRevision,
          pendingMetaNormPaths: _pendingMetaNormPaths,
          enrichBusyForItem: _catalogEnrichTargetsItem,
          watchProgressIndex: _watchProgressIndex,
          gridController: _moviesGridController,
          categoryRefreshButton: _buildCategoryRefreshButton('movie'),
          categoryRefreshActive: _suppressBrowseGridMask(),
          onItemTap: (ctx, item) {
            final variants = _movieVariantsOf(item);
            if (variants.isEmpty) return;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!ctx.mounted) return;
              _deferPushCatalogDetail(ctx, variants.first);
            });
          },
          onItemSecondaryTap: _onMovieSecondaryTap,
          cascadeController: _moviesGridCascade,
        );
      case _MovieBrowseMode.collections:
        return _moviesCollectionsBrowser();
    }
  }

  Map<String, dynamic>? _firstMovieRowWithPoster(
    List<Map<String, dynamic>> rows,
  ) {
    if (rows.isEmpty) return null;
    final ranked = variantsRankedRichestFirst(rows);
    for (final r in ranked) {
      if (resolveCatalogPosterUri(widget.client, r) != null) return r;
    }
    return rows.first;
  }

  Map<String, dynamic> _gridPosterItem(
    String category,
    Map<String, dynamic> item,
  ) {
    if (category != 'tv') return item;
    return tvHubGridPosterItem(
      widget.client,
      item,
      episodes: _resolveTvHubEpisodesForBrowseRow(item),
    );
  }

  Widget _moviesCollectionsBrowser() {
    if (_movieCollectionsLoading && !_movieCollectionsLoadedOnce) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_movieCollectionsError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                libraryBrowseErrorMessage(_movieCollectionsError),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () =>
                    unawaited(_loadMovieCollectionsBrowse(force: true)),
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }

    final filtered = _thinCatalogClient
        ? _movieCollectionsRows
        : _filteredForTab('movie');
    if (filtered.isEmpty) return _emptyCategoryMessage('movie');

    final byColl = <int, List<Map<String, dynamic>>>{};
    final uncollected = <Map<String, dynamic>>[];
    for (final m in filtered) {
      final cid = m['tmdbCollectionId'];
      if (cid is num && cid > 0) {
        byColl.putIfAbsent(cid.toInt(), () => []).add(m);
      } else {
        uncollected.add(m);
      }
    }

    final entries = <({int? id, String name, List<Map<String, dynamic>> rows})>[];
    for (final e in byColl.entries) {
      final collectionKey = movieCollectionKeyForId(e.key);
      final merged = _sortMovieRowsInCollection(
        _groupMovieCatalogRows(e.value),
        collectionKey: collectionKey,
      );
      // TMDB "collections" often list a single film; grouping those wastes UI space.
      if (merged.length < 2) {
        uncollected.addAll(e.value);
        continue;
      }
      entries.add((
        id: e.key,
        name: _tmdbCollectionLabelForItems(e.value),
        rows: merged,
      ));
    }
    entries.sort(
      (a, b) => compareLibrarySortTitleStrings(a.name, b.name),
    );
    if (uncollected.isNotEmpty) {
      final merged = _sortMovieRowsInCollection(
        _groupMovieCatalogRows(uncollected),
        collectionKey: movieCollectionUncollectedKey,
      );
      entries.add((
        id: null,
        name: 'Not in a TMDB set',
        rows: merged,
      ));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ListView.separated(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.chromeH,
        0,
        AppSpacing.chromeH,
        16,
      ),
      itemCount: entries.length,
      separatorBuilder: (_, __) => const SizedBox(height: 12),
      itemBuilder: (context, i) {
        final e = entries[i];
        final thumb = _firstMovieRowWithPoster(e.rows);
        final titleTheme = Theme.of(context).textTheme.titleMedium;
        final titleFs = titleTheme?.fontSize ?? 16;
        return Card(
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            dense: true,
            isThreeLine: e.rows.length > 1,
            leading: SizedBox(
                  width: 72,
                  height: 108,
                  child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: thumb != null &&
                        resolveCatalogPosterUri(widget.client, thumb) != null
                    ? CatalogPosterImage(
                        key: ValueKey<String>(
                          'col|${e.id}|${catalogPosterStableWidgetKey(thumb)}',
                        ),
                        client: widget.client,
                        item: thumb,
                        fit: BoxFit.cover,
                        placeholder: MovieCatalogGrid.moviePlaceholder(),
                        errorPlaceholder: MovieCatalogGrid.moviePlaceholder(),
                      )
                    : MovieCatalogGrid.moviePlaceholder(),
              ),
            ),
            title: Text(
              e.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: titleTheme?.copyWith(height: 1.15),
              strutStyle: StrutStyle(
                fontSize: titleFs,
                height: 1.15,
                forceStrutHeight: true,
              ),
            ),
            subtitle: Text(
              '${e.rows.length} ${e.rows.length == 1 ? 'title' : 'titles'}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            onTap: () {
              final collectionKey = movieCollectionKeyForId(e.id);
              unawaited(
                pushHomeCinemaLibraryRoute<void>(
                  context: context,
                  prepare: (c) {
                    final thumb = _firstMovieRowWithPoster(e.rows);
                    if (thumb == null) return Future<void>.value();
                    return precacheCatalogPosterForItem(
                      c,
                      client: widget.client,
                      item: thumb,
                    );
                  },
                  destinationBuilder: (ctx) => MovieCollectionScreen(
                    client: widget.client,
                    title: e.name,
                    collectionKey: collectionKey,
                    orderStore: _movieCollectionOrderStore,
                    rows: e.rows,
                    pendingRelPaths: _pendingMetaNormPaths,
                    enrichBusyForItem: _catalogEnrichTargetsItem,
                    catalogActivityListenable: _catalogSync,
                    catalogRevision: _localCatalogRevision,
                    onOrderChanged: () {
                      if (mounted) setState(() {});
                    },
                    onItemTap: (c, item) {
                      final variants = _movieVariantsOf(item);
                      if (variants.isEmpty) return;
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (!c.mounted) return;
                        _deferPushCatalogDetail(c, variants.first);
                      });
                    },
                    onItemSecondaryTap: _onMovieSecondaryTap,
                  ),
                ),
              );
            },
          ),
        );
      },
    ),
        ),
      ],
    );
  }

  Widget _wrapTrackGridCascade(Widget child, int index, int? visibleCount) {
    if (visibleCount == null) return child;
    final opacity = progressiveCascadeOpacity(
      index: index,
      visibleCount: visibleCount,
    );
    if (opacity <= 0) {
      return Opacity(opacity: 0, child: IgnorePointer(child: child));
    }
    return CascadeRevealTile(
      opacity: 1,
      animate: false,
      child: child,
    );
  }

  int _tvBrowseColumnCount(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final cross = LibraryBrowseGridMetrics.responsiveCrossExtent(width);
    final scale = cross / LibraryBrowseGridMetrics.posterCrossExtent;
    return browseGridColumnCount(
      maxWidth: width,
      maxCrossAxisExtent: cross,
      crossAxisSpacing: LibraryBrowseGridMetrics.gutter(scale),
      horizontalPadding: LibraryBrowseGridMetrics.gridPad(scale),
    );
  }

  Widget _trackGrid(
    List<Map<String, dynamic>> rows, {
    required String category,
    required String emptyForCategory,
    void Function(BuildContext context, Map<String, dynamic> item)? onItemTap,
    void Function(BuildContext context, Map<String, dynamic> item)? onItemPlayTap,
    _RematchTarget? Function(Map<String, dynamic> item)? rematchForItem,
    void Function(
      BuildContext context,
      TapUpDetails details,
      Map<String, dynamic> item,
    )? onItemSecondaryTap,
    Set<String>? pendingRelPaths,
    Color? sectionAccent,
    BrowseGridController? gridController,
    int? cascadeVisibleCount,
  }) {
    if (rows.isEmpty) return _emptyCategoryMessage(emptyForCategory);
    final homeStyle = category == 'tv' || category == 'movie';
    return LayoutBuilder(
      builder: (context, constraints) {
        final cross = homeStyle
            ? LibraryBrowseGridMetrics.responsiveCrossExtent(
                constraints.maxWidth,
              )
            : kLibraryPosterGridTileCrossExtentLegacy;
        final scale = homeStyle
            ? cross / LibraryBrowseGridMetrics.posterCrossExtent
            : kLibraryPosterGridCaptionScaleLegacy;
        final gutter = homeStyle
            ? LibraryBrowseGridMetrics.gutter(scale)
            : 15.0 * kLibraryPosterGridCaptionScaleLegacy;
        final gridPad = homeStyle
            ? LibraryBrowseGridMetrics.gridPad(scale)
            : 22.0 * kLibraryPosterGridCaptionScaleLegacy;
        final captionPad = homeStyle
            ? LibraryBrowseGridMetrics.captionPad(scale)
            : 14.0 * kLibraryPosterGridCaptionScaleLegacy;
        final titleSize = homeStyle
            ? LibraryBrowseGridMetrics.titleSize(scale)
            : (18.0 * kLibraryPosterGridCaptionScaleLegacy - 5.0)
                .clamp(9.0, double.infinity);
        final subtitleSize = homeStyle
            ? LibraryBrowseGridMetrics.subtitleSize(scale)
            : (14.0 * kLibraryPosterGridCaptionScaleLegacy - 5.0)
                .clamp(8.0, double.infinity);
        final mainExtent = homeStyle
            ? LibraryBrowseGridMetrics.mainAxisForCrossExtent(cross)
            : 300.0;
        final cols = browseGridColumnCount(
          maxWidth: constraints.maxWidth,
          maxCrossAxisExtent: cross,
          crossAxisSpacing: gutter,
          horizontalPadding: gridPad,
        );
        gridController?.updateLayout(itemCount: rows.length, columnCount: cols);
        GridView buildGrid() => GridView.builder(
      cacheExtent: kLibraryPosterGridCacheExtent,
      padding: EdgeInsets.all(gridPad),
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: cross,
        mainAxisExtent: mainExtent,
        crossAxisSpacing: gutter,
        mainAxisSpacing: gutter,
      ),
      itemCount: rows.length,
      itemBuilder: (context, i) {
        final item = rows[i];
        final title = '${item['title'] ?? item['fileName'] ?? '?'}';
        final artist =
            category == 'music' || category == 'music_video'
                ? item['artist']
                : null;
        final gridSub = item['gridSubtitle'];
        final subtitle = gridSub is String && gridSub.trim().isNotEmpty
            ? gridSub.trim()
            : null;
        final rematch = rematchForItem;
        final showPending = pendingRelPaths != null &&
            pendingRelPaths.isNotEmpty &&
            _libraryTrackGridItemPending(pendingRelPaths, item);
        final showEnrichBusy = _catalogEnrichTargetsItem(item);
        final watchDisplay = homeStyle
            ? _watchDisplayForGridItem(item, category)
            : WatchDisplayState.none;
        final playTap = onItemPlayTap;
        return ValueListenableBuilder<int>(
          valueListenable:
              catalogErroredItemsStoreFor(widget.client.base).revision,
          builder: (context, _, __) {
            final errored = category == 'movie' || category == 'tv'
                ? _gridItemErrored(item, category)
                : false;
            final titleStyle = TextStyle(
              fontSize: titleSize,
              fontWeight: FontWeight.w600,
              decoration: errored ? TextDecoration.lineThrough : null,
              color: errored
                  ? Theme.of(context).colorScheme.onSurfaceVariant
                  : null,
            );
            final posterItem = _gridPosterItem(category, item);
            Widget tile = InkWell(
            onTap: () {
              final custom = onItemTap;
              if (custom != null) {
                custom(context, item);
                return;
              }
              _deferPushCatalogDetail(context, item);
            },
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: ClipRect(
                    child: Stack(
                      fit: StackFit.expand,
                      clipBehavior: Clip.hardEdge,
                      children: [
                      Positioned.fill(
                        child: resolveCatalogPosterUri(
                                  widget.client, posterItem) !=
                                null
                            ? CatalogPosterImage(
                                key: ValueKey<String>(
                                  catalogPosterStableWidgetKey(posterItem),
                                ),
                                client: widget.client,
                                item: posterItem,
                                fit: BoxFit.cover,
                                placeholder: _placeholder(category),
                                errorPlaceholder: _placeholder(category),
                              )
                            : _placeholder(category),
                      ),
                      if (homeStyle)
                        WatchStatusThumbnailOverlay(
                          state: watchDisplay,
                          accentColor: sectionAccent,
                        ),
                      if (homeStyle && category == 'movie')
                        VideoResolutionThumbnailOverlay(
                          label: resolutionLabelForMovieRow(item),
                        ),
                      if (homeStyle && category == 'tv')
                        VideoResolutionThumbnailOverlay(
                          label: uniformSeasonResolutionLabel(
                            _tvHubEpisodesFromItem(item),
                          ),
                        ),
                      if (category == 'tv' && playTap != null)
                        PosterQuickPlayButton(
                          onPressed: () => playTap(context, item),
                        ),
                      if (showPending || showEnrichBusy)
                        Positioned.fill(child: _catalogEnrichBusyOverlay()),
                    ],
                  ),
                ),
                ),
                Padding(
                  padding: EdgeInsets.all(captionPad),
                  child: Column(
                    children: [
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: titleStyle,
                      ),
                      if (artist != null && '$artist'.trim().isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          '$artist',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: subtitleSize,
                            color: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant,
                          ),
                        ),
                      ],
                      if (subtitle != null &&
                          (artist == null || '$artist'.trim().isEmpty)) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: subtitleSize,
                            color: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          );
        final secondaryTap = onItemSecondaryTap;
        if (secondaryTap != null &&
            (category == 'movie' ||
                category == 'tv' ||
                category == 'music' ||
                category == 'music_video')) {
          tile = GestureDetector(
            onSecondaryTapUp: (details) {
              secondaryTap(context, details, item);
            },
            behavior: HitTestBehavior.deferToChild,
            child: tile,
          );
        } else if (rematch != null &&
            (category == 'movie' ||
                category == 'tv' ||
                category == 'music' ||
                category == 'music_video')) {
          tile = GestureDetector(
            onSecondaryTapUp: (details) {
              final t = rematch(item);
              if (t == null) return;
              unawaited(
                openMetadataRematchFlow(
                  context,
                  client: widget.client,
                  root: t.root,
                  paths: t.paths,
                  candidatePath: t.candidatePath,
                  metadataSilo: category == 'music_video'
                      ? 'music_video'
                      : category == 'music'
                          ? 'music'
                          : category == 'tv'
                              ? 'tv'
                              : 'movie',
                  serverBackgroundAlreadyPaused: _serverBackgroundPaused,
                  localEpisodeHints: buildLocalEpisodeHintsFromCatalog(
                    root: t.root,
                    paths: t.paths,
                    catalogItems: _items,
                  ),
                  onCatalogUpdated: (raw) async {
                    await _commitMetadataApplyCatalog(
                      raw,
                      detailPaths: [
                        for (final p in t.paths) (root: t.root, path: p),
                      ],
                    );
                  },
                  onPathsMetadataBusy: _onPathsMetadataBusy,
                  libraryRoots: _libraryRoots,
                ),
              );
            },
            behavior: HitTestBehavior.deferToChild,
            child: tile,
          );
        }
        final wrapped = RepaintBoundary(
          child: homeStyle
              ? LibraryHomeStylePosterTile(
                  accentColor: sectionAccent,
                  child: tile,
                )
              : LibraryPosterTile(
                  accentColor: sectionAccent,
                  child: tile,
                ),
        );
        if (gridController != null) {
          return BrowseGridCell(
            controller: gridController,
            index: i,
            autofocus: i == 0,
            onActivate: () {
              final custom = onItemTap;
              if (custom != null) {
                custom(context, item);
                return;
              }
              _deferPushCatalogDetail(context, item);
            },
            child: _wrapTrackGridCascade(wrapped, i, cascadeVisibleCount),
          );
        }
        return _wrapTrackGridCascade(wrapped, i, cascadeVisibleCount);
          },
        );
      },
    );
        return buildGrid();
      },
    );
  }

  Widget _placeholder(String category) {
    IconData icon = Icons.movie_outlined;
    if (category == 'tv') icon = Icons.tv_outlined;
    if (category == 'music') icon = Icons.library_music_outlined;
    if (category == 'music_video') icon = Icons.music_video_outlined;
    return ColoredBox(
      color: const Color(0xFF1A1D28),
      child: Icon(
        icon,
        size: 72.0 * kLibraryPosterGridCaptionScale,
        color: const Color(0xFF8B92A8),
      ),
    );
  }
}

class _MusicAlbumCard extends StatelessWidget {
  const _MusicAlbumCard({
    super.key,
    required this.client,
    required this.albumName,
    required this.tracks,
    required this.onSecondaryTapUp,
    required this.onTrackSecondaryTapUp,
    required this.selected,
    required this.onToggle,
    required this.onPlay,
    required this.onDetails,
    required this.tracksKey,
    this.isTrackErrored,
    this.onRemoveTrack,
  });

  final HomeCinemaClient client;
  final String albumName;
  final List<Map<String, dynamic>> tracks;
  final void Function(TapUpDetails details) onSecondaryTapUp;
  final void Function(
    BuildContext context,
    TapUpDetails details,
    Map<String, dynamic> track,
  ) onTrackSecondaryTapUp;
  final bool selected;
  final VoidCallback onToggle;
  final void Function(int startIndex) onPlay;
  final void Function(Map<String, dynamic> track) onDetails;
  final Key? tracksKey;
  final bool Function(Map<String, dynamic> track)? isTrackErrored;
  final void Function(BuildContext context, Map<String, dynamic> track)?
      onRemoveTrack;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final sample = variantsRankedRichestFirst(tracks).first;
    final tileItem = <String, dynamic>{
      if (sample['posterLocalKey'] != null) 'posterLocalKey': sample['posterLocalKey'],
      if (sample['posterUrl'] != null) 'posterUrl': sample['posterUrl'],
    };
    final artist =
        tracks.isNotEmpty ? '${tracks.first['artist'] ?? ''}'.trim() : '';
    final yearLabel = musicAlbumDisplayYear(tracks);

    final thumb = SizedBox(
      width: 96,
      height: 96,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: resolveCatalogPosterUri(client, tileItem) != null
            ? CatalogPosterImage(
                key: ValueKey<String>(
                  'alb-card-img|$albumName|${sample['posterLocalKey'] ?? ''}|${sample['posterUrl'] ?? ''}',
                ),
                client: client,
                item: tileItem,
                fit: BoxFit.cover,
                placeholder: ColoredBox(color: cs.surfaceContainerHighest),
                errorPlaceholder: ColoredBox(color: cs.surfaceContainerHighest),
              )
            : ColoredBox(color: cs.surfaceContainerHighest),
      ),
    );

    final body = Material(
      color: cs.surfaceContainerHighest.withValues(alpha: 0.35),
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onToggle,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  thumb,
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        MusicAlbumTitleBlock(
                          albumName: albumName,
                          year: yearLabel,
                          titleStyle: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                          yearStyle: theme.textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          [
                            if (artist.isNotEmpty) artist,
                            '${tracks.length} track${tracks.length == 1 ? '' : 's'}',
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    selected ? Icons.expand_less : Icons.expand_more,
                    color: cs.onSurfaceVariant,
                  ),
                ],
              ),
              if (selected) ...[
                const SizedBox(height: 10),
                ValueListenableBuilder<int>(
                  valueListenable:
                      catalogErroredItemsStoreFor(client.base).revision,
                  builder: (context, _, __) => SizedBox(
                    key: tracksKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        musicTrackTableHeader(context),
                        ListView.builder(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          itemCount: tracks.length,
                          itemBuilder: (context, ti) {
                            final track = tracks[ti];
                            final errored =
                                isTrackErrored?.call(track) ?? false;
                            return MusicTrackTableRow(
                              track: track,
                              isErrored: errored,
                              onRemoveErrored: errored &&
                                      onRemoveTrack != null
                                  ? () => onRemoveTrack!(context, track)
                                  : null,
                              subtitle: (() {
                                final a = '${track['artist'] ?? ''}'.trim();
                                return a.isNotEmpty ? a : null;
                              })(),
                              onTap: () => onPlay(ti),
                              onSecondaryTapUp: (d) =>
                                  onTrackSecondaryTapUp(context, d, track),
                              trailing: IconButton(
                                tooltip: 'Details',
                                onPressed: () => onDetails(track),
                                icon: const Icon(Icons.info_outline),
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
    return GestureDetector(
      onSecondaryTapUp: onSecondaryTapUp,
      behavior: HitTestBehavior.deferToChild,
      child: body,
    );
  }
}
