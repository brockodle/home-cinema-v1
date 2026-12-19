// Linux/Windows: **embedded libVLC** (dart_vlc) by default — `ssh://` / `sftp://` when configured.
// Optional **mpv** via `HOMECINEMA_PLAYER_ENGINE=mpv` (**media_kit** in-window or sidecar with
// `HOMECINEMA_MPV_SIDECAR=1`). macOS uses media_kit only (no dart_vlc).
// **Open in VLC** hands off to tracked standalone VLC (`--no-one-instance`, credentials from env).

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:dart_vlc/dart_vlc.dart' as vlc;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:media_kit_video/media_kit_video.dart';

import '../api/homecinema_client.dart';
import '../cast/cast_playback.dart';
import '../cast/cast_overlay.dart';
import '../cast/cast_playback_controller.dart';
import '../cast/cast_playback_state.dart';
import '../catalog/cast_display.dart';
import '../catalog/catalog_movie_variants.dart';
import '../catalog/catalog_poster_uri.dart';
import '../catalog/catalog_errored_items_store.dart';
import '../catalog/catalog_path_display.dart';
import '../catalog/catalog_session_cache.dart';
import '../catalog/metadata_rematch_dialog.dart';
import '../catalog/metadata_translate_actions.dart';
import '../catalog/playback_watch_status.dart';
import '../catalog/translate_scope_menu.dart';
import '../catalog/tv_episode_display.dart';
import '../config.dart';
import '../library/library_root.dart';
import '../playback/mpv_sidecar_controller.dart';
import '../playback/music_playback_controller.dart';
import '../playback/open_external_vlc.dart';
import '../playback/playback_transport.dart';
import '../playback/player_vlc_pane.dart';
import '../playback/vlc_x11_sink.dart';
import '../playback/video_frame_layout.dart';
import '../playback/playback_dock.dart';
import '../playback/playback_preferences.dart';
import '../playback/playback_route_tracker.dart';
import '../playback/player_chrome_overlay.dart';
import '../playback/player_navigation.dart';
import '../route_observer.dart';
import '../playback/binge_credit_window.dart';
import '../playback/binge_up_next_overlay.dart';
import '../playback/episode_transition_overlay.dart';
import '../playback/library_player_handoff.dart';
import '../playback/playback_chapter.dart';
import '../playback/player_nerd_stats_overlay.dart';
import '../playback/transport_bar.dart';
import '../playback/tv_next_episode.dart';
import '../system/reveal_in_file_manager.dart';
import '../playback/subdl_subtitle_sheet.dart';
import '../playback/muxed_srt_overlay.dart';
import '../playback/srt_cues.dart';
import '../playback/subtitle_sideload.dart';
import '../playback/subtitle_x11_overlay.dart';
import '../storage/catalog_local_store.dart';
import '../storage/detail_bundle_cache.dart';
import '../storage/direct_play_resolver.dart';
import '../storage/movie_version_split_store.dart';
import '../storage/playback_preferences_store.dart';
import '../widgets/detail/detail_hero_widgets.dart';
import '../widgets/homecinema_remote_image.dart';
import '../widgets/playback_options_panel.dart';
import '../widgets/player_theater_detail_panel.dart';
import '../input/browse_focus_scope.dart';
import '../input/home_cinema_input_host.dart';
import '../input/mpris_playback_service.dart';
import '../system/idle_inhibit.dart';

import '../catalog/playback_remux.dart';

class _PendingNextEpisode {
  const _PendingNextEpisode({
    this.relativePath,
    this.verifyError,
    this.rootId,
    this.displayTitle,
    this.catalogRow,
    this.prefetchedPlayUrl,
    this.prefetchedMeta,
    this.prefetchedChapters = const [],
    this.prefetchedCreditStartSec,
    this.prefetchedCreditFromServer = false,
  });

  final String? relativePath;
  final String? verifyError;
  final int? rootId;
  final String? displayTitle;
  final Map<String, dynamic>? catalogRow;
  final String? prefetchedPlayUrl;
  final Map<String, dynamic>? prefetchedMeta;
  /// Soft Stack chapters/credit from item-detail-bundle (warmed during binge prep).
  final List<PlaybackChapter> prefetchedChapters;
  final double? prefetchedCreditStartSec;
  final bool prefetchedCreditFromServer;

  _PendingNextEpisode copyWith({
    String? relativePath,
    String? verifyError,
    int? rootId,
    String? displayTitle,
    Map<String, dynamic>? catalogRow,
    String? prefetchedPlayUrl,
    Map<String, dynamic>? prefetchedMeta,
    List<PlaybackChapter>? prefetchedChapters,
    double? prefetchedCreditStartSec,
    bool? prefetchedCreditFromServer,
  }) {
    return _PendingNextEpisode(
      relativePath: relativePath ?? this.relativePath,
      verifyError: verifyError ?? this.verifyError,
      rootId: rootId ?? this.rootId,
      displayTitle: displayTitle ?? this.displayTitle,
      catalogRow: catalogRow ?? this.catalogRow,
      prefetchedPlayUrl: prefetchedPlayUrl ?? this.prefetchedPlayUrl,
      prefetchedMeta: prefetchedMeta ?? this.prefetchedMeta,
      prefetchedChapters: prefetchedChapters ?? this.prefetchedChapters,
      prefetchedCreditStartSec:
          prefetchedCreditStartSec ?? this.prefetchedCreditStartSec,
      prefetchedCreditFromServer:
          prefetchedCreditFromServer ?? this.prefetchedCreditFromServer,
    );
  }
}

enum _PlaybackPhase {
  /// Waiting for URL / engine.
  idle,
  preparingStream,
  opening,
  buffering,
  playing,
}

/// Playback for a file under [HomeCinemaClient.libraryBrowse] paths (TMDB/TVDB metadata).
class LibraryPlayerScreen extends StatefulWidget {
  const LibraryPlayerScreen({
    super.key,
    required this.client,
    this.libraryRootId = 0,
    required this.relativePath,
    this.catalogSnapshot,
    this.playbackPreferences,
    this.playbackTransportHint,
    /// Resume from this position (seconds); if null, server progress may be fetched.
    this.resumePositionSec,
    required this.onClose,
    /// Optional: open show hub with a season tab (avoids circular imports).
    this.onOpenTvShowHub,
    /// Optional: open this file’s catalog detail (episode page).
    this.onOpenTvEpisodeDetail,
    this.castOverlayOnly = false,
    this.initialCastState,
  });

  final HomeCinemaClient client;
  final int libraryRootId;
  final String relativePath;
  final Map<String, dynamic>? catalogSnapshot;
  final PlaybackPreferences? playbackPreferences;
  final PlaybackTransportHint? playbackTransportHint;
  final double? resumePositionSec;
  final VoidCallback onClose;
  final Future<void> Function(
    BuildContext context,
    Map<String, dynamic> meta, {
    int? initialSeasonSortKey,
  })? onOpenTvShowHub;
  final Future<void> Function(
    BuildContext context,
    Map<String, dynamic> meta,
  )? onOpenTvEpisodeDetail;
  final bool castOverlayOnly;
  final CastPlaybackState? initialCastState;

  @override
  State<LibraryPlayerScreen> createState() => _LibraryPlayerScreenState();
}

class _LibraryPlayerScreenState extends State<LibraryPlayerScreen> with RouteAware {
  static const double _kNavHeaderBarHeight = 56;
  static const double _kPlayerChromeSectionGap = 24;
  /// Inset for logo, actions, and transport from the video **frame** edges when
  /// letterbox bars are top/bottom only (`lb.left` / `lb.right` are zero).
  static const double _kPlayerChromeHorizontalGutter = 14;
  static const double _kVideoTopLogoMaxHeight = 52;
  /// Inset from the **bottom of the player pane** (clears typical transport + gutter).
  static const double _kMuxedSubtitleWindowBottomInset = 44;
  static const double _kMuxedSubtitleFontSize = 24;
  /// Binge UI / prefetch: only in the last couple seconds of the timeline.
  static const Duration _kBingeLeadIn = Duration(seconds: 2);
  /// After the file reaches the end, hold this long before advancing (credits / fade).
  static const Duration _kBingePostRollHold = Duration(seconds: 8);
  /// Start resolving “next episode” while this much wall time remains.
  static const Duration _kBingePrefetchLead = Duration(seconds: 42);
  static const double _kBingeOverlayAboveTransport = 86;

  final HomeCinemaPlayerEngine _engine = homecinemaPlayerEngine();
  final ValueNotifier<VlcPlaybackTick?> _vlcTick = ValueNotifier(null);
  /// Native decoded size (VLC / mpv) for letterboxing overlay chrome to match video insets.
  final ValueNotifier<Size?> _videoNativeSize = ValueNotifier(null);
  /// Video pane bounds for aligning the root OverlayEntry chrome with setRect gutters.
  final GlobalKey _videoPaneOverlayKey = GlobalKey(debugLabel: 'videoPaneOverlay');

  mk.Player? _mpvPlayer;
  VideoController? _mpvController;
  final List<StreamSubscription<dynamic>> _mpvSubs = [];
  bool _mpvListenersAttached = false;

  vlc.Player? _vlcPlayer;
  void Function()? _vlcReleaseOwnership;

  Map<String, dynamic>? _meta;
  String? _error;
  bool _metaLoading = true;
  bool _metaTranslateBusy = false;
  bool _translateCapsAvailable = false;
  Set<MetadataTranslateScope> _translateScopes = {};
  String? _playUrl;
  /// SFTP/SSH URL when direct play is available for this title.
  String? _resolvedDirectUrl;
  PlaybackTransportHint? _transportOverride;
  /// HTTP Range URL kept for fallback when SFTP direct play fails.
  String? _httpPlaybackUrl;
  bool _sftpHttpFallbackUsed = false;
  bool _httpSftpOfferShown = false;
  DateTime? _httpBufferingSince;
  bool _castInFlight = false;
  bool _castBingeMode = false;
  String? _lastCastErrorSnack;
  int _detailHydrateToken = 0;

  CastPlaybackState? get _castPlayback => castPlaybackController.snapshot.value;

  _PlaybackPhase _playbackPhase = _PlaybackPhase.idle;
  bool _showVideoSurface = false;
  Timer? _surfaceFallback;
  Timer? _progressTimer;
  /// Independent of decoder teardown so NP stays alive across remux / engine switches.
  Timer? _npHeartbeatTimer;
  Timer? _dockUiTimer;

  double? _pendingResumeSec;
  bool _resumeApplied = false;

  /// After one remux attempt we stop (no loop).
  bool _remuxFallbackUsed = false;
  /// Matches server `startSec` for the current remux URL (input timeline offset).
  double _remuxInputStartSec = 0;
  Timer? _directPlaybackWatchdog;
  /// Fills the window with video only (no details column). Not OS exclusive fullscreen.
  bool _videoFullscreen = false;

  /// SD DVDs often report 720×480 storage pixels without SAR in Dart; cycle when needed.
  HomeCinemaSdAspectMode _sdAspectMode = HomeCinemaSdAspectMode.auto;
  HomeCinemaSdAutoHint _sdAutoHint = HomeCinemaSdAutoHint.unknown;
  /// On-demand cropdetect from playback preflight (not catalog-dependent).
  SessionPictureBounds? _sessionPictureBounds;
  bool _sessionPictureProbeSettled = false;

  /// Remount key for embedded decoder (VLC pane or mpv subtree).
  GlobalKey _embeddedDecoderKey = GlobalKey();
  /// Pane-owned X11 sink may show only when the player route is top and uncovered.
  final ValueNotifier<bool> _x11SinkAllowed = ValueNotifier<bool>(true);

  PlayerVlcPaneState? get _vlcPaneState {
    final s = _embeddedDecoderKey.currentState;
    return s is PlayerVlcPaneState ? s : null;
  }

  /// In-video transport chrome (YouTube-style).
  bool _chromeVisible = true;
  /// Last subtitle overlay publish fingerprint — skip identical post-frame churn.
  String? _subtitleOverlayPublishFp;
  Timer? _chromeHideTimer;
  bool _vlcWasPlaying = false;
  /// User tapped pause — distinct from libVLC dropping isPlaying mid-buffer.
  bool _npUserPaused = false;
  bool _mpvWasPlaying = false;
  bool _sidecarWasPlaying = false;

  /// Last stable VLC timeline before libVLC collapses pos/dur to zero at EOF.
  Duration _vlcLastGoodPos = Duration.zero;
  Duration _vlcLastGoodDur = Duration.zero;
  bool _vlcEverPlayed = false;
  /// True between handoff/new open and first playing/duration tick.
  bool _vlcAwaitingNewOpen = false;
  Duration? _vlcStallPos;
  DateTime? _vlcStallSince;
  Timer? _vlcHandoffOpenWatchdog;
  /// Binge decided this episode is complete (force progress PUT).
  bool _bingeForceCompletedProgress = false;

  /// After pause/stop, debounce one forced progress flush for VLC.
  Timer? _vlcPauseFlushTimer;
  /// Set on scrub/seek so we do not treat mid-seek buffer as a pause, and so
  /// anti-regression rules allow intentional jumps backward on the timeline.
  DateTime? _lastInteractiveSeekAt;
  /// Last [positionSec] successfully written to the server for this file (this session).
  double? _lastProgressCommitSec;
  /// Server row was completed when this session opened (rewatch clears watched).
  bool _wasCompletedAtStart = false;
  bool _completedClearedForRewatch = false;

  /// Ignore spurious early mpv [PlayerStream.error] events right after [open].
  DateTime? _mpvOpenedAt;

  /// Invalidated in [dispose] so slow metadata / verify do not update after pop.
  int _loadMetaToken = 0;

  PageRoute<dynamic>? _routeAwareSubscribed;

  MpvSidecarController? _sidecar;
  bool _sidecarFailedFallback = false;
  bool _vlcExternalMode = false;
  Process? _trackedVlcProcess;

  bool _bingeEofNavigated = false;
  bool _bingeAutoplayDisabled = false;
  bool _bingeOverlayDismissed = false;
  bool _bingeCreditMarkedComplete = false;
  bool _bingeCreditPromptShown = false;
  /// One-shot EOF post-roll; must not re-arm on every end-of-file tick.
  bool _bingeEofPostRollArmed = false;
  /// True when [_creditStartSec] came from server chapters (not TV heuristic).
  bool _creditStartFromServer = false;
  List<PlaybackChapter> _chapters = const [];
  bool _nerdStatsVisible = false;
  List<LibraryRootEntry> _libraryRootsCache = const [];
  int _bingePrepGeneration = 0;
  Future<_PendingNextEpisode>? _bingePrepFuture;
  _PendingNextEpisode? _cachedBingeNext;
  Timer? _bingeNavigateTimer;
  Timer? _bingeRedrawTimer;
  String? _bingeNavigateTargetPath;
  String? _bingeNextDisplayTitle;
  String? _bingeArmedPath;
  int? _bingeNextRootId;
  DateTime? _bingeDeadline;
  DateTime? _bingeCountdownStartedAt;
  double? _creditStartSec;
  /// Suppress up-next UI until playback has advanced on the new episode.
  Duration _bingeRepromptMinTimelinePosition = Duration.zero;
  /// In-place binge handoff: overlay on video, not full-screen black teardown.
  bool _episodeHandoffActive = false;
  bool _bingeHandoffInFlight = false;

  /// Matches server `isVideoFile` extensions for SRT overlay (SubDL) UX.
  static const _videoExtForMuxedSubs = <String>{
    'mkv',
    'mp4',
    'm4v',
    'avi',
    'mov',
    'wmv',
    'webm',
    'mpg',
    'mpeg',
    'ts',
    'm2ts',
    'divx',
    'ogm',
    '3gp',
  };

  double? _volumeBeforeMute;
  double _playerVolumePercent = 100.0;
  final FocusNode _playerFocusNode = FocusNode();
  late final _LibraryPlayerMprisBridge _mprisBridge;

  List<SrtCue>? _muxedSubtitleCues;
  bool _muxedSubtitleLoading = false;
  /// Local temp SRT for libVLC input-slave / external VLC `--sub-file`.
  String? _subtitleSideloadPath;
  /// Bumps on every subtitle load/clear so stale OCR/fetch completions cannot
  /// wipe cues that a newer pick already owns (same [_loadMetaToken] race).
  int _subtitleLoadGen = 0;
  /// Avoid re-auto-picking sibling/embedded on every stream re-probe.
  String? _subtitleAutoPickPath;

  PlaybackPreferences _playbackPrefs = const PlaybackPreferences();
  MediaStreamsSnapshot? _mediaStreams;
  List<Map<String, dynamic>> _movieVariants = const [];
  bool _mediaStreamsLoading = false;
  String? _mediaStreamsError;
  int _mediaStreamsToken = 0;
  late String _activeRelativePath;
  late int _activeLibraryRootId;
  Map<String, dynamic>? _catalogSnapshot;

  bool _basenameLooksLikeVideoForMuxedSubs(String rel) {
    final dot = rel.lastIndexOf('.');
    if (dot < 0 || dot >= rel.length - 1) return false;
    return _videoExtForMuxedSubs.contains(rel.substring(dot + 1).toLowerCase());
  }

  bool _shouldTryMpvSidecar() {
    if (!Platform.isLinux) return false;
    if (_engine != HomeCinemaPlayerEngine.mpv) return false;
    if (!homecinemaMpvSidecarEnabled()) return false;
    if (_vlcExternalMode) return false;
    if (_sidecarFailedFallback) return false;
    return true;
  }

  bool get _castOverlayActive =>
      widget.castOverlayOnly || (_castPlayback?.isActive ?? false);

