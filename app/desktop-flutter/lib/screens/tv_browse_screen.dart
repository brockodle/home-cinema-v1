import 'dart:async';

import 'package:flutter/material.dart';

import '../api/homecinema_client.dart';
import '../navigation/library_route.dart';
import '../navigation/library_section_bridge.dart';
import '../catalog/catalog_poster_uri.dart';
import '../catalog/interaction_pause_controller.dart';
import '../catalog/library_ui_scheduler.dart';
import '../catalog/library_user_priority_gate.dart';
import '../catalog/mark_played_actions.dart';
import '../catalog/metadata_translate_actions.dart';
import '../catalog/tv_show_metadata.dart';
import '../catalog/translate_scope_menu.dart';
import '../catalog/library_sort_title.dart';
import '../catalog/tv_episode_display.dart';
import '../catalog/tv_season_episode_from_path.dart';
import '../catalog/playback_watch_status.dart';
import '../catalog/playback_progress_repository.dart';
import '../catalog/tv_show_folder_title.dart';
import '../storage/catalog_local_store.dart';
import '../playback/tv_external_playlist.dart';
import '../playback/tv_quick_play.dart';
import '../input/browse_focus_scope.dart';
import '../input/browse_grid.dart';
import '../input/browse_grid_controller.dart';
import '../input/home_cinema_input_host.dart';
import '../theme/app_spacing.dart';
import '../theme/section_accent.dart';
import '../cast/cast_playback.dart';
import '../catalog/video_resolution_badge.dart';
import '../playback/playback_tv_nav.dart';
import '../playback/open_inapp_playback.dart';
import '../playback/playback_preferences.dart';
import '../playback/playback_transport.dart';
import '../route_observer.dart';
import '../storage/playback_preferences_store.dart';
import '../ui/loading/fade_shell_scaffold.dart';
import '../widgets/detail/detail_hero_widgets.dart';
import '../widgets/playback_options_panel.dart';
import 'catalog_detail_screen.dart';
import 'library/browse/library_browse_common.dart';
import 'tv_hub_widgets.dart';

/// TV episode tiles: room for 16:9 still + episode title + season/episode line.
const double kTvEpisodePosterGridCrossExtent = 304;

double _tvEpisodeGridCaptionScale() =>
    kTvEpisodePosterGridCrossExtent / 240.0;

int _seasonSortKey(Map<String, dynamic> item) => tvSeasonSortKeyFromItem(item);

int? _episodeNum(Map<String, dynamic> item) => tvEpisodeNumberFromItem(item);

int _compareTitle(Map<String, dynamic> a, Map<String, dynamic> b) =>
    compareCatalogItemsByListingTitle(a, b);

Map<String, dynamic>? _firstPosterEpisode(
  HomeCinemaClient client,
  Iterable<Map<String, dynamic>> items,
) {
  for (final e in items) {
    if (resolveCatalogPosterUri(client, e) != null) return e;
  }
  return null;
}

String _seasonHeading(int sk) {
  if (sk < 0) return 'Unknown season';
  if (sk == 0) return 'Specials & extras';
  return 'Season $sk';
}

/// Subhead under the episode title: "Season 3, Episode 7".
String seasonEpisodeSubhead(Map<String, dynamic> ep) {
  final sk = _seasonSortKey(ep);
  final en = _episodeNum(ep);
  final sLabel = sk < 0 ? 'Specials' : 'Season $sk';
  if (en != null) return '$sLabel, Episode $en';
  return sLabel;
}

/// Episode still, else row poster, else series-level poster row.
String? episodeThumbUri(
  HomeCinemaClient client,
  Map<String, dynamic> ep,
  Map<String, dynamic>? seriesPosterItem,
) {
  final still = resolveEpisodeStillUri(client, ep);
  if (still != null && still.isNotEmpty) return still;
  final row = resolveCatalogPosterUri(client, ep);
  if (row != null && row.isNotEmpty) return row;
  if (seriesPosterItem != null) {
    final s = resolveCatalogPosterUri(client, seriesPosterItem);
    if (s != null && s.isNotEmpty) return s;
  }
  return null;
}

int _rootInt(dynamic v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse('$v') ?? 0;
}

/// Library root for `playlist.m3u` when [libraryRoot] is missing or invalid.
int? rootForSeasonPlaylist(
  int? libraryRoot,
  List<Map<String, dynamic>> episodes,
) {
  if (libraryRoot != null && libraryRoot > 0) return libraryRoot;
  if (episodes.isNotEmpty) {
    final r = _rootInt(episodes.first['root']);
    if (r > 0) return r;
  }
  return null;
}

/// Per-season poster URL (TMDB/TVDB) from any episode row’s `seasonPosters`.
String? _seasonPosterUriFor(
  HomeCinemaClient client,
  int seasonKey,
  List<Map<String, dynamic>> eps,
) =>
    seasonPosterUriForSeason(client, seasonKey, eps);

List<Map<String, String>> _parseTopCastTv(dynamic v) {
  if (v is! List<dynamic>) return [];
  final out = <Map<String, String>>[];
  for (final x in v) {
    if (x is Map) {
      final name = '${x['name'] ?? ''}'.trim();
      final role = '${x['role'] ?? ''}'.trim();
      final profileUrl = '${x['profileUrl'] ?? ''}'.trim();
      final profileLocalKey = '${x['profileLocalKey'] ?? ''}'.trim();
      if (name.isNotEmpty) {
        out.add({
          'name': name,
          'role': role,
          'profileUrl': profileUrl,
          'profileLocalKey': profileLocalKey,
        });
      }
    }
  }
  return out;
}

List<Map<String, String>> _tvHubCast(List<Map<String, dynamic>> eps) {
  for (final e in eps) {
    final c = _parseTopCastTv(e['topCast']);
    if (c.isNotEmpty) return c.length > 16 ? c.sublist(0, 16) : c;
  }
  return [];
}

/// Show hub: hero (poster + stats) and a grid of season cards (Plex-style).
/// Refetches the catalog on open so TV stays in sync with the server like movie rows.
class TvShowHubScreen extends StatefulWidget {
  const TvShowHubScreen({
    super.key,
    required this.client,
    required this.showTitle,
    required this.episodes,
    this.libraryRoot,
    this.tmdbTvId,
    /// Matches [_seasonSortKey] for an episode in that season (e.g. `6` for Season 6).
    this.initialSeasonSortKey,
    this.initialWatchEntries,
  });

  final HomeCinemaClient client;
  final String showTitle;
  final List<Map<String, dynamic>> episodes;
  final int? libraryRoot;
  final int? tmdbTvId;
  final int? initialSeasonSortKey;
  /// Seed watch overlays before the first `playback-progress` GET returns.
  final List<Map<String, dynamic>>? initialWatchEntries;

  @override
  State<TvShowHubScreen> createState() => _TvShowHubScreenState();
}