  @override
  void initState() {
    super.initState();
    _mprisBridge = _LibraryPlayerMprisBridge(() => this);
    _activeRelativePath = widget.relativePath;
    _activeLibraryRootId = widget.libraryRootId;
    _catalogSnapshot = widget.catalogSnapshot != null
        ? Map<String, dynamic>.from(widget.catalogSnapshot!)
        : null;
    _playbackPrefs = widget.playbackPreferences ?? const PlaybackPreferences();
    if (widget.initialCastState != null) {
      castPlaybackController.attach(widget.client, widget.initialCastState!);
      _castBingeMode = true;
    } else if (widget.castOverlayOnly) {
      if (castPlaybackController.snapshot.value?.isActive != true) {
        unawaited(castPlaybackController.restoreActiveSession(widget.client));
      }
      _castBingeMode = true;
    } else {
      unawaited(
        castPlaybackController.restoreIfMatches(
          widget.client,
          root: widget.libraryRootId,
          path: widget.relativePath,
        ),
      );
    }
    castPlaybackController.snapshot.addListener(_onCastControllerChanged);
    castPlaybackController.positionTick.addListener(_onCastPositionTick);
    castPlaybackController.episodeHandoffGeneration.addListener(
      _onCastEpisodeHandoffFromController,
    );
    castPlaybackController.playbackEndedGeneration.addListener(
      _onCastPlaybackEndedFromController,
    );
    playbackRouteTracker.playerCoveredByOverlay.addListener(
      _onPlaybackDockCoverChanged,
    );
    playbackRouteTracker.playerRouteOnTop.addListener(_onPlayerRouteOnTopChanged);
    playbackRouteTracker.playerLeaving.addListener(_onPlayerLeavingChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_loadMeta());
    });
    unawaited(_loadTranslateCapabilities());
    if (Platform.isLinux) {
      unawaited(mprisPlaybackService.attach(_mprisBridge));
    }
    IdleInhibit.instance.acquire('video_playback');
  }

  Future<void> _loadTranslateCapabilities() async {
    final caps = await fetchTranslateCapabilities(widget.client);
    if (!mounted) return;
    setState(() {
      _translateCapsAvailable = translateCapabilitiesAvailable(caps);
      _translateScopes = defaultTranslateScopesFromCapabilities(caps);
    });
  }

  Set<MetadataTranslateScope> _playerTranslateScopes() {
    if (!_translateCapsAvailable || _meta == null) return {};
    final m = _meta!;
    if (metaLooksLikeMovie(m)) {
      return _translateScopes.contains(MetadataTranslateScope.episode)
          ? {MetadataTranslateScope.episode}
          : {};
    }
    if (metaLooksLikeTv(m)) {
      return tvTranslateScopesForItem(m, _translateScopes);
    }
    return {};
  }

  Map<String, dynamic> _playbackStableItem() =>
      _catalogSnapshot ?? _minimalPlaybackMeta();

  bool _showPlaybackOptionsForItem(Map<String, dynamic> item) =>
      catalogItemIsMovieOrTv(item);

  double _currentPositionSec() {
    return _displayPlayhead().position.inMilliseconds / 1000.0;
  }

  /// Same clock as the in-app transport bar. Now Playing must use this, not a
  /// second engine read or the last continue-watching commit.
  ({Duration position, Duration duration, bool playing}) _displayPlayhead() {
    Duration pos = Duration.zero;
    Duration dur = Duration.zero;
    var playing = false;
    if (_sidecar != null && _sidecar!.isActive) {
      final sc = _sidecar!;
      playing = !sc.paused && !sc.eof;
      pos = sc.position;
      dur = sc.duration;
    } else if (_engine == HomeCinemaPlayerEngine.mpv && _mpvPlayer != null) {
      final st = _mpvPlayer!.state;
      playing = st.playing;
      pos = st.position;
      dur = st.duration;
    } else {
      final t = _vlcTick.value;
      if (t != null) {
        playing = t.isPlaying;
        pos = t.position;
        dur = t.duration;
      }
      // libVLC often reports 0:00 on a timer tick while the transport bar still
      // has the last real clock. Never publish that collapse to Now Playing.
      if (pos.inMilliseconds < 400 && _vlcLastGoodPos.inMilliseconds >= 1000) {
        pos = _vlcLastGoodPos;
        if (dur.inMilliseconds < 400 && _vlcLastGoodDur > Duration.zero) {
          dur = _vlcLastGoodDur;
        }
      }
    }
    if (_isRemux) {
      pos = _remuxTimelinePosition(pos);
      dur = _remuxTimelineDuration(dur);
    } else {
      dur = _playbackDisplayDuration(dur);
    }
    return (position: pos, duration: dur, playing: playing);
  }

  Future<void> _initPlaybackOptionsContext() async {
    final stable = _playbackStableItem();
    if (!_showPlaybackOptionsForItem(stable)) return;
    final store = PlaybackPreferencesStore(widget.client.base);
    if (widget.playbackPreferences == null) {
      final loaded = await store.loadForItem(stable);
      if (loaded != null && mounted) {
        final path = loaded.effectiveRelativePath(_activeRelativePath);
        setState(() {
          _playbackPrefs = loaded;
          _activeRelativePath = path;
        });
      }
    }
    if (!mounted) return;
    unawaited(_loadMovieVariants());
    unawaited(_probeMediaStreams());
  }

  Future<void> _loadMovieVariants() async {
    final stable = _playbackStableItem();
    if (!_showPlaybackOptionsForItem(stable)) return;
    final splitStore = MovieVersionSplitStore(widget.client.base);
    final splitPaths = await splitStore.readPaths();
    final catalogStore = CatalogLocalStore(widget.client.base);
    final snap = await catalogStore.readSnapshot();
    final items =
        snap != null ? parseCatalogPayload(snap).items : <Map<String, dynamic>>[];
    final variants = findMovieVariants(
      catalogItems: items.isNotEmpty ? items : [stable],
      item: stable,
      splitNormPaths: splitPaths,
    );
    if (!mounted) return;
    setState(() => _movieVariants = variants);
  }

  Future<void> _probeMediaStreams() async {
    final stable = _playbackStableItem();
    if (!_showPlaybackOptionsForItem(stable)) return;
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
        root: _activeLibraryRootId,
        path: _activeRelativePath,
      );
      if (!mounted || t != _mediaStreamsToken) return;
      setState(() {
        _mediaStreams = snap;
        _mediaStreamsLoading = false;
      });
      if (snap != null) {
        unawaited(_maybeAutoPickSubtitles(snap));
      }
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

  /// When delivery is Off on open: sibling → first text embedded track (SubDL stays manual).
  Future<void> _maybeAutoPickSubtitles(MediaStreamsSnapshot snap) async {
    if (!_playbackPrefs.subtitlesOff) return;
    final pathKey =
        '${_activeLibraryRootId}:${normalizeCatalogRelPath(_activeRelativePath)}';
    if (_subtitleAutoPickPath == pathKey) return;
    _subtitleAutoPickPath = pathKey;

    PlaybackPreferences? next;
    if (snap.hasSiblingSubtitles) {
      next = _playbackPrefs.copyWith(
        subtitleDelivery: SubtitleDelivery.sibling,
        clearSubtitleStreamIndex: true,
      );
    } else {
      MediaStreamEntry? textTrack;
      for (final s in snap.subtitles) {
        if (!mediaStreamCodecIsBitmapSubtitle(s.codec)) {
          textTrack = s;
          break;
        }
      }
      if (textTrack != null) {
        next = _playbackPrefs.copyWith(
          subtitleDelivery: SubtitleDelivery.embedded,
          subtitleStreamIndex: textTrack.index,
        );
      }
    }
    if (next == null) return;
    if (!mounted) return;
    setState(() => _playbackPrefs = next!);
    await _persistPlaybackPrefs(next);
    if (!mounted) return;
    if (_basenameLooksLikeVideoForMuxedSubs(_activeRelativePath)) {
      unawaited(_tryLoadEmbeddedSubtitles(
        _loadMetaToken,
        notifyIfMissing: true,
      ));
    }
  }

  Future<void> _ensureMediaStreamsBeforePlayback(int token) async {
    if (!_showPlaybackOptionsForItem(_playbackStableItem())) return;
    // Stream probing can take 10–30s over the network and contends with server
    // background ffprobe/ffmpeg (e.g. picture-bounds detection). Never block opening
    // the player on it — _initPlaybackOptionsContext already started a probe.
    if (_mediaStreams == null && !_mediaStreamsLoading) {
      unawaited(_probeMediaStreams());
    }
  }

  Future<void> _onPlaybackPrefsChanged(PlaybackPreferences next) async {
    final newPath = next.effectiveRelativePath(_activeRelativePath);
    final pathChanged = normalizeCatalogRelPath(newPath) !=
        normalizeCatalogRelPath(_activeRelativePath);
    final audioChanged =
        next.audioStreamIndex != _playbackPrefs.audioStreamIndex;
    final subtitleChanged =
        next.subtitleStreamIndex != _playbackPrefs.subtitleStreamIndex ||
            next.subtitleDelivery != _playbackPrefs.subtitleDelivery;
    final tracksChanged = audioChanged || subtitleChanged;
    if (next.subtitlesUseEmbedded &&
        next.subtitleStreamIndex != null &&
        _mediaStreams != null) {
      for (final s in _mediaStreams!.subtitles) {
        if (s.index == next.subtitleStreamIndex &&
            mediaStreamCodecIsBitmapSubtitle(s.codec)) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'Converting bitmap/PGS track with OCR — '
                  'first time can take a few minutes.',
                ),
                duration: Duration(seconds: 4),
              ),
            );
          }
          break;
        }
      }
    }
    setState(() {
      _playbackPrefs = next;
      if (!next.subtitlesOff && subtitleChanged) {
        // Keep loading chrome up during PGS OCR / fetch — do not leave a gap
        // between clearing cues and [_tryLoadEmbeddedSubtitles] starting.
        _subtitleLoadGen++;
        _muxedSubtitleCues = null;
        _muxedSubtitleLoading = true;
        _subtitleSideloadPath = null;
      }
    });
    await _persistPlaybackPrefs(next);
    if (!mounted) return;
    if (pathChanged) {
      _activeRelativePath = newPath;
      unawaited(_loadMeta());
      return;
    }
    if (tracksChanged) {
      // Remux only needs restart when audio track changes; captions are overlay.
      if (_isRemux && audioChanged) {
        final pos = _currentPositionSec();
        final url = _playbackUrl(
          remux: true,
          startSec: pos >= 0.05 ? pos : null,
        );
        setState(() {
          _playUrl = url;
          _playbackPhase = _PlaybackPhase.preparingStream;
          _showVideoSurface = false;
          if (pos >= 0.05) {
            _remuxInputStartSec = pos;
          }
        });
        _beginPlaybackShell(url, scheduleFailureWatchdog: false);
        if (!next.subtitlesOff) {
          unawaited(_tryLoadEmbeddedSubtitles(
            _loadMetaToken,
            notifyIfMissing: true,
          ));
        }
      } else {
        if (next.subtitlesOff) {
          _clearMuxedSubtitles();
        } else {
          unawaited(_tryLoadEmbeddedSubtitles(
            _loadMetaToken,
            notifyIfMissing: true,
          ));
        }
        setState(() {});
      }
    }
    unawaited(_probeMediaStreams());
  }

  Future<void> _openPlaybackOptionsSheet() async {
    if (!_showPlaybackOptionsForItem(_playbackStableItem())) return;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: 8,
          bottom: MediaQuery.paddingOf(ctx).bottom + 16,
        ),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Transport',
                style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
              ),
              const SizedBox(height: 4),
              Text(
                _playbackEngineTransportLabel(),
                style: Theme.of(ctx).textTheme.bodyMedium,
              ),
              const SizedBox(height: 8),
              if (_currentTransportMode() != PlaybackTransportMode.directSftp &&
                  _resolvedDirectUrl != null)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.cloud_download_outlined),
                  title: const Text('Use direct play (SFTP)'),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    unawaited(_switchToDirectPlay());
                  },
                ),
              const Divider(),
              PlaybackOptionsPanel(
            catalogRelativePath: _activeRelativePath,
            preferences: _playbackPrefs,
            variants: _movieVariants,
            streams: _mediaStreams,
            loadingStreams: _mediaStreamsLoading,
            streamsError: _mediaStreamsError,
            onPreferencesChanged: (p) => unawaited(_onPlaybackPrefsChanged(p)),
            subtitleDeliveryHint: _playbackOptionsSubtitleHint(),
            onDownloadSubtitles: _basenameLooksLikeVideoForMuxedSubs(
              _activeRelativePath,
            )
                ? () {
                    Navigator.of(ctx).pop();
                    unawaited(_openSubtitlesSheet());
                  }
                : null,
              ),
            ],
          ),
        ),
      ),
    );
  }

  String? _playbackOptionsSubtitleHint() {
    return 'Embedded tracks and downloads both use the SRT overlay '
        '(extracted/cached on the server).';
  }

  PlaybackTransportMode _currentTransportMode() =>
      playbackTransportFromUrl(_playUrl);

  Future<void> _switchToDirectPlay() async {
    if (_resolvedDirectUrl == null || _resolvedDirectUrl!.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Direct SFTP play is not available for this title.',
          ),
        ),
      );
      return;
    }
    final pos = _currentPositionSec();
    setState(() {
      _transportOverride = PlaybackTransportHint.direct;
      _playUrl = _resolvedDirectUrl;
      _playbackPhase = _PlaybackPhase.preparingStream;
      _showVideoSurface = false;
      _httpBufferingSince = null;
      _httpSftpOfferShown = false;
    });
    _beginPlaybackShell(_resolvedDirectUrl!, scheduleFailureWatchdog: false);
    if (pos >= 0.05) {
      Future<void>.delayed(const Duration(milliseconds: 600), () {
        if (!mounted) return;
        unawaited(_seekTo(Duration(milliseconds: (pos * 1000).round())));
      });
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Switched to direct SFTP play.')),
    );
  }

  Future<void> _switchToServerHttp() async {
    if (_resolvedDirectUrl != null &&
        _resolvedDirectUrl!.isNotEmpty &&
        _currentTransportMode() == PlaybackTransportMode.directSftp) {
      final proceed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Use server HTTP stream?'),
          content: const Text(
            'HTTP byte-range playback can show gray frames or stall on large MKV files. '
            'Direct SFTP play is more reliable when available.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Use HTTP anyway'),
            ),
          ],
        ),
      );
      if (proceed != true || !mounted) return;
    }
    final url = _httpPlaybackUrl ?? _playbackUrl(remux: false);
    if (url.trim().isEmpty) return;
    final pos = _currentPositionSec();
    setState(() {
      _transportOverride = PlaybackTransportHint.serverHttp;
      _playUrl = url;
      _playbackPhase = _PlaybackPhase.preparingStream;
      _showVideoSurface = false;
      _httpBufferingSince = null;
      _httpSftpOfferShown = false;
    });
    _beginPlaybackShell(url, scheduleFailureWatchdog: false);
    if (pos >= 0.05) {
      Future<void>.delayed(const Duration(milliseconds: 600), () {
        if (!mounted) return;
        unawaited(_seekTo(Duration(milliseconds: (pos * 1000).round())));
      });
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Switched to server HTTP stream.')),
    );
  }

  String _playbackUrlFor({
    required int rootId,
    required String relativePath,
    bool remux = false,
    double? startSec,
  }) =>
      libraryPlaybackUrlWithPreferences(
        widget.client,
        root: rootId,
        catalogRelativePath: relativePath,
        prefs: _playbackPrefs,
        remux: remux,
        startSec: startSec,
      );

  String _playbackUrl({bool remux = false, double? startSec}) =>
      _playbackUrlFor(
        rootId: _activeLibraryRootId,
        relativePath: _activeRelativePath,
        remux: remux,
        startSec: startSec,
      );

  String _httpFallbackPlaybackUrl({double? startSec}) =>
      _playbackUrl(remux: false, startSec: startSec);

  /// Resolve HTTP/direct/remux play URL for a catalog item (used by initial load and binge prefetch).
  Future<String> _resolvePlayUrlForEpisode({
    required Map<String, dynamic> meta,
    required int rootId,
    required String relativePath,
    double? resumeSec,
    bool showTransportSnacks = false,
  }) async {
    final httpDirectUrl = _playbackUrlFor(
      rootId: rootId,
      relativePath: relativePath,
      remux: false,
    );

    final transportHint =
        _transportOverride ?? widget.playbackTransportHint;
    String playUrl = httpDirectUrl;
    String? resolvedDirect;

    if (transportHint == PlaybackTransportHint.remux) {
      playUrl = _playbackUrlFor(
        rootId: rootId,
        relativePath: relativePath,
        remux: true,
        startSec: resumeSec,
      );
    } else {
      // Soft Stack media_kit: prefer OS-mounted file:// (direct-from-server via
      // mount) before HTTP. Never stages media into app caches. VLC Soft Stack
      // keeps SFTP/SMB MRLs below.
      if (_engine == HomeCinemaPlayerEngine.mpv &&
          transportHint != PlaybackTransportHint.serverHttp) {
        final mountFile = await _playResolver.resolveMountFile(
          rootId: rootId,
          relativePath: relativePath,
        );
        if (mountFile != null && mountFile.isNotEmpty) {
          resolvedDirect = mountFile;
          playUrl = mountFile;
        }
      }
      final wantDirectNetwork = transportHint == PlaybackTransportHint.direct ||
          (transportHint == null &&
              (_embeddedVlcEngine
                  ? (homecinemaPlaybackPreferDirectNetwork() ||
                      !homecinemaApiHostIsRemote())
                  : homecinemaPlaybackPreferDirectPlay()));
      if (wantDirectNetwork &&
          (resolvedDirect == null || resolvedDirect.isEmpty)) {
        final direct = await _playResolver.resolve(
          rootId: rootId,
          relativePath: relativePath,
          client: widget.client,
          metaDirectPlayUrl: meta['directPlayUrl'] is String
              ? meta['directPlayUrl'] as String
              : null,
        );
        if (direct != null && direct.isNotEmpty) {
          resolvedDirect = direct;
          // mpv cannot reliably open sftp/smb — keep HTTP playUrl unless mount hit.
          if (_embeddedVlcEngine &&
              transportHint != PlaybackTransportHint.serverHttp) {
            playUrl = direct;
          }
        }
      }
      if (transportHint == PlaybackTransportHint.serverHttp) {
        if (resolvedDirect != null && resolvedDirect.isNotEmpty) {
          playUrl = resolvedDirect;
        } else {
          playUrl = httpDirectUrl;
        }
      }
    }

    if (showTransportSnacks &&
        transportHint == PlaybackTransportHint.direct &&
        (resolvedDirect == null || resolvedDirect.isEmpty)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final msg = homecinemaLibrarySshConfigured()
            ? 'Direct SFTP play is not available for this title.'
            : 'Direct SFTP disabled — set LIBRARY_SSH_HOST, LIBRARY_SSH_USER, '
                'and password in your install .env (e.g. ~/Apps/Home Cinema/.env).';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(msg), duration: const Duration(seconds: 8)),
        );
      });
    }

    if (transportHint != PlaybackTransportHint.remux &&
        playbackTransportFromUrl(playUrl) == PlaybackTransportMode.remux &&
        resolvedDirect != null &&
        resolvedDirect.isNotEmpty) {
      playUrl = resolvedDirect;
      if (showTransportSnacks) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Using direct SFTP play (server remux disabled).'),
              duration: Duration(seconds: 4),
            ),
          );
        });
      }
    }

    if (rootId == _activeLibraryRootId &&
        relativePath == _activeRelativePath) {
      _resolvedDirectUrl = resolvedDirect;
    }
    return playUrl;
  }

  void _onPlaybackDockCoverChanged() {
    if (!mounted) return;
    // Keep publishing while the player is open — fullscreen used to stop dock
    // ticks, which starved the NP status reporter of position heartbeats.
    _ensurePlaybackDockTimer();
    _syncX11SinkForRouteVisibility();
  }

  void _onPlayerRouteOnTopChanged() {
    _syncX11SinkForRouteVisibility();
  }

  void _onPlayerLeavingChanged() {
    if (!playbackRouteTracker.playerLeaving.value) return;
    _x11SinkAllowed.value = false;
    _subtitleOverlayPublishFp = 'clear';
    _nativeSubLayoutFp = null;
    PlayerChromeOverlayBridge.instance.clear();
    unawaited(SubtitleX11Overlay.release());
    _vlcPaneState?.releaseForLeave();
  }

  /// Native X11 sink paints above Flutter — pane is the sole setVisible owner.
  void _syncX11SinkForRouteVisibility() {
    if (!VlcX11Sink.isSupported || !_embeddedVlcEngine) return;
    final onTop = playbackRouteTracker.playerRouteOnTop.value;
    final covered = playbackRouteTracker.playerCoveredByOverlay.value;
    final leaving = playbackRouteTracker.playerLeaving.value;
    final show =
        !leaving && onTop && !covered && _playUrl != null && !_vlcExternalMode;
    _x11SinkAllowed.value = show;
    _publishFloatingPlayerChrome();
    if (!show) {
      try {
        _vlcPlayer?.pause();
      } catch (_) {}
    }
  }

  void _ensurePlaybackDockTimer() {
    if (!mounted || _playUrl == null) {
      _dockUiTimer?.cancel();
      _dockUiTimer = null;
      return;
    }
    if (_dockUiTimer != null) return;
    _dockUiTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      _publishPlaybackDockSnapshot();
    });
    _publishPlaybackDockSnapshot();
  }

  bool _metaLooksLikeMusic(Map<String, dynamic>? m) {
    if (m == null) return false;
    final c = '${m['category'] ?? ''}'.toLowerCase();
    return c == 'music';
  }

  Map<String, dynamic> _playbackDockPosterItem() {
    final m = _meta;
    if (m == null) return <String, dynamic>{};
    return <String, dynamic>{
      if (m['posterLocalKey'] != null) 'posterLocalKey': m['posterLocalKey'],
      if (m['posterUrl'] != null) 'posterUrl': m['posterUrl'],
    };
  }

  String _playbackDockTitle() {
    final m = _meta;
    if (m != null) {
      final t = '${m['title'] ?? ''}'.trim();
      if (t.isNotEmpty) return t;
    }
    final parts = _activeRelativePath.replaceAll(r'\', '/').split('/');
    return parts.isNotEmpty ? parts.last : _activeRelativePath;
  }

  String? _playbackDockSubtitle() {
    final m = _meta;
    if (m == null) return null;
    if (_metaLooksLikeMusic(m)) {
      final artist = '${m['artist'] ?? ''}'.trim();
      final album = '${m['album'] ?? ''}'.trim();
      if (artist.isNotEmpty && album.isNotEmpty) return '$artist · $album';
      if (artist.isNotEmpty) return artist;
      if (album.isNotEmpty) return album;
      return null;
    }
    if (_metaLooksLikeTv(m)) {
      final show = '${m['tvShowTitle'] ?? m['title'] ?? ''}'.trim();
      final sn = m['seasonNumber'];
      final en = m['episodeNumber'];
      final si = sn is num ? sn.toInt() : int.tryParse('$sn');
      final ei = en is num ? en.toInt() : int.tryParse('$en');
      if (show.isNotEmpty && si != null && ei != null) {
        return '$show · S${si.toString().padLeft(2, '0')}E${ei.toString().padLeft(2, '0')}';
      }
      if (show.isNotEmpty) return show;
    }
    final kind = '${m['kind'] ?? ''}'.trim();
    if (kind.isNotEmpty) return kind;
    return null;
  }

  String _npClientId() {
    try {
      final host = Platform.localHostname.trim();
      if (host.isNotEmpty) return 'desktop:$host';
    } catch (_) {}
    return 'desktop:homecinema';
  }

  String _npDeviceName() {
    try {
      final host = Platform.localHostname.trim();
      if (host.isNotEmpty) return host;
    } catch (_) {}
    return 'Home Cinema Desktop';
  }

  /// Title/subtitle/poster for touchscreen Now Playing (show name + episode line).
  ({String? title, String? subtitle, String? posterUrl}) _npDisplayMeta() {
    final m = _meta;
    final poster = '${m?['posterUrl'] ?? ''}'.trim();
    final posterUrl = poster.isNotEmpty ? poster : null;
    if (m == null) {
      return (title: _playbackDockTitle(), subtitle: null, posterUrl: posterUrl);
    }
    if (_metaLooksLikeTv(m)) {
      final show = '${m['tvShowTitle'] ?? m['title'] ?? ''}'.trim();
      final ep = '${m['episodeTitle'] ?? ''}'.trim();
      final sn = m['seasonNumber'];
      final en = m['episodeNumber'];
      final si = sn is num ? sn.toInt() : int.tryParse('$sn');
      final ei = en is num ? en.toInt() : int.tryParse('$en');
      String? sub;
      if (si != null && ei != null) {
        final se =
            'S${si.toString().padLeft(2, '0')}E${ei.toString().padLeft(2, '0')}';
        sub = ep.isNotEmpty ? '$se · $ep' : se;
      } else if (ep.isNotEmpty) {
        sub = ep;
      }
      return (
        title: show.isNotEmpty ? show : _playbackDockTitle(),
        subtitle: sub,
        posterUrl: posterUrl,
      );
    }
    return (
      title: _playbackDockTitle(),
      subtitle: _playbackDockSubtitle(),
      posterUrl: posterUrl,
    );
  }

  void _publishPlaybackDockSnapshot() {
    if (_playUrl == null) return;
    var playing = false;
    Duration pos = Duration.zero;
    Duration dur = Duration.zero;
    if (_sidecar != null && _sidecar!.isActive) {
      final sc = _sidecar!;
      playing = !sc.paused && !sc.eof;
      pos = sc.position;
      dur = sc.duration;
    } else if (_engine == HomeCinemaPlayerEngine.mpv && _mpvPlayer != null) {
      final st = _mpvPlayer!.state;
      playing = st.playing;
      pos = st.position;
      dur = st.duration;
    } else {
      final t = _vlcTick.value;
      if (_vlcPlayer != null) {
        final ps = _vlcPlayer!.position;
        pos = ps.position ?? Duration.zero;
        dur = ps.duration ?? Duration.zero;
        playing = t?.isPlaying ?? false;
      } else if (t != null) {
        playing = t.isPlaying;
        pos = t.position;
        dur = t.duration;
      }
    }
    if (_isRemux) {
      pos = _remuxTimelinePosition(pos);
      dur = _remuxTimelineDuration(dur);
    } else {
      dur = _playbackDisplayDuration(dur);
    }
    final m = _meta;
    final isVideo = m == null ? true : !_metaLooksLikeMusic(m);
    playbackDock.value = PlaybackDockSnapshot(
      title: _playbackDockTitle(),
      subtitle: _playbackDockSubtitle(),
      rootId: _activeLibraryRootId,
      relativePath: _activeRelativePath,
      posterItem: _playbackDockPosterItem(),
      position: pos,
      duration: dur,
      playing: playing,
      isVideo: isVideo,
    );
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
  void didPushNext() {
    _pauseForRouteOverlay();
  }

  @override
  void didPopNext() {
    _resumeAfterRouteOverlay();
  }

  void _pauseForRouteOverlay() {
    if (_vlcExternalMode || _playUrl == null) return;
    try {
      if (_embeddedVlcEngine && _vlcPlayer != null) {
        _vlcPlayer!.pause();
      } else if (_engine == HomeCinemaPlayerEngine.mpv && _mpvPlayer != null) {
        unawaited(_mpvPlayer!.pause());
      }
    } catch (_) {}
  }

  void _onCastControllerChanged() {
    if (!mounted) return;
    final cast = _castPlayback;
    if (cast?.isError == true) {
      final msg = cast!.errorMessage?.trim();
      if (msg != null && msg.isNotEmpty && msg != _lastCastErrorSnack) {
        _lastCastErrorSnack = msg;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('TV playback error: $msg')),
        );
      }
    }
    setState(() {});
    _maybeCheckCastBingeFromController();
  }

  void _onCastPositionTick() {
    if (!mounted) return;
    if (_castPlayback?.sessionState == 'playing') {
      setState(() {});
      _maybeCheckCastBingeFromController();
    }
  }

  void _maybeCheckCastBingeFromController() {
    final cast = _castPlayback;
    if (cast == null || !cast.isActive) return;
    final pos = castPlaybackController.effectivePositionSec();
    final dur = cast.durationSec ?? _catalogDurationSec();
    if (pos != null && dur != null && dur > 0) {
      unawaited(
        _checkCastBingeTriggers(
          pos,
          dur,
          playing: cast.sessionState == 'playing',
        ),
      );
    }
  }

  void _onCastEpisodeHandoffFromController() {
    if (!mounted) return;
    final cast = _castPlayback;
    if (cast == null) return;
    _resetBingeStateForNewMedia();
    _castBingeMode = true;
    _activeRelativePath = cast.relativePath;
    _activeLibraryRootId = cast.root;
    _subtitleAutoPickPath = null;
    _subtitleSideloadPath = null;
    _muxedSubtitleCues = null;
    final pos = castPlaybackController.effectivePositionSec();
    final dur = cast.durationSec ?? _catalogDurationSec();
    if (pos != null && dur != null && dur > 0) {
      _bingeRepromptMinTimelinePosition = Duration(
        milliseconds: (pos * 1000).round(),
      );
    }
    unawaited(_loadMeta());
    setState(() {});
  }

  void _onCastPlaybackEndedFromController() {
    if (!mounted) return;
    unawaited(_handleCastPlaybackEndedFromController());
  }

  Future<void> _handleCastPlaybackEndedFromController() async {
    _cancelBingeCountdown(resetAll: true);
    await _showEndOfPlaybackSheet(isTv: true, nextPath: null);
  }

  double? _effectiveCastPositionSec() {
    return castPlaybackController.effectivePositionSec();
  }

  Future<void> _stopLocalPlaybackForCast() async {
    try {
      if (_embeddedVlcEngine && _vlcPlayer != null) {
        _vlcPlayer!.stop();
      } else if (_engine == HomeCinemaPlayerEngine.mpv && _mpvPlayer != null) {
        await _mpvPlayer!.pause();
      }
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _playUrl = null;
      _showVideoSurface = false;
      _playbackPhase = _PlaybackPhase.idle;
    });
  }

  Future<void> _stopCasting() async {
    await castPlaybackController.stop();
    if (!mounted) return;
    setState(() {});
    if (_playUrl != null) {
      _resumeAfterRouteOverlay();
    }
  }

  void _resumeAfterRouteOverlay() {
    if (_vlcExternalMode || _playUrl == null) return;
    try {
      if (_embeddedVlcEngine && _vlcPlayer != null) {
        _vlcPlayer!.play();
      } else if (_engine == HomeCinemaPlayerEngine.mpv && _mpvPlayer != null) {
        unawaited(_mpvPlayer!.play());
      }
    } catch (_) {}
  }

  /// Catalog row matches this playback target — safe to skip extra file probe calls.
  bool _snapshotMatchesPlaybackTarget() {
    final s = _catalogSnapshot;
    if (s == null) return false;
    if (!_catalogPathsEffectivelyEqual(
      _activeRelativePath,
      '${s['path'] ?? ''}',
    )) {
      return false;
    }
    final r = s['root'];
    final sr = r is int
        ? r
        : r is num
            ? r.toInt()
            : int.tryParse('$r') ?? 0;
    return sr == _activeLibraryRootId;
  }

  bool get _isRemux =>
      _playUrl != null &&
      (_playUrl!.contains('remux=1') || _playUrl!.contains('remux=true'));

  double? _catalogDurationSec() {
    final d = _meta?['durationSec'];
    if (d is num && d > 1) return d.toDouble();
    return null;
  }

  /// Scrubber / dock duration: prefer catalog when libVLC is ~1–2 min long.
  Duration _playbackDisplayDuration(Duration engineDuration) {
    return playbackDisplayDuration(
      engineDuration: engineDuration,
      catalogDurationSec: _catalogDurationSec(),
    );
  }

  Duration _remuxTimelinePosition(Duration enginePosition) {
    final offMs = (_remuxInputStartSec * 1000).round();
    return Duration(milliseconds: offMs + enginePosition.inMilliseconds);
  }

  Duration _remuxTimelineDuration(Duration engineDuration) {
    final display = _playbackDisplayDuration(engineDuration);
    if (display > Duration.zero) {
      if (engineDuration > Duration.zero) {
        // Remux timeline is startSec + stream length; when we clamp to catalog,
        // use catalog as the full-file duration (startSec already reflected in pos).
        final cd = _catalogDurationSec();
        final engineFull = Duration(
          milliseconds: (_remuxInputStartSec * 1000).round() +
              engineDuration.inMilliseconds,
        );
        if (cd != null && cd > 1) {
          final catalog = Duration(milliseconds: (cd * 1000).round());
          final delta = engineFull - catalog;
          if (delta >= const Duration(seconds: 25) &&
              delta <= const Duration(seconds: 180) &&
              catalog < engineFull) {
            return catalog;
          }
        }
        return engineFull;
      }
      return display;
    }
    return Duration.zero;
  }

  /// Direct network playback (`smb://`, `ssh://`, `sftp://`, local `file://`):
  /// libVLC often posts **non-fatal** decoder/aout messages while video continues.
  bool _playUrlLooksLikeDirectNetwork(String? url) {
    if (url == null) return false;
    final l = url.toLowerCase();
    return l.startsWith('smb://') ||
        l.startsWith('ssh://') ||
        l.startsWith('sftp://') ||
        l.startsWith('file://');
  }

  String _userFacingApiFailure(Object error) {
    final s = error.toString();
    if (s.contains('Connection refused') ||
        s.contains('Connection reset') ||
        s.contains('SocketException') ||
        s.contains('ClientException')) {
      return 'Cannot connect to the Home Cinema server at ${widget.client.base}.\n\n'
          'Playback uses the Home Cinema API (often port 8787) unless direct '
          'Direct playback (SSH/SFTP) is enabled. '
          'Start the backend (for example `npm run dev` in the repo), or set '
          'HOMECINEMA_BASE_URL / --dart-define=HOMECINEMA_BASE_URL=… if it runs '
          'on another machine.\n\n'
          'If the error mentions two different ports, the first is usually an '
          'ephemeral client port on this PC, not the server listen port.\n\n'
          'Technical: $s';
    }
    if (s.contains('Failed host lookup')) {
      return 'Could not resolve the server host name.\n$s';
    }
    if (s.contains('TimeoutException') || s.contains('timed out')) {
      return 'The request timed out. The server may be busy or the share slow.\n$s';
    }
    return s;
  }

  void _cancelDirectPlaybackWatchdog() {
    _directPlaybackWatchdog?.cancel();
    _directPlaybackWatchdog = null;
  }

  bool _isEnginePlaying() {
    if (_sidecar != null && _sidecar!.isActive) {
      return !_sidecar!.paused && !_sidecar!.eof;
    }
    if (_engine == HomeCinemaPlayerEngine.mpv && _mpvPlayer != null) {
      return _mpvPlayer!.state.playing;
    }
    return _vlcTick.value?.isPlaying ?? false;
  }

  /// Never call [_tryRemuxFallback] synchronously from stream listeners that may
  /// fire during [build] (e.g. mpv [PlayerStream.error]); use this instead.
  void _deferRemuxFallback(String reason) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _tryRemuxFallback(reason);
    });
  }

  void _onVlcPlaybackErrorMaybeRemux(String message) {
    if (message.trim().isEmpty) return;
    if (!mounted) return;
    final lower = message.toLowerCase();
    final malformedTrackMrl = lower.contains(':audio-track=') ||
        lower.contains(':sub-track=');
    final handoffOpenFail = _episodeHandoffActive || _vlcAwaitingNewOpen;
    final openLikeFail = lower.contains('sftp') ||
        lower.contains('unable to open') ||
        lower.contains("can't be opened") ||
        (handoffOpenFail &&
            (lower.contains('buffer deadlock') ||
                lower.contains('failed to create audio output') ||
                lower.contains('module not functional')));
    if (_playUrlLooksLikeDirectNetwork(_playUrl) &&
        !_sftpHttpFallbackUsed &&
        !malformedTrackMrl &&
        openLikeFail) {
      final fallback = _httpFallbackPlaybackUrl(
        startSec: _currentPositionSec() >= 0.05 ? _currentPositionSec() : null,
      );
      if (fallback.trim().isEmpty) return;
      _sftpHttpFallbackUsed = true;
      _httpPlaybackUrl = fallback;
      _vlcAwaitingNewOpen = true;
      if (_embeddedVlcEngine) {
        _embeddedDecoderKey = GlobalKey();
      }
      setState(() => _playUrl = fallback);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'SFTP direct play failed — retrying via Home Cinema HTTP stream.',
          ),
          duration: Duration(seconds: 5),
        ),
      );
      return;
    }
    if (malformedTrackMrl && _playUrlLooksLikeDirectNetwork(_playUrl)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Direct play cannot mux embedded tracks in the URL. '
            'Subtitles use SRT overlay; change audio in playback options.',
          ),
          duration: Duration(seconds: 8),
        ),
      );
      return;
    }
    if (!_playUrlLooksLikeDirectNetwork(_playUrl) &&
        _resolvedDirectUrl != null &&
        _resolvedDirectUrl!.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('VLC: $message'),
          duration: const Duration(seconds: 8),
          action: SnackBarAction(
            label: 'Switch to SFTP',
            onPressed: () => unawaited(_switchToDirectPlay()),
          ),
        ),
      );
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          _playUrlLooksLikeDirectNetwork(_playUrl)
              ? 'VLC: $message\nCheck LIBRARY_SSH_HOST / LIBRARY_SSH_USER / password in .env.'
              : 'VLC: $message',
        ),
        duration: const Duration(seconds: 8),
      ),
    );
  }

  bool get _embeddedVlcEngine =>
      _engine == HomeCinemaPlayerEngine.vlc &&
      (Platform.isLinux || Platform.isWindows);

  void _tryRemuxFallback(String reason) {
    if (_remuxFallbackUsed || _isRemux) return;
    /* libVLC plays MKV/remux natively over SFTP or HTTP; server fMP4 remux is opt-in only. */
    if (_embeddedVlcEngine) return;
    if (!homecinemaPlaybackRemuxAllowed()) return;
    if (!playbackRemuxServerEligible(_activeRelativePath)) return;
    _remuxFallbackUsed = true;
    _cancelDirectPlaybackWatchdog();
    double? remuxStart;
    final pr = _pendingResumeSec;
    if (pr != null && pr >= 5) {
      remuxStart = pr;
    }
    final url = _playbackUrl(
      remux: true,
      startSec: remuxStart,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          reason == 'watchdog'
              ? 'Direct stream did not start — using server remux (scrub = new stream).'
              : 'Direct playback failed — using server remux (scrub = new stream).',
        ),
        duration: const Duration(seconds: 5),
      ),
    );
    setState(() {
      _playUrl = url;
      _remuxInputStartSec = remuxStart ?? 0;
      _playbackPhase = _PlaybackPhase.preparingStream;
      _showVideoSurface = false;
      if (remuxStart != null) {
        _resumeApplied = true;
      }
    });
    _beginPlaybackShell(url, scheduleFailureWatchdog: false);
  }

  DirectPlayResolver get _playResolver =>
      DirectPlayResolver(widget.client.base);

  bool _isSshStreamingMetadataError(Object error) {
    final s = error.toString();
    return s.contains('metadata_failed') &&
        s.contains('SSH library files must be streamed');
  }

  Map<String, dynamic> _minimalPlaybackMeta() {
    final snap = _catalogSnapshot;
    if (snap != null) return Map<String, dynamic>.from(snap);
    final norm = _activeRelativePath.replaceAll(r'\', '/');
    final parts = norm.split('/').where((p) => p.isNotEmpty);
    final base = parts.isNotEmpty ? parts.last : norm;
    final meta = {
      'root': _activeLibraryRootId,
      'path': _activeRelativePath,
      'title': base,
      'fileName': base,
    };
    if (seasonEpisodeFromTvPath(_activeRelativePath).$1 != null) {
      meta['kind'] = 'tv';
      meta['category'] = 'tv';
    }
    return meta;
  }

  void _ensureVideoKindOnMeta(Map<String, dynamic> meta) {
    final snap = _catalogSnapshot;
    if (snap != null) {
      for (final key in ['kind', 'category', 'source', 'tvShowTitle', 'tmdbId']) {
        final v = snap[key];
        if (v == null) continue;
        if (v is String && v.trim().isEmpty) continue;
        final cur = meta[key];
        if (cur == null || (cur is String && cur.trim().isEmpty)) {
          meta[key] = v;
        }
      }
    }
    if (!metaLooksLikeTv(meta) && !metaLooksLikeMovie(meta)) {
      if (seasonEpisodeFromTvPath(_activeRelativePath).$1 != null) {
        meta['kind'] = 'tv';
        meta['category'] = 'tv';
      }
    }
  }

  Future<void> _runPlayerTranslate(MetadataTranslateScope scope) async {
    if (_meta == null) return;
    if (mounted) setState(() => _metaTranslateBusy = true);
    try {
      final showTitleRaw =
          '${_meta!['tvShowTitle'] ?? _meta!['title'] ?? ''}'.trim();
      final ok = await translateMetadataToEnglish(
        context,
        client: widget.client,
        root: _activeLibraryRootId,
        scope: scope,
        path: _activeRelativePath,
        tmdbTvId: catalogTmdbTvId(_meta ?? {}),
        showTitle: showTitleRaw.isNotEmpty ? showTitleRaw : null,
        seasonNumber: catalogSeasonNumber(_meta ?? {}),
        episodeNumber: catalogEpisodeNumber(_meta ?? {}),
        onFieldsUpdated: (fields, {source, catalogRevision}) {
          if (!mounted || fields.isEmpty) return;
          setState(() {
            final m = Map<String, dynamic>.from(_meta ?? {});
            m.addAll(fields);
            _meta = m;
          });
        },
      );
      if (ok && mounted) {
        await _refreshMetaAfterTranslate();
        if (scope == MetadataTranslateScope.show ||
            scope == MetadataTranslateScope.season) {
          unawaited(_reloadPlayerMetaFromCatalog());
        }
      }
    } finally {
      if (mounted) setState(() => _metaTranslateBusy = false);
    }
  }

  Future<void> _refreshMetaAfterTranslate() async {
    try {
      final fresh = await widget.client.libraryMetadata(
        _activeRelativePath,
        root: _activeLibraryRootId,
        requestTimeout: const Duration(seconds: 30),
      );
      if (!mounted) return;
      setState(() {
        final m = Map<String, dynamic>.from(_meta ?? {});
        m.addAll(fresh);
        _meta = m;
      });
    } catch (_) {
      /* keep merged fields from translate response */
    }
  }

  Future<void> _reloadPlayerMetaFromCatalog() async {
    if (_meta == null) return;
    final meta = Map<String, dynamic>.from(_meta!);
    await _enrichTvMetaFromCatalog(meta);
    await _enrichMovieMetaFromCatalog(meta);
    if (!mounted) return;
    setState(() => _meta = meta);
  }

  Future<void> _loadMetaCastOverlayOnly(int t) async {
    setState(() {
      _metaLoading = true;
      _error = null;
      _playUrl = null;
      _playbackPhase = _PlaybackPhase.idle;
      _showVideoSurface = false;
    });
    Map<String, dynamic>? meta;
    if (_snapshotMatchesPlaybackTarget()) {
      meta = Map<String, dynamic>.from(_catalogSnapshot!);
    } else {
      try {
        meta = await widget.client.libraryMetadata(
          _activeRelativePath,
          root: _activeLibraryRootId,
          requestTimeout: const Duration(seconds: 45),
        );
      } catch (e) {
        if (!mounted || t != _loadMetaToken) return;
        final snap = _catalogSnapshot;
        if (snap != null) {
          meta = Map<String, dynamic>.from(snap);
        } else {
          if (mounted && t == _loadMetaToken) {
            setState(() {
              _error = _userFacingApiFailure(e);
              _meta = null;
              _metaLoading = false;
            });
          }
          return;
        }
      }
    }
    if (!mounted || t != _loadMetaToken) return;
    _ensureVideoKindOnMeta(meta);
    _mergeCatalogSnapshotRichFields(meta);
    setState(() {
      _meta = meta;
      _metaLoading = false;
    });
  }

  Future<void> _loadMeta() async {
    final t = ++_loadMetaToken;
    if (_castOverlayActive) {
      await _loadMetaCastOverlayOnly(t);
      return;
    }
    _sidecarFailedFallback = false;
    _remuxFallbackUsed = false;
    _remuxInputStartSec = 0;
    _episodeHandoffActive = false;
    _resetBingeStateForNewMedia();
    _resetVlcTimelineTracking();
    _lastInteractiveSeekAt = null;
    _lastProgressCommitSec = null;
    _wasCompletedAtStart = false;
    _completedClearedForRewatch = false;
    _cancelDirectPlaybackWatchdog();
    setState(() {
      _metaLoading = true;
      _error = null;
      _playUrl = null;
      _playbackPhase = _PlaybackPhase.idle;
      _showVideoSurface = false;
      _videoFullscreen = false;
      _muxedSubtitleCues = null;
      _muxedSubtitleLoading = false;
      _chapters = const [];
      _nerdStatsVisible = false;
    });
    unawaited(_playResolver.cachedRoots().then((roots) {
      if (mounted) _libraryRootsCache = roots;
    }));
    _videoNativeSize.value = null;
    _sessionPictureBounds = null;
    _sessionPictureProbeSettled = false;
    _sdAspectMode = HomeCinemaSdAspectMode.auto;
    await _initPlaybackOptionsContext();
    if (!mounted) return;
    if (t != _loadMetaToken) {
      if (_metaLoading) {
        setState(() => _metaLoading = false);
      }
      return;
    }
    Map<String, dynamic>? meta;
    if (_snapshotMatchesPlaybackTarget()) {
      meta = Map<String, dynamic>.from(_catalogSnapshot!);
    } else {
      try {
        meta = await widget.client.libraryMetadata(
          _activeRelativePath,
          root: _activeLibraryRootId,
          requestTimeout: const Duration(seconds: 45),
        );
      } catch (e) {
        if (!mounted || t != _loadMetaToken) return;
        final snap = _catalogSnapshot;
        if (snap != null) {
          meta = Map<String, dynamic>.from(snap);
        } else if (_isSshStreamingMetadataError(e)) {
          meta = _minimalPlaybackMeta();
        } else {
          if (mounted && t == _loadMetaToken) {
            setState(() {
              _error = _userFacingApiFailure(e);
              _meta = null;
              _metaLoading = false;
            });
          }
          return;
        }
      }
    }

    if (!mounted || t != _loadMetaToken) return;

    _ensureVideoKindOnMeta(meta);

    _mergeCatalogSnapshotRichFields(meta);

    final localSmbMrl = await _playResolver.resolveLocal(
      rootId: _activeLibraryRootId,
      relativePath: _activeRelativePath,
    );

    unawaited(_runSessionPictureProbe(meta, t));

    /* Range GET probes server; skip when direct ssh/smb play is ready. */
    final String? verifyErr;
    final skipServerVerify = _snapshotMatchesPlaybackTarget() ||
        (_embeddedVlcEngine &&
            localSmbMrl != null &&
            localSmbMrl.isNotEmpty &&
            homecinemaPlaybackPreferDirectNetwork());
    if (skipServerVerify) {
      verifyErr = null;
    } else {
      verifyErr = await widget.client.verifyLibraryFilePlayback(
        _activeRelativePath,
        root: _activeLibraryRootId,
        requestTimeout: const Duration(seconds: 45),
      );
    }
    if (!mounted || t != _loadMetaToken) return;
    if (verifyErr != null &&
        !(_embeddedVlcEngine &&
            localSmbMrl != null &&
            localSmbMrl.isNotEmpty)) {
      final ve = verifyErr;
      unawaited(
        catalogErroredItemsStoreFor(widget.client.base).markErrored(
          _activeLibraryRootId,
          _activeRelativePath,
          reason: ve,
        ),
      );
      final roots = await _playResolver.cachedRoots();
      final physical = formatCatalogPhysicalPathFromRoots(
        roots,
        _activeLibraryRootId,
        _activeRelativePath,
      );
      if (mounted && t == _loadMetaToken) {
        setState(() {
          _meta = meta;
          _error = ve.contains('Connection refused') ||
                  ve.contains('SocketException') ||
                  ve.contains('ClientException')
              ? _userFacingApiFailure(ve)
              : 'Server cannot read this file.\n\n$ve\n\n'
                    'Path:\n$physical';
          _metaLoading = false;
        });
      }
      return;
    }

    await _enrichTvMetaFromCatalog(meta);
    await _enrichMovieMetaFromCatalog(meta);
    if (!mounted || t != _loadMetaToken) return;

    double? resumeSec = widget.resumePositionSec;
    if (resumeSec == null) {
      try {
        final row = await widget.client.libraryPlaybackProgressGetOne(
          _activeRelativePath,
          root: _activeLibraryRootId,
        );
        if (row != null && row['completed'] != true) {
          final p = row['positionSec'];
          final d = row['durationSec'];
          if (p is num && d is num && d > 0) {
            final ratio = p / d;
            if (p >= 5 && ratio < 0.92) resumeSec = p.toDouble();
          }
        } else if (row != null && row['completed'] == true) {
          _wasCompletedAtStart = true;
        }
      } catch (_) {}
    }
    if (!mounted || t != _loadMetaToken) return;
    _pendingResumeSec = resumeSec;
    _resumeApplied = false;
    _sdAutoHint = _inferSdAutoHint(meta);

    _httpPlaybackUrl = _httpFallbackPlaybackUrl(startSec: resumeSec);
    _sftpHttpFallbackUsed = false;
    _resolvedDirectUrl = null;

    final playUrl = await _resolvePlayUrlForEpisode(
      meta: meta,
      rootId: _activeLibraryRootId,
      relativePath: _activeRelativePath,
      resumeSec: resumeSec,
      showTransportSnacks: true,
    );
    if (!mounted || t != _loadMetaToken) return;
    await _refreshPlaybackPrefsFromMeta(meta);
    if (!mounted || t != _loadMetaToken) return;
    await _ensureMediaStreamsBeforePlayback(t);
    if (!mounted || t != _loadMetaToken) return;
    setState(() {
      _meta = meta;
      _playUrl = playUrl;
      _metaLoading = false;
      _playbackPhase = _PlaybackPhase.preparingStream;
      // Soft Stack theater fill: Soft Texture and X11 both start fullscreen so
      // classic 4:3 can height-flush (pillar only). Split-view caps the pane at
      // ~62% height and reads as letterbox gutters.
      if (!_metaLooksLikeMusic(meta) && playUrl != null) {
        _videoFullscreen = true;
      }
    });
    // Video player should take over audio focus and free the music libVLC
    // instance (two embedded VLC players in one process is crash-prone).
    if (!_metaLooksLikeMusic(meta)) {
      unawaited(musicPlaybackController.suspendForVideoPlayer());
    }
    if (_basenameLooksLikeVideoForMuxedSubs(_activeRelativePath)) {
      unawaited(_tryLoadEmbeddedSubtitles(
        t,
        notifyIfMissing: !_playbackPrefs.subtitlesOff,
      ));
    }
    _beginPlaybackShell(playUrl);
    _ensureNowPlayingHeartbeat();
    unawaited(_hydrateTheaterDetail(t));
    if (_bingeContentEligible()) {
      _creditStartSec ??= creditStartSecForEpisode(
        bundle: null,
        durationSec: _readPositiveDurationFromMeta(meta),
        meta: meta,
      );
      unawaited(_ensureBingeNextResolved().then((_) {
        if (mounted) setState(() {});
      }));
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _ensurePlaybackDockTimer();
    });
  }

  void _mergeTheaterMetaFromBundle(
    Map<String, dynamic> meta,
    Map<String, dynamic> bundleMeta,
  ) {
    void takeIfEmpty(String key) {
      final v = bundleMeta[key];
      if (v == null) return;
      if (v is List && v.isEmpty) return;
      if (v is String && v.trim().isEmpty) return;
      final cur = meta[key];
      final curEmpty = cur == null ||
          (cur is String && cur.trim().isEmpty) ||
          (cur is List && cur.isEmpty);
      if (!curEmpty) return;
      if (v is List) {
        meta[key] = v.map((e) {
          if (e is Map) return Map<String, dynamic>.from(e);
          return e;
        }).toList();
      } else if (v is Map) {
        meta[key] = Map<String, dynamic>.from(v);
      } else {
        meta[key] = v;
      }
    }

    final bundleCast = bundleMeta['topCast'];
    if (bundleCast is List && bundleCast.isNotEmpty) {
      final cur = meta['topCast'];
      final curLen = cur is List ? cur.length : 0;
      if (bundleCast.length > curLen) {
        meta['topCast'] = bundleCast.map((e) {
          if (e is Map) return Map<String, dynamic>.from(e);
          return e;
        }).toList();
      }
    }

    for (final key in [
      'genreNames',
      'genres',
      'genre',
      'voteAverage',
      'voteCount',
      'contentRating',
      'runtime',
      'durationSec',
      'tagline',
      'backdropUrl',
      'logoUrl',
      'logoLocalKey',
      'episodeTitle',
      'episodeOverview',
      'episodeAirDate',
      'episodeStillUrl',
      'seasonNumber',
      'episodeNumber',
      'tvShowTitle',
      'overview',
      'releaseDate',
    ]) {
      takeIfEmpty(key);
    }
  }

  Future<void> _hydrateTheaterDetail(int loadToken) async {
    final t = ++_detailHydrateToken;
    final cache = DetailBundleCache(widget.client.base);
    int? catalogRev;
    try {
      final store = CatalogLocalStore(widget.client.base);
      final snap = await store.readSnapshot();
      if (snap != null) {
        catalogRev = parseCatalogPayload(snap).catalogRevision;
      }
    } catch (_) {}

    final needsCast = parseTopCast(_meta?['topCast']).isEmpty;

    Map<String, dynamic>? bundle;
    var fromCache = false;
    if (!needsCast) {
      bundle = await cache.read(
        root: _activeLibraryRootId,
        path: _activeRelativePath,
        catalogRevision: catalogRev,
      );
      bundle ??= await cache.read(
        root: _activeLibraryRootId,
        path: _activeRelativePath,
        ignoreRevision: true,
      );
      final cachedMeta = bundle?['meta'];
      if (cachedMeta is Map &&
          parseTopCast(cachedMeta['topCast']).isEmpty) {
        bundle = null;
      } else if (bundle != null) {
        fromCache = true;
      }
    }

    // Stale detail-cache rows often predate chapters[] — refresh when missing
    // so binge / reopen Soft Stack pips and the chapter strip come back.
    final cacheMissingChapters =
        fromCache && PlaybackChapter.fromBundle(bundle).isEmpty;

    if (bundle == null || cacheMissingChapters) {
      try {
        final fresh = await widget.client.libraryItemDetailBundle(
          _activeRelativePath,
          root: _activeLibraryRootId,
          refreshMeta: false,
          requestTimeout: const Duration(seconds: 60),
        );
        if (t != _detailHydrateToken || !mounted || loadToken != _loadMetaToken) {
          return;
        }
        bundle = fresh;
        fromCache = false;
        await cache.write(
          root: _activeLibraryRootId,
          path: _activeRelativePath,
          catalogRevision: catalogRev,
          bundle: bundle,
        );
      } catch (_) {
        if (bundle == null) return;
      }
    }

    if (t != _detailHydrateToken || !mounted || loadToken != _loadMetaToken) {
      return;
    }
    final bundleMeta = bundle['meta'];
    if (bundleMeta is! Map) return;
    final meta = _meta;
    if (meta == null) return;
    final merged = Map<String, dynamic>.from(meta);
    _mergeTheaterMetaFromBundle(
      merged,
      Map<String, dynamic>.from(bundleMeta),
    );
    final dur = bundle['durationSec'];
    if (dur is num && dur >= 1 && merged['durationSec'] == null) {
      merged['durationSec'] = dur;
    }
    final credit = creditStartSecForEpisode(
      bundle: bundle,
      durationSec: dur is num ? dur.toDouble() : _readPositiveDurationFromMeta(merged),
      meta: merged,
    );
    final fromServer = creditStartSecFromBundle(bundle) != null;
    final chapters = PlaybackChapter.fromBundle(bundle);
    setState(() {
      _meta = merged;
      _creditStartSec = credit;
      _creditStartFromServer = fromServer;
      if (chapters.isNotEmpty) {
        _chapters = chapters;
      } else if (!fromCache) {
        // Network confirmed no chapters — clear. Keep binge-prefetched / prior
        // non-empty list when a chapter-less cache row would otherwise wipe it.
        _chapters = chapters;
      }
    });
  }

  double? _readPositiveDurationFromMeta(Map<String, dynamic> meta) {
    final d = meta['durationSec'];
    if (d is num && d >= 1) return d.toDouble();
    return null;
  }

  Future<void> _persistPlaybackPrefs(PlaybackPreferences prefs) async {
    final store = PlaybackPreferencesStore(widget.client.base);
    final item = _playbackStableItem();
    await store.saveForItem(item, prefs);
    if (!prefs.subtitlesUseSubdlOverlay) return;
    final enriched = Map<String, dynamic>.from(item);
    final meta = _meta;
    if (meta != null) {
      final tid = meta['tmdbId'];
      if (tid != null) enriched['tmdbId'] = tid;
      enriched['kind'] ??= meta['kind'];
      enriched['category'] ??= meta['category'];
    }
    final showKey = playbackPreferencesTvShowStableKey(enriched);
    if (showKey != null) {
      await store.save(
        showKey,
        const PlaybackPreferences(subtitleDelivery: SubtitleDelivery.subdl),
      );
    }
  }

  Future<void> _refreshPlaybackPrefsFromMeta(Map<String, dynamic> meta) async {
    if (widget.playbackPreferences != null) return;
    final item = Map<String, dynamic>.from(meta);
    item['root'] ??= _activeLibraryRootId;
    item['path'] ??= _activeRelativePath;
    final loaded =
        await PlaybackPreferencesStore(widget.client.base).loadForItem(item);
    if (loaded == null || !mounted) return;
    if (loaded.subtitleDelivery == _playbackPrefs.subtitleDelivery &&
        loaded.audioStreamIndex == _playbackPrefs.audioStreamIndex &&
        loaded.subtitleStreamIndex == _playbackPrefs.subtitleStreamIndex &&
        loaded.relativePath == _playbackPrefs.relativePath) {
      return;
    }
    setState(() => _playbackPrefs = loaded);
  }

  void _clearMuxedSubtitles() {
    _subtitleLoadGen++;
    if (!mounted) return;
    setState(() {
      _muxedSubtitleCues = null;
      _muxedSubtitleLoading = false;
      _subtitleSideloadPath = null;
    });
    unawaited(SubtitleX11Overlay.clear());
  }

  bool _subtitleLoadStillCurrent(int loadToken, int gen) =>
      mounted && loadToken == _loadMetaToken && gen == _subtitleLoadGen;

  /// Apply already-fetched SRT (SubDL sheet / cache hit) without a second round-trip.
  Future<void> _applySubtitleSrtBody(
    String body, {
    required int loadToken,
    SubtitleDelivery? delivery,
    List<SrtCue>? parsedCues,
  }) async {
    final gen = ++_subtitleLoadGen;
    final cues = parsedCues ?? parseSrt(body);
    PlaybackPreferences? nextPrefs;
    if (delivery != null) {
      nextPrefs = delivery == SubtitleDelivery.subdl
          ? _playbackPrefs.copyWith(
              subtitleDelivery: SubtitleDelivery.subdl,
              clearSubtitleStreamIndex: true,
            )
          : _playbackPrefs.copyWith(subtitleDelivery: delivery);
    }
    // Commit cues immediately so loading→showing does not wait on disk I/O.
    if (_subtitleLoadStillCurrent(loadToken, gen)) {
      setState(() {
        if (nextPrefs != null) _playbackPrefs = nextPrefs;
        _muxedSubtitleCues = cues.isEmpty ? null : cues;
        _muxedSubtitleLoading = false;
      });
      _publishSubtitleTopLayer();
      final tick = _vlcTick.value;
      if (tick != null) {
        _syncNativeSubtitleOverlay(tick.position);
      }
    }
    if (nextPrefs != null) {
      unawaited(_persistPlaybackPrefs(nextPrefs));
    }
    String? sideloadPath;
    try {
      sideloadPath = await writeSubtitleSideloadTempFile(body);
    } catch (_) {
      sideloadPath = null;
    }
    if (!_subtitleLoadStillCurrent(loadToken, gen)) return;
    setState(() => _subtitleSideloadPath = sideloadPath);
    unawaited(_applyMpvSidecarSubFile(sideloadPath));
  }

  Future<void> _tryLoadEmbeddedSubtitles(
    int loadToken, {
    bool notifyIfMissing = false,
  }) async {
    final gen = ++_subtitleLoadGen;
    if (_playbackPrefs.subtitlesOff) {
      if (_subtitleLoadStillCurrent(loadToken, gen)) {
        setState(() {
          _muxedSubtitleCues = null;
          _muxedSubtitleLoading = false;
          _subtitleSideloadPath = null;
        });
      }
      return;
    }
    if (_subtitleLoadStillCurrent(loadToken, gen)) {
      setState(() => _muxedSubtitleLoading = true);
    }
    try {
      String? body;
      // Text extracts stay short; PGS/OCR needs the client's long embedded budget
      // (minutes). Never wrap bitmap OCR in a 12s timeout — that aborted convert.
      Future<String?> timed(
        Future<String?> req, {
        Duration timeout = const Duration(seconds: 45),
      }) =>
          req.timeout(timeout, onTimeout: () => null);
      if (_playbackPrefs.subtitlesUseSubdlOverlay) {
        body = await timed(widget.client.librarySubtitleFile(
          _activeRelativePath,
          source: 'subdl',
          root: _activeLibraryRootId,
        ));
        body ??= await timed(widget.client.subdlSubtitleTryLocal(
          _activeRelativePath,
          root: _activeLibraryRootId,
        ));
      } else if (_playbackPrefs.subtitlesUseSibling) {
        body = await timed(widget.client.librarySubtitleFile(
          _activeRelativePath,
          source: 'sibling',
          root: _activeLibraryRootId,
        ));
      } else if (_playbackPrefs.subtitlesUseEmbedded) {
        final subIdx = _playbackPrefs.subtitleStreamIndex;
        if (subIdx != null && subIdx >= 0) {
          String? lang;
          MediaStreamEntry? track;
          for (final s in _mediaStreams?.subtitles ?? const <MediaStreamEntry>[]) {
            if (s.index == subIdx) {
              lang = s.language;
              track = s;
              break;
            }
          }
          final bitmap = track != null &&
              mediaStreamCodecIsBitmapSubtitle(track.codec);
          // Bitmap/PGS → SRT via server OCR (pgsrip). Bound wait so "Loading
          // subtitles…" cannot stick forever if OCR/server hangs.
          if (bitmap &&
              _subtitleLoadStillCurrent(loadToken, gen) &&
              SubtitleX11Overlay.isSupported) {
            unawaited(_ensureNativeSubtitleLayout());
            unawaited(
              SubtitleX11Overlay.setText('Converting bitmap subtitles…'),
            );
          }
          body = bitmap
              ? await timed(
                  widget.client.librarySubtitleFile(
                    _activeRelativePath,
                    source: 'embedded',
                    subtitleIndex: subIdx,
                    language: lang,
                    root: _activeLibraryRootId,
                  ),
                  timeout: const Duration(minutes: 12),
                )
              : await timed(widget.client.librarySubtitleFile(
                  _activeRelativePath,
                  source: 'embedded',
                  subtitleIndex: subIdx,
                  language: lang,
                  root: _activeLibraryRootId,
                ));
          if (bitmap &&
              body == null &&
              _subtitleLoadStillCurrent(loadToken, gen)) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'Bitmap/PGS subtitle convert timed out or failed. '
                  'Check server pgsrip, or try Download subtitles.',
                ),
                duration: Duration(seconds: 6),
              ),
            );
          }
        }
      }
      // Stale generation: a newer pick/OCR owns the overlay — never clear it.
      if (!_subtitleLoadStillCurrent(loadToken, gen)) return;
      if (body == null) {
        if (notifyIfMissing) {
          _notifyEmbeddedSubsOverSftpIfNeeded();
        }
        setState(() {
          _muxedSubtitleCues = null;
          _muxedSubtitleLoading = false;
          _subtitleSideloadPath = null;
        });
        unawaited(SubtitleX11Overlay.clear());
        return;
      }
      final cues = parseSrt(body);
      String? sideloadPath;
      try {
        sideloadPath = await writeSubtitleSideloadTempFile(body);
      } catch (_) {
        sideloadPath = null;
      }
      if (!_subtitleLoadStillCurrent(loadToken, gen)) return;
      if (cues.isEmpty) {
        if (notifyIfMissing) {
          _notifyEmbeddedSubsOverSftpIfNeeded();
        }
        // Extract succeeded but parse failed — still sideload for external/native.
        setState(() {
          _muxedSubtitleCues = null;
          _muxedSubtitleLoading = false;
          _subtitleSideloadPath = sideloadPath;
        });
        if (sideloadPath != null) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Subtitle file attached (overlay parse failed).',
              ),
              duration: Duration(seconds: 3),
            ),
          );
        }
        unawaited(_applyMpvSidecarSubFile(sideloadPath));
        return;
      }
      setState(() {
        _muxedSubtitleCues = cues;
        _muxedSubtitleLoading = false;
        _subtitleSideloadPath = sideloadPath;
      });
      _publishSubtitleTopLayer();
      final tick = _vlcTick.value;
      if (tick != null) {
        _syncNativeSubtitleOverlay(tick.position);
      }
      unawaited(_applyMpvSidecarSubFile(sideloadPath));
    } catch (e) {
      if (!_subtitleLoadStillCurrent(loadToken, gen)) return;
      setState(() {
        _muxedSubtitleCues = null;
        _muxedSubtitleLoading = false;
        _subtitleSideloadPath = null;
      });
      unawaited(SubtitleX11Overlay.clear());
      final msg = '$e';
      final ocrHint = RegExp(
        r'subtitle_ocr_unavailable|pgs_ocr_unavailable|pgsrip',
        caseSensitive: false,
      ).hasMatch(msg);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ocrHint
                ? 'Bitmap/PGS subtitles need server OCR '
                    '(pip install \'pgsrip[rapidocr]\').'
                : 'Could not load subtitles for this track. '
                    'Use Download subtitles or external VLC.',
          ),
          duration: const Duration(seconds: 6),
        ),
      );
    }
  }

  void _notifyEmbeddedSubsOverSftpIfNeeded() {
    if (_playbackPrefs.subtitlesOff) return;
    if (_muxedSubtitleCues != null && _muxedSubtitleCues!.isNotEmpty) return;
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Could not load subtitles for this track. '
          'Use Download subtitles or external VLC.',
        ),
        duration: Duration(seconds: 6),
      ),
    );
  }

  HomeCinemaSdAutoHint _inferSdAutoHint(Map<String, dynamic> meta) =>
      inferTvSdAutoHint(meta, catalogSnapshot: _catalogSnapshot);

  PictureCropInsets? get _serverPictureCropInsets =>
      pictureCropInsetsFromMeta(_meta, minConfidence: 0) ??
      pictureCropInsetsFromMeta(_catalogSnapshot, minConfidence: 0);

  double get _pictureBoundsConfidence {
    final m = _meta?['pictureBoundsConfidence'] as num?;
    if (m != null) return m.toDouble();
    return pictureBoundsConfidenceFromMeta(_catalogSnapshot);
  }

  PictureCropInsets? _resolvedPictureCrop(Size coded, Size display) {
    return pictureCropForPlayback(
      coded: coded,
      sessionBounds: _sessionPictureBounds,
      serverCrop: _serverPictureCropInsets,
      serverConfidence: _pictureBoundsConfidence,
      allowClassicSideCrop: _sdAspectMode == HomeCinemaSdAspectMode.tv43 &&
          coded.width > 0 &&
          coded.height > 0 &&
          coded.width / coded.height >= 1.45,
      aspectMode: _sdAspectMode,
      autoHint: _sdAutoHint,
      sessionProbeSettled: _sessionPictureProbeSettled,
    );
  }

  Future<void> _runSessionPictureProbe(
    Map<String, dynamic> meta,
    int loadToken,
  ) async {
    final bounds = await _fetchSessionPictureBounds(meta, loadToken);
    if (!mounted || loadToken != _loadMetaToken) return;
    final cropChanged = bounds?.crop != _sessionPictureBounds?.crop ||
        bounds?.confidence != _sessionPictureBounds?.confidence;
    setState(() {
      _sessionPictureBounds = bounds;
      _sessionPictureProbeSettled = true;
    });
    if (cropChanged) {
      _syncVideoNativeSizeForAspect();
    }
  }

  Future<SessionPictureBounds?> _fetchSessionPictureBounds(
    Map<String, dynamic> meta,
    int loadToken,
  ) async {
    if (!_basenameLooksLikeVideoForMuxedSubs(_activeRelativePath)) {
      return null;
    }
    try {
      final duration = _readPositiveDurationFromMeta(meta);
      final json = await widget.client.probePictureBounds(
        _activeRelativePath,
        root: _activeLibraryRootId,
        durationSec: duration,
      );
      if (!mounted || loadToken != _loadMetaToken) return null;
      return SessionPictureBounds.fromJson(json);
    } catch (_) {
      return null;
    }
  }

  void _syncVideoNativeSizeForAspect() {
    if (_engine == HomeCinemaPlayerEngine.mpv) {
      _syncMpvVideoNativeSize();
      return;
    }
    final t = _vlcTick.value;
    if (t != null && t.videoWidth > 0 && t.videoHeight > 0 && _embeddedVlcEngine) {
      final sz = _displaySizeForCodedFrame(t.videoWidth, t.videoHeight);
      if (_videoNativeSize.value != sz) {
        _videoNativeSize.value = sz;
      }
    }
  }

  String _sdAspectModeLabel(HomeCinemaSdAspectMode mode) => switch (mode) {
        HomeCinemaSdAspectMode.auto => 'Display: auto (edge detect)',
        HomeCinemaSdAspectMode.tv43 => 'Display: 4:3 (cropped)',
        HomeCinemaSdAspectMode.widescreen169 => 'Display: 16:9 (full frame)',
      };

  PictureCropInsets? get _pictureCropInsets {
    final coded = _mpvCodedVideoSize();
    if (coded == null || coded.width <= 0 || coded.height <= 0) {
      return _serverPictureCropInsets;
    }
    final display = vlcDisplaySizeForCodedFrame(
      coded.width.round(),
      coded.height.round(),
      _sdAspectMode,
      _sdAutoHint,
    );
    return _resolvedPictureCrop(coded, display);
  }

  Size _displaySizeForCodedFrame(int codedW, int codedH) {
    final coded = Size(codedW.toDouble(), codedH.toDouble());
    final display = _embeddedVlcEngine
        ? vlcDisplaySizeForCodedFrame(
            codedW,
            codedH,
            _sdAspectMode,
            _sdAutoHint,
          )
        : coded;
    final crop = _resolvedPictureCrop(coded, display);
    if (crop != null && crop.isSignificantOn(coded)) {
      return activePictureSize(coded, crop);
    }
    return display;
  }

  void _beginPlaybackShell(
    String url, {
    bool scheduleFailureWatchdog = true,
  }) {
    final isRemuxUrl =
        url.contains('remux=1') || url.contains('remux=true');
    if (isRemuxUrl) {
      final parsed = Uri.tryParse(url);
      final startRaw = parsed?.queryParameters['startSec'];
      final startVal = startRaw != null ? double.tryParse(startRaw) : null;
      if (startVal != null && startVal >= 0.05) {
        _remuxInputStartSec = startVal;
      }
    }
    _cancelDirectPlaybackWatchdog();
    _logPlaybackStart(url);
    if (scheduleFailureWatchdog &&
        !isRemuxUrl &&
        playbackRemuxServerEligible(_activeRelativePath) &&
        homecinemaPlaybackRemuxAllowed() &&
        _engine == HomeCinemaPlayerEngine.mpv) {
      /* High-bitrate MKV over HTTP streaming can need a long time before first frames;
         do not treat slow start as "needs remux" after only a short wait. */
      final watchSecs = _playUrlLooksLikeDirectNetwork(url)
          ? 120
          : (playbackPrefersRemux(_activeRelativePath) ? 120 : 95);
      _directPlaybackWatchdog = Timer(Duration(seconds: watchSecs), () {
        if (!mounted) return;
        if (_isRemux) return;
        if (_isEnginePlaying()) return;
        if (!homecinemaPlaybackRemuxAllowed()) return;
        _tryRemuxFallback('watchdog');
      });
    }

    _surfaceFallback?.cancel();
    _surfaceFallback = Timer(const Duration(seconds: 45), () {
      if (!mounted) return;
      if (!_showVideoSurface) {
        setState(() {
          _showVideoSurface = true;
          if (_playbackPhase != _PlaybackPhase.playing) {
            _playbackPhase = _PlaybackPhase.buffering;
          }
        });
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_beginPlaybackAfterLayout(url));
    });
  }

  Future<void> _beginPlaybackAfterLayout(String url) async {
    if (!mounted) return;
    setState(() {
      _playbackPhase = _PlaybackPhase.opening;
    });
    if (_embeddedVlcEngine) {
      if (!mounted) return;
      setState(() {
        _showVideoSurface = true;
        _playbackPhase = _PlaybackPhase.buffering;
      });
      _ensureProgressTimer();
      return;
    }
    if (_engine != HomeCinemaPlayerEngine.mpv) {
      return;
    }
    if (_shouldTryMpvSidecar()) {
      await _sidecar?.dispose();
      _sidecar = null;
      _sidecarWasPlaying = false;
      if (!mounted) return;
      MpvSidecarController? scRef;
      scRef = MpvSidecarController(
        onStateChanged: () {
          if (!mounted) return;
          final sc = scRef;
          if (sc == null) return;
          final playing = sc.isActive && !sc.paused && !sc.eof;
          if (playing && !_sidecarWasPlaying) {
            _bumpChromeVisibility();
          } else if (!playing) {
            _cancelChromeHideTimer();
          }
          _sidecarWasPlaying = playing;
          setState(() {
            if (!playing) _chromeVisible = true;
          });
          _clearEpisodeHandoffIfReady(isPlaying: playing);
          var tPos = sc.position;
          var tDur = sc.duration;
          if (_isRemux) {
            tPos = _remuxTimelinePosition(sc.position);
            tDur = _remuxTimelineDuration(sc.duration);
          }
          _maybeAlignCreditStartWithEngine(tDur);
          _touchBingePrefetch(tPos, tDur);
          final rem = tDur - tPos;
          final engineRem = sc.duration - sc.position;
          final allowNearEndPaused = !playing &&
              (sc.eof ||
                  rem <= const Duration(milliseconds: 650) ||
                  engineRem <= const Duration(milliseconds: 650));
          if (playing || allowNearEndPaused) {
            unawaited(
              _checkBingeTriggers(
                sc.position,
                sc.duration,
                playing: playing,
                engineEof: sc.eof,
              ),
            );
          }
        },
      );
      final sc = scRef;
      final ok = await sc.start(
        url,
        subtitleFilePath: _subtitleSideloadPath,
      );
      if (!mounted) {
        await sc.dispose();
        return;
      }
      if (ok) {
        _sidecar = sc;
        setState(() {
          _playbackPhase = _PlaybackPhase.buffering;
          _showVideoSurface = true;
        });
        unawaited(_tryApplyResumeSidecar());
        if (_subtitleSideloadPath != null) {
          unawaited(_applyMpvSidecarSubFile(_subtitleSideloadPath));
        }
        _ensureProgressTimer();
        return;
      }
      await sc.dispose();
      if (homecinemaMpvLogEnabled()) {
        debugPrint(
          '[Home Cinema] mpv sidecar failed; using embedded media_kit. '
          'Set HOMECINEMA_MPV_LOG=1 for details.',
        );
      }
      setState(() {
        _sidecarFailedFallback = true;
      });
      _startEmbeddedMpvKit(url);
      return;
    }
    _startEmbeddedMpvKit(url);
  }

  void _startEmbeddedMpvKit(String url) {
    _ensureMpv();
    _mpvWasPlaying = false;
    _attachMpvListenersIfNeeded();
    _mpvOpenedAt = DateTime.now();
    unawaited(_openEmbeddedMpvAfterTune(url));
  }

  /// media_kit sets libmpv `network-timeout` to **5s** by default — too low for HTTP→SMB.
  /// Soft Stack GPU `file://` mount: short readahead + hr-seek so scrubbing stays
  /// snappy without unbounded demux cache growth.
  Future<void> _openEmbeddedMpvAfterTune(String url) async {
    final p = _mpvPlayer;
    if (p == null) return;
    final isFileUrl = url.trim().toLowerCase().startsWith('file:');
    try {
      final plat = p.platform;
      if (plat != null) {
        final dyn = plat as dynamic;
        await dyn.setProperty(
          'network-timeout',
          '${homecinemaMpvNetworkTimeoutSec()}',
        );
        // Bound demux readahead: file mounts need little; HTTP keeps a larger
        // cushion. Never stage media into app disk caches.
        await dyn.setProperty(
          'demuxer-readahead-secs',
          isFileUrl ? '8' : '60',
        );
        await dyn.setProperty('demuxer-max-bytes', isFileUrl ? '64MiB' : '96MiB');
        await dyn.setProperty(
          'demuxer-max-back-bytes',
          isFileUrl ? '32MiB' : '48MiB',
        );
        // Scrubbing priority: precise seeks on local mounts; force seekable
        // cache lightly for HTTP Range without growing unbounded.
        await dyn.setProperty('hr-seek', 'yes');
        await dyn.setProperty('hr-seek-framedrop', 'yes');
        if (!isFileUrl) {
          await dyn.setProperty('force-seekable', 'yes');
        }
        final af = homecinemaMpvAudioFilterChain();
        if (af != null && af.isNotEmpty) {
          await dyn.setProperty('af', af);
        }
      }
    } catch (_) {}
    if (!mounted || _mpvPlayer == null) return;
    try {
      await _mpvPlayer!.open(mk.Media(url));
    } catch (_) {}
  }

  Future<void> _tryApplyResumeSidecar() async {
    if (_resumeApplied || _pendingResumeSec == null) return;
    if (_isRemux) {
      _resumeApplied = true;
      return;
    }
    final sec = _pendingResumeSec!;
    if (sec < 5) {
      _resumeApplied = true;
      return;
    }
    for (var i = 0; i < 50; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 120));
      if (!mounted) return;
      final sc = _sidecar;
      if (sc == null || !sc.isActive) return;
      if (sc.duration > Duration.zero) {
        await sc.seekAbsolute(sec);
        if (mounted) {
          setState(() {
            _resumeApplied = true;
          });
        }
        return;
      }
    }
    if (mounted) setState(() => _resumeApplied = true);
  }

  void _ensureMpv() {
    if (_mpvPlayer != null) return;
    mk.MediaKit.ensureInitialized();
    final p = mk.Player(
      configuration: mk.PlayerConfiguration(
        title: 'Home Cinema',
        bufferSize: homecinemaMpvMediaKitBufferBytes(),
      ),
    );
    _mpvPlayer = p;
    _mpvController = VideoController(
      p,
      configuration: homecinemaMpvEmbedVideoControllerConfiguration(),
    );
  }

  void _attachMpvListenersIfNeeded() {
    if (_mpvListenersAttached || _mpvPlayer == null) return;
    _mpvListenersAttached = true;
    final p = _mpvPlayer!;
    void tick() {
      if (!mounted) return;
      _syncMpvVideoNativeSize();
      setState(() {});
    }

    _mpvSubs.addAll([
      p.stream.playing.listen((playing) {
        if (playing) {
          _cancelDirectPlaybackWatchdog();
          _playbackPhase = _PlaybackPhase.playing;
          _showVideoSurface = true;
          _ensureProgressTimer();
          if (!_mpvWasPlaying) {
            _bumpChromeVisibility();
          }
          _clearEpisodeHandoffIfReady(isPlaying: true);
        } else {
          _flushProgress();
          _cancelChromeHideTimer();
          if (mounted) setState(() => _chromeVisible = true);
        }
        _mpvWasPlaying = playing;
        tick();
      }),
      p.stream.buffering.listen((b) {
        if (b && !(p.state.playing)) {
          _playbackPhase = _PlaybackPhase.buffering;
        }
        tick();
      }),
      p.stream.position.listen((_) {
        _tryApplyResume();
        final st = p.state;
        _clearEpisodeHandoffIfReady(isPlaying: st.playing);
        if (st.duration > Duration.zero) {
          var tPos = st.position;
          var tDur = st.duration;
          if (_isRemux) {
            tPos = _remuxTimelinePosition(st.position);
            tDur = _remuxTimelineDuration(st.duration);
          }
          _maybeAlignCreditStartWithEngine(tDur);
          _touchBingePrefetch(tPos, tDur);
          final rem = tDur - tPos;
          final engineRem = st.duration - st.position;
          final allowNearEndPaused = !st.playing &&
              (rem <= const Duration(milliseconds: 650) ||
                  engineRem <= const Duration(milliseconds: 650));
          if (st.playing || allowNearEndPaused) {
            unawaited(
              _checkBingeTriggers(
                st.position,
                st.duration,
                playing: st.playing,
                engineEof: !st.playing &&
                    st.duration > Duration.zero &&
                    engineRem <= const Duration(milliseconds: 650),
              ),
            );
          }
        }
        tick();
      }),
      p.stream.duration.listen((d) {
        if (d > Duration.zero) _tryApplyResume();
        tick();
      }),
      p.stream.buffer.listen((_) => tick()),
      p.stream.error.listen((msg) {
        if (msg.trim().isEmpty) return;
        final t0 = _mpvOpenedAt;
        if (t0 != null &&
            DateTime.now().difference(t0) < const Duration(seconds: 4)) {
          return;
        }
        if (_playUrlLooksLikeDirectNetwork(_playUrl)) {
          return;
        }
        _deferRemuxFallback('mpv_error');
      }),
      p.stream.videoParams.listen((_) => _syncMpvVideoNativeSize()),
      p.stream.width.listen((_) => _syncMpvVideoNativeSize()),
      p.stream.height.listen((_) => _syncMpvVideoNativeSize()),
    ]);
  }

  void _onVlcTick(VlcPlaybackTick t) {
    _clearEpisodeHandoffIfReady(
      isPlaying: t.isPlaying,
      videoWidth: t.videoWidth,
      videoHeight: t.videoHeight,
    );
    if (t.videoWidth > 0 && t.videoHeight > 0) {
      final sz = _displaySizeForCodedFrame(t.videoWidth, t.videoHeight);
      if (_videoNativeSize.value != sz) {
        _videoNativeSize.value = sz;
      }
    }
    _syncNativeSubtitleOverlay(t.position);
    if (!mounted) return;

    var needsRebuild = false;
    if (t.isPlaying) {
      _npUserPaused = false;
      _httpBufferingSince = null;
      _cancelDirectPlaybackWatchdog();
      if (_playbackPhase != _PlaybackPhase.playing) {
        _playbackPhase = _PlaybackPhase.playing;
        needsRebuild = true;
      }
      if (!_showVideoSurface) {
        _showVideoSurface = true;
        needsRebuild = true;
      }
      _ensureProgressTimer();
      if (!_vlcWasPlaying) {
        _bumpChromeVisibility();
      }
    } else {
      if (_vlcWasPlaying && !t.isPlaying) {
        _vlcPauseFlushTimer?.cancel();
        _vlcPauseFlushTimer = Timer(const Duration(milliseconds: 750), () {
          if (!mounted) return;
          final cur = _vlcTick.value;
          if (cur != null &&
              cur.duration > Duration.zero &&
              !cur.isPlaying &&
              cur.bufferingProgress > 0.02 &&
              cur.bufferingProgress < 0.99) {
            return;
          }
          _flushProgress(force: true);
        });
      }
      if (t.bufferingProgress > 0.01 && t.bufferingProgress < 0.99) {
        if (_playbackPhase != _PlaybackPhase.buffering) {
          _playbackPhase = _PlaybackPhase.buffering;
          needsRebuild = true;
        }
        _maybeOfferSftpOnHttpBuffering();
      } else if (_playbackPhase == _PlaybackPhase.opening) {
        _playbackPhase = _PlaybackPhase.buffering;
        needsRebuild = true;
      }
      if (!t.isPlaying && _chromeVisible) {
        _cancelChromeHideTimer();
        setState(() => _chromeVisible = true);
        needsRebuild = false;
      }
    }
    _vlcWasPlaying = t.isPlaying;
    _tryApplyResume();
    if (_embeddedVlcEngine) {
      _noteVlcTimeline(t);
      final stalledFor = _vlcStallSince == null
          ? null
          : DateTime.now().difference(_vlcStallSince!);
      final collapsedEof = vlcCollapsedTimelineIsEof(
        everPlayed: _vlcEverPlayed,
        isPlaying: t.isPlaying,
        tickDuration: t.duration,
        lastGoodPos: _vlcLastGoodPos,
        lastGoodDur: _vlcLastGoodDur,
      );
      final inflatedEof = vlcInflatedTailIsEof(
        everPlayed: _vlcEverPlayed,
        isPlaying: t.isPlaying,
        tickPos: t.position,
        tickDur: t.duration,
        stalledFor: stalledFor,
      );
      final nearEof = !t.isPlaying &&
          t.duration > Duration.zero &&
          vlcNearEndRemaining(t.duration - t.position);
      final engineEof = nearEof || collapsedEof || inflatedEof;
      final effective = bingeEffectiveTimeline(
        tickPos: t.position,
        tickDur: t.duration,
        lastGoodPos: _vlcLastGoodPos,
        lastGoodDur: _vlcLastGoodDur,
        useLastGood: collapsedEof ||
            (engineEof &&
                (t.duration <= Duration.zero ||
                    t.position < _vlcLastGoodPos)),
      );
      var tPos = effective.position;
      var tDur = effective.duration;
      if (_isRemux) {
        tPos = _remuxTimelinePosition(effective.position);
        tDur = _remuxTimelineDuration(effective.duration);
      }
      _touchBingePrefetch(tPos, tDur);
      unawaited(
        _checkBingeTriggers(
          effective.position,
          effective.duration,
          playing: t.isPlaying,
          engineEof: engineEof,
        ),
      );
    }
    if (needsRebuild && mounted) setState(() {});
  }

  void _maybeOfferSftpOnHttpBuffering() {
    if (_httpSftpOfferShown) return;
    if (_playUrlLooksLikeDirectNetwork(_playUrl)) return;
    if (_resolvedDirectUrl == null || _resolvedDirectUrl!.isEmpty) return;
    final since = _httpBufferingSince ??= DateTime.now();
    if (DateTime.now().difference(since) < const Duration(seconds: 15)) return;
    _httpSftpOfferShown = true;
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Text(
          'HTTP stream is buffering for a long time. Direct SFTP may be more stable.',
        ),
        duration: const Duration(seconds: 10),
        action: SnackBarAction(
          label: 'Switch to SFTP',
          onPressed: () => unawaited(_switchToDirectPlay()),
        ),
      ),
    );
  }

  void _resetVlcTimelineTracking() {
    _vlcLastGoodPos = Duration.zero;
    _vlcLastGoodDur = Duration.zero;
    _vlcEverPlayed = false;
    _npUserPaused = false;
    _vlcStallPos = null;
    _vlcStallSince = null;
    _bingeForceCompletedProgress = false;
  }

  void _cancelVlcHandoffOpenWatchdog() {
    _vlcHandoffOpenWatchdog?.cancel();
    _vlcHandoffOpenWatchdog = null;
  }

  void _armVlcHandoffOpenWatchdog() {
    _cancelVlcHandoffOpenWatchdog();
    if (!_embeddedVlcEngine) return;
    _vlcHandoffOpenWatchdog = Timer(const Duration(seconds: 14), () {
      if (!mounted) return;
      if (_isEnginePlaying()) return;
      if (_sftpHttpFallbackUsed) return;
      if (!_playUrlLooksLikeDirectNetwork(_playUrl)) return;
      final fallback = _httpFallbackPlaybackUrl();
      if (fallback.trim().isEmpty) return;
      _sftpHttpFallbackUsed = true;
      _httpPlaybackUrl = fallback;
      _vlcAwaitingNewOpen = true;
      _embeddedDecoderKey = GlobalKey();
      setState(() => _playUrl = fallback);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Next episode SFTP open stalled — retrying via HTTP stream.',
            ),
            duration: Duration(seconds: 5),
          ),
        );
      }
    });
  }

  void _noteVlcTimeline(VlcPlaybackTick t) {
    if (t.isPlaying) {
      _vlcEverPlayed = true;
      if (t.duration > Duration.zero) {
        _vlcAwaitingNewOpen = false;
        _cancelVlcHandoffOpenWatchdog();
      }
    }
    if (t.duration > Duration.zero && t.duration.inMilliseconds >= 400) {
      _vlcLastGoodDur = t.duration;
      if (t.position.inMilliseconds >= 400 &&
          (t.position > _vlcLastGoodPos || t.isPlaying)) {
        _vlcLastGoodPos = t.position;
      }
    }
    if (!t.isPlaying && t.duration > Duration.zero) {
      if (_vlcStallPos == t.position) {
        _vlcStallSince ??= DateTime.now();
      } else {
        _vlcStallPos = t.position;
        _vlcStallSince = DateTime.now();
      }
    } else {
      _vlcStallPos = null;
      _vlcStallSince = null;
    }
  }

  bool _vlcShowBufferOverlay(VlcPlaybackTick? t) {
    if (t == null) return false;
    return vlcShowOpeningStreamOverlay(
      isPlaying: t.isPlaying,
      duration: t.duration,
      bufferingProgress: t.bufferingProgress,
      everPlayed: _vlcEverPlayed,
      awaitingNewOpen: _vlcAwaitingNewOpen,
    );
  }

  void _resetBingeStateForNewMedia() {
    _cancelBingeCountdown(resetAll: true);
    _bingePrepGeneration++;
    _bingePrepFuture = null;
    _cachedBingeNext = null;
    _bingeEofNavigated = false;
    _bingeAutoplayDisabled = false;
    _bingeOverlayDismissed = false;
    _bingeCreditMarkedComplete = false;
    _bingeCreditPromptShown = false;
    _bingeEofPostRollArmed = false;
    _creditStartSec = null;
    _creditStartFromServer = false;
    _chapters = const [];
    _nerdStatsVisible = false;
    _bingeRepromptMinTimelinePosition = Duration.zero;
  }

  void _cancelBingeCountdown({bool resetAll = false}) {
    _bingeNavigateTimer?.cancel();
    _bingeNavigateTimer = null;
    _bingeRedrawTimer?.cancel();
    _bingeRedrawTimer = null;
    _bingeNavigateTargetPath = null;
    _bingeNextDisplayTitle = null;
    _bingeDeadline = null;
    _bingeCountdownStartedAt = null;
    if (resetAll) {
      _bingeArmedPath = null;
      _bingeNextRootId = null;
      _bingeAutoplayDisabled = false;
      _bingeOverlayDismissed = false;
    }
  }

  bool _looksLikeMultipartMovieContinue() {
    final mp = _meta?['multipart'];
    if (mp is! Map) return false;
    final pi = mp['partIndex'];
    final pc = mp['partCount'];
    if (pi is! num || pc is! num) return false;
    return pi.toInt() < pc.toInt();
  }

  bool _bingeContentEligible() {
    final kind = '${_meta?['kind'] ?? ''}'.toLowerCase();
    return kind == 'tv' ||
        relativePathLooksLikeTvEpisode(_activeRelativePath) ||
        _looksLikeMultipartMovieContinue();
  }

  bool _shouldPrefetchBinge(Duration timelinePos, Duration timelineDur) {
    if (timelineDur <= Duration.zero) return false;
    final remaining = timelineDur - timelinePos;
    if (remaining <= _kBingePrefetchLead) return true;
    final credit = _creditStartSec;
    if (credit != null && credit > 0) {
      final creditAt = Duration(milliseconds: (credit * 1000).round());
      if (timelinePos >= creditAt - _kBingePrefetchLead) return true;
    }
    return false;
  }

  void _touchBingePrefetch(Duration timelinePos, Duration timelineDur) {
    if (_bingePrepFuture != null) return;
    if (_bingeEofNavigated) return;
    if (!_shouldPrefetchBinge(timelinePos, timelineDur)) return;
    if (!_bingeContentEligible()) return;
    final gen = _bingePrepGeneration;
    _bingePrepFuture = _resolveBingeNextEpisode().then((pend) {
      if (gen != _bingePrepGeneration) return pend;
      _cachedBingeNext = pend;
      return pend;
    });
  }

  Future<_PendingNextEpisode> _ensureBingeNextResolved() async {
    if (_cachedBingeNext != null) return _cachedBingeNext!;
    final gen = _bingePrepGeneration;
    _bingePrepFuture ??= _resolveBingeNextEpisode().then((pend) {
      if (gen != _bingePrepGeneration) return pend;
      _cachedBingeNext = pend;
      return pend;
    });
    return _bingePrepFuture!;
  }

  /// Prefer live engine/remux duration for credit heuristics when catalog is off.
  void _maybeAlignCreditStartWithEngine(Duration timelineDur) {
    if (_creditStartFromServer) return;
    if (timelineDur <= Duration.zero) return;
    if (!_bingeContentEligible()) return;
    final durSec = timelineDur.inMilliseconds / 1000.0;
    final next = creditStartSecForEpisode(
      bundle: null,
      durationSec: durSec,
      meta: _meta,
    );
    if (next == null) return;
    if (_creditStartSec == null ||
        (_creditStartSec! - next).abs() > 0.75) {
      _creditStartSec = next;
    }
  }

  Future<List<Map<String, dynamic>>> _catalogItemsForBinge() async {
    // Prefer scoped TV show episodes when we can identify the show.
    try {
      final meta = _meta;
      final snap = widget.catalogSnapshot ?? _catalogSnapshot;
      final tid = (meta?['tmdbId'] as num?)?.toInt() ??
          (snap?['tmdbId'] as num?)?.toInt();
      final showTitle =
          '${meta?['tvShowTitle'] ?? meta?['showTitle'] ?? snap?['tvShowTitle'] ?? snap?['showTitle'] ?? ''}'
              .trim();
      final root = snap != null
          ? playbackProgressRootFromItem(snap)
          : widget.libraryRootId;
      if ((tid != null && tid > 0) || showTitle.isNotEmpty) {
        final scoped = await widget.client.libraryTvShowEpisodes(
          tmdbTvId: tid,
          showTitle: showTitle.isEmpty ? null : showTitle,
          root: root > 0 ? root : null,
        );
        final items = scoped['items'];
        if (items is List && items.isNotEmpty) {
          return items
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
        }
      }
    } catch (_) {}
    try {
      final snap = CatalogSessionCache.instance.readSnapshot();
      if (snap != null) {
        final items = parseCatalogPayload(snap).items;
        if (items.isNotEmpty) return items;
      }
    } catch (_) {}
    return const [];
  }

  /// Warm chapters + credit for the next episode so binge handoff does not wait
  /// on (or miss) a post-handoff detail-bundle hydrate.
  Future<
      ({
        List<PlaybackChapter> chapters,
        double? creditStartSec,
        bool creditFromServer,
      })> _prefetchChaptersForBinge({
    required int rootId,
    required String relativePath,
    Map<String, dynamic>? meta,
  }) async {
    try {
      final bundle = await widget.client.libraryItemDetailBundle(
        relativePath,
        root: rootId,
        refreshMeta: false,
        requestTimeout: const Duration(seconds: 45),
      );
      final chapters = PlaybackChapter.fromBundle(bundle);
      final fromServer = creditStartSecFromBundle(bundle);
      final durRaw = bundle['durationSec'];
      final durationSec = durRaw is num && durRaw >= 1
          ? durRaw.toDouble()
          : (meta == null ? null : _readPositiveDurationFromMeta(meta));
      final credit = creditStartSecForEpisode(
        bundle: bundle,
        durationSec: durationSec,
        meta: meta,
      );
      return (
        chapters: chapters,
        creditStartSec: credit,
        creditFromServer: fromServer != null,
      );
    } catch (_) {
      return (
        chapters: const <PlaybackChapter>[],
        creditStartSec: null,
        creditFromServer: false,
      );
    }
  }

  Future<_PendingNextEpisode> _resolveBingeNextEpisode() async {
    if (_looksLikeMultipartMovieContinue()) {
      final mp = _meta?['multipart'];
      if (mp is Map) {
        final fromMultipart = await _resolveBingeNextMultipartPart(mp);
        if (fromMultipart.relativePath != null ||
            fromMultipart.verifyError != null) {
          return fromMultipart;
        }
      }
    }

    if (!_bingeContentEligible()) return const _PendingNextEpisode();

    final items = await _catalogItemsForBinge();
    if (!mounted) return const _PendingNextEpisode();
    final candidate = resolveNextTvEpisodeFromCatalog(
      currentPath: _activeRelativePath,
      root: _activeLibraryRootId,
      meta: _meta,
      catalogItems: items,
    );
    if (candidate == null) {
      return const _PendingNextEpisode(relativePath: null, verifyError: null);
    }
    try {
      final err = await widget.client.verifyLibraryFilePlayback(
        candidate.relativePath,
        root: candidate.root,
      );
      if (!mounted) return const _PendingNextEpisode();
      if (err != null) {
        return _PendingNextEpisode(
          relativePath: null,
          verifyError: err,
          rootId: candidate.root,
        );
      }
      final prefetchedMeta = metaFromCatalogRow(
        candidate.catalogRow,
        candidate.relativePath,
        candidate.root,
      );
      String? prefetchedPlayUrl;
      try {
        prefetchedPlayUrl = await _resolvePlayUrlForEpisode(
          meta: prefetchedMeta,
          rootId: candidate.root,
          relativePath: candidate.relativePath,
          resumeSec: null,
        );
      } catch (_) {}
      final chapterWarm = await _prefetchChaptersForBinge(
        rootId: candidate.root,
        relativePath: candidate.relativePath,
        meta: prefetchedMeta,
      );
      if (!mounted) return const _PendingNextEpisode();
      return _PendingNextEpisode(
        relativePath: candidate.relativePath,
        verifyError: null,
        rootId: candidate.root,
        displayTitle: candidate.displayTitle,
        catalogRow: candidate.catalogRow,
        prefetchedMeta: prefetchedMeta,
        prefetchedPlayUrl: prefetchedPlayUrl,
        prefetchedChapters: chapterWarm.chapters,
        prefetchedCreditStartSec: chapterWarm.creditStartSec,
        prefetchedCreditFromServer: chapterWarm.creditFromServer,
      );
    } catch (_) {
      if (!mounted) return const _PendingNextEpisode();
      return const _PendingNextEpisode(
        relativePath: null,
        verifyError: 'Could not verify the next episode file.',
      );
    }
  }

  Future<_PendingNextEpisode> _resolveBingeNextMultipartPart(
    Map<dynamic, dynamic> mp,
  ) async {
    final groupId = mp['groupId'];
    final partIndex = mp['partIndex'];
    final partCount = mp['partCount'];
    if (groupId is! String ||
        partIndex is! num ||
        partCount is! num ||
        partIndex.toInt() >= partCount.toInt()) {
      return const _PendingNextEpisode();
    }
    final wantPart = partIndex.toInt() + 1;
    Map<String, dynamic>? snap = _catalogSnapshot;
    snap ??= await CatalogLocalStore(widget.client.base).readSnapshot();
    final items = snap?['items'];
    if (items is! List) return const _PendingNextEpisode();

    Map<String, dynamic>? nextRow;
    for (final e in items) {
      if (e is! Map) continue;
      final row = Map<String, dynamic>.from(e);
      final rowMp = row['multipart'];
      if (rowMp is! Map) continue;
      if ('${rowMp['groupId']}' != groupId) continue;
      final pi = rowMp['partIndex'];
      if (pi is num && pi.toInt() == wantPart) {
        nextRow = row;
        break;
      }
    }
    if (nextRow == null) {
      return const _PendingNextEpisode(
        verifyError: 'Next part not found in catalog.',
      );
    }
    final nextPath = '${nextRow['path'] ?? ''}';
    if (nextPath.isEmpty) return const _PendingNextEpisode();
    final nextRootRaw = nextRow['root'];
    final nextRoot = nextRootRaw is int
        ? nextRootRaw
        : nextRootRaw is num
            ? nextRootRaw.toInt()
            : _activeLibraryRootId;
    try {
      final err = await widget.client.verifyLibraryFilePlayback(
        nextPath,
        root: nextRoot,
      );
      if (!mounted) return const _PendingNextEpisode();
      if (err != null) {
        return _PendingNextEpisode(
          relativePath: null,
          verifyError: err,
          rootId: nextRoot,
        );
      }
      final prefetchedMeta = metaFromCatalogRow(nextRow, nextPath, nextRoot);
      String? prefetchedPlayUrl;
      try {
        prefetchedPlayUrl = await _resolvePlayUrlForEpisode(
          meta: prefetchedMeta,
          rootId: nextRoot,
          relativePath: nextPath,
          resumeSec: null,
        );
      } catch (_) {}
      final chapterWarm = await _prefetchChaptersForBinge(
        rootId: nextRoot,
        relativePath: nextPath,
        meta: prefetchedMeta,
      );
      if (!mounted) return const _PendingNextEpisode();
      return _PendingNextEpisode(
        relativePath: nextPath,
        verifyError: null,
        rootId: nextRoot,
        displayTitle: '${nextRow['title'] ?? nextPath.split('/').last}',
        catalogRow: nextRow,
        prefetchedMeta: prefetchedMeta,
        prefetchedPlayUrl: prefetchedPlayUrl,
        prefetchedChapters: chapterWarm.chapters,
        prefetchedCreditStartSec: chapterWarm.creditStartSec,
        prefetchedCreditFromServer: chapterWarm.creditFromServer,
      );
    } catch (_) {
      return const _PendingNextEpisode(
        relativePath: null,
        verifyError: 'Could not verify the next part file.',
      );
    }
  }

  Future<void> _markEpisodeCompletedForBinge(
    Duration timelinePos,
    Duration timelineDur,
  ) async {
    var posSec = timelinePos.inMilliseconds / 1000.0;
    var durSec = timelineDur.inMilliseconds / 1000.0;
    if (durSec <= 0 && _vlcLastGoodDur > Duration.zero) {
      durSec = _vlcLastGoodDur.inMilliseconds / 1000.0;
      if (posSec <= 0) {
        posSec = _vlcLastGoodPos.inMilliseconds / 1000.0;
      }
    }
    if (durSec <= 0) return;
    _bingeForceCompletedProgress = true;
    await _savePlaybackProgress(posSec, durSec, true);
  }

  Future<void> _checkCastBingeTriggers(
    double positionSec,
    double durationSec, {
    required bool playing,
  }) async {
    if (!(_castPlayback?.isActive ?? false)) return;
    await _checkBingeTriggers(
      Duration(milliseconds: (positionSec * 1000).round()),
      Duration(milliseconds: (durationSec * 1000).round()),
      playing: playing,
    );
  }

  Future<void> _checkBingeTriggers(
    Duration enginePos,
    Duration engineDur, {
    required bool playing,
    bool engineEof = false,
  }) async {
    if (_bingeEofNavigated ||
        !mounted ||
        _bingeAutoplayDisabled ||
        _bingeHandoffInFlight ||
        _episodeHandoffActive) {
      return;
    }
    if (engineDur <= Duration.zero && !engineEof) return;

    Duration tPos = enginePos;
    Duration tDur = engineDur;
    if (_isRemux) {
      tPos = _remuxTimelinePosition(enginePos);
      tDur = _remuxTimelineDuration(engineDur);
    }

    if (tPos < _bingeRepromptMinTimelinePosition && !engineEof) return;

    _maybeAlignCreditStartWithEngine(tDur);
    _touchBingePrefetch(tPos, tDur);

    final remaining = tDur - tPos;
    final engineRemaining = engineDur - enginePos;
    final atEof = engineEof ||
        (!playing &&
            (remaining <= const Duration(milliseconds: 550) ||
                engineRemaining <= const Duration(milliseconds: 550)));
    final nearEnd = remaining <= _kBingeLeadIn ||
        engineRemaining <= _kBingeLeadIn ||
        atEof;
    final creditStart = _creditStartSec;
    final inCredit = creditStart != null &&
        positionReachedCreditStart(
          position: tPos,
          creditStartSec: creditStart,
        );

    if (!playing && !atEof && !nearEnd && !inCredit) return;
    if (playing && !nearEnd && !inCredit) return;

    if (!_bingeContentEligible()) {
      if (atEof || nearEnd) {
        _bingeEofNavigated = true;
        if (mounted) {
          await _showEndOfPlaybackSheet(isTv: false, nextPath: null);
        }
      }
      return;
    }

    if (inCredit && !_bingeCreditMarkedComplete) {
      _bingeCreditMarkedComplete = true;
      _bingeForceCompletedProgress = true;
      unawaited(_markEpisodeCompletedForBinge(tPos, tDur));
    }

    if (atEof && !_bingeCreditMarkedComplete && _bingeContentEligible()) {
      _bingeCreditMarkedComplete = true;
      _bingeForceCompletedProgress = true;
      unawaited(_markEpisodeCompletedForBinge(tPos, tDur));
    }

    if (!_bingeCreditPromptShown) {
      final pend = await _ensureBingeNextResolved();
      if (!mounted || _bingeEofNavigated) return;
      final next = pend.relativePath;
      if (next == null) {
        if (atEof || nearEnd) {
          _bingeEofNavigated = true;
          await _showEndOfPlaybackSheet(
            isTv: true,
            nextPath: null,
            verifyError: pend.verifyError,
          );
        }
        return;
      }
      _bingeCreditPromptShown = true;
      final tail = bingeAutoplayTail(
        timelineRemaining: remaining,
        engineRemaining: engineRemaining,
        atEof: atEof,
        engineDurationKnown: engineDur > Duration.zero,
      );
      if (atEof) _bingeEofPostRollArmed = true;
      _presentBingeCountdown(
        next,
        tail,
        rootId: pend.rootId,
        displayTitle: pend.displayTitle,
      );
      return;
    }

    // Credit chip already up: arm EOF post-roll once (never reset every tick).
    if (shouldArmEofPostRoll(
          alreadyArmed: _bingeEofPostRollArmed,
          atEof: atEof,
          promptShown: _bingeCreditPromptShown,
        ) &&
        !_bingeOverlayDismissed &&
        _bingeArmedPath != null &&
        _bingeArmedPath!.isNotEmpty) {
      _bingeEofPostRollArmed = true;
      _presentBingeCountdown(
        _bingeArmedPath!,
        Duration.zero,
        rootId: _bingeNextRootId,
        displayTitle: _bingeNextDisplayTitle,
      );
    }
  }

  void _presentBingeCountdown(
    String nextPath,
    Duration timelineRemaining, {
    int? rootId,
    String? displayTitle,
  }) {
    if (!mounted) return;
    _bingeRedrawTimer?.cancel();
    _bingeRedrawTimer = null;
    final tail =
        timelineRemaining.isNegative ? Duration.zero : timelineRemaining;
    final now = DateTime.now();
    final deadline = now.add(tail).add(_kBingePostRollHold);

    void armNavigate() {
      if (!mounted || _bingeAutoplayDisabled || _bingeEofNavigated) return;
      if (_castBingeMode) {
        _bingeEofNavigated = true;
        _cancelBingeCountdown(resetAll: true);
        if (mounted) {
          setState(() {
            _bingeOverlayDismissed = true;
            _bingeNavigateTargetPath = null;
            _bingeDeadline = null;
            _bingeCountdownStartedAt = null;
          });
        }
        return;
      }
      final target = _bingeArmedPath;
      if (target == null || target.isEmpty) return;
      _bingeEofNavigated = true;
      unawaited(_handoffFromCachedBingeNext());
    }

    _bingeArmedPath = nextPath;
    _bingeNextRootId = rootId ?? _activeLibraryRootId;

    _bingeNavigateTimer?.cancel();
    var delay = deadline.difference(DateTime.now());
    if (delay.isNegative) delay = Duration.zero;
    _bingeNavigateTimer = Timer(delay, armNavigate);

    if (!_bingeOverlayDismissed) {
      setState(() {
        _bingeNavigateTargetPath = nextPath;
        _bingeNextDisplayTitle = displayTitle ?? nextPath.split('/').last;
        _bingeDeadline = deadline;
        _bingeCountdownStartedAt = now;
      });

      _bingeRedrawTimer = Timer.periodic(const Duration(milliseconds: 48), (_) {
        if (!mounted || _bingeOverlayDismissed) return;
        if (_bingeNavigateTargetPath == null) return;
        setState(() {});
        if (!DateTime.now().isBefore(deadline)) {
          _bingeRedrawTimer?.cancel();
        }
      });
    }
  }

  void _onBingeDismiss() {
    if (!mounted) return;
    setState(() {
      _bingeOverlayDismissed = true;
      _bingeNavigateTargetPath = null;
      _bingeDeadline = null;
      _bingeCountdownStartedAt = null;
    });
    _bingeRedrawTimer?.cancel();
    _bingeRedrawTimer = null;
  }

  void _onBingePlayNow() {
    final p = _bingeArmedPath ?? _bingeNavigateTargetPath;
    if (!mounted || p == null || p.isEmpty) return;
    if (!_bingeCreditMarkedComplete) {
      _bingeCreditMarkedComplete = true;
      _bingeForceCompletedProgress = true;
      final pos = _vlcLastGoodPos > Duration.zero
          ? _vlcLastGoodPos
          : (_vlcTick.value?.position ?? Duration.zero);
      final dur = _vlcLastGoodDur > Duration.zero
          ? _vlcLastGoodDur
          : (_vlcTick.value?.duration ?? Duration.zero);
      unawaited(_markEpisodeCompletedForBinge(pos, dur));
    }
    _cancelBingeCountdown(resetAll: true);
    setState(() {
      _bingeOverlayDismissed = true;
      _bingeNavigateTargetPath = null;
      _bingeDeadline = null;
      _bingeCountdownStartedAt = null;
    });
    if (_castBingeMode) {
      _bingeEofNavigated = true;
      return;
    }
    _bingeEofNavigated = true;
    unawaited(_handoffFromCachedBingeNext());
  }

  Future<void> _handoffFromCachedBingeNext() async {
    final pend = _cachedBingeNext ?? await _ensureBingeNextResolved();
    await _handoffToNextEpisode(pend);
  }

  bool _skipNextEpisodeEnabled() {
    final path = _cachedBingeNext?.relativePath ?? _bingeArmedPath;
    return _bingeContentEligible() && path != null && path.isNotEmpty;
  }

  void _onSkipNextEpisode() {
    unawaited(_skipNextEpisodeImpl());
  }

  Future<void> _skipNextEpisodeImpl() async {
    final pend = await _ensureBingeNextResolved();
    final path = pend.relativePath;
    if (!mounted || path == null || path.isEmpty) return;
    _bingeEofNavigated = true;
    _cancelBingeCountdown();
    await _handoffToNextEpisode(pend);
  }

  Future<void> _showEndOfPlaybackSheet({
    required bool isTv,
    String? nextPath,
    String? verifyError,
  }) async {
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isDismissible: true,
      showDragHandle: true,
      builder: (ctx) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                isTv
                    ? (verifyError != null
                        ? 'Next episode unavailable'
                        : 'End of episode')
                    : 'Playback finished',
                style: Theme.of(ctx).textTheme.titleLarge,
              ),
              const SizedBox(height: 12),
              if (verifyError != null)
                Text(
                  verifyError,
                  style: TextStyle(
                    color: Theme.of(ctx).colorScheme.error,
                    fontSize: 13,
                  ),
                )
              else
                Text(
                  isTv
                      ? 'No matching next file was found on the share for this naming pattern.'
                      : 'Open the Movies or TV tab to pick another title, or close the player.',
                  style: Theme.of(ctx).textTheme.bodyMedium,
                ),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: () {
                  Navigator.pop(ctx);
                  widget.onClose();
                },
                child: const Text('Close player'),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _handoffToNextEpisode(_PendingNextEpisode pend) async {
    final nextPath = pend.relativePath;
    if (!mounted || nextPath == null || nextPath.isEmpty) return;

    _bingeHandoffInFlight = true;
    _cancelBingeCountdown(resetAll: true);
    _cancelVlcHandoffOpenWatchdog();
    _flushProgress(force: true);
    // Tear down mpv/sidecar; for VLC, drop the pane via a new GlobalKey so the
    // old player disposes cleanly before the next SFTP/HTTP open.
    await _tearDownInAppDecoders(disposeEmbeddedVlc: false);
    if (!mounted) {
      _bingeHandoffInFlight = false;
      return;
    }

    final effectiveRoot = pend.rootId ?? _activeLibraryRootId;
    final loadToken = ++_loadMetaToken;

    final meta = pend.prefetchedMeta != null
        ? Map<String, dynamic>.from(pend.prefetchedMeta!)
        : metaFromCatalogRow(pend.catalogRow, nextPath, effectiveRoot);
    _mergeCatalogSnapshotRichFields(meta);

    _sidecarFailedFallback = false;
    _remuxFallbackUsed = false;
    _remuxInputStartSec = 0;
    _resetBingeStateForNewMedia();
    _resetVlcTimelineTracking();
    _bingeOverlayDismissed = true;
    _bingeRepromptMinTimelinePosition = const Duration(seconds: 15);
    _lastInteractiveSeekAt = null;
    _lastProgressCommitSec = null;
    _wasCompletedAtStart = false;
    _completedClearedForRewatch = false;
    _pendingResumeSec = null;
    _resumeApplied = true;
    _mediaStreamsToken++;
    _cancelDirectPlaybackWatchdog();

    _activeRelativePath = nextPath;
    _activeLibraryRootId = effectiveRoot;
    _subtitleAutoPickPath = null;
    _subtitleSideloadPath = null;
    _muxedSubtitleCues = null;
    _catalogSnapshot = pend.catalogRow != null
        ? Map<String, dynamic>.from(pend.catalogRow!)
        : (pend.prefetchedMeta != null
            ? Map<String, dynamic>.from(pend.prefetchedMeta!)
            : null);

    String? playUrl = pend.prefetchedPlayUrl;
    if (playUrl == null || playUrl.isEmpty) {
      try {
        playUrl = await _resolvePlayUrlForEpisode(
          meta: meta,
          rootId: effectiveRoot,
          relativePath: nextPath,
          resumeSec: null,
        );
      } catch (e) {
        if (!mounted) return;
        setState(() {
          _episodeHandoffActive = false;
          _bingeHandoffInFlight = false;
          _error = _userFacingApiFailure(e);
        });
        return;
      }
    } else if (_playUrlLooksLikeDirectNetwork(playUrl)) {
      _resolvedDirectUrl = playUrl;
    } else {
      _resolvedDirectUrl = null;
    }

    if (!mounted) return;

    _httpPlaybackUrl = _httpFallbackPlaybackUrl();
    _sftpHttpFallbackUsed = false;
    _sdAutoHint = _inferSdAutoHint(meta);
    _sdAspectMode = HomeCinemaSdAspectMode.auto;

    _sessionPictureBounds = null;
    _sessionPictureProbeSettled = false;
    unawaited(_runSessionPictureProbe(meta, loadToken));

    // Apply warmed chapters/credit in the same frame as the new meta so Soft
    // Stack pips + chapter strip do not vanish across binge transitions.
    void applyHandoffChrome({required String? url}) {
      _episodeHandoffActive = true;
      _error = null;
      _meta = meta;
      _playUrl = url;
      _showVideoSurface = true;
      _playbackPhase = _PlaybackPhase.preparingStream;
      _muxedSubtitleCues = null;
      _muxedSubtitleLoading = false;
      _mediaStreams = null;
      _mediaStreamsLoading = false;
      _chapters = pend.prefetchedChapters;
      if (pend.prefetchedCreditStartSec != null) {
        _creditStartSec = pend.prefetchedCreditStartSec;
        _creditStartFromServer = pend.prefetchedCreditFromServer;
      }
    }

    // Recreate embedded VLC pane: null URL + new key disposes old player first.
    if (_embeddedVlcEngine) {
      _vlcAwaitingNewOpen = true;
      _vlcPlayer = null;
      _vlcTick.value = null;
      _embeddedDecoderKey = GlobalKey();
      setState(() => applyHandoffChrome(url: null));
      await Future<void>.delayed(Duration.zero);
      if (!mounted) {
        _bingeHandoffInFlight = false;
        return;
      }
    }

    setState(() => applyHandoffChrome(url: playUrl));

    _beginPlaybackShell(playUrl!, scheduleFailureWatchdog: true);
    _ensureNowPlayingHeartbeat();
    if (_embeddedVlcEngine) {
      _armVlcHandoffOpenWatchdog();
    }
    unawaited(_persistPlaybackPrefs(_playbackPrefs));
    unawaited(_hydrateTheaterDetail(loadToken));
    unawaited(_probeMediaStreams());
    _bingeHandoffInFlight = false;

    if (_bingeContentEligible()) {
      _creditStartSec ??= creditStartSecForEpisode(
        bundle: null,
        durationSec: _readPositiveDurationFromMeta(meta),
        meta: meta,
      );
      unawaited(_ensureBingeNextResolved().then((_) {
        if (mounted) setState(() {});
      }));
    }

    if (_basenameLooksLikeVideoForMuxedSubs(nextPath)) {
      unawaited(_tryLoadEmbeddedSubtitles(
        loadToken,
        notifyIfMissing: !_playbackPrefs.subtitlesOff,
      ));
    }

    _ensurePlaybackDockTimer();
  }

  void _clearEpisodeHandoffIfReady({bool isPlaying = false, int videoWidth = 0, int videoHeight = 0}) {
    if (!_episodeHandoffActive) return;
    if (isPlaying || (videoWidth > 0 && videoHeight > 0)) {
      _episodeHandoffActive = false;
      _bingeHandoffInFlight = false;
    }
  }

  void _tryApplyResume() {
    if (_sidecar != null && _sidecar!.isActive) return;
    if (_resumeApplied || _pendingResumeSec == null) return;
    if (_isRemux) {
      /* Continue watching uses ?startSec= on remux; client seek is unreliable. */
      _resumeApplied = true;
      return;
    }
    final sec = _pendingResumeSec!;
    if (sec < 5) {
      _resumeApplied = true;
      return;
    }
    if (_engine == HomeCinemaPlayerEngine.mpv && _mpvPlayer != null) {
      final d = _mpvPlayer!.state.duration;
      if (d > Duration.zero) {
        unawaited(
          _mpvPlayer!.seek(Duration(milliseconds: (sec * 1000).round())),
        );
        _resumeApplied = true;
      }
      return;
    }
    if (_vlcPlayer != null) {
      final d = _vlcTick.value?.duration ?? Duration.zero;
      if (d.inMilliseconds > 0) {
        _vlcPlayer!.seek(Duration(milliseconds: (sec * 1000).round()));
        _resumeApplied = true;
      }
    }
  }

  void _ensureProgressTimer() {
    _progressTimer?.cancel();
    _progressTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      _flushProgress();
    });
    _ensureNowPlayingHeartbeat();
  }

  void _ensureNowPlayingHeartbeat() {
    if (_npHeartbeatTimer != null) return;
    _npHeartbeatTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      _publishNowPlayingHeartbeat();
    });
    _publishNowPlayingHeartbeat();
  }

  void _stopNowPlayingHeartbeat() {
    _npHeartbeatTimer?.cancel();
    _npHeartbeatTimer = null;
  }

  /// NP pause follows the user, not libVLC isPlaying flaps during play.
  bool _npTransportPaused() {
    if (_npUserPaused) return true;
    return false;
  }

  /// Library-path heartbeat that does not require [_playUrl] (handoff / buffer).
  void _publishNowPlayingHeartbeat() {
    if (_activeRelativePath.trim().isEmpty) return;
    final clock = _displayPlayhead();
    var pos = clock.position;
    var dur = clock.duration;
    final paused = _npTransportPaused();
    if (pos.inMilliseconds < 400 && (_lastProgressCommitSec ?? 0) >= 1) {
      unawaited(_heartbeatNowPlayingSession(
        positionSec: null,
        durationSec: dur.inMilliseconds > 0 ? dur.inMilliseconds / 1000.0 : null,
        paused: paused,
      ));
      return;
    }
    unawaited(_heartbeatNowPlayingSession(
      positionSec: pos.inMilliseconds / 1000.0,
      durationSec: dur.inMilliseconds > 0 ? dur.inMilliseconds / 1000.0 : null,
      paused: paused,
    ));
  }

  MouseCursor get _videoCursor =>
      !_chromeVisible && _isEnginePlaying()
          ? SystemMouseCursors.none
          : SystemMouseCursors.basic;

  void _cancelChromeHideTimer() {
    _chromeHideTimer?.cancel();
    _chromeHideTimer = null;
  }

  void _bumpChromeVisibility() {
    if (!mounted) return;
    final wasVisible = _chromeVisible;
    _chromeVisible = true;
    // Show immediately — do not wait a post-frame (felt laggy on hover).
    if (!wasVisible) {
      setState(() {});
      _publishTheaterOverlayLayer();
    }
    _cancelChromeHideTimer();
    final playing = _isEnginePlaying();
    if (!playing) return;
    _chromeHideTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted) return;
      if (!_isEnginePlaying()) return;
      setState(() => _chromeVisible = false);
      _publishTheaterOverlayLayer();
    });
  }

  /// Sync root OverlayEntry with route visibility (clear when covered / leaving).
  void _publishFloatingPlayerChrome() {
    if (!playbackRouteTracker.playerRouteOnTop.value ||
        playbackRouteTracker.playerLeaving.value ||
        playbackRouteTracker.playerCoveredByOverlay.value) {
      _subtitleOverlayPublishFp = 'clear';
      PlayerChromeOverlayBridge.instance.clear();
      return;
    }
    _publishTheaterOverlayLayer();
  }

  void _flushProgress({bool force = false, bool endSession = false}) {
    if (_playUrl == null) {
      if (!endSession) _publishNowPlayingHeartbeat();
      return;
    }
    final clock = _displayPlayhead();
    var playing = clock.playing;
    var pos = clock.position;
    var dur = clock.duration;
    var skipResumeWrite = false;
    if (!force) {
      if (!playing) {
        if (pos.inMilliseconds < 400 && dur.inMilliseconds < 400) {
          skipResumeWrite = true;
        }
        final t = _vlcTick.value;
        if (_embeddedVlcEngine &&
            t != null &&
            t.duration > Duration.zero &&
            !t.isPlaying &&
            t.bufferingProgress > 0.02 &&
            t.bufferingProgress < 0.99) {
          /* libVLC often drops [isPlaying] during seek/buffer; skip resume write. */
          skipResumeWrite = true;
        }
      }
    }
    var durSec = dur.inMilliseconds / 1000.0;
    var posSec = pos.inMilliseconds / 1000.0;
    if (posSec < 1 && !force) {
      final last = _lastProgressCommitSec;
      if (last != null && last >= 1) {
        skipResumeWrite = true;
      } else if (!endSession) {
        // Brand-new open — keep NP alive without claiming 0:00 is the playhead.
        unawaited(_heartbeatNowPlayingSession(
          positionSec: null,
          durationSec: durSec > 0 ? durSec : null,
          paused: _npTransportPaused(),
        ));
        return;
      }
    }
    if (_bingeForceCompletedProgress &&
        (durSec <= 10 || posSec < 1) &&
        _vlcLastGoodDur > Duration.zero) {
      durSec = _vlcLastGoodDur.inMilliseconds / 1000.0;
      if (posSec < 1) {
        posSec = _vlcLastGoodPos.inMilliseconds / 1000.0;
      }
    }
    // Publish the transport-bar clock even when resume storage is skipped.
    // Omit a collapsed 0:00 sample so the server keeps the last real playhead.
    if (!endSession) {
      final collapsed = pos.inMilliseconds < 400 &&
          !force &&
          (_lastProgressCommitSec ?? 0) >= 1 &&
          !_bingeForceCompletedProgress;
      unawaited(_heartbeatNowPlayingSession(
        positionSec: collapsed ? null : posSec,
        durationSec: durSec > 0 ? durSec : null,
        paused: _npTransportPaused(),
      ));
    }
    if (skipResumeWrite && !endSession) {
      return;
    }
    final completed = !endSession &&
        (_bingeForceCompletedProgress ||
            (durSec > 10 && posSec / durSec > 0.92));
    unawaited(_savePlaybackProgress(
      posSec,
      durSec,
      completed,
      active: endSession ? false : null,
      paused: endSession ? true : !playing,
    ));
  }

  /// Refresh NAS Now Playing TTL without writing resume progress.
  Future<void> _heartbeatNowPlayingSession({
    double? positionSec,
    double? durationSec,
    required bool paused,
    bool endSession = false,
  }) async {
    if (_activeRelativePath.trim().isEmpty) return;
    final np = _npDisplayMeta();
    final ct = _metaLooksLikeMusic(_meta)
        ? 'music'
        : _metaLooksLikeTv(_meta)
            ? 'tv'
            : 'movie';
    try {
      await widget.client.nowPlayingSessionPut(
        path: _activeRelativePath,
        root: _activeLibraryRootId,
        active: !endSession,
        playing: !endSession && !paused,
        paused: paused || endSession,
        clientId: _npClientId(),
        deviceName: _npDeviceName(),
        title: np.title,
        subtitle: np.subtitle,
        posterUrl: np.posterUrl,
        positionSec: positionSec,
        durationSec: durationSec,
        contentType: ct,
      );
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[Home Cinema] NP session heartbeat failed: $e');
      }
    }
  }

  Future<void> _savePlaybackProgress(
    double posSec,
    double durSec,
    bool completed, {
    bool? active,
    bool? paused,
  }) async {
    if (!completed) {
      final last = _lastProgressCommitSec;
      final recentSeek = _lastInteractiveSeekAt != null &&
          DateTime.now().difference(_lastInteractiveSeekAt!) <
              const Duration(seconds: 5);
      if (last != null &&
          last > 15 &&
          !recentSeek &&
          posSec + 1.5 < last) {
        /* Drop resume write on racey backward jumps — still refresh NP TTL. */
        unawaited(_heartbeatNowPlayingSession(
          positionSec: posSec,
          durationSec: durSec > 0 ? durSec : null,
          paused: paused ?? !_isEnginePlaying(),
        ));
        return;
      }
    }
    try {
      final clearCompleted = !completed &&
          _wasCompletedAtStart &&
          !_completedClearedForRewatch &&
          posSec >= 0.5;
      final np = _npDisplayMeta();
      // Keep Now Playing alive through the CW "completed" threshold; only an
      // explicit active:false (player dispose / endSession) clears the session.
      final sessionActive = active ?? true;
      final enginePlaying = !(paused ?? !_isEnginePlaying());
      await widget.client.libraryPlaybackProgressPut(
        root: _activeLibraryRootId,
        path: _activeRelativePath,
        positionSec: posSec,
        durationSec: durSec > 0 ? durSec : null,
        completed: completed,
        clearCompleted: clearCompleted,
        active: sessionActive,
        playing: sessionActive && enginePlaying,
        paused: paused ?? !_isEnginePlaying(),
        clientId: _npClientId(),
        deviceName: _npDeviceName(),
        title: np.title,
        subtitle: np.subtitle,
        posterUrl: np.posterUrl,
      );
      if (clearCompleted) _completedClearedForRewatch = true;
      if (completed || posSec >= 0.5) {
        _lastProgressCommitSec = posSec;
      }
    } catch (e, st) {
      if (kDebugMode) {
        debugPrint('[Home Cinema] playback-progress PUT failed: $e\n$st');
      }
      // Progress write failed — still try to keep NP alive.
      if (active != false) {
        unawaited(_heartbeatNowPlayingSession(
          positionSec: posSec,
          durationSec: durSec > 0 ? durSec : null,
          paused: paused ?? !_isEnginePlaying(),
        ));
      }
    }
  }

  String _playbackEngineTransportLabel() {
    final engine =
        _engine == HomeCinemaPlayerEngine.vlc ? 'libVLC' : 'media_kit';
    final mode = _currentTransportMode();
    return '$engine · ${playbackTransportLabel(mode)}';
  }

  Future<void> _applyMpvSidecarSubFile(String? path) async {
    final sc = _sidecar;
    if (sc == null || !sc.isActive) return;
    final p = path?.trim() ?? '';
    if (p.isEmpty) return;
    try {
      await sc.setSubFile(p);
    } catch (_) {}
  }

  String _sanitizedUrlForLog(String url) {
    try {
      final u = Uri.parse(url);
      if (u.userInfo.isNotEmpty) {
        return u.replace(userInfo: '***').toString();
      }
      return url;
    } catch (_) {
      return url;
    }
  }

  void _logPlaybackStart(String url) {
    if (!kDebugMode) return;
    debugPrint(
      '[Home Cinema] playback: ${_playbackEngineTransportLabel()} '
      'url=${_sanitizedUrlForLog(url)}',
    );
  }

  String _phaseLabel() {
    final base = switch (_playbackPhase) {
      _PlaybackPhase.idle => 'Idle',
      _PlaybackPhase.preparingStream => 'Preparing stream…',
      _PlaybackPhase.opening => 'Opening media…',
      _PlaybackPhase.buffering => 'Buffering…',
      _PlaybackPhase.playing => 'Playing',
    };
    if (_playbackPhase == _PlaybackPhase.idle) return base;
    return '$base (${_playbackEngineTransportLabel()})';
  }

  double? _snapshotPlaybackSecForVlc() {
    if (_sidecar != null && _sidecar!.isActive) {
      var sec = _sidecar!.position.inMilliseconds / 1000.0;
      if (_isRemux) sec += _remuxInputStartSec;
      return sec;
    }
    if (_engine == HomeCinemaPlayerEngine.mpv && _mpvPlayer != null) {
      var sec = _mpvPlayer!.state.position.inMilliseconds / 1000.0;
      if (_isRemux) sec += _remuxInputStartSec;
      return sec;
    }
    if (_vlcPlayer != null) {
      final ps = _vlcPlayer!.position;
      var sec = (ps.position ?? Duration.zero).inMilliseconds / 1000.0;
      if (_isRemux) sec += _remuxInputStartSec;
      return sec;
    }
    final t = _vlcTick.value;
    if (t != null) {
      var sec = t.position.inMilliseconds / 1000.0;
      if (_isRemux) sec += _remuxInputStartSec;
      return sec;
    }
    final pending = _pendingResumeSec;
    if (pending != null && pending >= 5) return pending;
    return null;
  }

  Future<void> _tearDownInAppDecoders({bool disposeEmbeddedVlc = true}) async {
    _progressTimer?.cancel();
    _progressTimer = null;
    // Keep [_npHeartbeatTimer] — NP must survive decoder rebuilds.
    _cancelDirectPlaybackWatchdog();
    for (final s in _mpvSubs) {
      await s.cancel();
    }
    _mpvSubs.clear();
    _mpvListenersAttached = false;
    await _sidecar?.dispose();
    _sidecar = null;
    // Aggressive-enough Soft Stack media_kit dispose: stop decode, then dispose
    // player/controller so textures and demux caches release on leave. Avoid
    // thrashing mid-scrub by only tearing down on leave/rebuild paths.
    final mpv = _mpvPlayer;
    _mpvPlayer = null;
    _mpvController = null;
    if (mpv != null) {
      try {
        await mpv.stop();
      } catch (_) {}
      try {
        await mpv.dispose();
      } catch (_) {}
    }
    if (disposeEmbeddedVlc) {
      // Release pane ownership first so PlayerVlcPane.dispose won't double-free.
      try {
        _vlcReleaseOwnership?.call();
      } catch (_) {}
      _vlcReleaseOwnership = null;
      try {
        _vlcPlayer?.stop();
      } catch (_) {}
      try {
        _vlcPlayer?.dispose();
      } catch (_) {}
      _vlcPlayer = null;
      _x11SinkAllowed.value = false;
      _vlcPaneState?.releaseForLeave();
    }
    _vlcTick.value = null;
    _videoNativeSize.value = null;
  }

  Future<void> _openStandaloneVlc() async {
    if (_playUrl == null || !mounted) return;

    final snap = _snapshotPlaybackSecForVlc();
    final resumeForVlc = snap != null && snap >= 1 ? snap : null;

    // Resolve `smb://` and tear down in-app decoders in parallel so external VLC is not
    // blocked behind slow mpv/libVLC disposal or a busy catalog/poster connection pool.
    final mrlFuture = _playResolver.resolve(
      rootId: _activeLibraryRootId,
      relativePath: _activeRelativePath,
      client: widget.client,
    );
    final tearFuture = _tearDownInAppDecoders();
    final mrl = await mrlFuture;
    if (!mounted) return;
    if (mrl == null || mrl.trim().isEmpty) {
      await tearFuture;
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Could not open VLC or resolve a direct play URL for this title. '
            'Browse once while the server is online to cache library roots, '
            'or check LIBRARY_SSH_* / .env.',
          ),
        ),
      );
      setState(() {
        _vlcExternalMode = false;
      });
      if (_playUrl != null) {
        _beginPlaybackShell(_playUrl!, scheduleFailureWatchdog: false);
      }
      return;
    }

    final proc = await startTrackedStandaloneVlc(
      standaloneVlcArgvForMedia(
        mrl.trim(),
        startTimeSec: resumeForVlc,
        subtitleFilePath: _subtitleSideloadPath,
      ),
    );
    await tearFuture;
    if (!mounted) return;
    if (proc == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Could not open VLC or resolve a direct play URL for this title. '
            'Browse once while the server is online to cache library roots, '
            'or check LIBRARY_SSH_* / .env.',
          ),
        ),
      );
      setState(() {
        _vlcExternalMode = false;
      });
      if (_playUrl != null) {
        _beginPlaybackShell(_playUrl!, scheduleFailureWatchdog: false);
      }
      return;
    }

    try {
      final prev = _trackedVlcProcess;
      if (prev != null) {
        try {
          prev.kill();
        } catch (_) {}
      }
    } catch (_) {}

    _trackedVlcProcess = proc;
    setState(() {
      _vlcExternalMode = true;
      _playbackPhase = _PlaybackPhase.idle;
      _showVideoSurface = false;
    });

    proc.exitCode.then((code) {
      if (!mounted) return;
      if (!identical(_trackedVlcProcess, proc)) return;
      _trackedVlcProcess = null;
      setState(() {
        _vlcExternalMode = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('VLC closed (exit code $code).')),
      );
    });
  }

  String? _castPosterFromMeta(Map<String, dynamic>? m) {
    if (m == null) return null;
    final local = resolveCatalogCachedImageUri(
      widget.client,
      m['posterLocalKey'] as String?,
    );
    if (local != null) return local;
    final u = m['posterUrl'];
    if (u is String && u.trim().startsWith('http')) return u.trim();
    return null;
  }

  Future<void> _playOnTv() async {
    if (_castInFlight || !mounted) return;
    setState(() => _castInFlight = true);
    try {
      final snap = _snapshotPlaybackSecForVlc();
      final resumeForCast = snap != null && snap >= 1 ? snap : null;
      final dur = _vlcTick.value?.duration.inSeconds.toDouble();
      final m = _meta;
      final title =
          (m?['title'] as String?)?.trim().isNotEmpty == true
              ? (m!['title'] as String).trim()
              : _activeRelativePath.split('/').last;
      final subIdx = _playbackPrefs.subtitlesOff
          ? null
          : (_playbackPrefs.subtitlesUseEmbedded
              ? _playbackPrefs.subtitleStreamIndex
              : null);
      final result = await runPlayOnTv(
        context,
        widget.client,
        root: _activeLibraryRootId,
        relativePath: _activeRelativePath,
        title: title,
        subtitle: (m?['episodeTitle'] as String?)?.trim(),
        posterUrl: _castPosterFromMeta(m),
        resumeSec: resumeForCast,
        durationSec: dur != null && dur > 0
            ? dur
            : _catalogDurationSec(),
        catalogMeta: m,
        audioIndex: _playbackPrefs.audioStreamIndex,
        subtitleIndex: subIdx,
      );
      if (!mounted || result == null) return;
      if (!result.fallback && (result.deviceName?.isNotEmpty ?? false)) {
        await _stopLocalPlaybackForCast();
        _pauseForRouteOverlay();
        setState(() => _castBingeMode = true);
      }
    } finally {
      if (mounted) setState(() => _castInFlight = false);
    }
  }

  Future<void> _togglePlayPause() async {
    _npUserPaused = _isEnginePlaying();
    if (_sidecar != null && _sidecar!.isActive) {
      await _sidecar!.cyclePause();
      if (mounted) setState(() {});
      _flushProgress(force: true);
      return;
    }
    if (_engine == HomeCinemaPlayerEngine.mpv && _mpvPlayer != null) {
      await _mpvPlayer!.playOrPause();
      _flushProgress(force: true);
      return;
    }
    _vlcPlayer?.playOrPause();
    _flushProgress(force: true);
  }

  Future<void> _seekTo(Duration target) async {
    _lastInteractiveSeekAt = DateTime.now();
    _vlcPauseFlushTimer?.cancel();
    _vlcPauseFlushTimer = null;
    if (_isRemux) {
      final sec = target.inMilliseconds / 1000.0;
      final clamped = sec < 0 ? 0.0 : sec;
      final startParam = clamped >= 0.05 ? clamped : null;
      final url = _playbackUrl(
        remux: true,
        startSec: startParam,
      );
      if (!mounted) return;
      setState(() {
        _playUrl = url;
        _remuxInputStartSec = startParam ?? 0;
        _playbackPhase = _PlaybackPhase.preparingStream;
        _showVideoSurface = false;
      });
      if (_sidecar != null && _sidecar!.isActive) {
        await _sidecar!.loadFile(url);
        if (mounted) {
          setState(() {
            _playbackPhase = _PlaybackPhase.buffering;
            _showVideoSurface = true;
          });
        }
        return;
      }
      _beginPlaybackShell(url, scheduleFailureWatchdog: false);
      return;
    }
    if (_sidecar != null && _sidecar!.isActive) {
      await _sidecar!.seekAbsolute(target.inMilliseconds / 1000.0);
      if (mounted) setState(() {});
      return;
    }
    if (_engine == HomeCinemaPlayerEngine.mpv && _mpvPlayer != null) {
      await _seekMpvAbsolute(target);
      return;
    }
    _vlcPlayer?.seek(target);
  }

  /// Soft Stack media_kit seek — absolute scrub with one retry if playhead
  /// stays far from the target (common on first seek before demux is warm).
  Future<void> _seekMpvAbsolute(Duration target) async {
    final p = _mpvPlayer;
    if (p == null) return;
    final clamped =
        target < Duration.zero ? Duration.zero : target;
    try {
      await p.seek(clamped);
    } catch (_) {
      return;
    }
    // Brief settle; if still far, retry once (hr-seek should land closer).
    await Future<void>.delayed(const Duration(milliseconds: 80));
    if (!mounted || _mpvPlayer != p) return;
    final landed = p.state.position;
    final driftMs = (landed.inMilliseconds - clamped.inMilliseconds).abs();
    if (driftMs > 2500) {
      try {
        await p.seek(clamped);
      } catch (_) {}
    }
    if (mounted) setState(() {});
  }

  Widget _mpvSidecarPlaceholder() {
    final poster =
        _meta != null ? resolveCatalogPosterUri(widget.client, _meta!) : null;
    return ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (poster != null)
            Positioned.fill(
              child: Opacity(
                opacity: 0.22,
                child: Image.network(
                  poster,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                ),
              ),
            ),
          Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.video_library_outlined,
                    color: Colors.white70,
                    size: 56,
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Playing in mpv',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Video is in the separate mpv window.\n'
                    'Use the controls below or the mpv window.',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.76),
                      fontSize: 14,
                      height: 1.45,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _vlcExternalIdlePanel() {
    final poster =
        _meta != null ? resolveCatalogPosterUri(widget.client, _meta!) : null;
    return ColoredBox(
      color: const Color(0xFF121212),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (poster != null)
            Positioned.fill(
              child: Opacity(
                opacity: 0.18,
                child: Image.network(
                  poster,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                ),
              ),
            ),
          Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.open_in_new,
                    color: Colors.orange.shade200,
                    size: 48,
                  ),
                  const SizedBox(height: 20),
                  Text(
                    'Playing in VLC',
                    style: TextStyle(
                      color: Colors.orange.shade100,
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'In-app decoders are stopped. Use the VLC window.\n'
                    'VLC opens the file over SFTP/SSH using credentials from your .env (not HTTP).\n'
                    'Quit VLC to return here, or tap Resume below to take over playback.',
                    style: TextStyle(
                      color: Colors.white70,
                      fontSize: 14,
                      height: 1.45,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _resumeInAppAfterExternalVlc() async {
    final url = _playUrl;
    if (url == null || !mounted) return;
    try {
      _trackedVlcProcess?.kill();
    } catch (_) {}
    _trackedVlcProcess = null;
    setState(() {
      _vlcExternalMode = false;
    });
    _beginPlaybackShell(url, scheduleFailureWatchdog: false);
  }

  Widget _playbackOverlay() {
    final poster = _meta != null
        ? resolveCatalogPosterUri(widget.client, _meta!)
        : null;
    return Material(
      color: Colors.black.withValues(alpha: 0.92),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (poster != null)
            Positioned.fill(
              child: Opacity(
                opacity: 0.35,
                child: Image.network(
                  poster,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                ),
              ),
            ),
          Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CircularProgressIndicator(),
                const SizedBox(height: 20),
                Text(
                  _phaseLabel(),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 32),
                  child: Text(
                    'The first frames can take a while over the network.',
                    style: TextStyle(color: Colors.white70, fontSize: 13),
                    textAlign: TextAlign.center,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _wrapVideoStackWithCast(Widget child) {
    final cast = _castPlayback;
    if (cast == null || !cast.isActive) return child;
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(child: child),
        Positioned.fill(
          child: CastOverlay(
            client: widget.client,
            state: cast,
            onStopCast: () => unawaited(_stopCasting()),
          ),
        ),
        ..._castBingeStackChildren(),
      ],
    );
  }

  List<Widget> _castBingeStackChildren() {
    final path = _bingeNavigateTargetPath;
    if (path == null || _bingeOverlayDismissed) return const [];
    final started = _bingeCountdownStartedAt;
    final deadline = _bingeDeadline;
    if (started == null || deadline == null) return const [];
    final title = _bingeNextDisplayTitle ?? path.split('/').last;
    return [
      Positioned(
        left: 16,
        bottom: 24,
        child: BingeUpNextOverlay(
          nextTitle: title,
          startedAt: started,
          deadline: deadline,
          heading: _castBingeMode ? 'Up next on TV' : null,
          onDismiss: _onBingeDismiss,
          onPlayNow: _onBingePlayNow,
        ),
      ),
    ];
  }

  Widget _videoStack() {
    if (_playUrl == null) {
      if (_castPlayback?.isActive == true) {
        return _wrapVideoStackWithCast(
          const ColoredBox(color: Colors.black),
        );
      }
      final msg = _error ?? 'Playback unavailable.';
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: SelectableText(
            msg,
            style: const TextStyle(color: Colors.white70, height: 1.35),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    if (_vlcExternalMode) {
      return _vlcExternalIdlePanel();
    }
    if (_sidecar != null && _sidecar!.isActive) {
      return _mpvSidecarPlaceholder();
    }
    Widget core;
    if (_engine == HomeCinemaPlayerEngine.vlc) {
      core = PlayerVlcPane(
        key: _embeddedDecoderKey,
        url: _playUrl!,
        tickNotifier: _vlcTick,
        onPlayerReady: (p, {required releaseOwnership}) {
          _vlcPlayer = p;
          _vlcReleaseOwnership = releaseOwnership;
        },
        sdAspectMode: _sdAspectMode,
        sdAutoHint: _sdAutoHint,
        pictureCropInsets: _serverPictureCropInsets,
        pictureBoundsConfidence: _pictureBoundsConfidence,
        sessionPictureBounds: _sessionPictureBounds,
        sessionProbeSettled: _sessionPictureProbeSettled,
        onTick: _onVlcTick,
        onPlaybackError: _onVlcPlaybackErrorMaybeRemux,
        audioStreamIndex: _playbackPrefs.audioStreamIndex,
        audioStreams: _mediaStreams?.audio,
        // Soft Stack owns captions via MuxedSrtOverlay / SubtitleX11Overlay.
        // Never attach :input-slave mid-play — that reopens VLC and blanks the
        // overlay during the loading→showing handoff after PGS OCR.
        subtitleStreamIndex: -1,
        subtitleSideloadPath: null,
        fillWindow: _videoFullscreen,
        volumePercent: _playerVolumePercent,
        x11ChromeInsets: _x11ChromeInsets,
        sinkAllowed: _x11SinkAllowed,
      );
    } else {
      // Do not attach mpv stream listeners here — they can emit during subscribe
      // and call setState (e.g. error → remux) while this build is still running.
      _ensureMpv();
      core = KeyedSubtree(
        key: _embeddedDecoderKey,
        child: ColoredBox(
          color: Colors.black,
          child: ValueListenableBuilder<Size?>(
            valueListenable: _videoNativeSize,
            builder: (context, native, _) {
              return LayoutBuilder(
                builder: (context, constraints) {
                  final box = Size(
                    constraints.maxWidth,
                    constraints.maxHeight,
                  );
                  final nativeSize = native ?? Size.zero;
                  final coded = _mpvCodedVideoSize() ?? nativeSize;
                  final display = nativeSize.width > 0 && nativeSize.height > 0
                      ? nativeSize
                      : vlcDisplaySizeForCodedFrame(
                          coded.width.round(),
                          coded.height.round(),
                          _sdAspectMode,
                          _sdAutoHint,
                        );
                  final resolvedCrop = _resolvedPictureCrop(coded, display);
                  final hasCrop = resolvedCrop != null;
                  final layoutFrame = layoutFrameSizeForCrop(
                    display,
                    cropSideBars: hasCrop,
                    coded: coded.width > 0 && coded.height > 0 ? coded : null,
                    serverCrop: resolvedCrop,
                  );
                  final layout = computeVideoFrameLayout(
                    box,
                    layoutFrame,
                    fillWindow: _videoFullscreen,
                    cropSideBars: hasCrop,
                  );

                  // Build the raw texture directly — bypasses the Video
                  // widget's internal FittedBox(SizedBox(rect)) which caps
                  // the texture surface at native resolution on Linux.
                  final rawTexture = _mpvRawTexture();

                  if (nativeSize.width <= 0 || nativeSize.height <= 0) {
                    return SizedBox.expand(
                      child: rawTexture,
                    );
                  }

                  final availW = box.width - layout.insets.horizontal;
                  final availH = box.height - layout.insets.vertical;
                  final frameAr = layoutFrame.width / layoutFrame.height;
                  final double fitW;
                  final double fitH;
                  if (layout.fit == BoxFit.fitWidth) {
                    fitW = availW;
                    fitH = availW / frameAr;
                  } else if (layout.fit == BoxFit.fitHeight) {
                    fitH = availH;
                    fitW = availH * frameAr;
                  } else if (availW / availH > frameAr) {
                    fitH = availH;
                    fitW = availH * frameAr;
                  } else {
                    fitW = availW;
                    fitH = availW / frameAr;
                  }

                  // For cropped content, clip the coded frame to the active
                  // picture within the final display area.
                  Widget surface;
                  if (hasCrop &&
                      resolvedCrop!.isSignificantOn(coded) &&
                      coded.width > 0 &&
                      coded.height > 0) {
                    final active = activePictureSize(coded, resolvedCrop);
                    final codedAr = coded.width / coded.height;
                    final activeAr = active.width / active.height;
                    // Scale so the active picture fills fitW × fitH.
                    final double texW, texH;
                    if (fitW / fitH > activeAr) {
                      texW = fitW;
                      texH = fitW / activeAr;
                    } else {
                      texH = fitH;
                      texW = fitH * activeAr;
                    }
                    // The full coded frame at the same scale.
                    final fullW = texW * (coded.width / active.width);
                    final fullH = texH * (coded.height / active.height);
                    // Alignment within the clip rect to center the active picture.
                    final alignX = coded.width > active.width
                        ? ((resolvedCrop.left + active.width / 2) -
                                coded.width / 2) /
                            ((coded.width - active.width) / 2)
                        : 0.0;
                    final alignY = coded.height > active.height
                        ? ((resolvedCrop.top + active.height / 2) -
                                coded.height / 2) /
                            ((coded.height - active.height) / 2)
                        : 0.0;
                    surface = SizedBox(
                      width: fitW,
                      height: fitH,
                      child: ClipRect(
                        clipBehavior: Clip.hardEdge,
                        child: OverflowBox(
                          maxWidth: fullW,
                          maxHeight: fullH,
                          alignment: Alignment(
                            alignX.clamp(-1.0, 1.0),
                            alignY.clamp(-1.0, 1.0),
                          ),
                          child: SizedBox(
                            width: fullW,
                            height: fullH,
                            child: rawTexture,
                          ),
                        ),
                      ),
                    );
                  } else {
                    surface = SizedBox(
                      width: fitW,
                      height: fitH,
                      child: rawTexture,
                    );
                  }

                  return ClipRect(
                    clipBehavior: Clip.hardEdge,
                    child: Padding(
                      padding: layout.insets,
                      child: Center(child: surface),
                    ),
                  );
                },
              );
            },
          ),
        ),
      );
    }

    /* Do not wrap [Video] in [Opacity]:opacity:0 — it can keep the native output at 1×1 on
       Linux/Wayland. Cover with an opaque overlay instead so layout stays full-size. */
    return _wrapVideoStackWithCast(
      Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(child: core),
        if (!_showVideoSurface) Positioned.fill(child: _playbackOverlay()),
        if (_episodeHandoffActive && !_isEnginePlaying())
          const EpisodeTransitionOverlay(),
        if (_embeddedVlcEngine)
          ValueListenableBuilder<VlcPlaybackTick?>(
            valueListenable: _vlcTick,
            builder: (context, t, _) {
              if (!_vlcShowBufferOverlay(t)) return const SizedBox.shrink();
              final pct = ((t!.bufferingProgress) * 100).clamp(0.0, 100.0);
              return Positioned.fill(
                child: Material(
                  color: Colors.black.withValues(alpha: 0.55),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const CircularProgressIndicator(),
                        const SizedBox(height: 16),
                        Text(
                          t.duration == Duration.zero
                              ? 'Opening stream… ${pct.toStringAsFixed(0)}%'
                              : 'Buffering… ${pct.toStringAsFixed(0)}%',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
      ],
    ),
    );
  }

  Widget? _buildTransportBar({bool theaterOverlay = false}) {
    if (_castPlayback?.isActive == true) {
      return _buildCastTransportBar(theaterOverlay: theaterOverlay);
    }
    if (_playUrl == null || _error != null) return null;
    final skipNext = _skipNextEpisodeEnabled();
    if (_vlcExternalMode) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Playback is in the VLC window. This bar will work again after VLC exits or when you resume in Home Cinema.',
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                fontSize: 13,
                height: 1.35,
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _resumeInAppAfterExternalVlc,
              icon: const Icon(Icons.play_arrow),
              label: const Text('Resume in Home Cinema'),
            ),
          ],
        ),
      );
    }
    if (_sidecar != null && _sidecar!.isActive) {
      final sc = _sidecar!;
      return TransportBar(
        theaterOverlay: theaterOverlay,
        position: _isRemux
            ? _remuxTimelinePosition(sc.position)
            : sc.position,
        duration: _isRemux
            ? _remuxTimelineDuration(sc.duration)
            : _playbackDisplayDuration(sc.duration),
        playing: !sc.paused && !sc.eof,
        onPlayPause: _togglePlayPause,
        onSeek: _seekTo,
        onSkipNext: skipNext ? _onSkipNextEpisode : null,
        skipNextEnabled: skipNext,
        scrubEnabled: true,
        remuxHint: _isRemux,
        chapters: _chapters,
        volume: sc.volume,
        onVolume: (v) async {
          await sc.setVolume(v);
          if (mounted) setState(() {});
        },
      );
    }
    if (_engine == HomeCinemaPlayerEngine.mpv && _mpvPlayer != null) {
      final p = _mpvPlayer!;
      return StreamBuilder<Duration>(
        stream: p.stream.position,
        builder: (context, _) {
          final st = p.state;
          return TransportBar(
            theaterOverlay: theaterOverlay,
            position: _isRemux
                ? _remuxTimelinePosition(st.position)
                : st.position,
            duration: _isRemux
                ? _remuxTimelineDuration(st.duration)
                : _playbackDisplayDuration(st.duration),
            bufferEnd: st.buffer,
            playing: st.playing,
            onPlayPause: _togglePlayPause,
            onSeek: _seekTo,
            onSkipNext: skipNext ? _onSkipNextEpisode : null,
            skipNextEnabled: skipNext,
            scrubEnabled: true,
            remuxHint: _isRemux,
            chapters: _chapters,
            volume: st.volume,
            onVolume: (v) {
              p.setVolume(v);
              setState(() {});
            },
          );
        },
      );
    }
    return ValueListenableBuilder<VlcPlaybackTick?>(
      valueListenable: _vlcTick,
      builder: (context, t, _) {
        // Always build a real transport — never collapse to height 0 (X11 holes
        // otherwise show empty black bars with no controls).
        final pos = t == null
            ? Duration.zero
            : (_isRemux
                ? _remuxTimelinePosition(t.position)
                : t.position);
        final dur = t == null
            ? Duration.zero
            : (_isRemux
                ? _remuxTimelineDuration(t.duration)
                : _playbackDisplayDuration(t.duration));
        return TransportBar(
          theaterOverlay: theaterOverlay,
          position: pos,
          duration: dur,
          bufferFraction: (t?.bufferingProgress ?? 0).clamp(0.0, 1.0),
          playing: t?.isPlaying ?? false,
          onPlayPause: _togglePlayPause,
          onSeek: _seekTo,
          onSkipNext: skipNext ? _onSkipNextEpisode : null,
          skipNextEnabled: skipNext,
          scrubEnabled: true,
          remuxHint: _isRemux,
          chapters: _chapters,
          volume: _playerVolumePercent,
          onVolume: (v) {
            setState(() => _playerVolumePercent = v);
          },
        );
      },
    );
  }

  Widget _buildCastTransportBar({bool theaterOverlay = false}) {
    final cast = _castPlayback!;
    final posSec = _effectiveCastPositionSec() ?? cast.positionSec ?? 0;
    final fileDur = cast.durationSec ?? _catalogDurationSec();
    final duration = fileDur != null && fileDur > 0
        ? Duration(seconds: fileDur.round())
        : const Duration(seconds: 0);
    final playing =
        cast.sessionState == 'playing' || cast.sessionState == 'paused';
    return TransportBar(
      theaterOverlay: theaterOverlay,
      position: Duration(seconds: posSec.round().clamp(0, 86400)),
      duration: duration,
      playing: playing && cast.sessionState == 'playing',
      onPlayPause: () {},
      scrubEnabled: false,
      transportLabel: 'Casting to ${cast.deviceLabel}',
    );
  }

  void _toggleTheaterFillWindow() {
    _flushProgress(force: true);
    setState(() => _videoFullscreen = !_videoFullscreen);
  }

  double _currentVolumePercent() {
    if (_sidecar != null && _sidecar!.isActive) return _sidecar!.volume;
    if (_engine == HomeCinemaPlayerEngine.mpv && _mpvPlayer != null) {
      return _mpvPlayer!.state.volume;
    }
    return _playerVolumePercent;
  }

  Future<void> _setPlayerVolumePercent(double volume) async {
    final vol = volume.clamp(0.0, 100.0);
    if (_sidecar != null && _sidecar!.isActive) {
      await _sidecar!.setVolume(vol);
    } else if (_engine == HomeCinemaPlayerEngine.mpv && _mpvPlayer != null) {
      _mpvPlayer!.setVolume(vol);
    } else {
      _playerVolumePercent = vol;
      _vlcPlayer?.setVolume(vol / 100.0);
    }
    if (mounted) setState(() {});
  }

  void _adjustPlayerVolume(double delta) {
    unawaited(_setPlayerVolumePercent(_currentVolumePercent() + delta));
  }

  void _toggleMute() {
    if (_volumeBeforeMute != null) {
      unawaited(_setPlayerVolumePercent(_volumeBeforeMute!));
      _volumeBeforeMute = null;
    } else {
      _volumeBeforeMute = _currentVolumePercent();
      unawaited(_setPlayerVolumePercent(0));
    }
  }

  Duration _currentPlaybackDuration() {
    if (_sidecar != null && _sidecar!.isActive) return _sidecar!.duration;
    if (_engine == HomeCinemaPlayerEngine.mpv && _mpvPlayer != null) {
      return _mpvPlayer!.state.duration;
    }
    return _vlcTick.value?.duration ?? Duration.zero;
  }

  void _playerSeekBySeconds(int deltaSeconds) {
    final target = _currentPlaybackPosition() +
        Duration(seconds: deltaSeconds);
    unawaited(_seekTo(target < Duration.zero ? Duration.zero : target));
  }

  Duration _currentPlaybackPosition() =>
      Duration(milliseconds: (_currentPositionSec() * 1000).round());

  Widget _buildNerdStatsSheet() {
    final streams = _mediaStreams;
    final video = streams?.video.isNotEmpty == true ? streams!.video.first : null;
    final live = _videoNativeSize.value;
    final w = (live != null && live.width > 0)
        ? live.width.round()
        : video?.width;
    final h = (live != null && live.height > 0)
        ? live.height.round()
        : video?.height;
    final metaW = _meta?['videoWidth'];
    final metaH = _meta?['videoHeight'];
    final resW = w ??
        (metaW is num && metaW > 0 ? metaW.toInt() : null);
    final resH = h ??
        (metaH is num && metaH > 0 ? metaH.toInt() : null);
    final format = streams?.format;
    int? size = format?.size;
    if (size == null) {
      final metaSize = _meta?['size'];
      if (metaSize is num && metaSize > 0) size = metaSize.toInt();
    }
    final durSec = _catalogDurationSec();
    final duration = durSec != null && durSec > 0
        ? Duration(milliseconds: (durSec * 1000).round())
        : _currentPlaybackDuration();
    final nasPath = formatCatalogPhysicalPathFromRoots(
      _libraryRootsCache,
      _activeLibraryRootId,
      _activeRelativePath,
    );
    final nasOk = nasPath.isNotEmpty && !nasPath.startsWith('root ');
    return PlayerNerdStatsOverlay(
      onClose: () => setState(() => _nerdStatsVisible = false),
      videoCodec: video?.codec,
      audioSummary: summarizeMediaStreams(streams?.audio ?? const []),
      subtitleSummary: summarizeMediaStreams(streams?.subtitles ?? const []),
      width: resW,
      height: resH,
      bitRate: format?.bitRate,
      fileSizeBytes: size,
      duration: duration.inMilliseconds > 0 ? duration : null,
      formatName: format?.formatName,
      transportLabel: nerdStatsTransportLabel(_playUrl),
      relativePath: _activeRelativePath,
      nasAbsolutePath: nasOk ? nasPath : null,
      openFolderEnabled: true,
      openFolderHint:
          'Uses HOMECINEMA_DIRECT_MOUNT_ROOT when the file is mounted locally.',
      onOpenFolder: () => unawaited(_openNerdStatsFolder()),
    );
  }

  Future<void> _openNerdStatsFolder() async {
    final roots = await _playResolver.cachedRoots();
    final nasPath = formatCatalogPhysicalPathFromRoots(
      roots,
      _activeLibraryRootId,
      _activeRelativePath,
    );
    final result = await revealLibraryFileInFileManager(
      roots: roots,
      rootId: _activeLibraryRootId,
      relativePath: _activeRelativePath,
      nasAbsolutePathHint: nasPath.startsWith('root ') ? null : nasPath,
    );
    if (!mounted) return;
    if (result.ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Opened folder in file manager'),
          duration: Duration(seconds: 2),
        ),
      );
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(result.errorMessage ?? 'Could not open folder'),
        duration: const Duration(seconds: 5),
      ),
    );
  }

  Widget _playerInputShell({required Widget child}) {
    final shellChild = _nerdStatsVisible
        ? Stack(
            fit: StackFit.expand,
            children: [
              child,
              Positioned.fill(child: _buildNerdStatsSheet()),
            ],
          )
        : child;
    return HomeCinemaInputHost(
      playerMode: true,
      onSectionJump: (_) {},
      onBack: widget.onClose,
      onPlayerPlayPause: () => unawaited(_togglePlayPause()),
      onPlayerSeek: _playerSeekBySeconds,
      onPlayerVolume: _adjustPlayerVolume,
      onPlayerMute: _toggleMute,
      onPlayerSkipNext: () {
        if (_skipNextEpisodeEnabled()) _onSkipNextEpisode();
      },
      onPlayerToggleTheater: _toggleTheaterFillWindow,
      child: BrowseFocusScope(
        onBack: widget.onClose,
        playerMode: true,
        child: Focus(
          focusNode: _playerFocusNode,
          autofocus: true,
          child: shellChild,
        ),
      ),
    );
  }

  bool _metaLooksLikeTv(Map<String, dynamic>? m) => metaLooksLikeTv(m);

  int? _readTvSeasonField(Map<String, dynamic> m) {
    final v = m['seasonNumber'] ?? m['season'];
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse('$v'.trim());
  }

  int? _readTvEpisodeField(Map<String, dynamic> m) {
    final v = m['episodeNumber'] ?? m['episode'];
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse('$v'.trim());
  }

  (int?, int?) _tvSeasonEpisodeNumbers(Map<String, dynamic>? m) {
    if (m == null) return (null, null);
    var s = _readTvSeasonField(m);
    var e = _readTvEpisodeField(m);
    final path = seasonEpisodeFromTvPath(_activeRelativePath);
    s ??= path.$1;
    e ??= path.$2;
    return (s, e);
  }

  int _rootIntCatalog(dynamic v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse('$v') ?? 0;
  }

  String _normalizeCatalogRelPath(String p) {
    var s = p.replaceAll(r'\', '/').trim();
    while (s.startsWith('./')) {
      s = s.substring(2);
    }
    if (s.startsWith('/')) {
      s = s.substring(1);
    }
    return s;
  }

  bool _catalogPathsEffectivelyEqual(String a, String b) {
    final na = _normalizeCatalogRelPath(a);
    final nb = _normalizeCatalogRelPath(b);
    return na == nb || na.toLowerCase() == nb.toLowerCase();
  }

  /// Raw GPU [Texture] for the mpv decoder, bypassing the [Video] widget's
  /// internal FittedBox that caps the surface at native resolution.
  /// The returned widget expands to fill whatever [SizedBox] it is placed in,
  /// so the GPU texture is sampled at the display size — no Flutter transform
  /// needed for upscaling.
  Widget _mpvRawTexture() {
    final ctrl = _mpvController;
    if (ctrl == null) return const ColoredBox(color: Colors.black);
    return ValueListenableBuilder<PlatformVideoController?>(
      valueListenable: ctrl.notifier,
      builder: (context, platform, _) {
        if (platform == null) {
          return const ColoredBox(color: Colors.black);
        }
        return ValueListenableBuilder<int?>(
          valueListenable: platform.id,
          builder: (context, id, _) {
            if (id == null) {
              return const ColoredBox(color: Colors.black);
            }
            return ValueListenableBuilder<Rect?>(
              valueListenable: platform.rect,
              builder: (context, rect, _) {
                if (rect == null ||
                    rect.width <= 1.0 ||
                    rect.height <= 1.0) {
                  return const ColoredBox(color: Colors.black);
                }
                return Texture(
                  textureId: id,
                  filterQuality: FilterQuality.medium,
                );
              },
            );
          },
        );
      },
    );
  }

  Size _layoutFrameForPaneSizing(Size nativeSize) {
    if (nativeSize.width <= 0 || nativeSize.height <= 0) return nativeSize;
    final coded = _mpvCodedVideoSize() ?? nativeSize;
    final display = vlcDisplaySizeForCodedFrame(
      coded.width.round(),
      coded.height.round(),
      _sdAspectMode,
      _sdAutoHint,
    );
    final resolvedCrop = _resolvedPictureCrop(coded, display);
    return layoutFrameSizeForCrop(
      nativeSize,
      cropSideBars: resolvedCrop != null,
      coded: coded.width > 0 && coded.height > 0 ? coded : null,
      serverCrop: resolvedCrop,
    );
  }

  /// Insets for overlay chrome to match the video picture (see [computeVideoFrameLayout]).
  EdgeInsets _letterboxInsetsForNativeVideo(Size container, Size? native) {
    // Soft Texture Soft Stack classic: must match PlayerVlcPane (strict 4:3
    // height-first). Using Soft Texture buffer / open-matte 1.51 AR here left
    // ~100px vertical letterbox while the picture already flushed — chrome and
    // vignettes floated off the window edges.
    if (!homecinemaVlcX11SinkEnabled() &&
        _embeddedVlcEngine &&
        _isClassicTvPictureLayout &&
        container.width > 0 &&
        container.height > 0) {
      const frameAr = 4 / 3;
      final widthAtFullHeight = container.height * frameAr;
      if (widthAtFullHeight <= container.width + 0.5) {
        final padH =
            ((container.width - widthAtFullHeight) / 2).clamp(0.0, container.width);
        return EdgeInsets.fromLTRB(padH, 0, padH, 0);
      }
      final fitH = container.width / frameAr;
      final padV =
          ((container.height - fitH) / 2).clamp(0.0, container.height);
      return EdgeInsets.fromLTRB(0, padV, 0, padV);
    }
    if (native == null || native.width <= 0 || native.height <= 0) {
      return EdgeInsets.zero;
    }
    final coded = _mpvCodedVideoSize() ?? native;
    final resolvedCrop = _resolvedPictureCrop(coded, native);
    return computeVideoFrameLayout(
      container,
      layoutFrameSizeForCrop(
        native,
        cropSideBars: resolvedCrop != null,
        coded: coded.width > 0 && coded.height > 0 ? coded : null,
        serverCrop: resolvedCrop,
      ),
      fillWindow: _videoFullscreen,
      cropSideBars: resolvedCrop != null,
    ).insets;
  }

  Size? _mpvCodedVideoSize() {
    if (_engine == HomeCinemaPlayerEngine.vlc) {
      final t = _vlcTick.value;
      if (t != null && t.videoWidth > 0 && t.videoHeight > 0) {
        return Size(t.videoWidth.toDouble(), t.videoHeight.toDouble());
      }
      return null;
    }
    final p = _mpvPlayer;
    if (p == null) return null;
    final vp = p.state.videoParams;
    final w = vp.w ?? p.state.width;
    final h = vp.h ?? p.state.height;
    if (w != null && h != null && w > 0 && h > 0) {
      return Size(w.toDouble(), h.toDouble());
    }
    return null;
  }

  /// Physical sink gutters — VAAPI is above FlView, so these uncovered bands
  /// are where Flutter chrome can sit without the video covering it.
  /// Same gutters for 16:9 and classic 4:3 (chrome layout must stay stable).
  EdgeInsets get _x11ChromeInsets {
    if (!homecinemaVlcX11SinkEnabled()) return EdgeInsets.zero;
    final screenH = MediaQuery.sizeOf(context).height;
    final paneH = _videoFullscreen
        ? screenH.clamp(1.0, screenH)
        : (screenH * 0.62).clamp(240.0, screenH);
    return stableX11ChromeGutters(paneHeight: paneH);
  }

  /// True when the active picture should use Soft Texture 4:3 contain sizing.
  bool get _isClassicTvPictureLayout {
    if (_sdAspectMode == HomeCinemaSdAspectMode.tv43) return true;
    if (_sdAspectMode == HomeCinemaSdAspectMode.widescreen169) return false;
    return _sdAutoHint == HomeCinemaSdAutoHint.tv43Likely;
  }

  /// Keep muxed cues / "Loading subtitles…" above the transport, not on it.
  double _muxedSubtitleBottomClearance(BuildContext context) {
    final safe = MediaQuery.paddingOf(context).bottom;
    if (homecinemaVlcX11SinkEnabled()) {
      return _x11ChromeInsets.bottom + 8 + safe;
    }
    if (_chromeVisible) {
      return _kBingeOverlayAboveTransport + 8 + safe;
    }
    return _kMuxedSubtitleWindowBottomInset + safe;
  }

  Widget _splitViewVideoPaneBody({required double? paneHeight}) {
    final video = Padding(
      padding: const EdgeInsets.only(top: _kPlayerChromeSectionGap),
      child: _theaterVideoSection(
        theaterFillOnly: _videoFullscreen,
      ),
    );
    if (paneHeight != null) {
      return SizedBox(
        height: paneHeight + _kPlayerChromeSectionGap,
        child: ColoredBox(color: Colors.black, child: video),
      );
    }
    return ColoredBox(color: Colors.black, child: video);
  }

  /// Root OverlayEntry sibling of the video layer (VAAPI path).
  ///
  /// Publishes theater chrome + SRT into stable gutter bands. Opacity follows
  /// [_chromeVisible]; gutters / setRect never change with chrome fade.
  void _publishSubtitleTopLayer() {
    _publishTheaterOverlayLayer();
  }

  void _publishTheaterOverlayLayer() {
    if (!homecinemaVlcX11SinkEnabled() ||
        _playUrl == null ||
        _vlcExternalMode ||
        (_sidecar != null && _sidecar!.isActive) ||
        playbackRouteTracker.playerLeaving.value) {
      if (_subtitleOverlayPublishFp != 'clear') {
        _subtitleOverlayPublishFp = 'clear';
        PlayerChromeOverlayBridge.instance.clear();
      }
      return;
    }
    final loading = _muxedSubtitleLoading;
    final cues = _muxedSubtitleCues;
    // Flutter overlay only hosts chrome on X11; SRT uses SubtitleX11Overlay.
    final showSubs = false;
    final gutters = _x11ChromeInsets;
    final paneBox = _videoPaneOverlayKey.currentContext?.findRenderObject();
    var paneFp = '0';
    if (paneBox is RenderBox && paneBox.hasSize) {
      final o = paneBox.localToGlobal(Offset.zero);
      paneFp =
          '${o.dx.round()},${o.dy.round()},${paneBox.size.width.round()},${paneBox.size.height.round()}';
    }
    final fp = [
      _chromeVisible ? 1 : 0,
      _videoFullscreen ? 1 : 0,
      showSubs ? 1 : 0,
      loading ? 1 : 0,
      cues?.length ?? 0,
      gutters.top.round(),
      gutters.bottom.round(),
      paneFp,
      _playUrl.hashCode,
    ].join('|');
    if (fp == _subtitleOverlayPublishFp) return;
    _subtitleOverlayPublishFp = fp;
    final theaterFillOnly = _videoFullscreen;
    final overlayBar = _buildTransportBar(theaterOverlay: true);
    PlayerChromeOverlayBridge.instance.publish(
      active: true,
      builder: (ctx) {
        final paneBox =
            _videoPaneOverlayKey.currentContext?.findRenderObject();
        Rect? paneRect;
        if (paneBox is RenderBox && paneBox.hasSize) {
          final topLeft = paneBox.localToGlobal(Offset.zero);
          paneRect = topLeft & paneBox.size;
        }
        // Fall back to full-bleed below theater header if pane not laid out yet.
        final media = MediaQuery.sizeOf(ctx);
        final left = paneRect?.left ?? 0.0;
        final top = paneRect?.top ??
            (_videoFullscreen ? _kNavHeaderBarHeight : 0.0);
        final width = paneRect?.width ?? media.width;
        final height = paneRect?.height ??
            (media.height - top).clamp(1.0, media.height);
        final topChrome = TooltipTheme(
          data: const TooltipThemeData(preferBelow: false),
          child: _videoTopChrome(theaterFillOnly: theaterFillOnly),
        );
        final transport = TooltipTheme(
          data: const TooltipThemeData(preferBelow: false),
          child: overlayBar ?? const SizedBox.shrink(),
        );
        // Chrome lanes match physical sink gutters (16:9 and 4:3).
        final topH = gutters.top.clamp(1.0, height);
        final botH = gutters.bottom.clamp(1.0, height);
        final chromeFade = Duration(
          milliseconds: _chromeVisible ? 0 : 160,
        );
        // Clip.none so top-icon tooltips can paint above the icon row inside
        // the gutter (preferBelow:false). ClipRect/hardEdge forced them below.
        return Stack(
          fit: StackFit.expand,
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: left,
              top: top,
              width: width,
              height: height,
              child: MouseRegion(
                // Absorb hover across picture + side margins (VAAPI is
                // pass-through). Chrome lanes above still win clicks.
                onHover: (_) => _bumpChromeVisibility(),
                onEnter: (_) => _bumpChromeVisibility(),
                child: const ColoredBox(color: Color(0x00000000)),
              ),
            ),
            Positioned(
              left: left,
              top: top,
              width: width,
              height: topH,
              child: AnimatedOpacity(
                opacity: _chromeVisible ? 1 : 0,
                duration: chromeFade,
                child: IgnorePointer(
                  ignoring: !_chromeVisible,
                  child: DecoratedBox(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0xE6000000), Color(0x00000000)],
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(
                        _kPlayerChromeHorizontalGutter,
                        4,
                        _kPlayerChromeHorizontalGutter,
                        2,
                      ),
                      child: Material(
                        type: MaterialType.transparency,
                        child: TooltipTheme(
                          data: const TooltipThemeData(
                            preferBelow: false,
                            waitDuration: Duration(milliseconds: 400),
                            verticalOffset: 20,
                          ),
                          // Top-align in the physical gutter — do not shove chrome
                          // into the sink (VAAPI sits above FlView).
                          child: Align(
                            alignment: Alignment.topCenter,
                            child: topChrome,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              left: left,
              top: top + height - botH,
              width: width,
              height: botH,
              child: AnimatedOpacity(
                opacity: _chromeVisible ? 1 : 0,
                duration: chromeFade,
                child: IgnorePointer(
                  ignoring: !_chromeVisible,
                  child: DecoratedBox(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: [Color(0xE6000000), Color(0x00000000)],
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(
                        _kPlayerChromeHorizontalGutter,
                        2,
                        _kPlayerChromeHorizontalGutter,
                        4,
                      ),
                      child: Material(
                        type: MaterialType.transparency,
                        child: ClipRect(
                          child: Align(
                            alignment: Alignment.bottomCenter,
                            child: SizedBox(
                              width: (width -
                                      2 * _kPlayerChromeHorizontalGutter)
                                  .clamp(0.0, width),
                              child: transport,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (showSubs)
              Positioned(
                left: left,
                top: top + topH,
                width: width,
                height: (height - topH - botH).clamp(0.0, height),
                child: IgnorePointer(
                  ignoring: true,
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(
                        _kPlayerChromeHorizontalGutter,
                        0,
                        _kPlayerChromeHorizontalGutter,
                        8,
                      ),
                      child: _buildMuxedSubtitleOverlay(),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  void _syncMpvVideoNativeSize() {
    if (_engine != HomeCinemaPlayerEngine.mpv) return;
    final p = _mpvPlayer;
    if (p == null) return;
    final vp = p.state.videoParams;
    var dw = vp.dw ?? vp.w;
    var dh = vp.dh ?? vp.h;
    if (dw == null || dh == null || dw <= 0 || dh <= 0) {
      dw = p.state.width;
      dh = p.state.height;
    }
    final codedW = vp.w ?? p.state.width ?? dw;
    final codedH = vp.h ?? p.state.height ?? dh;
    if (codedW == null || codedH == null || codedW <= 0 || codedH <= 0) {
      return;
    }
    _clearEpisodeHandoffIfReady(
      isPlaying: p.state.playing,
      videoWidth: codedW.round(),
      videoHeight: codedH.round(),
    );
    final sz = (dw != null &&
            dh != null &&
            dw > 0 &&
            dh > 0 &&
            (dw != codedW || dh != codedH))
        ? Size(dw.toDouble(), dh.toDouble())
        : _displaySizeForCodedFrame(codedW, codedH);
    if (_videoNativeSize.value != sz) {
      _videoNativeSize.value = sz;
    }
  }

  /// When [catalogSnapshot] points at this file, merge rich list fields the metadata
  /// API cache may omit (cast, air date) before file verify / enrichment.
  void _mergeCatalogSnapshotRichFields(Map<String, dynamic> meta) {
    final snap = _catalogSnapshot;
    if (snap == null) return;
    if (_rootIntCatalog(snap['root']) != _activeLibraryRootId) return;
    if (!_catalogPathsEffectivelyEqual(
      _activeRelativePath,
      '${snap['path'] ?? ''}',
    )) {
      return;
    }
    void takeIfEmptySnap(String key) {
      final v = snap[key];
      if (v == null) return;
      if (v is List && v.isEmpty) return;
      if (v is String && v.trim().isEmpty) return;
      final cur = meta[key];
      final curEmpty = cur == null ||
          (cur is String && cur.trim().isEmpty) ||
          (cur is List && cur.isEmpty);
      if (!curEmpty) return;
      if (v is List) {
        meta[key] = v.map((e) {
          if (e is Map) return Map<String, dynamic>.from(e);
          return e;
        }).toList();
      } else if (v is Map) {
        meta[key] = Map<String, dynamic>.from(v);
      } else {
        meta[key] = v;
      }
    }

    takeIfEmptySnap('topCast');
    takeIfEmptySnap('logoUrl');
    takeIfEmptySnap('logoLocalKey');
    takeIfEmptySnap('firstAirDate');
    takeIfEmptySnap('episodeAirDate');
    takeIfEmptySnap('episodeTitle');
    takeIfEmptySnap('episodeOverview');
    takeIfEmptySnap('seasonNumber');
    takeIfEmptySnap('episodeNumber');
    mergePictureBoundsFields(meta, snap);
  }

  /// Catalog rows can carry [topCast] / [episodeAirDate] / [seasonNumber] the slim
  /// `GET …/metadata` cache omits; merge so the player detail pane matches the hub.
  Future<void> _enrichTvMetaFromCatalog(Map<String, dynamic> meta) async {
    final pathLooksTv =
        seasonEpisodeFromTvPath(_activeRelativePath).$1 != null;
    if (!_metaLooksLikeTv(meta) && !pathLooksTv) return;
    Map<String, dynamic>? row =
        await _findCatalogRowLocal(_activeLibraryRootId, _activeRelativePath);
    row ??= await _findCatalogRowRemote(
      _activeLibraryRootId,
      _activeRelativePath,
    );
    if (row == null) return;

    for (final key in [
      'kind',
      'category',
      'source',
      'tvShowTitle',
      'tmdbId',
      'logoUrl',
      'logoLocalKey',
    ]) {
      final v = row[key];
      if (v == null) continue;
      if (v is String && v.trim().isEmpty) continue;
      final cur = meta[key];
      if (cur == null || (cur is String && cur.trim().isEmpty)) {
        meta[key] = v;
      }
    }

    void takeIfEmpty(String key) {
      final v = row![key];
      if (v == null) return;
      if (v is List && v.isEmpty) return;
      if (v is String && v.trim().isEmpty) return;
      final cur = meta[key];
      final curEmpty = cur == null ||
          (cur is String && cur.trim().isEmpty) ||
          (cur is List && cur.isEmpty);
      if (!curEmpty) return;
      if (v is List) {
        meta[key] = v.map((e) {
          if (e is Map) return Map<String, dynamic>.from(e);
          return e;
        }).toList();
      } else if (v is Map) {
        meta[key] = Map<String, dynamic>.from(v);
      } else {
        meta[key] = v;
      }
    }

    takeIfEmpty('topCast');
    takeIfEmpty('logoUrl');
    takeIfEmpty('logoLocalKey');
    if (parseTopCast(meta['topCast']).isEmpty) {
      await _enrichTvCastFromCatalogSiblings(meta);
    }
    takeIfEmpty('firstAirDate');
    takeIfEmpty('episodeAirDate');
    takeIfEmpty('seasonNumber');
    takeIfEmpty('episodeNumber');
    takeIfEmpty('episodeTitle');
    takeIfEmpty('episodeOverview');
    takeIfEmpty('overview');
    takeIfEmpty('tagline');
    takeIfEmpty('original_language');
    takeIfEmpty('originalLanguage');
    mergePictureBoundsFields(meta, row);
    await _enrichTvShowOverviewFromCatalogSiblings(meta);
  }

  Future<void> _enrichTvShowOverviewFromCatalogSiblings(
    Map<String, dynamic> meta,
  ) async {
    if ('${meta['overview'] ?? ''}'.trim().length >= 24) return;
    final show =
        '${meta['tvShowTitle'] ?? meta['title'] ?? ''}'.trim().toLowerCase();
    if (show.isEmpty) return;

    String? best;
    var bestLen = 0;

    void scanItem(Map<String, dynamic> it) {
      if (_rootIntCatalog(it['root']) != _activeLibraryRootId) return;
      if (!_metaLooksLikeTv(it)) return;
      final rowShow =
          '${it['tvShowTitle'] ?? it['title'] ?? ''}'.trim().toLowerCase();
      if (rowShow != show) return;
      final o = it['overview'];
      if (o is! String) return;
      final t = o.trim();
      if (t.length < 24) return;
      if (t.length > bestLen) {
        bestLen = t.length;
        best = t;
      }
    }

    try {
      final store = CatalogLocalStore(widget.client.base);
      final snap = await store.readSnapshot();
      if (snap != null) {
        for (final it in parseCatalogPayload(snap).items) {
          scanItem(it);
        }
      }
    } catch (_) {}

    if (best != null) {
      meta['overview'] = best;
      return;
    }

    try {
      final tid = (meta['tmdbId'] as num?)?.toInt();
      final scoped = await widget.client.libraryTvShowEpisodes(
        tmdbTvId: tid,
        showTitle: '${meta['tvShowTitle'] ?? meta['title'] ?? ''}'.trim(),
        root: _activeLibraryRootId > 0 ? _activeLibraryRootId : null,
      );
      final items = scoped['items'];
      if (items is List) {
        for (final it in items) {
          if (it is Map) scanItem(Map<String, dynamic>.from(it));
        }
      }
    } catch (_) {}

    if (best != null) meta['overview'] = best;
  }

  Future<void> _enrichMovieMetaFromCatalog(Map<String, dynamic> meta) async {
    if (!metaLooksLikeMovie(meta)) return;
    Map<String, dynamic>? row =
        await _findCatalogRowLocal(_activeLibraryRootId, _activeRelativePath);
    row ??= await _findCatalogRowRemote(
      _activeLibraryRootId,
      _activeRelativePath,
    );
    if (row == null) return;

    for (final key in ['kind', 'category', 'source', 'tmdbId']) {
      final v = row[key];
      if (v == null) continue;
      if (v is String && v.trim().isEmpty) continue;
      final cur = meta[key];
      if (cur == null || (cur is String && cur.trim().isEmpty)) {
        meta[key] = v;
      }
    }

    void takeIfEmpty(String key) {
      final v = row![key];
      if (v == null) return;
      if (v is List && v.isEmpty) return;
      if (v is String && v.trim().isEmpty) return;
      final cur = meta[key];
      final curEmpty = cur == null ||
          (cur is String && cur.trim().isEmpty) ||
          (cur is List && cur.isEmpty);
      if (!curEmpty) return;
      if (v is List) {
        meta[key] = v.map((e) {
          if (e is Map) return Map<String, dynamic>.from(e);
          return e;
        }).toList();
      } else if (v is Map) {
        meta[key] = Map<String, dynamic>.from(v);
      } else {
        meta[key] = v;
      }
    }

    takeIfEmpty('title');
    takeIfEmpty('overview');
    takeIfEmpty('tagline');
    takeIfEmpty('original_language');
    takeIfEmpty('originalLanguage');
  }

  Future<Map<String, dynamic>?> _findCatalogRowLocal(
    int root,
    String relPath,
  ) async {
    try {
      final store = CatalogLocalStore(widget.client.base);
      final snap = await store.readSnapshot();
      if (snap == null) return null;
      final norm = _normalizeCatalogRelPath(relPath);
      for (final it in parseCatalogPayload(snap).items) {
        if (_rootIntCatalog(it['root']) != root) continue;
        final p = _normalizeCatalogRelPath('${it['path'] ?? ''}');
        if (_catalogPathsEffectivelyEqual(p, norm)) {
          return Map<String, dynamic>.from(it);
        }
      }
    } catch (_) {}
    return null;
  }

  Future<Map<String, dynamic>?> _findCatalogRowRemote(
    int root,
    String relPath,
  ) async {
    try {
      // Prefer item-detail-bundle over full catalog dump.
      final bundle = await widget.client.libraryItemDetailBundle(
        relPath,
        root: root,
        requestTimeout: const Duration(seconds: 20),
      );
      final item = bundle['item'] ?? bundle['catalogItem'] ?? bundle['row'];
      if (item is Map) return Map<String, dynamic>.from(item);
      final meta = bundle['meta'];
      if (meta is Map) {
        final row = Map<String, dynamic>.from(meta);
        row['path'] ??= relPath;
        row['root'] ??= root;
        return row;
      }
    } catch (_) {}
    try {
      final snap = CatalogSessionCache.instance.readSnapshot();
      if (snap == null) return null;
      final norm = _normalizeCatalogRelPath(relPath);
      for (final it in parseCatalogPayload(snap).items) {
        if (_rootIntCatalog(it['root']) != root) continue;
        final p = _normalizeCatalogRelPath('${it['path'] ?? ''}');
        if (_catalogPathsEffectivelyEqual(p, norm)) {
          return Map<String, dynamic>.from(it);
        }
      }
    } catch (_) {}
    return null;
  }

  Future<void> _enrichTvCastFromCatalogSiblings(
    Map<String, dynamic> meta,
  ) async {
    if (parseTopCast(meta['topCast']).isNotEmpty) return;
    final show =
        '${meta['tvShowTitle'] ?? meta['title'] ?? ''}'.trim().toLowerCase();
    if (show.isEmpty) return;

    Future<void> scan(Iterable<Map<String, dynamic>> items) async {
      for (final it in items) {
        if (_rootIntCatalog(it['root']) != _activeLibraryRootId) continue;
        if (!_metaLooksLikeTv(it)) continue;
        final rowShow =
            '${it['tvShowTitle'] ?? it['title'] ?? ''}'.trim().toLowerCase();
        if (rowShow != show) continue;
        final cast = parseTopCast(it['topCast']);
        if (cast.isEmpty) continue;
        meta['topCast'] = cast
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        return;
      }
    }

    try {
      final store = CatalogLocalStore(widget.client.base);
      final snap = await store.readSnapshot();
      if (snap != null) {
        await scan(parseCatalogPayload(snap).items);
        if (parseTopCast(meta['topCast']).isNotEmpty) return;
      }
    } catch (_) {}

    try {
      final tid = (meta['tmdbId'] as num?)?.toInt();
      final scoped = await widget.client.libraryTvShowEpisodes(
        tmdbTvId: tid,
        showTitle: '${meta['tvShowTitle'] ?? meta['title'] ?? ''}'.trim(),
        root: _activeLibraryRootId > 0 ? _activeLibraryRootId : null,
      );
      final items = scoped['items'];
      if (items is List) {
        await scan(
          items
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e)),
        );
      }
    } catch (_) {}
  }

  Widget _catalogBreadcrumbStrip(Map<String, dynamic>? m) {
    final raw = _activeRelativePath.replaceAll(r'\', '/');
    final parts = raw.split('/').where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final meta = m;
    int? epNum;
    var tvEpisodeLeaf = false;
    if (meta != null && _metaLooksLikeTv(meta)) {
      tvEpisodeLeaf = true;
      epNum = _tvSeasonEpisodeNumbers(meta).$2;
    }
    final children = <Widget>[];
    for (var i = 0; i < parts.length; i++) {
      if (i > 0) {
        children.add(
          Icon(Icons.chevron_right, size: 16, color: scheme.onSurfaceVariant),
        );
      }
      final prefix = parts.sublist(0, i + 1).join('/');
      final isLast = i == parts.length - 1;
      final label = isLast && tvEpisodeLeaf && epNum != null
          ? 'Episode $epNum'
          : parts[i];
      if (isLast) {
        children.add(
          Text(
            label,
            maxLines: 1,
            softWrap: false,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: scheme.onSurface,
                  fontWeight: FontWeight.w600,
                ),
          ),
        );
      } else {
        children.add(
          TextButton(
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              foregroundColor: scheme.primary,
            ),
            onPressed: () {
              if (meta != null &&
                  _metaLooksLikeTv(meta) &&
                  widget.onOpenTvShowHub != null) {
                final sm = RegExp(
                  r'^season\s*(\d+)$',
                  caseSensitive: false,
                ).firstMatch(parts[i]);
                if (sm != null) {
                  final sk = int.tryParse(sm.group(1)!);
                  if (sk != null) {
                    unawaited(
                      widget.onOpenTvShowHub!(
                        context,
                        Map<String, dynamic>.from(meta),
                        initialSeasonSortKey: sk,
                      ),
                    );
                    return;
                  }
                }
              }
              Navigator.of(context).pop(
                PlayerBreadcrumbNav(directoryPath: prefix),
              );
            },
            child: Text(
              parts[i],
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelMedium,
            ),
          ),
        );
      }
    }
    return SizedBox(
      height: 48,
      child: Align(
        alignment: Alignment.centerLeft,
        child: ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(
            scrollbars: false,
            overscroll: false,
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            child: Row(mainAxisSize: MainAxisSize.min, children: children),
          ),
        ),
      ),
    );
  }

  /// First row: back + path breadcrumbs only (logo/actions live on the video overlay).
  Widget _buildTheaterHeaderBar(
    Map<String, dynamic>? m, {
    bool theaterFillOnly = false,
  }) {
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerHigh,
      elevation: 0,
      shadowColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      child: SizedBox(
        height: _kNavHeaderBarHeight,
        child: Padding(
          // Small top inset so glyph tops are not flush-clipped by the window.
          padding: const EdgeInsets.fromLTRB(2, 4, 2, 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              IconButton(
                tooltip: theaterFillOnly
                    ? 'Exit theater mode (show details below)'
                    : 'Back',
                onPressed: theaterFillOnly
                    ? _toggleTheaterFillWindow
                    : widget.onClose,
                icon: Icon(
                  theaterFillOnly ? Icons.fullscreen_exit : Icons.arrow_back,
                ),
              ),
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: _catalogBreadcrumbStrip(m),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAnimatedTheaterHeaderBar(
    Map<String, dynamic>? m, {
    bool theaterFillOnly = false,
  }) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      switchInCurve: Curves.easeOut,
      switchOutCurve: Curves.easeIn,
      child: KeyedSubtree(
        key: ValueKey(episodeIdentityKey(m, _activeRelativePath)),
        child: _buildTheaterHeaderBar(m, theaterFillOnly: theaterFillOnly),
      ),
    );
  }

  Widget _videoTopChromeActions({required bool theaterFillOnly}) {
    return TooltipTheme(
      data: const TooltipThemeData(preferBelow: false),
      child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_embeddedVlcEngine)
          IconButton(
            tooltip: switch (_sdAspectMode) {
              HomeCinemaSdAspectMode.auto =>
                'Picture shape: auto. Tap for 16:9.',
              HomeCinemaSdAspectMode.widescreen169 =>
                'Picture shape: 16:9. Tap for 4:3 (crops HD side bars).',
              HomeCinemaSdAspectMode.tv43 =>
                'Picture shape: 4:3 (crops HD side bars). Tap for auto.',
            },
            onPressed: () {
              final next = switch (_sdAspectMode) {
                HomeCinemaSdAspectMode.auto =>
                  HomeCinemaSdAspectMode.widescreen169,
                HomeCinemaSdAspectMode.widescreen169 =>
                  HomeCinemaSdAspectMode.tv43,
                HomeCinemaSdAspectMode.tv43 => HomeCinemaSdAspectMode.auto,
              };
              setState(() {
                _sdAspectMode = next;
                _syncVideoNativeSizeForAspect();
              });
              final messenger = ScaffoldMessenger.maybeOf(context);
              messenger?.showSnackBar(
                SnackBar(
                  content: Text(_sdAspectModeLabel(next)),
                  duration: const Duration(seconds: 2),
                ),
              );
            },
            icon: Icon(
              switch (_sdAspectMode) {
                HomeCinemaSdAspectMode.auto => Icons.aspect_ratio,
                HomeCinemaSdAspectMode.widescreen169 => Icons.crop_16_9,
                HomeCinemaSdAspectMode.tv43 => Icons.crop_5_4,
              },
            ),
          ),
        // Binge/next-episode countdown appears during credits or near end (see _kBingeLeadIn).
        if (_skipNextEpisodeEnabled())
          IconButton(
            tooltip: 'Next episode',
            onPressed: _onSkipNextEpisode,
            icon: const Icon(Icons.skip_next),
          ),
        if (_showPlaybackOptionsForItem(_playbackStableItem()))
          IconButton(
            tooltip: 'Playback options',
            onPressed: () => unawaited(_openPlaybackOptionsSheet()),
            icon: const Icon(Icons.settings_outlined),
          ),
        IconButton(
          tooltip: _nerdStatsVisible ? 'Hide stream info' : 'Stream info',
          onPressed: () {
            setState(() => _nerdStatsVisible = !_nerdStatsVisible);
            if (_nerdStatsVisible &&
                _mediaStreams == null &&
                !_mediaStreamsLoading) {
              unawaited(_probeMediaStreams());
            }
          },
          icon: Icon(
            _nerdStatsVisible ? Icons.info : Icons.info_outline,
          ),
        ),
        if (_basenameLooksLikeVideoForMuxedSubs(_activeRelativePath))
          IconButton(
            tooltip: 'Subtitles',
            onPressed: () => unawaited(_openSubtitlesSheet()),
            icon: Icon(
              _muxedSubtitleCues == null
                  ? Icons.closed_caption_outlined
                  : Icons.closed_caption,
            ),
          ),
        IconButton(
          tooltip: theaterFillOnly
              ? 'Exit theater mode (show details below)'
              : 'Theater mode (fill window — not exclusive fullscreen)',
          onPressed: _toggleTheaterFillWindow,
          icon: Icon(
            theaterFillOnly ? Icons.fullscreen_exit : Icons.fullscreen,
          ),
        ),
        IconButton(
          tooltip: _castPlayback?.isActive == true
              ? 'Casting to ${_castPlayback!.deviceLabel}'
              : 'Play on TV',
          onPressed: _castInFlight ? null : () => unawaited(_playOnTv()),
          icon: _castInFlight
              ? const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Icon(
                  _castPlayback?.isActive == true
                      ? Icons.cast_connected
                      : Icons.cast,
                ),
        ),
        IconButton(
          tooltip: 'Open in VLC app (external)',
          onPressed: _openStandaloneVlc,
          icon: const Icon(Icons.open_in_new),
        ),
        IconButton(
          tooltip: 'Close player',
          onPressed: widget.onClose,
          icon: const Icon(Icons.close),
        ),
      ],
    ),
    );
  }

  /// Logo treatment (top-left) + player actions (top-right), fades with chrome.
  Widget _videoTopChrome({required bool theaterFillOnly}) {
    if (_playUrl == null) return const SizedBox.shrink();
    final m = _meta;
    final logoUri = m != null ? resolveCatalogLogoUri(widget.client, m) : null;
    final posterUri =
        m != null ? resolveCatalogPosterUri(widget.client, m) : null;
    final showTitle = m == null
        ? ''
        : '${m['tvShowTitle'] ?? m['title'] ?? ''}'.trim();
    final titleFallback =
        showTitle.isNotEmpty ? showTitle : _activeRelativePath;
    final episodeOverlayLine = _videoTopEpisodeOverlayLine(m);
    final logoMaxW = math.min(
      420.0,
      MediaQuery.sizeOf(context).width * 0.42,
    );
    const iconShadow = Shadow(blurRadius: 10, color: Colors.black87);
    // No SafeArea — X11 chrome bands are sink-relative. Keep a small top
    // inset so logo/icon glyphs are not flush-clipped; avoid Material ink
    // (reads as a white scrap under icons on the black gutter).
    final x11 = homecinemaVlcX11SinkEnabled();
    return IconTheme(
      data: const IconThemeData(color: Colors.white, size: 22),
      child: Theme(
        data: Theme.of(context).copyWith(
          splashFactory: NoSplash.splashFactory,
          highlightColor: Colors.transparent,
          hoverColor: Colors.transparent,
          iconButtonTheme: IconButtonThemeData(
            style: IconButton.styleFrom(
              highlightColor: Colors.transparent,
              hoverColor: Colors.transparent,
              foregroundColor: Colors.white,
            ).copyWith(
              overlayColor: const WidgetStatePropertyAll(Colors.transparent),
            ),
          ),
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(2, x11 ? 4 : 0, 2, 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Flexible(
                fit: FlexFit.loose,
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: logoMaxW),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (logoUri != null)
                        CatalogHeroLogo(
                          client: widget.client,
                          url: logoUri,
                          title: titleFallback,
                          maxHeight: _kVideoTopLogoMaxHeight,
                          maxWidth: logoMaxW,
                          titleColor: Colors.white,
                          dimmerTitleColor:
                              Colors.white.withValues(alpha: 0.45),
                        )
                      else if (posterUri != null)
                        SizedBox(
                          height: 44,
                          child: HomeCinemaRemoteImage(
                            client: widget.client,
                            url: posterUri,
                            fit: BoxFit.contain,
                            alignment: Alignment.centerLeft,
                            height: 44,
                            placeholder: const SizedBox.shrink(),
                            error: _theaterHeaderText(titleFallback),
                          ),
                        )
                      else
                        _theaterHeaderText(titleFallback),
                      if (episodeOverlayLine != null) ...[
                        const SizedBox(height: 6),
                        Padding(
                          padding: const EdgeInsets.only(left: 2),
                          child: Text(
                            episodeOverlayLine,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              height: 1.25,
                              shadows: [
                                Shadow(
                                  blurRadius: 10,
                                  color: Colors.black87,
                                ),
                                Shadow(
                                  offset: Offset(0, 1),
                                  blurRadius: 4,
                                  color: Colors.black87,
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
              Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
                  // No ScrollView — Linux desktop scrollbars painted a white
                  // scrap / L under the icon row.
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: IconTheme(
                      data: const IconThemeData(
                        color: Colors.white,
                        shadows: [iconShadow],
                      ),
                      child: _videoTopChromeActions(
                        theaterFillOnly: theaterFillOnly,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Season · episode · title for TV chrome under the logo (null for movies).
  String? _videoTopEpisodeOverlayLine(Map<String, dynamic>? m) {
    if (m == null || !_metaLooksLikeTv(m)) return null;
    // Prefer path-backed S/E when meta is thin (common before detail hydrate).
    final se = _tvSeasonEpisodeNumbers(m);
    final enriched = Map<String, dynamic>.from(m);
    if (se.$1 != null) enriched['seasonNumber'] = se.$1;
    if (se.$2 != null) enriched['episodeNumber'] = se.$2;
    return tvEpisodePlayerOverlayLine(enriched);
  }

  Widget _theaterHeaderText(String title) {
    final t = title.trim().isEmpty ? _activeRelativePath : title.trim();
    return Text(
      t,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.center,
      style: Theme.of(context).textTheme.titleLarge,
    );
  }

  Duration _muxedSubtitleTimelinePosition(Duration enginePosition) =>
      _isRemux ? _remuxTimelinePosition(enginePosition) : enginePosition;

  /// Strip simple SRT HTML for the native Pango subtitle layer.
  static String _plainSubtitleText(String raw) {
    return raw
        .replaceAll(RegExp(r'<[^>]+>'), '')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .trim();
  }

  /// Last native subtitle band fingerprint — geometry is independent of cues.
  String? _nativeSubLayoutFp;

  /// Push active cue to the GTK layer above the VAAPI sink. Cue changes only
  /// rewrite glyphs — never show/hide or move the overlay (that blinks VAAPI).
  void _syncNativeSubtitleOverlay(Duration enginePosition) {
    if (!homecinemaVlcX11SinkEnabled() || !SubtitleX11Overlay.isSupported) {
      return;
    }
    if (_playbackPrefs.subtitlesOff ||
        _vlcExternalMode ||
        (_sidecar != null && _sidecar!.isActive) ||
        playbackRouteTracker.playerLeaving.value) {
      unawaited(SubtitleX11Overlay.clear());
      return;
    }
    unawaited(_ensureNativeSubtitleLayout());
    final cues = _muxedSubtitleCues;
    if (cues == null || cues.isEmpty) {
      if (_muxedSubtitleLoading) {
        unawaited(SubtitleX11Overlay.setText('Loading subtitles…'));
      } else {
        unawaited(SubtitleX11Overlay.clear());
      }
      return;
    }
    final pos = _muxedSubtitleTimelinePosition(enginePosition);
    final raw = cueTextAt(cues, pos);
    final text = raw == null ? '' : _plainSubtitleText(raw);
    unawaited(SubtitleX11Overlay.setText(text));
  }

  /// Pin the cue stage over the **picture** (not full window), matching sink
  /// contain so the rounded pill centers under 4:3 / 16:9 alike.
  Future<void> _ensureNativeSubtitleLayout() async {
    if (!SubtitleX11Overlay.isSupported) return;
    final paneBox = _videoPaneOverlayKey.currentContext?.findRenderObject();
    if (paneBox is! RenderBox || !paneBox.hasSize) return;
    RenderObject? ancestor = paneBox;
    while (ancestor != null && ancestor is! RenderView) {
      ancestor = ancestor.parent;
    }
    final origin = ancestor is RenderView
        ? paneBox.localToGlobal(Offset.zero, ancestor: ancestor)
        : Offset(0, paneBox.localToGlobal(Offset.zero).dy);
    final pane = paneBox.size;
    final gutters = _x11ChromeInsets;
    final avail = Size(
      (pane.width - gutters.left - gutters.right).clamp(1.0, pane.width),
      (pane.height - gutters.top - gutters.bottom).clamp(1.0, pane.height),
    );
    // Match sink: classic + widescreen both live in the physical chrome band.
    final contentAr = _isClassicTvPictureLayout ? 1.51 : (16 / 9);
    final Rect pic = _isClassicTvPictureLayout
        ? containRectForAspect(avail, contentAr)
            .shift(Offset(gutters.left, gutters.top))
        : Rect.fromLTWH(
            gutters.left,
            gutters.top,
            avail.width,
            avail.height,
          );
    final bandH = math.min(72.0, pic.height * 0.18).clamp(48.0, 88.0);
    final x = (origin.dx + pic.left).round().clamp(0, 100000);
    final y = (origin.dy + pic.top + pic.height - bandH - 10)
        .round()
        .clamp(0, 100000);
    final w = pic.width.round().clamp(1, 100000);
    final h = bandH.round();
    final fp = '$x|$y|$w|$h';
    if (fp == _nativeSubLayoutFp) return;
    _nativeSubLayoutFp = fp;
    await SubtitleX11Overlay.setRect(x: x, y: y, w: w, h: h);
  }

  Widget _buildMuxedSubtitleOverlay() {
    if (_playbackPrefs.subtitlesOff) return const SizedBox.shrink();
    if (_vlcExternalMode) return const SizedBox.shrink();
    if (_sidecar != null && _sidecar!.isActive) return const SizedBox.shrink();
    // VAAPI: native overlay above the sink owns captions — Flutter Stack/Overlay
    // would paint under the video window.
    if (homecinemaVlcX11SinkEnabled()) return const SizedBox.shrink();

    final loading = _muxedSubtitleLoading;
    final cues = _muxedSubtitleCues;
    if (!loading && (cues == null || cues.isEmpty)) {
      return const SizedBox.shrink();
    }

    if (_engine == HomeCinemaPlayerEngine.vlc && _vlcPlayer != null) {
      return MuxedSrtOverlay(
        cues: cues ?? const <SrtCue>[],
        loading: loading,
        fontSize: _kMuxedSubtitleFontSize,
        timelinePosition: _muxedSubtitleTimelinePosition,
        vlcTick: _vlcTick,
      );
    }
    if (_engine == HomeCinemaPlayerEngine.mpv && _mpvPlayer != null) {
      final mpv = _mpvPlayer!;
      return MuxedSrtOverlay(
        cues: cues ?? const <SrtCue>[],
        loading: loading,
        fontSize: _kMuxedSubtitleFontSize,
        timelinePosition: _muxedSubtitleTimelinePosition,
        mpvPositionStream: mpv.stream.position,
        mpvPositionNow: () => mpv.state.position,
      );
    }
    return const SizedBox.shrink();
  }

  Future<void> _openSubtitlesSheet() async {
    if (!_basenameLooksLikeVideoForMuxedSubs(_activeRelativePath)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Subtitles are only offered for common video file types.',
          ),
        ),
      );
      return;
    }
    // Sheet loads media-streams itself (own HTTP connection) so CC is never
    // stuck on a stale/null parent probe during SFTP direct play.
    unawaited(_probeMediaStreams());
    await showSubdlSubtitleSheet(
      context: context,
      client: widget.client,
      libraryRootId: _activeLibraryRootId,
      relativePath: _activeRelativePath,
      catalogMeta: _meta,
      streams: _mediaStreams,
      subtitleDelivery: _playbackPrefs.subtitleDelivery,
      selectedEmbeddedIndex: _playbackPrefs.subtitleStreamIndex,
      onStreamsLoaded: (snap) {
        if (!mounted) return;
        setState(() {
          _mediaStreams = snap;
          _mediaStreamsLoading = false;
          _mediaStreamsError = null;
        });
      },
      onPickEmbedded: (track) async {
        if (!mounted) return;
        final next = _playbackPrefs.copyWith(
          subtitleDelivery: SubtitleDelivery.embedded,
          subtitleStreamIndex: track.index,
        );
        setState(() {
          _subtitleLoadGen++;
          _playbackPrefs = next;
          _muxedSubtitleCues = null;
          _muxedSubtitleLoading = true;
          _subtitleSideloadPath = null;
        });
        await _persistPlaybackPrefs(next);
        if (!mounted) return;
        await _tryLoadEmbeddedSubtitles(
          _loadMetaToken,
          notifyIfMissing: true,
        );
      },
      onPickSibling: () async {
        if (!mounted) return;
        final next = _playbackPrefs.copyWith(
          subtitleDelivery: SubtitleDelivery.sibling,
          clearSubtitleStreamIndex: true,
        );
        setState(() {
          _subtitleLoadGen++;
          _playbackPrefs = next;
          _muxedSubtitleCues = null;
          _muxedSubtitleLoading = true;
          _subtitleSideloadPath = null;
        });
        await _persistPlaybackPrefs(next);
        if (!mounted) return;
        await _tryLoadEmbeddedSubtitles(
          _loadMetaToken,
          notifyIfMissing: true,
        );
      },
      onClearSubtitles: () {
        if (!mounted) return;
        final next = _playbackPrefs.copyWith(
          subtitleDelivery: SubtitleDelivery.off,
          clearSubtitleStreamIndex: true,
        );
        _clearMuxedSubtitles();
        setState(() => _playbackPrefs = next);
        unawaited(_persistPlaybackPrefs(next));
      },
      onCuesLoaded: (cues, srtBody) {
        if (!mounted) return;
        // Apply the SRT the sheet already downloaded — do not clear and re-fetch
        // (that raced OCR/open loads and blanked the overlay after convert).
        unawaited(
          _applySubtitleSrtBody(
            srtBody,
            loadToken: _loadMetaToken,
            delivery: SubtitleDelivery.subdl,
            parsedCues: cues,
          ),
        );
      },
    );
  }

  List<Widget> _bingeCornerStackChildren(
    EdgeInsets lb, {
    required double bottomInsetAbovePicture,
  }) {
    final path = _bingeNavigateTargetPath;
    if (path == null || _bingeOverlayDismissed) return const [];
    final started = _bingeCountdownStartedAt;
    final deadline = _bingeDeadline;
    if (started == null || deadline == null) return const [];
    final title = _bingeNextDisplayTitle ?? path.split('/').last;
    return [
      Positioned(
        left: lb.left + _kPlayerChromeHorizontalGutter,
        bottom: lb.bottom + bottomInsetAbovePicture,
        child: MouseRegion(
          onHover: (_) => _bumpChromeVisibility(),
          child: BingeUpNextOverlay(
            nextTitle: title,
            startedAt: started,
            deadline: deadline,
            onDismiss: _onBingeDismiss,
            onPlayNow: _onBingePlayNow,
          ),
        ),
      ),
    ];
  }

  /// Embedded/sidecar video plus transport (overlay or column for external).
  Widget _theaterVideoSection({required bool theaterFillOnly}) {
    final bar = _buildTransportBar();
    final overlayBar = _buildTransportBar(theaterOverlay: true);
    // Opaque strip in VAAPI gutters so chrome reads over FlView (sink is inset).
    final x11GutterFill = homecinemaVlcX11SinkEnabled()
        ? const Color(0xE6000000)
        : Colors.transparent;
    if (_vlcExternalMode || (_sidecar != null && _sidecar!.isActive)) {
      return MouseRegion(
        cursor: _videoCursor,
        onHover: (_) => _bumpChromeVisibility(),
        child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                _videoStack(),
                if (_playUrl != null)
                  Positioned.fill(
                    child: LayoutBuilder(
                      builder: (context, c) {
                        return ValueListenableBuilder<Size?>(
                          valueListenable: _videoNativeSize,
                          builder: (context, native, _) {
                            final box = Size(c.maxWidth, c.maxHeight);
                            final lb =
                                _letterboxInsetsForNativeVideo(box, native);
                            const gvTop = _kPlayerChromeSectionGap;
                            final x11 = homecinemaVlcX11SinkEnabled();
                            // Match non-fill path: X11 chrome in physical gutter only.
                            final chromeTop = x11 ? 4.0 : lb.top + gvTop;
                            return Stack(
                              clipBehavior: Clip.none,
                              fit: StackFit.expand,
                              children: [
                                Positioned(
                                  left: lb.left,
                                  right: lb.right,
                                  top: lb.top,
                                  child: AnimatedOpacity(
                                    opacity: _chromeVisible ? 1 : 0,
                                    duration:
                                        const Duration(milliseconds: 220),
                                    child: const IgnorePointer(
                                      ignoring: true,
                                      child: DecoratedBox(
                                        decoration: BoxDecoration(
                                          gradient: LinearGradient(
                                            begin: Alignment.topCenter,
                                            end: Alignment.bottomCenter,
                                            colors: [
                                              Color(0x88000000),
                                              Color(0x00000000),
                                            ],
                                          ),
                                        ),
                                        child: SizedBox(height: 200),
                                      ),
                                    ),
                                  ),
                                ),
                                Positioned(
                                  top: chromeTop,
                                  left: lb.left + _kPlayerChromeHorizontalGutter,
                                  right:
                                      lb.right + _kPlayerChromeHorizontalGutter,
                                  child: MouseRegion(
                                    onHover: (_) => _bumpChromeVisibility(),
                                    child: Listener(
                                      behavior: HitTestBehavior.deferToChild,
                                      onPointerDown: (_) =>
                                          _bumpChromeVisibility(),
                                      child: AnimatedOpacity(
                                        opacity: _chromeVisible ? 1 : 0,
                                        duration: const Duration(
                                          milliseconds: 220,
                                        ),
                                        child: IgnorePointer(
                                          ignoring: !_chromeVisible,
                                          child: Material(
                                            type: MaterialType.transparency,
                                            child: _videoTopChrome(
                                              theaterFillOnly: theaterFillOnly,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                ..._bingeCornerStackChildren(
                                  lb,
                                  bottomInsetAbovePicture: 16,
                                ),
                              ],
                            );
                          },
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
          if (bar != null) bar,
        ],
      ),
      );
    }
    // VAAPI: video layer only — chrome/SRT live on root OverlayEntry (sibling),
    // so fade never resizes setRect. Soft Texture: true Flutter-over-video Stack.
    final x11 = homecinemaVlcX11SinkEnabled();
    if (x11) {
      return KeyedSubtree(
        key: _videoPaneOverlayKey,
        child: MouseRegion(
          cursor: _videoCursor,
          onHover: (_) => _bumpChromeVisibility(),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Listener(
                behavior: HitTestBehavior.deferToChild,
                onPointerDown: (_) => _bumpChromeVisibility(),
                child: _videoStack(),
              ),
              Positioned.fill(
                child: LayoutBuilder(
                  builder: (context, c) {
                    return ValueListenableBuilder<Size?>(
                      valueListenable: _videoNativeSize,
                      builder: (context, native, _) {
                        final box = Size(c.maxWidth, c.maxHeight);
                        final lb = _letterboxInsetsForNativeVideo(box, native);
                        return Stack(
                          clipBehavior: Clip.none,
                          fit: StackFit.expand,
                          children: [
                            ..._bingeCornerStackChildren(
                              lb,
                              bottomInsetAbovePicture:
                                  _kBingeOverlayAboveTransport,
                            ),
                          ],
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      );
    }
    return MouseRegion(
      cursor: _videoCursor,
      onHover: (_) => _bumpChromeVisibility(),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Listener(
            behavior: HitTestBehavior.deferToChild,
            onPointerDown: (_) => _bumpChromeVisibility(),
            child: _videoStack(),
          ),
          Positioned.fill(
            child: LayoutBuilder(
              builder: (context, c) {
                return ValueListenableBuilder<Size?>(
                  valueListenable: _videoNativeSize,
                  builder: (context, native, _) {
                    final box = Size(c.maxWidth, c.maxHeight);
                    final lb = _letterboxInsetsForNativeVideo(box, native);
                    // Soft Stack theater: pin vignette/controls to window edges.
                    // Split-view keeps a section gap under the header bar.
                    final edgeChrome = theaterFillOnly;
                    final chromeTop =
                        lb.top + (edgeChrome ? 8.0 : _kPlayerChromeSectionGap);
                    final chromeBot = lb.bottom + 8.0;
                    return Stack(
                      clipBehavior: Clip.none,
                      fit: StackFit.expand,
                      children: [
                        Positioned(
                          left: edgeChrome ? 0 : lb.left,
                          right: edgeChrome ? 0 : lb.right,
                          top: edgeChrome ? 0 : lb.top,
                          child: AnimatedOpacity(
                            opacity: _chromeVisible ? 1 : 0,
                            duration: const Duration(milliseconds: 220),
                            child: const IgnorePointer(
                              ignoring: true,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [
                                      Color(0x88000000),
                                      Color(0x00000000),
                                    ],
                                  ),
                                ),
                                child: SizedBox(height: 200),
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          left: edgeChrome ? 0 : lb.left,
                          right: edgeChrome ? 0 : lb.right,
                          bottom: edgeChrome ? 0 : lb.bottom,
                          child: AnimatedOpacity(
                            opacity: _chromeVisible ? 1 : 0,
                            duration: const Duration(milliseconds: 220),
                            child: const IgnorePointer(
                              ignoring: true,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.bottomCenter,
                                    end: Alignment.topCenter,
                                    colors: [
                                      Color(0x88000000),
                                      Color(0x00000000),
                                    ],
                                  ),
                                ),
                                child: SizedBox(height: 220),
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          top: chromeTop,
                          left: lb.left + _kPlayerChromeHorizontalGutter,
                          right: lb.right + _kPlayerChromeHorizontalGutter,
                          child: MouseRegion(
                            onHover: (_) => _bumpChromeVisibility(),
                            child: Listener(
                              behavior: HitTestBehavior.deferToChild,
                              onPointerDown: (_) => _bumpChromeVisibility(),
                              child: AnimatedOpacity(
                                opacity: _chromeVisible ? 1 : 0,
                                duration: const Duration(milliseconds: 220),
                                child: IgnorePointer(
                                  ignoring: !_chromeVisible,
                                  child: Material(
                                    type: MaterialType.transparency,
                                    child: _videoTopChrome(
                                      theaterFillOnly: theaterFillOnly,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          bottom: chromeBot,
                          left: lb.left + _kPlayerChromeHorizontalGutter,
                          right: lb.right + _kPlayerChromeHorizontalGutter,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              AnimatedOpacity(
                                opacity: _chromeVisible ? 1 : 0,
                                duration: const Duration(milliseconds: 220),
                                child: IgnorePointer(
                                  ignoring: !_chromeVisible,
                                  child: Material(
                                    color: x11GutterFill,
                                    child:
                                        overlayBar ?? const SizedBox.shrink(),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        ..._bingeCornerStackChildren(
                          lb,
                          bottomInsetAbovePicture: _kBingeOverlayAboveTransport,
                        ),
                      ],
                    );
                  },
                );
              },
            ),
          ),
          Positioned.fill(
            child: Builder(
              builder: (overlayCtx) => IgnorePointer(
                ignoring: true,
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      _kPlayerChromeHorizontalGutter,
                      0,
                      _kPlayerChromeHorizontalGutter,
                      _muxedSubtitleBottomClearance(overlayCtx),
                    ),
                    child: _buildMuxedSubtitleOverlay(),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    playbackRouteTracker.playerCoveredByOverlay.removeListener(
      _onPlaybackDockCoverChanged,
    );
    playbackRouteTracker.playerRouteOnTop.removeListener(
      _onPlayerRouteOnTopChanged,
    );
    playbackRouteTracker.playerLeaving.removeListener(_onPlayerLeavingChanged);
    PlayerChromeOverlayBridge.instance.clear();
    _nativeSubLayoutFp = null;
    unawaited(SubtitleX11Overlay.release());
    _dockUiTimer?.cancel();
    playbackDockClear();
    homeCinemaRouteObserver.unsubscribe(this);
    _loadMetaToken++;
    _stopNowPlayingHeartbeat();
    _flushProgress(force: true, endSession: true);
    // Explicit DELETE — dispose must not rely solely on the fire-and-forget PUT.
    unawaited((() async {
      try {
        await widget.client.nowPlayingSessionEnd(clientId: _npClientId());
      } catch (_) {}
    })());
    _progressTimer?.cancel();
    castPlaybackController.snapshot.removeListener(_onCastControllerChanged);
    castPlaybackController.positionTick.removeListener(_onCastPositionTick);
    castPlaybackController.episodeHandoffGeneration.removeListener(
      _onCastEpisodeHandoffFromController,
    );
    castPlaybackController.playbackEndedGeneration.removeListener(
      _onCastPlaybackEndedFromController,
    );
    _vlcPauseFlushTimer?.cancel();
    _cancelChromeHideTimer();
    _surfaceFallback?.cancel();
    _cancelDirectPlaybackWatchdog();
    _cancelVlcHandoffOpenWatchdog();
    _cancelBingeCountdown(resetAll: false);
    for (final s in _mpvSubs) {
      unawaited(s.cancel());
    }
    _mpvSubs.clear();
    try {
      _trackedVlcProcess?.kill();
    } catch (_) {}
    _trackedVlcProcess = null;
    unawaited(_sidecar?.dispose());
    _sidecar = null;
    // Pane dispose / playerLeaving already release the shared X11 sink and
    // dispose the native Player after setHWND(0). Do not stop/dispose here —
    // that raced VAAPI teardown and hard-crashed on back.
    _x11SinkAllowed.value = false;
    _vlcPaneState?.releaseForLeave();
    _vlcReleaseOwnership = null;
    _vlcPlayer = null;
    _vlcTick.dispose();
    _videoNativeSize.dispose();
    _x11SinkAllowed.dispose();
    _mpvPlayer?.dispose();
    _playerFocusNode.dispose();
    if (Platform.isLinux) {
      mprisPlaybackService.detach();
    }
    IdleInhibit.instance.release('video_playback');
    unawaited(musicPlaybackController.resumeAfterVideoPlayer());
    super.dispose();
  }

  @override
  void reassemble() {
    // Hot reload: stop in-app decode without disposing Soft Texture VLC — that
    // raced [PlayerVlcPane] build and native unregister ("Texture was not
    // found" / Null check). Hot restart wipes natives via PlayersReset in main.
    super.reassemble();
    try {
      _flushProgress(force: true);
    } catch (_) {}
    unawaited(_tearDownInAppDecoders(disposeEmbeddedVlc: false));
    try {
      _vlcPlayer?.stop();
    } catch (_) {}
    try {
      _trackedVlcProcess?.kill();
    } catch (_) {}
    _trackedVlcProcess = null;
    unawaited(_sidecar?.dispose());
    _sidecar = null;
    if (mounted) {
      setState(() {
        _vlcExternalMode = false;
        _playbackPhase = _PlaybackPhase.idle;
        _showVideoSurface = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = _meta;
    if (_metaLoading) {
      return _playerInputShell(
        child: Scaffold(
          appBar: AppBar(
            leading: IconButton(
              icon: const Icon(Icons.arrow_back),
              onPressed: widget.onClose,
            ),
            title: const Text('Now playing'),
          ),
          body: const Center(child: CircularProgressIndicator()),
        ),
      );
    }
    if (_videoFullscreen && _playUrl != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _publishSubtitleTopLayer();
      });
      // Opaque black under the VAAPI sink (FlView is below the sink).
      return _playerInputShell(
        child: Scaffold(
          backgroundColor: Colors.black,
          body: _theaterVideoSection(theaterFillOnly: true),
        ),
      );
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _publishSubtitleTopLayer();
    });
    return _playerInputShell(
      child: Scaffold(
        backgroundColor: Colors.black,
        body: _error != null && m == null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SelectableText(
                        '$_error',
                        textAlign: TextAlign.center,
                        style: const TextStyle(height: 1.35),
                      ),
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed: widget.onClose,
                        child: const Text('Back'),
                      ),
                    ],
                  ),
                ),
              )
            : LayoutBuilder(
                builder: (context, constraints) {
                  final screen = MediaQuery.sizeOf(context);
                  final x11 = homecinemaVlcX11SinkEnabled();
                  // Episode page: pane sized to the active picture; chrome sits
                  // below the video (not gutters inside the sink).
                  final maxVideoH = (screen.height * (x11 ? 0.72 : 0.62))
                      .clamp(240.0, screen.height);
                  return ValueListenableBuilder<Size?>(
                    valueListenable: _videoNativeSize,
                    builder: (context, native, _) {
                      final nativeSize = native ?? Size.zero;
                      final layoutFrame = _layoutFrameForPaneSizing(nativeSize);
                      final paneH = computeVideoPaneHeight(
                        maxWidth: constraints.maxWidth,
                        maxHeight: maxVideoH,
                        native: layoutFrame,
                      );
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _buildAnimatedTheaterHeaderBar(m),
                          if (paneH != null)
                            _splitViewVideoPaneBody(paneHeight: paneH)
                          else
                            Expanded(
                              flex: 3,
                              child: _splitViewVideoPaneBody(paneHeight: null),
                            ),
                          if (m != null)
                            Expanded(
                              child: PlayerTheaterDetailPanel(
                                key: ValueKey(
                                  episodeIdentityKey(
                                    m,
                                    _activeRelativePath,
                                  ),
                                ),
                                client: widget.client,
                                meta: m,
                                fallbackPathLabel: _activeRelativePath,
                                onOpenTvShowHub: widget.onOpenTvShowHub,
                                onOpenTvEpisodeDetail:
                                    widget.onOpenTvEpisodeDetail,
                                availableTranslateScopes:
                                    _playerTranslateScopes(),
                                onTranslateScopeSelected: (scope) =>
                                    unawaited(_runPlayerTranslate(scope)),
                                translateBusy: _metaTranslateBusy,
                                chapters: _chapters,
                                libraryRootId: _activeLibraryRootId,
                                relativePath: _activeRelativePath,
                                onChapterSelected: (ch) =>
                                    unawaited(_seekTo(ch.start)),
                              ),
                            ),
                        ],
                      );
                    },
                  );
                },
              ),
      ),
    );
  }

}

/// Bottom sheet: next TV episode with optional 15s autoplay countdown.
class _UpNextEpisodeSheet extends StatefulWidget {
  const _UpNextEpisodeSheet({
    required this.nextLabel,
    required this.autoplayCountdown,
    required this.onPlayNow,
    required this.onDismiss,
  });

  final String nextLabel;
  final bool autoplayCountdown;
  final VoidCallback onPlayNow;
  final VoidCallback onDismiss;

  @override
  State<_UpNextEpisodeSheet> createState() => _UpNextEpisodeSheetState();
}

class _UpNextEpisodeSheetState extends State<_UpNextEpisodeSheet> {
  static const int _kCountdownStart = 15;
  int _secondsLeft = _kCountdownStart;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    if (widget.autoplayCountdown) {
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        setState(() => _secondsLeft--);
        if (_secondsLeft <= 0) {
          _timer?.cancel();
          widget.onPlayNow();
        }
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Up next', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 6),
          Text(
            widget.nextLabel,
            style: Theme.of(context).textTheme.titleMedium,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          if (widget.autoplayCountdown) ...[
            const SizedBox(height: 14),
            Text(
              'Starting in $_secondsLeft s…',
              style: Theme.of(context).textTheme.bodyMedium,
              textAlign: TextAlign.center,
            ),
          ],
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: widget.onDismiss,
                  child: const Text('Stay here'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  onPressed: widget.onPlayNow,
                  child: const Text('Play now'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _LibraryPlayerMprisBridge implements MprisTransport {
  _LibraryPlayerMprisBridge(this._stateRef);

  final _LibraryPlayerScreenState Function() _stateRef;

  _LibraryPlayerScreenState get _s => _stateRef();

  @override
  bool get canControl => _s._playUrl != null && _s._error == null;

  @override
  Duration get duration => _s._currentPlaybackDuration();

  @override
  bool get isPlaying => _s._isEnginePlaying();

  @override
  Duration get position => _s._currentPlaybackPosition();

  @override
  String get title {
    final m = _s._meta;
    if (m != null) {
      final t = (m['title'] as String?)?.trim();
      if (t != null && t.isNotEmpty) return t;
    }
    return _s.widget.relativePath.split('/').last;
  }

  @override
  String get artistOrShow {
    final m = _s._meta;
    if (m == null) return '';
    final show = (m['showTitle'] as String?)?.trim();
    if (show != null && show.isNotEmpty) return show;
    return (m['episodeTitle'] as String?)?.trim() ?? '';
  }

  @override
  double get volume => _s._currentVolumePercent() / 100.0;

  @override
  Future<void> pause() async {
    if (_s._isEnginePlaying()) await _s._togglePlayPause();
  }

  @override
  Future<void> play() async {
    if (!_s._isEnginePlaying()) await _s._togglePlayPause();
  }

  @override
  Future<void> playPause() => _s._togglePlayPause();

  @override
  Future<void> seek(Duration position) => _s._seekTo(position);

  @override
  Future<void> setVolume(double volume) =>
      _s._setPlayerVolumePercent(volume * 100.0);

  @override
  Future<void> skipNext() async {
    if (_s._skipNextEpisodeEnabled()) _s._onSkipNextEpisode();
  }

  @override
  Future<void> stop() async {
    _s.widget.onClose();
  }
}