class _TvShowHubScreenState extends State<TvShowHubScreen>
    with RouteAware, WidgetsBindingObserver {
  late List<Map<String, dynamic>> _episodes;
  bool _syncing = false;
  bool _translateBusy = false;
  Set<MetadataTranslateScope> _translateScopes = {};
  bool _translateCapsAvailable = false;
  int _selectedSeasonTab = 0;
  /// Episode grid season — lags [_selectedSeasonTab] until chrome settles.
  int _contentSeasonTab = 0;
  Color? _screenAccent;
  final BrowseGridController _episodeGridController = BrowseGridController();
  SeasonTransitionPhase _seasonTransitionPhase = SeasonTransitionPhase.idle;
  int _visibleEpisodeCount = 0;
  double _episodeGridHeight = 320;
  Timer? _seasonTransitionTimer;
  PlaybackProgressIndex _watchIndex = PlaybackProgressIndex.fromEntries(const []);
  late final PlaybackProgressRepository _progressRepo =
      playbackProgressRepository(widget.client);
  PageRoute<dynamic>? _routeAwareSubscribed;
  Timer? _watchProgressRefreshTimer;
  PlaybackPreferences _playbackPrefs = const PlaybackPreferences();
  MediaStreamsSnapshot? _mediaStreams;
  bool _mediaStreamsLoading = false;
  String? _mediaStreamsError;
  int _mediaStreamsToken = 0;
  bool _castInFlight = false;
  String? _fetchedSeriesBackdropUrl;
  bool _seriesBackdropLoading = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _progressRepo.addListener(_onGlobalPlaybackProgressChanged);
    playbackProgressStore.addListener(_onGlobalPlaybackProgressChanged);
    final storeList = playbackProgressStore.value;
    final seed = widget.initialWatchEntries;
    if (storeList.isNotEmpty) {
      _watchIndex = PlaybackProgressIndex.fromEntries(storeList);
    } else if (seed != null && seed.isNotEmpty) {
      _watchIndex = PlaybackProgressIndex.fromEntries(seed);
    }
    _episodes = _episodesWithHubRoot(
      widget.episodes
          .map((e) => Map<String, dynamic>.from(e))
          .toList(),
    );
    unawaited(_loadSeriesHeroBackdrop());
    final want = widget.initialSeasonSortKey;
    if (want != null) {
      final seasons = <int, List<Map<String, dynamic>>>{};
      for (final e in _episodes) {
        seasons.putIfAbsent(_seasonSortKey(e), () => []).add(e);
      }
      final keys = seasons.keys.toList()..sort();
      final ix = keys.indexOf(want);
      if (ix >= 0) {
        _selectedSeasonTab = ix;
        _contentSeasonTab = ix;
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_bootstrapHub());
    });
  }

  int? get _hubRootFallback {
    final lr = widget.libraryRoot;
    if (lr != null && lr > 0) return lr;
    for (final e in _episodes) {
      final r = playbackProgressRootFromItem(e);
      if (r > 0) return r;
    }
    return null;
  }

  Future<void> _bootstrapHub() async {
    unawaited(_loadWatchProgress());
    if (!mounted) return;
    unawaited(_syncFromServer());
    unawaited(_loadTranslateCapabilities());
    // Accent sampling from posters removed (UI hang risk). Keep shell theme.
    unawaited(_loadHubPlaybackState());
    _scheduleWatchProgressRefresh();
  }

  List<Map<String, dynamic>> _episodesWithHubRoot(
    List<Map<String, dynamic>> raw,
  ) {
    final hubRoot = widget.libraryRoot;
    return dedupeTvHubEpisodes(
      raw.map((e) {
        final row = repairTvCatalogItem(e);
        if (hubRoot != null && hubRoot > 0) {
          final r = row['root'];
          final ri = r is int ? r : (r is num ? r.toInt() : 0);
          if (ri <= 0) row['root'] = hubRoot;
        }
        return row;
      }).toList(),
    );
  }

  void _scheduleWatchProgressRefresh() {
    _watchProgressRefreshTimer?.cancel();
    _watchProgressRefreshTimer = Timer(const Duration(seconds: 2), () {
      if (!mounted) return;
      unawaited(_loadWatchProgress());
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _progressRepo.removeListener(_onGlobalPlaybackProgressChanged);
    playbackProgressStore.removeListener(_onGlobalPlaybackProgressChanged);
    homeCinemaRouteObserver.unsubscribe(this);
    _watchProgressRefreshTimer?.cancel();
    _seasonTransitionTimer?.cancel();
    _episodeGridController.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PageRoute<dynamic> && route != _routeAwareSubscribed) {
      homeCinemaRouteObserver.unsubscribe(this);
      homeCinemaRouteObserver.subscribe(this, route);
      _routeAwareSubscribed = route;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_loadWatchProgress());
    }
  }

  @override
  void didPopNext() {
    unawaited(_loadWatchProgress());
  }

  void _onGlobalPlaybackProgressChanged() {
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _watchIndex = _progressRepo.entries.isNotEmpty
          ? _progressRepo.index
          : PlaybackProgressIndex.fromEntries(playbackProgressStore.value);
    });
  }

  Future<void> _loadWatchProgress() async {
    try {
      await _progressRepo.refreshFromServer();
      if (!mounted) return;
      setState(() {
        _watchIndex = _progressRepo.index;
      });
    } catch (e) {
      debugPrint('TvShowHubScreen._loadWatchProgress: $e');
    }
  }

  /// Fetch first TVDB Background when catalog rows only have banners or episode stills.
  Future<void> _loadSeriesHeroBackdrop() async {
    if (tvShowEpisodesHaveSeriesBackground(_episodes)) return;
    final tvdbId = inferTvdbSeriesIdFromEpisodes(_episodes);
    if (tvdbId == null || tvdbId.isEmpty) return;
    if (_seriesBackdropLoading) return;
    if (mounted) {
      setState(() => _seriesBackdropLoading = true);
    } else {
      _seriesBackdropLoading = true;
    }
    try {
      String? acquired;

      acquired = await _fetchVerifiedHeroFromTvSeriesBackdropApi(tvdbId);
      acquired ??= await _fetchVerifiedHeroFromDetailBundle();
      acquired ??= await _fetchVerifiedHeroFromMetadataRefresh();

      if (!mounted) return;
      if (acquired != null) {
        setState(() => _fetchedSeriesBackdropUrl = acquired);
      }
    } finally {
      if (mounted) {
        setState(() => _seriesBackdropLoading = false);
      } else {
        _seriesBackdropLoading = false;
      }
    }
  }

  Future<String?> _fetchVerifiedHeroFromTvSeriesBackdropApi(
    String tvdbId,
  ) async {
    try {
      final j = await widget.client.libraryTvSeriesBackdrop(tvdbId: tvdbId);
      if (j['ok'] != true) return null;
      return verifyAndPickTvHeroDisplayUri(
        widget.client,
        backdropUrl: j['backdropUrl'] is String ? j['backdropUrl'] as String : null,
        backdropLocalKey: j['backdropLocalKey'] is String
            ? j['backdropLocalKey'] as String
            : null,
      );
    } catch (_) {
      return null;
    }
  }

  Future<String?> _fetchVerifiedHeroFromDetailBundle() async {
    if (_episodes.isEmpty) return null;
    final ep = _episodes.first;
    final rel = '${ep['path'] ?? ''}'.trim();
    if (rel.isEmpty) return null;
    try {
      final bundle = await widget.client.libraryItemDetailBundle(
        rel,
        root: _rootInt(ep['root']),
        refreshMeta: false,
        requestTimeout: HomeCinemaClient.metadataQueryTimeout,
      );
      final hero = bundle['seriesHeroBackdrop'];
      if (hero is Map) {
        final row = Map<String, dynamic>.from(hero);
        if (row['acquired'] == true) {
          final uri = await verifyAndPickTvHeroDisplayUri(
            widget.client,
            backdropUrl:
                row['backdropUrl'] is String ? row['backdropUrl'] as String : null,
            backdropLocalKey: row['backdropLocalKey'] is String
                ? row['backdropLocalKey'] as String
                : null,
          );
          if (uri != null) return uri;
        }
      }
      final meta = bundle['meta'];
      if (meta is Map) {
        final row = Map<String, dynamic>.from(meta);
        return verifyAndPickTvHeroDisplayUri(
          widget.client,
          backdropUrl:
              row['backdropUrl'] is String ? row['backdropUrl'] as String : null,
          backdropLocalKey: row['backdropLocalKey'] is String
              ? row['backdropLocalKey'] as String
              : null,
        );
      }
    } catch (_) {}
    return null;
  }

  Future<String?> _fetchVerifiedHeroFromMetadataRefresh() async {
    if (_episodes.isEmpty) return null;
    final ep = _episodes.first;
    final rel = '${ep['path'] ?? ''}'.trim();
    if (rel.isEmpty) return null;
    try {
      final meta = await widget.client.libraryMetadata(
        rel,
        root: _rootInt(ep['root']),
        refresh: true,
        requestTimeout: HomeCinemaClient.metadataQueryTimeout,
      );
      return verifyAndPickTvHeroDisplayUri(
        widget.client,
        backdropUrl:
            meta['backdropUrl'] is String ? meta['backdropUrl'] as String : null,
        backdropLocalKey: meta['backdropLocalKey'] is String
            ? meta['backdropLocalKey'] as String
            : null,
      );
    } catch (_) {
      return null;
    }
  }

  RelativeRect? _secondaryTapMenuAnchor(
    BuildContext context,
    TapUpDetails details,
  ) {
    final overlay = Overlay.of(context).context.findRenderObject();
    if (overlay is! RenderBox) return null;
    final overlaySize = overlay.size;
    return RelativeRect.fromRect(
      Rect.fromPoints(
        details.globalPosition,
        details.globalPosition,
      ),
      Offset.zero & overlaySize,
    );
  }

  Future<void> _showWatchStatusMenu(
    BuildContext context,
    TapUpDetails details, {
    required String layerLabel,
    required List<MarkPlayedTarget> targets,
  }) async {
    final anchor = _secondaryTapMenuAnchor(context, details);
    if (anchor == null) return;
    final choice = await showMenu<String>(
      context: context,
      position: anchor,
      items: kWatchStatusMenuItems,
    );
    if (!context.mounted) return;
    if (choice == 'mark_played') {
      await runMarkAsPlayedAction(
        context,
        client: widget.client,
        layerLabel: layerLabel,
        targets: targets,
        onProgressChanged: _loadWatchProgress,
      );
    } else if (choice == 'mark_unplayed') {
      await runMarkAsUnplayedAction(
        context,
        client: widget.client,
        layerLabel: layerLabel,
        targets: targets,
        onProgressChanged: _loadWatchProgress,
      );
    }
  }

  Future<void> _markEntireShowPlayed() async {
    await runMarkAsPlayedAction(
      context,
      client: widget.client,
      layerLabel: widget.showTitle,
      targets: markPlayedTargetsFromEpisodes(_episodes),
      onProgressChanged: _loadWatchProgress,
    );
  }

  Future<void> _quickPlaySeason(List<Map<String, dynamic>> seasonEps) async {
    final pick = pickEpisodeForSeasonQuickPlay(seasonEps, _watchIndex);
    if (pick == null || !mounted) return;
    await openTvEpisodeQuickPlay(
      context,
      client: widget.client,
      episode: pick.episode,
      resumePositionSec: pick.resumePositionSec,
      onPlayerClosed: () => unawaited(_loadWatchProgress()),
    );
  }

  Future<void> _quickPlayEpisode(Map<String, dynamic> ep) async {
    if (!mounted) return;
    await openTvEpisodeQuickPlay(
      context,
      client: widget.client,
      episode: ep,
      resumePositionSec: resumePositionSecForEpisodeQuickPlay(_watchIndex, ep),
      onPlayerClosed: () => unawaited(_loadWatchProgress()),
    );
  }

  Map<int, List<Map<String, dynamic>>> _episodesBySeason() {
    final seasons = <int, List<Map<String, dynamic>>>{};
    for (final e in _episodes) {
      seasons.putIfAbsent(_seasonSortKey(e), () => []).add(e);
    }
    return seasons;
  }

  List<int> _sortedSeasonKeys(Map<int, List<Map<String, dynamic>>> seasons) =>
      seasons.keys.toList()..sort();

  TvQuickPlayPick? _hubFocusPick() {
    final seasons = _episodesBySeason();
    final keys = _sortedSeasonKeys(seasons);
    if (keys.isEmpty) return null;
    final tabI = _selectedSeasonTab.clamp(0, keys.length - 1);
    final eps = seasons[keys[tabI]] ?? const [];
    return pickEpisodeForSeasonQuickPlay(eps, _watchIndex);
  }

  Future<void> _loadHubPlaybackState() async {
    final pick = _hubFocusPick();
    if (pick == null) return;
    final store = PlaybackPreferencesStore(widget.client.base);
    final prefs =
        await store.loadForItem(pick.episode) ?? const PlaybackPreferences();
    if (!mounted) return;
    setState(() => _playbackPrefs = prefs);
    await _probeHubMediaStreams(pick.episode);
  }

  Future<void> _probeHubMediaStreams(Map<String, dynamic> episode) async {
    final rel =
        _playbackPrefs.effectiveRelativePath('${episode['path'] ?? ''}');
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
        root: _rootInt(episode['root']),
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

  Future<void> _onHubPlaybackPrefsChanged(PlaybackPreferences next) async {
    final pick = _hubFocusPick();
    if (pick == null) return;
    setState(() => _playbackPrefs = next);
    await PlaybackPreferencesStore(widget.client.base)
        .saveForItem(pick.episode, next);
    if (mounted) unawaited(_probeHubMediaStreams(pick.episode));
  }

  Future<void> _playFocusEpisode({
    PlaybackTransportHint hint = PlaybackTransportHint.direct,
  }) async {
    final pick = _hubFocusPick();
    if (pick == null || !mounted) return;
    final ep = pick.episode;
    final rel = _playbackPrefs.effectiveRelativePath('${ep['path'] ?? ''}');
    if (rel.isEmpty) return;
    await openHomeCinemaPlayback(
      context,
      client: widget.client,
      root: _rootInt(ep['root']),
      relativePath: rel,
      catalogSnapshot: ep,
      playbackPreferences: _playbackPrefs,
      playbackTransportHint: hint,
      resumePositionSec: pick.resumePositionSec,
      onPlayerClosed: () => unawaited(_loadWatchProgress()),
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
  }

  Future<void> _playFocusEpisodeOnTv() async {
    if (_castInFlight || !mounted) return;
    final pick = _hubFocusPick();
    if (pick == null) return;
    final ep = pick.episode;
    final rel = '${ep['path'] ?? ''}'.trim();
    if (rel.isEmpty) return;
    final root = _rootInt(ep['root']);
    setState(() => _castInFlight = true);
    try {
      final title = '${ep['title'] ?? rel.split('/').last}'.trim();
      final resumeSec = await castResumeSecForPlayback(
        widget.client,
        root: root,
        relativePath: rel,
      );
      final dur = (ep['durationSec'] as num?)?.toDouble();
      await runPlayOnTv(
        context,
        widget.client,
        root: root,
        relativePath: rel,
        title: title,
        subtitle: (ep['episodeTitle'] as String?)?.trim(),
        posterUrl: resolveCatalogPosterUri(widget.client, ep),
        resumeSec: resumeSec,
        durationSec: dur != null && dur > 0 ? dur : null,
        catalogMeta: ep,
      );
    } finally {
      if (mounted) setState(() => _castInFlight = false);
    }
  }

  bool get _episodeInteractionsEnabled =>
      _seasonTransitionPhase == SeasonTransitionPhase.idle ||
      _seasonTransitionPhase == SeasonTransitionPhase.fadeOut;

  /// Season chips stay tappable; only episode tiles gate on cascade/load.
  bool get _seasonChipInteractionsEnabled => true;

  double _estimateEpisodeGridHeight(
    BuildContext context,
    int episodeCount,
    double tileCross,
    double mainExtent,
    double gutter,
    double gridPad,
  ) {
    if (episodeCount == 0) return mainExtent;
    final viewportW = MediaQuery.sizeOf(context).width - gridPad * 2;
    final cols =
        (viewportW / (tileCross + gutter)).floor().clamp(1, episodeCount);
    final rows = (episodeCount / cols).ceil();
    return rows * mainExtent + (rows - 1) * gutter + 8 + AppSpacing.pageBottom;
  }

  void _onSeasonTabSelected(
    int tabI,
    List<Map<String, dynamic>> seasonEpisodes,
    Map<String, dynamic>? heroPosterItem,
  ) {
    if (tabI == _selectedSeasonTab) return;

    final sorted = List<Map<String, dynamic>>.from(seasonEpisodes);
    sorted.sort((a, b) {
      final ea = _episodeNum(a) ?? 9999;
      final eb = _episodeNum(b) ?? 9999;
      if (ea != eb) return ea.compareTo(eb);
      return _compareTitle(a, b);
    });

    LibraryUserPriorityGate.instance.bumpInteraction();
    InteractionPauseController.instance.pauseUntilSettled(
      InteractionKind.user,
      duration: kTvSeasonFadeOutDuration,
    );

    _seasonTransitionTimer?.cancel();
    // Chrome first: chip highlight updates immediately; grid stays on content season.
    setState(() {
      _selectedSeasonTab = tabI;
      _seasonTransitionPhase = SeasonTransitionPhase.fadeOut;
    });

    _seasonTransitionTimer = Timer(kTvSeasonFadeOutDuration, () {
      if (!mounted) return;
      if (_selectedSeasonTab != tabI) return;
      // Keep prior season painted while thumbs resolve; content tab switches at cascade.
      setState(() => _seasonTransitionPhase = SeasonTransitionPhase.loading);
      unawaited(
        _precacheSeasonEpisodesAndCascade(sorted, heroPosterItem, tabI),
      );
    });
  }

  Future<void> _precacheSeasonEpisodesAndCascade(
    List<Map<String, dynamic>> episodes,
    Map<String, dynamic>? heroPosterItem,
    int targetTab,
  ) async {
    var i = 0;
    for (final ep in episodes) {
      if (!mounted) return;
      if (_selectedSeasonTab != targetTab) return;
      final thumb = episodeThumbUri(widget.client, ep, heroPosterItem);
      if (thumb != null && thumb.isNotEmpty) {
        try {
          await precacheImage(NetworkImage(thumb), context);
        } catch (_) {
          /* offline or blocked host */
        }
      }
      i++;
      if (i % 3 == 0) {
        await yieldToMain();
      }
    }
    if (!mounted) return;
    if (_selectedSeasonTab != targetTab) return;
    setState(() {
      _contentSeasonTab = targetTab;
      _visibleEpisodeCount = 0;
      _seasonTransitionPhase = SeasonTransitionPhase.cascadeIn;
    });
    _beginEpisodeCascade(episodes.length);
  }

  void _beginEpisodeCascade(int episodeCount) {
    _seasonTransitionTimer?.cancel();
    if (episodeCount <= 0) {
      if (mounted) {
        setState(() => _seasonTransitionPhase = SeasonTransitionPhase.idle);
      }
      return;
    }
    final staggerMs = (kTvEpisodeCascadeMaxStaggerMs / episodeCount)
        .ceil()
        .clamp(1, kTvEpisodeCascadeStagger.inMilliseconds);
    final stagger = Duration(milliseconds: staggerMs);
    var revealed = 0;
    void revealNext() {
      if (!mounted) return;
      revealed++;
      setState(() => _visibleEpisodeCount = revealed);
      if (revealed >= episodeCount) {
        setState(() => _seasonTransitionPhase = SeasonTransitionPhase.idle);
        unawaited(_loadHubPlaybackState());
        return;
      }
      _seasonTransitionTimer = Timer(stagger, revealNext);
    }

    revealNext();
  }

  double _episodeTileOpacity(int index) {
    switch (_seasonTransitionPhase) {
      case SeasonTransitionPhase.idle:
        return 1;
      case SeasonTransitionPhase.fadeOut:
        return 1;
      case SeasonTransitionPhase.loading:
        return 0.45;
      case SeasonTransitionPhase.cascadeIn:
        return index < _visibleEpisodeCount ? 1 : 0;
    }
  }

  Future<void> _loadTranslateCapabilities() async {
    final caps = await fetchTranslateCapabilities(widget.client);
    if (!mounted) return;
    setState(() {
      _translateCapsAvailable = translateCapabilitiesAvailable(caps);
      _translateScopes = defaultTranslateScopesFromCapabilities(caps);
    });
  }

  /// Poster/path-only slim stubs lack titles/stills — must not stick the hub.
  bool _episodesLookThin(List<Map<String, dynamic>> eps) {
    if (eps.isEmpty) return true;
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

  List<Map<String, dynamic>> _sortHubEpisodes(
    List<Map<String, dynamic>> filtered,
  ) {
    final unique = dedupeTvHubEpisodes(filtered);
    unique.sort((a, b) {
      final sa = _seasonSortKey(a);
      final sb = _seasonSortKey(b);
      if (sa != sb) return sa.compareTo(sb);
      final ea = _episodeNum(a) ?? 9999;
      final eb = _episodeNum(b) ?? 9999;
      if (ea != eb) return ea.compareTo(eb);
      return _compareTitle(a, b);
    });
    return unique;
  }

  Future<List<Map<String, dynamic>>> _fetchHubEpisodesFatBrowse({
    required String wantShow,
    required int? tid,
    required int? lr,
  }) async {
    if (wantShow.length < 2) return const [];
    final raw = await widget.client.libraryBrowse(
      category: 'tv',
      searchQuery: wantShow,
      slim: false,
      limit: 30,
    );
    final hubs = parseLibraryBrowseRows(raw);
    Map<String, dynamic>? match;
    for (final r in hubs) {
      if ('${r['title'] ?? ''}'.trim().toLowerCase() !=
          wantShow.toLowerCase()) {
        continue;
      }
      if (lr != null && lr > 0) {
        final hubRootRaw = r['_tvHubRoot'];
        final hubRoot = hubRootRaw is int
            ? hubRootRaw
            : (hubRootRaw is num ? hubRootRaw.toInt() : 0);
        if (hubRoot > 0 && hubRoot != lr) continue;
      }
      match = r;
      break;
    }
    match ??= hubs.isNotEmpty ? hubs.first : null;
    if (match == null) return const [];
    final rawEps = match['_tvHubEpisodes'];
    if (rawEps is! List) return const [];
    final filtered = <Map<String, dynamic>>[];
    for (final it in rawEps) {
      if (it is! Map) continue;
      final row = repairTvCatalogItem(Map<String, dynamic>.from(it));
      if (tvEpisodeBelongsToShowHub(
        row,
        wantShow,
        tmdbTvId: tid,
        libraryRoot: lr,
      )) {
        filtered.add(row);
      }
    }
    return _sortHubEpisodes(filtered);
  }

  Future<void> _syncFromServer() async {
    if (!mounted) return;
    setState(() => _syncing = true);
    try {
      final lr = widget.libraryRoot;
      final tid = widget.tmdbTvId;
      final wantShow = widget.showTitle.trim();
      var unique = <Map<String, dynamic>>[];
      // Prefer scoped show-episodes; fall back to fat browse (RN parity) when
      // the API is missing or returns poster/path-only slim stubs.
      try {
        final scoped = await widget.client.libraryTvShowEpisodes(
          tmdbTvId: tid,
          showTitle: wantShow.isEmpty ? null : wantShow,
          root: lr,
        );
        final rawItems = scoped['items'];
        final filtered = <Map<String, dynamic>>[];
        if (rawItems is List) {
          for (final it in rawItems) {
            if (it is! Map) continue;
            final row = repairTvCatalogItem(Map<String, dynamic>.from(it));
            if (tvEpisodeBelongsToShowHub(
              row,
              wantShow,
              tmdbTvId: tid,
              libraryRoot: lr,
            )) {
              filtered.add(row);
            }
          }
        }
        unique = _sortHubEpisodes(filtered);
      } catch (_) {
        unique = const [];
      }
      if (unique.isEmpty || _episodesLookThin(unique)) {
        try {
          unique = await _fetchHubEpisodesFatBrowse(
            wantShow: wantShow,
            tid: tid,
            lr: lr,
          );
        } catch (_) {
          /* keep whatever we have */
        }
      }
      if (mounted) {
        setState(() {
          if (unique.isNotEmpty && !_episodesLookThin(unique)) {
            _episodes = _episodesWithHubRoot(unique);
            if (tvShowEpisodesHaveSeriesBackground(unique)) {
              _fetchedSeriesBackdropUrl = null;
            }
            final keys = _episodes.map(_seasonSortKey).toSet().toList()..sort();
            final want = widget.initialSeasonSortKey;
            if (want != null) {
              final ix = keys.indexOf(want);
              if (ix >= 0) {
                _selectedSeasonTab = ix;
                _contentSeasonTab = ix;
              } else if (_selectedSeasonTab >= keys.length) {
                _selectedSeasonTab = 0;
                _contentSeasonTab = 0;
              }
            } else if (_selectedSeasonTab >= keys.length) {
              _selectedSeasonTab = 0;
              _contentSeasonTab = 0;
            } else if (_contentSeasonTab >= keys.length) {
              _contentSeasonTab = _selectedSeasonTab.clamp(0, keys.length - 1);
            }
          }
        });
        unawaited(_loadHubPlaybackState());
        if (!tvShowEpisodesHaveSeriesBackground(_episodes) &&
            _fetchedSeriesBackdropUrl == null) {
          unawaited(_loadSeriesHeroBackdrop());
        }
      }
    } catch (_) {
      /* keep seeded list */
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  int? _inferTmdbFromEpisodes(List<Map<String, dynamic>> eps) {
    for (final e in eps) {
      final id = e['tmdbId'];
      if (id is num && id > 0) return id.toInt();
    }
    return null;
  }

  int _apiSeasonForPlaylistKey(int seasonKey) =>
      seasonKey < 0 ? 0 : seasonKey;

  Future<void> _launchHubSeasonPlaylist(
    BuildContext context, {
    required bool useVlc,
    required int seasonKey,
  }) async {
    final tid = widget.tmdbTvId ?? _inferTmdbFromEpisodes(_episodes);
    if (tid == null || tid < 1) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Need a TMDB match to build a season playlist.'),
        ),
      );
      return;
    }
    final season = _apiSeasonForPlaylistKey(seasonKey);
    try {
      final ok = useVlc
          ? await launchTvSeasonPlaylistInVlc(
              widget.client,
              tmdbId: tid,
              season: season,
              root: rootForSeasonPlaylist(widget.libraryRoot, _episodes),
            )
          : await launchTvSeasonPlaylistInMpv(
              widget.client,
              tmdbId: tid,
              season: season,
              root: rootForSeasonPlaylist(widget.libraryRoot, _episodes),
            );
      if (!context.mounted) return;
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
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Playlist failed: $e')),
      );
    }
  }

  Map<String, dynamic> _hubTranslateItem() {
    final overview = bestTvShowOverviewFromEpisodes(_episodes);
    return {
      'kind': 'tv',
      'category': 'tv',
      'tvShowTitle': widget.showTitle,
      if (widget.tmdbTvId != null) 'tmdbId': widget.tmdbTvId,
      if (overview != null) 'overview': overview,
    };
  }

  Future<void> _runTranslate(
    MetadataTranslateScope scope, {
    int? seasonNumber,
    String? episodePath,
    int? episodeRoot,
    int? episodeNumber,
  }) async {
    if (_episodes.isEmpty) return;
    final tid = widget.tmdbTvId ?? _inferTmdbFromEpisodes(_episodes);
    final root =
        episodeRoot ?? rootForSeasonPlaylist(widget.libraryRoot, _episodes) ?? 0;
    final showTitle = widget.showTitle.trim();
    if (scope != MetadataTranslateScope.episode &&
        (tid == null || tid < 1) &&
        showTitle.isEmpty) {
      return;
    }
    if (mounted) setState(() => _translateBusy = true);
    try {
      final ok = await translateMetadataToEnglish(
        context,
        client: widget.client,
        root: root,
        scope: scope,
        path: episodePath,
        tmdbTvId: tid,
        showTitle: showTitle.isNotEmpty ? showTitle : null,
        seasonNumber: seasonNumber,
        episodeNumber: episodeNumber,
        onFieldsUpdated: (fields, {source, catalogRevision}) {
          if (!mounted) return;
          setState(() {
            _episodes = _episodes.map((e) {
              if (scope == MetadataTranslateScope.season &&
                  seasonNumber != null &&
                  _seasonSortKey(e) != seasonNumber) {
                return e;
              }
              if (scope == MetadataTranslateScope.episode &&
                  episodePath != null &&
                  '${e['path'] ?? ''}' != episodePath) {
                return e;
              }
              final copy = Map<String, dynamic>.from(e);
              for (final key in [
                'tvShowTitle',
                'title',
                'overview',
                'tagline',
                'episodeTitle',
                'episodeOverview',
              ]) {
                final v = fields[key];
                if (v is String && v.trim().isNotEmpty) {
                  copy[key] = v.trim();
                }
              }
              return copy;
            }).toList();
          });
        },
      );
      if (ok &&
          mounted &&
          (scope == MetadataTranslateScope.show ||
              scope == MetadataTranslateScope.season)) {
        unawaited(_syncFromServer());
      }
    } finally {
      if (mounted) setState(() => _translateBusy = false);
    }
  }

  Set<MetadataTranslateScope> _hubAvailableTranslateScopes() {
    if (!_translateCapsAvailable) return {};
    return tvShowHubTranslateScopes(
      _hubTranslateItem(),
      _translateScopes,
      _episodes,
    );
  }

  void _onHubTranslateScopeSelected(MetadataTranslateScope scope) {
    final seasons = <int, List<Map<String, dynamic>>>{};
    for (final e in _episodes) {
      seasons.putIfAbsent(_seasonSortKey(e), () => []).add(e);
    }
    final seasonKeys = seasons.keys.toList()..sort();
    final tabI = seasonKeys.isEmpty
        ? 0
        : _selectedSeasonTab.clamp(0, seasonKeys.length - 1);
    final selectedSeason = seasonKeys.isEmpty ? null : seasonKeys[tabI];
    final seasonEpisodes =
        selectedSeason != null ? seasons[selectedSeason]! : _episodes;
    final sampleEp =
        seasonEpisodes.isNotEmpty ? seasonEpisodes.first : _episodes.first;

    switch (scope) {
      case MetadataTranslateScope.show:
        unawaited(_runTranslate(MetadataTranslateScope.show));
      case MetadataTranslateScope.season:
        if (selectedSeason != null) {
          unawaited(
            _runTranslate(
              MetadataTranslateScope.season,
              seasonNumber: selectedSeason,
            ),
          );
        }
      case MetadataTranslateScope.episode:
        final path = '${sampleEp['path'] ?? ''}';
        if (path.isEmpty) return;
        unawaited(
          _runTranslate(
            MetadataTranslateScope.episode,
            seasonNumber: catalogSeasonNumber(sampleEp),
            episodePath: path,
            episodeRoot: _rootInt(sampleEp['root']),
            episodeNumber: catalogEpisodeNumber(sampleEp),
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final seasons = <int, List<Map<String, dynamic>>>{};
    for (final e in _episodes) {
      final sk = _seasonSortKey(e);
      seasons.putIfAbsent(sk, () => []).add(e);
    }
    final seasonKeys = seasons.keys.toList()..sort();
    final heroPosterItem = _firstPosterEpisode(widget.client, _episodes);
    final showOverview = bestTvShowOverviewFromEpisodes(_episodes);
    final hubCast = _tvHubCast(_episodes);
    final logoUri = heroPosterItem != null
        ? resolveCatalogLogoUri(widget.client, heroPosterItem)
        : null;
    double? hubVote;
    for (final e in _episodes) {
      final v = e['voteAverage'];
      if (v is num && v > 0) {
        hubVote = v.toDouble();
        break;
      }
    }
    final hubVoteLabel =
        hubVote != null && hubVote > 0 ? hubVote.toStringAsFixed(1) : null;
    final epWord = _episodes.length == 1 ? 'episode' : 'episodes';
    final seaWord = seasonKeys.length == 1 ? 'season' : 'seasons';
    final hubAccent = tvHubAccent(_screenAccent);
    final heroImageUri = bestTvShowHeroImageUri(
      widget.client,
      _episodes,
      fetchedSeriesBackdropUrl: _fetchedSeriesBackdropUrl,
    );
    final resolutionLabel = uniformSeasonResolutionLabel(_episodes);
    final statsParts = <String>[
      '${_episodes.length} $epWord across ${seasonKeys.length} $seaWord',
      if (resolutionLabel != null) resolutionLabel,
    ];
    final focusPick = _hubFocusPick();
    final focusRel = focusPick != null
        ? _playbackPrefs.effectiveRelativePath(
            '${focusPick.episode['path'] ?? ''}',
          )
        : '';
    final selectedSeasonKey = seasonKeys.isEmpty
        ? null
        : seasonKeys[_selectedSeasonTab.clamp(0, seasonKeys.length - 1)];

    final Widget tvEpisodeGridSliver;
    if (seasonKeys.isEmpty) {
      tvEpisodeGridSliver = const SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Center(child: Text('No episodes for this show.')),
        ),
      );
    } else {
      // Grid follows gated content season; chips use [_selectedSeasonTab].
      final tabI = _contentSeasonTab.clamp(0, seasonKeys.length - 1);
      final skSel = seasonKeys[tabI];
      final currentEps = List<Map<String, dynamic>>.from(
        seasons[skSel] ?? [],
      );
      currentEps.sort((a, b) {
        final ea = _episodeNum(a) ?? 9999;
        final eb = _episodeNum(b) ?? 9999;
        if (ea != eb) return ea.compareTo(eb);
        return _compareTitle(a, b);
      });
      final scale = _tvEpisodeGridCaptionScale();
      final gutter = 15.0 * scale;
      final gridPad = AppSpacing.gridOuter * scale;
      final captionPad = 12.0 * scale;
      final titleSize = 15.0 * scale;
      final subSize = 12.0 * scale;
      final tileCross = kTvEpisodePosterGridCrossExtent;
      final stillH = tileCross * 9 / 16;
      // Reserve optional 2-line overview snippet + slop for theme line heights.
      final snippetReserve = 4 * scale + subSize * 1.25 * 2 + 8 * scale;
      final mainExtent = stillH +
          captionPad * 2 +
          titleSize * 2.4 +
          subSize * 3.2 +
          snippetReserve;
      final gridHeight = _estimateEpisodeGridHeight(
        context,
        currentEps.length,
        tileCross,
        mainExtent,
        gutter,
        gridPad,
      );
      if (_seasonTransitionPhase != SeasonTransitionPhase.loading) {
        _episodeGridHeight = gridHeight;
      }

      final cols = browseGridColumnCount(
        maxWidth: MediaQuery.sizeOf(context).width,
        maxCrossAxisExtent: tileCross,
        crossAxisSpacing: gutter,
        horizontalPadding: gridPad,
      );
      _episodeGridController.updateLayout(
        itemCount: currentEps.length,
        columnCount: cols,
      );
      final episodeContent = SliverPadding(
        padding: EdgeInsets.fromLTRB(
          gridPad,
          4,
          gridPad,
          AppSpacing.pageBottom,
        ),
        sliver: SliverGrid(
          gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: tileCross,
            mainAxisExtent: mainExtent,
            crossAxisSpacing: gutter,
            mainAxisSpacing: gutter,
          ),
          delegate: SliverChildBuilderDelegate(
            (context, ei) {
              final ep = currentEps[ei];
              final title = tvEpisodePrimaryTitleForMap(ep);
              final sub = seasonEpisodeSubhead(ep);
              final snippet = episodeOverviewSnippet(ep);
              final thumb = episodeThumbUri(
                widget.client,
                ep,
                heroPosterItem,
              );
              void openEpisodeDetail() {
                unawaited(
                  Navigator.of(context)
                      .push<bool?>(
                    homeCinemaLibraryGateRoute<bool?>(
                      prepare: (ctx) => precacheCatalogPosterForItem(
                        ctx,
                        client: widget.client,
                        item: ep,
                      ),
                      destinationBuilder: (ctx) => CatalogDetailScreen(
                        client: widget.client,
                        item: ep,
                      ),
                    ),
                  ).then((_) => _loadWatchProgress()),
                );
              }
              return RepaintBoundary(
                child: BrowseGridCell(
                  controller: _episodeGridController,
                  index: ei,
                  autofocus: ei == 0,
                  onActivate: openEpisodeDetail,
                  child: ListenableBuilder(
                    listenable: _progressRepo,
                    builder: (context, _) => TvHubEpisodeTile(
                      title: title,
                      subhead: sub,
                      snippet: snippet,
                      thumbUri: thumb,
                      accent: hubAccent,
                      scale: scale,
                      titleSize: titleSize,
                      subSize: subSize,
                      interactionsEnabled: _episodeInteractionsEnabled,
                      opacity: _episodeTileOpacity(ei),
                      watchState: _progressRepo.index.displayForEpisode(
                        ep,
                        fallbackRoot: _hubRootFallback,
                      ),
                      watchAccent: hubAccent,
                      onSecondaryTap: (d) => unawaited(
                        _showWatchStatusMenu(
                          context,
                          d,
                          layerLabel: title,
                          targets: [markPlayedTargetFromCatalogItem(ep)],
                        ),
                      ),
                      onPlay: () => unawaited(_quickPlayEpisode(ep)),
                      onTap: openEpisodeDetail,
                    ),
                  ),
                ),
              );
            },
            childCount: currentEps.length,
          ),
        ),
      );

      tvEpisodeGridSliver = SliverAnimatedOpacity(
        duration: kTvSeasonFadeOutDuration,
        curve: Curves.easeInOut,
        opacity: _seasonTransitionPhase == SeasonTransitionPhase.fadeOut ||
                _seasonTransitionPhase == SeasonTransitionPhase.loading
            ? 0.4
            : 1,
        sliver: episodeContent,
      );
    }

    final heroUnderlay = heroUnderlayFromAccent(_screenAccent);
    final screen = Scaffold(
      backgroundColor: heroUnderlay,
      appBar: AppBar(
        title: Text(
          widget.showTitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: 'Mark show as played',
            onPressed: () => unawaited(_markEntireShowPlayed()),
            icon: const Icon(Icons.check_circle_outline),
          ),
          if (_syncing)
            const Padding(
              padding: EdgeInsets.all(20),
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else
            IconButton(
              tooltip: 'Refresh from server',
              onPressed: () => unawaited(_syncFromServer()),
              icon: const Icon(Icons.refresh),
            ),
        ],
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: heroUnderlay),
          CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TvShowHeroBanner(
                      client: widget.client,
                      imageUrl: heroImageUri,
                      logoUrl: logoUri,
                      title: widget.showTitle,
                      loading: _seriesBackdropLoading && heroImageUri == null,
                      vignetteEndColor: heroUnderlay,
                    ),
                    Transform.translate(
                      offset: const Offset(0, -72),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          DetailMetaStrip(
                            client: widget.client,
                            posterItem: heroPosterItem,
                            posterPlaceholder: TvBrowsePlaceholder(cs: cs),
                            children: [
                              Text(
                                widget.showTitle,
                                style: theme.textTheme.titleLarge?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: cs.onSurface,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                statsParts.join(' · '),
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                              if (showOverview != null) ...[
                                const SizedBox(height: 12),
                                Text(
                                  showOverview,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    height: 1.45,
                                    color: cs.onSurface,
                                  ),
                                  maxLines: 12,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                              if (focusPick != null || focusRel.isNotEmpty) ...[
                                const SizedBox(height: 16),
                                DetailPlaybackStrip(
                                  embedded: true,
                                  playbackOptions: focusRel.isNotEmpty
                                      ? Padding(
                                          padding:
                                              const EdgeInsets.only(bottom: 12),
                                          child: PlaybackOptionsPanel(
                                            catalogRelativePath: focusRel,
                                            preferences: _playbackPrefs,
                                            streams: _mediaStreams,
                                            loadingStreams:
                                                _mediaStreamsLoading,
                                            streamsError: _mediaStreamsError,
                                            dense: true,
                                            onPreferencesChanged: (p) =>
                                                unawaited(
                                              _onHubPlaybackPrefsChanged(p),
                                            ),
                                          ),
                                        )
                                      : null,
                                  children: [
                                    if (focusPick != null)
                                      DetailPlaybackActionButtons(
                                        children: [
                                          FilledButton.icon(
                                            onPressed: () => unawaited(
                                              _playFocusEpisode(),
                                            ),
                                            icon: const Icon(
                                              Icons.play_arrow,
                                              size: 20,
                                            ),
                                            label: const Text(
                                              'Play (direct SFTP)',
                                            ),
                                            style: FilledButton.styleFrom(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 18,
                                                vertical: 10,
                                              ),
                                              visualDensity:
                                                  VisualDensity.compact,
                                            ),
                                          ),
                                          OutlinedButton.icon(
                                            onPressed: () => unawaited(
                                              _playFocusEpisode(
                                                hint: PlaybackTransportHint
                                                    .serverHttp,
                                              ),
                                            ),
                                            icon: const Icon(
                                              Icons.dns_outlined,
                                              size: 18,
                                            ),
                                            label: const Text(
                                              'Play via server stream',
                                            ),
                                            style: OutlinedButton.styleFrom(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 16,
                                                vertical: 10,
                                              ),
                                              visualDensity:
                                                  VisualDensity.compact,
                                            ),
                                          ),
                                          OutlinedButton.icon(
                                            onPressed: _castInFlight
                                                ? null
                                                : () => unawaited(
                                                      _playFocusEpisodeOnTv(),
                                                    ),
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
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 16,
                                                vertical: 10,
                                              ),
                                              visualDensity:
                                                  VisualDensity.compact,
                                            ),
                                          ),
                                        ],
                                      ),
                                    if ((widget.tmdbTvId ??
                                                _inferTmdbFromEpisodes(
                                                  _episodes,
                                                )) !=
                                            null &&
                                        selectedSeasonKey != null) ...[
                                      const SizedBox(height: 10),
                                      Wrap(
                                        spacing: 10,
                                        runSpacing: 8,
                                        children: [
                                          OutlinedButton.icon(
                                            onPressed: () => unawaited(
                                              _launchHubSeasonPlaylist(
                                                context,
                                                useVlc: true,
                                                seasonKey: selectedSeasonKey,
                                              ),
                                            ),
                                            icon: const Icon(
                                              Icons.play_circle_outline,
                                              size: 18,
                                            ),
                                            label: const Text(
                                              'VLC playlist (season)',
                                            ),
                                            style: OutlinedButton.styleFrom(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 14,
                                                vertical: 10,
                                              ),
                                              visualDensity:
                                                  VisualDensity.compact,
                                            ),
                                          ),
                                          OutlinedButton.icon(
                                            onPressed: () => unawaited(
                                              _launchHubSeasonPlaylist(
                                                context,
                                                useVlc: false,
                                                seasonKey: selectedSeasonKey,
                                              ),
                                            ),
                                            icon: const Icon(
                                              Icons.play_arrow,
                                              size: 18,
                                            ),
                                            label: const Text(
                                              'mpv playlist (season)',
                                            ),
                                            style: OutlinedButton.styleFrom(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 14,
                                                vertical: 10,
                                              ),
                                              visualDensity:
                                                  VisualDensity.compact,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ],
                                ),
                              ],
                              if (catalogTvShowSupportsEnglishTranslation(
                                _hubTranslateItem(),
                                _episodes,
                              )) ...[
                                const SizedBox(height: 12),
                                TranslateScopeMenu(
                                  enabled: !_translateBusy,
                                  busy: _translateBusy,
                                  availableScopes:
                                      _hubAvailableTranslateScopes(),
                                  scopeOrder: tvTranslateScopeDisplayOrder,
                                  onScopeSelected:
                                      _onHubTranslateScopeSelected,
                                ),
                              ],
                              if (hubVoteLabel != null) ...[
                                const SizedBox(height: 10),
                                Text(
                                  'TMDB ★ $hubVoteLabel',
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: cs.primary,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                              if (hubCast.isNotEmpty) ...[
                                const SizedBox(height: 12),
                                SizedBox(
                                  height: 132,
                                  child: ListView.separated(
                                    scrollDirection: Axis.horizontal,
                                    itemCount: hubCast.length,
                                    separatorBuilder: (_, __) =>
                                        const SizedBox(width: 12),
                                    itemBuilder: (context, ci) {
                                      final c = hubCast[ci];
                                      final initial = c['name']!.isNotEmpty
                                          ? c['name']![0].toUpperCase()
                                          : '?';
                                      final profileImg =
                                          resolveCatalogCachedImageUri(
                                                widget.client,
                                                c['profileLocalKey']!
                                                        .isNotEmpty
                                                    ? c['profileLocalKey']
                                                    : null,
                                              ) ??
                                              (c['profileUrl']!.isNotEmpty
                                                  ? c['profileUrl']!
                                                  : '');
                                      return SizedBox(
                                        width: 88,
                                        child: Column(
                                          children: [
                                            ClipOval(
                                              child: SizedBox(
                                                width: 72,
                                                height: 72,
                                                child: profileImg.isNotEmpty
                                                    ? Image.network(
                                                        profileImg,
                                                        fit: BoxFit.cover,
                                                        errorBuilder: (
                                                          _,
                                                          __,
                                                          ___,
                                                        ) =>
                                                            ColoredBox(
                                                          color: cs
                                                              .surfaceContainerHighest,
                                                          child: Center(
                                                            child: Text(
                                                              initial,
                                                              style: TextStyle(
                                                                fontWeight:
                                                                    FontWeight
                                                                        .bold,
                                                                color: cs
                                                                    .onSurface,
                                                              ),
                                                            ),
                                                          ),
                                                        ),
                                                      )
                                                    : ColoredBox(
                                                        color: cs
                                                            .surfaceContainerHighest,
                                                        child: Center(
                                                          child: Text(
                                                            initial,
                                                            style: TextStyle(
                                                              fontWeight:
                                                                  FontWeight
                                                                      .bold,
                                                              color:
                                                                  cs.onSurface,
                                                            ),
                                                          ),
                                                        ),
                                                      ),
                                              ),
                                            ),
                                            const SizedBox(height: 6),
                                            Text(
                                              c['name']!,
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              textAlign: TextAlign.center,
                                              style: theme
                                                  .textTheme.labelSmall
                                                  ?.copyWith(
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ],
                                        ),
                                      );
                                    },
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.pageH,
                    12,
                    AppSpacing.pageH,
                    0,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Seasons',
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: cs.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.4,
                        ),
                      ),
                      const SizedBox(height: 10),
                      ListenableBuilder(
                        listenable: _progressRepo,
                        builder: (context, _) {
                          final watchIndex = _progressRepo.entries.isNotEmpty
                              ? _progressRepo.index
                              : _watchIndex;
                          return TvHubSeasonRow(
                            client: widget.client,
                            seasonKeys: seasonKeys,
                            seasons: seasons,
                            allEpisodes: _episodes,
                            selectedTabIndex: _selectedSeasonTab.clamp(
                              0,
                              seasonKeys.length - 1,
                            ),
                            fallbackPosterItem: heroPosterItem,
                            accentColor: hubAccent,
                            interactionsEnabled: _seasonChipInteractionsEnabled,
                            seasonLabel: _seasonHeading,
                            watchIndex: watchIndex,
                            hubRoot: _hubRootFallback,
                            onSeasonSecondaryTap: (d, sk, eps) => unawaited(
                              _showWatchStatusMenu(
                                context,
                                d,
                                layerLabel:
                                    '${widget.showTitle} · ${_seasonHeading(sk)}',
                                targets: markPlayedTargetsFromEpisodes(eps),
                              ),
                            ),
                            onSeasonSelected: (tabI, epsTab) =>
                                _onSeasonTabSelected(
                              tabI,
                              epsTab,
                              heroPosterItem,
                            ),
                            onSeasonPlay: (epsTab) =>
                                unawaited(_quickPlaySeason(epsTab)),
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.pageH,
              16,
              AppSpacing.pageH,
              6,
            ),
            sliver: SliverToBoxAdapter(
              child: Text(
                'Episodes',
                style: theme.textTheme.titleSmall?.copyWith(
                  color: cs.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.4,
                ),
              ),
            ),
          ),
          tvEpisodeGridSliver,
            ],
          ),
        ],
      ),
    );
    if (_screenAccent == null) {
      return BrowseFocusScope(
        gridController: _episodeGridController,
        onBack: () => Navigator.maybePop(context),
        child: HomeCinemaInputHost(
          onSectionJump: LibrarySectionBridge.instance.jumpToSection,
          gridController: _episodeGridController,
          onBack: () => Navigator.maybePop(context),
          child: screen,
        ),
      );
    }
    return Theme(
      data: themeWithPosterAccent(Theme.of(context), _screenAccent!),
      child: BrowseFocusScope(
        gridController: _episodeGridController,
        onBack: () => Navigator.maybePop(context),
        child: HomeCinemaInputHost(
          onSectionJump: LibrarySectionBridge.instance.jumpToSection,
          gridController: _episodeGridController,
          onBack: () => Navigator.maybePop(context),
          child: screen,
        ),
      ),
    );
  }
}

class _TvBrowsePlaceholder extends StatelessWidget {
  const _TvBrowsePlaceholder({required this.cs});

  final ColorScheme cs;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: cs.surfaceContainerLow,
      child: Icon(
        Icons.tv_outlined,
        size: 48,
        color: cs.onSurfaceVariant.withValues(alpha: 0.5),
      ),
    );
  }
}

String? _episodeOverviewSnippet(Map<String, dynamic> ep) {
  final o = ep['episodeOverview'];
  if (o is! String) return null;
  final t = o.trim();
  if (t.length < 8) return null;
  const maxLen = 160;
  if (t.length <= maxLen) return t;
  return '${t.substring(0, maxLen).trim()}…';
}

class TvSeasonDetailScreen extends StatefulWidget {
  const TvSeasonDetailScreen({
    super.key,
    required this.client,
    required this.showTitle,
    required this.seasonLabel,
    required this.seasonKey,
    required this.episodes,
    this.libraryRoot,
    this.tmdbTvId,
  });

  final HomeCinemaClient client;
  final String showTitle;
  final String seasonLabel;
  final int seasonKey;
  final List<Map<String, dynamic>> episodes;
  final int? libraryRoot;
  final int? tmdbTvId;

  @override
  State<TvSeasonDetailScreen> createState() => _TvSeasonDetailScreenState();
}

class _TvSeasonDetailScreenState extends State<TvSeasonDetailScreen> {
  String? _overview;
  bool _loadingOverview = false;
  String? _overviewError;

  int get _playlistSeason => widget.seasonKey < 0 ? 0 : widget.seasonKey;

  int _rootForApi() {
    if (widget.libraryRoot != null && widget.libraryRoot! > 0) {
      return widget.libraryRoot!;
    }
    if (widget.episodes.isNotEmpty) {
      return _rootInt(widget.episodes.first['root']);
    }
    return 0;
  }

  int? get _tmdbShowId {
    if (widget.tmdbTvId != null && widget.tmdbTvId! > 0) {
      return widget.tmdbTvId;
    }
    for (final e in widget.episodes) {
      final id = e['tmdbId'];
      if (id is num && id > 0) return id.toInt();
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    unawaited(_loadSeasonOverview());
  }

  Future<void> _loadSeasonOverview() async {
    final tid = _tmdbShowId;
    final root = _rootForApi();
    if (tid == null || tid < 1 || root < 1) return;
    if (!mounted) return;
    setState(() {
      _loadingOverview = true;
      _overviewError = null;
    });
    try {
      final r = await widget.client.tvSeasonInfo(
        root: root,
        tmdbId: tid,
        season: _playlistSeason,
      );
      if (!mounted) return;
      final ok = r['ok'] == true;
      final ov = r['overview'];
      setState(() {
        _loadingOverview = false;
        if (ok && ov is String && ov.trim().isNotEmpty) {
          _overview = ov.trim();
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingOverview = false;
        _overviewError = '$e';
      });
    }
  }

  Future<void> _launchPlaylistVlc() async {
    final tid = _tmdbShowId;
    if (tid == null || tid < 1) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Need a TMDB match to build a season playlist.'),
        ),
      );
      return;
    }
    try {
      final ok = await launchTvSeasonPlaylistInVlc(
        widget.client,
        tmdbId: tid,
        season: _playlistSeason,
        root: rootForSeasonPlaylist(widget.libraryRoot, widget.episodes),
      );
      if (!mounted) return;
      if (!ok) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not start VLC (is it installed?).'),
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

  Future<void> _launchPlaylistMpv() async {
    final tid = _tmdbShowId;
    if (tid == null || tid < 1) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Need a TMDB match to build a season playlist.'),
        ),
      );
      return;
    }
    try {
      final ok = await launchTvSeasonPlaylistInMpv(
        widget.client,
        tmdbId: tid,
        season: _playlistSeason,
        root: rootForSeasonPlaylist(widget.libraryRoot, widget.episodes),
      );
      if (!mounted) return;
      if (!ok) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not start mpv (is it installed?).'),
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

  void _openEpisodes() {
    final tid = _tmdbShowId;
    Navigator.of(context).push(
      homeCinemaLibraryFadeRoute<void>(
        builder: (ctx) => TvSeasonEpisodesScreen(
          client: widget.client,
          showTitle: widget.showTitle,
          seasonLabel: widget.seasonLabel,
          episodes: widget.episodes
              .map((e) => Map<String, dynamic>.from(e))
              .toList(),
          tmdbShowIdForPlaylist: tid,
          playlistSeasonNumber: tid != null ? _playlistSeason : null,
          libraryRoot: widget.libraryRoot,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final eps = widget.episodes;
    var seasonArt =
        _seasonPosterUriFor(widget.client, widget.seasonKey, eps);
    if (seasonArt == null) {
      final t = _firstPosterEpisode(widget.client, eps);
      seasonArt =
          t != null ? resolveCatalogPosterUri(widget.client, t) : null;
    }
    final overviewFromCatalog = bestTvShowOverviewFromEpisodes(eps);
    final displayOverview = (_overview != null && _overview!.isNotEmpty)
        ? _overview!
        : (overviewFromCatalog ?? '');

    return FadeShellScaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(widget.seasonLabel),
            Text(
              widget.showTitle,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.normal,
                color: cs.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.pageH,
          16,
          AppSpacing.pageH,
          AppSpacing.pageBottom,
        ),
        children: [
          // ListView gives unbounded width to children; without a cap, 2:3
          // poster uses full window width → enormous height.
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 240),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: AspectRatio(
                  aspectRatio: 2 / 3,
                  child: seasonArt != null
                      ? Image.network(
                          seasonArt,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) =>
                              _TvBrowsePlaceholder(cs: cs),
                        )
                      : _TvBrowsePlaceholder(cs: cs),
                ),
              ),
            ),
          ),
          const SizedBox(height: 18),
          if (_loadingOverview)
            const LinearProgressIndicator(minHeight: 3),
          if (_overviewError != null)
            Text(
              'Season details: $_overviewError',
              style: TextStyle(color: cs.error, fontSize: 13),
            ),
          if (displayOverview.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              displayOverview,
              style: theme.textTheme.bodyLarge?.copyWith(height: 1.45),
            ),
          ],
          const SizedBox(height: 22),
          FilledButton.icon(
            onPressed: _openEpisodes,
            icon: const Icon(Icons.grid_view),
            label: const Text('Browse episodes'),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => unawaited(_launchPlaylistVlc()),
                  icon: const Icon(Icons.play_circle_outline),
                  label: const Text('VLC playlist'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => unawaited(_launchPlaylistMpv()),
                  icon: const Icon(Icons.play_arrow),
                  label: const Text('mpv playlist'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class TvSeasonEpisodesScreen extends StatelessWidget {
  const TvSeasonEpisodesScreen({
    super.key,
    required this.client,
    required this.showTitle,
    required this.seasonLabel,
    required this.episodes,
    this.tmdbShowIdForPlaylist,
    this.playlistSeasonNumber,
    this.libraryRoot,
  });

  final HomeCinemaClient client;
  final String showTitle;
  final String seasonLabel;
  final List<Map<String, dynamic>> episodes;
  final int? tmdbShowIdForPlaylist;
  final int? playlistSeasonNumber;
  final int? libraryRoot;

  Future<void> _launchPlaylistFromBar(BuildContext context, bool useVlc) async {
    final tid = tmdbShowIdForPlaylist;
    final sn = playlistSeasonNumber;
    if (tid == null || tid < 1 || sn == null) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Need a TMDB match to build a season playlist.'),
        ),
      );
      return;
    }
    try {
      final ok = useVlc
          ? await launchTvSeasonPlaylistInVlc(
              client,
              tmdbId: tid,
              season: sn,
              root: rootForSeasonPlaylist(libraryRoot, episodes),
            )
          : await launchTvSeasonPlaylistInMpv(
              client,
              tmdbId: tid,
              season: sn,
              root: rootForSeasonPlaylist(libraryRoot, episodes),
            );
      if (!context.mounted) return;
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
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Playlist failed: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final scale = _tvEpisodeGridCaptionScale();
    final gutter = 15.0 * scale;
    final gridPad = AppSpacing.gridOuter * scale;
    final captionPad = 10.0 * scale;
    final titleSize = 15.0 * scale;
    final subSize = 12.0 * scale;
    final tileCross = kTvEpisodePosterGridCrossExtent;
    final stillH = tileCross * 9 / 16;
    final snippetReserve = 4 * scale + subSize * 1.25 * 2 + 8 * scale;
    final mainExtent = stillH +
        captionPad * 2 +
        titleSize * 2.4 +
        subSize * 3.2 +
        snippetReserve;
    final seriesPoster = _firstPosterEpisode(client, episodes);

    final showPlaylist =
        tmdbShowIdForPlaylist != null &&
            tmdbShowIdForPlaylist! > 0 &&
            playlistSeasonNumber != null;

    return FadeShellScaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(seasonLabel),
            Text(
              showTitle,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.normal,
                color: cs.onSurfaceVariant,
              ),
            ),
          ],
        ),
        actions: [
          if (showPlaylist) ...[
            IconButton(
              tooltip: 'Season playlist in VLC',
              onPressed: () =>
                  unawaited(_launchPlaylistFromBar(context, true)),
              icon: const Icon(Icons.play_circle_outline),
            ),
            IconButton(
              tooltip: 'Season playlist in mpv',
              onPressed: () =>
                  unawaited(_launchPlaylistFromBar(context, false)),
              icon: const Icon(Icons.play_arrow),
            ),
          ],
        ],
      ),
      body: episodes.isEmpty
          ? const Center(child: Text('No episodes in this season.'))
          : GridView.builder(
              padding: EdgeInsets.fromLTRB(
                gridPad,
                gridPad,
                gridPad,
                AppSpacing.pageBottom,
              ),
              gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: tileCross,
                mainAxisExtent: mainExtent,
                crossAxisSpacing: gutter,
                mainAxisSpacing: gutter,
              ),
              itemCount: episodes.length,
              itemBuilder: (context, i) {
                final ep = episodes[i];
                final title = tvEpisodePrimaryTitleForMap(ep);
                final sub = seasonEpisodeSubhead(ep);
                final snippet = _episodeOverviewSnippet(ep);
                final thumb = episodeThumbUri(client, ep, seriesPoster);
                return Material(
                  color: cs.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(12),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () {
                      unawaited(
                        Navigator.of(context).push<bool?>(
                          homeCinemaLibraryGateRoute<bool?>(
                            prepare: (ctx) => precacheCatalogPosterForItem(
                              ctx,
                              client: client,
                              item: ep,
                            ),
                            destinationBuilder: (ctx) => CatalogDetailScreen(
                              client: client,
                              item: ep,
                            ),
                          ),
                        ),
                      );
                    },
                    child: Padding(
                      padding: EdgeInsets.all(10 * scale),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: thumb != null
                                  ? Image.network(
                                      thumb,
                                      fit: BoxFit.cover,
                                      errorBuilder: (_, __, ___) =>
                                          _episodeStillPlaceholder(cs),
                                    )
                                  : _episodeStillPlaceholder(cs),
                            ),
                          ),
                          SizedBox(height: 8 * scale),
                          Text(
                            title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                              fontSize: titleSize,
                            ),
                          ),
                          SizedBox(height: 3 * scale),
                          Text(
                            sub,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: cs.onSurfaceVariant,
                              fontSize: subSize,
                            ),
                          ),
                          if (snippet != null) ...[
                            SizedBox(height: 4 * scale),
                            Text(
                              snippet,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontSize: subSize,
                                height: 1.25,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
    );
  }
}

Widget _episodeStillPlaceholder(ColorScheme cs) {
  return ColoredBox(
    color: cs.surfaceContainerHighest,
    child: Center(
      child: Icon(
        Icons.movie_outlined,
        color: cs.onSurfaceVariant.withValues(alpha: 0.45),
        size: 32,
      ),
    ),
  );
}
