import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:dart_vlc/dart_vlc.dart' as vlc;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../config.dart';
import '../widgets/playback_options_panel.dart';
import 'subtitle_sideload.dart';
import 'vlc_audio_track.dart';
import 'vlc_open_target.dart';
import 'sd_aspect_mode.dart';
import 'video_frame_layout.dart';
import 'vlc_x11_sink.dart';

export 'sd_aspect_mode.dart';
/// Square-pixel [Size] used for [AspectRatio] / letterbox math from coded pixels.
Size vlcDisplaySizeForCodedFrame(
  int codedW,
  int codedH,
  HomeCinemaSdAspectMode mode,
  HomeCinemaSdAutoHint autoHint,
) {
  if (codedW <= 0 || codedH <= 0) return Size.zero;
  final r = codedW / codedH;
  // Many SD rips report storage widths other than 720 (e.g. 704, 640, 624).
  // If the user picked an explicit mode (or autoHint implies widescreen), apply
  // the intended display aspect for common SD heights so the toggle always works.
  //
  // **Important:** only treat ~480/576 **line** counts as SD when the **storage width**
  // looks like DVD / broadcast SD (≤ ~736). Wider 480-high frames (e.g. 800×480 WVGA,
  // 852×480) are usually already square-pixel ~16:9; forcing 4:3 DAR + horizontal
  // scale made HD-like files look “vertically squished” / unnaturally wide.
  final isSdLineCount = codedH == 480 || codedH == 576;
  if (!isSdLineCount) {
    // HD / Blu-ray: keep coded pixels. 4:3 uses side-crop insets, not DAR squeeze.
    return Size(codedW.toDouble(), codedH.toDouble());
  }
  const int sdStorageMaxW = 736;
  final isSdStorageish = codedW >= 600 && codedW <= sdStorageMaxW;
  final looksNtscAnamorphicDvd =
      (r - 1.5).abs() < 0.22 && codedW >= 680 && codedW <= sdStorageMaxW;
  final shouldTreatAsSd = isSdStorageish || looksNtscAnamorphicDvd;

  if (!shouldTreatAsSd) {
    return Size(codedW.toDouble(), codedH.toDouble());
  }
  switch (mode) {
    case HomeCinemaSdAspectMode.tv43:
      return Size((codedH * 4) / 3, codedH.toDouble());
    case HomeCinemaSdAspectMode.widescreen169:
      return Size((codedH * 16) / 9, codedH.toDouble());
    case HomeCinemaSdAspectMode.auto:
      switch (autoHint) {
        case HomeCinemaSdAutoHint.widescreen169Likely:
          return Size((codedH * 16) / 9, codedH.toDouble());
        case HomeCinemaSdAutoHint.tv43Likely:
        case HomeCinemaSdAutoHint.unknown:
          return Size((codedH * 4) / 3, codedH.toDouble());
      }
  }
}

/// Parse a 4-digit year from ISO-ish metadata date strings.
int? yearFromMetaDateFields(Map<String, dynamic>? meta) {
  if (meta == null) return null;
  for (final key in const [
    'episodeAirDate',
    'episode_air_date',
    'firstAirDate',
    'first_air_date',
    'releaseDate',
    'premiered',
  ]) {
    final raw = '${meta[key] ?? ''}'.trim();
    if (raw.length >= 4) {
      final y = int.tryParse(raw.substring(0, 4));
      if (y != null && y > 1850 && y < 2100) return y;
    }
  }
  final yRaw = meta['year'];
  if (yRaw is int) return yRaw;
  if (yRaw is num) return yRaw.toInt();
  return int.tryParse('$yRaw');
}

bool metaLooksLikeTvEpisode(Map<String, dynamic>? meta) {
  if (meta == null) return false;
  final kind = '${meta['kind'] ?? meta['category'] ?? ''}'.toLowerCase();
  if (kind == 'tv') return true;
  final path = '${meta['path'] ?? ''}';
  return RegExp(r'[Ss]\d+[Ee]\d+').hasMatch(path);
}

/// Infer whether auto mode should treat HD masters as classic 4:3 TV vs widescreen.
HomeCinemaSdAutoHint inferTvSdAutoHint(
  Map<String, dynamic>? meta, {
  Map<String, dynamic>? catalogSnapshot,
}) {
  if (!metaLooksLikeTvEpisode(meta) &&
      !metaLooksLikeTvEpisode(catalogSnapshot)) {
    return HomeCinemaSdAutoHint.unknown;
  }
  final y = yearFromMetaDateFields(meta) ??
      yearFromMetaDateFields(catalogSnapshot);
  if (y != null) {
    return y >= 2004
        ? HomeCinemaSdAutoHint.widescreen169Likely
        : HomeCinemaSdAutoHint.tv43Likely;
  }
  if (pictureCropInsetsFromMeta(meta, minConfidence: 0.5) != null ||
      pictureCropInsetsFromMeta(catalogSnapshot, minConfidence: 0.5) != null) {
    return HomeCinemaSdAutoHint.tv43Likely;
  }
  return HomeCinemaSdAutoHint.tv43Likely;
}

/// True when [mode] requests center crop of widescreen storage to 4:3 (never stretch).
bool shouldCropSidePillarbox(
  Size coded,
  Size display,
  HomeCinemaSdAspectMode mode,
  HomeCinemaSdAutoHint hint,
) {
  if (mode == HomeCinemaSdAspectMode.widescreen169) return false;
  if (coded.width <= 0 || coded.height <= 0) return false;
  final codedAr = coded.width / coded.height;
  if (codedAr <= 4 / 3 + 0.02) return false;

  if (mode == HomeCinemaSdAspectMode.tv43) {
    // SD uses non-square-pixel squeeze; HD / Blu-ray uses horizontal crop.
    return coded.height > 480 || coded.width > 736;
  }

  return false;
}

/// Snapshot for Flutter-side transport bar + loading phases.
class VlcPlaybackTick {
  const VlcPlaybackTick({
    required this.position,
    required this.duration,
    required this.isPlaying,
    required this.bufferingProgress,
    this.videoWidth = 0,
    this.videoHeight = 0,
    this.volume = 100.0,
  });

  final Duration position;
  final Duration duration;
  final bool isPlaying;
  /// 0–1 from libVLC.
  final double bufferingProgress;
  /// Decoded picture size from libVLC (0 until the first video track is ready).
  final int videoWidth;
  final int videoHeight;
  /// 0–100 for [TransportBar].
  final double volume;
}

/// In-app playback via libVLC; video surface only — use [TransportBar] in parent.
class PlayerVlcPane extends StatefulWidget {
  const PlayerVlcPane({
    super.key,
    required this.url,
    required this.tickNotifier,
    required this.onPlayerReady,
    this.sdAspectMode = HomeCinemaSdAspectMode.auto,
    this.sdAutoHint = HomeCinemaSdAutoHint.unknown,
    this.pictureCropInsets,
    this.pictureBoundsConfidence = 0,
    this.sessionPictureBounds,
    this.sessionProbeSettled = false,
    this.onTick,
    this.onPlaybackError,
    this.audioStreamIndex,
    this.audioStreams,
    this.subtitleStreamIndex,
    this.fillWindow = false,
    this.volumePercent = 100.0,
    this.x11ChromeInsets = EdgeInsets.zero,
    this.subtitleSideloadPath,
    this.sinkAllowed,
  });

  final String url;
  final ValueNotifier<VlcPlaybackTick?> tickNotifier;
  /// [releaseOwnership] makes [dispose] skip native dispose (parent tears down).
  final void Function(
    vlc.Player player, {
    required void Function() releaseOwnership,
  }) onPlayerReady;
  final HomeCinemaSdAspectMode sdAspectMode;
  final HomeCinemaSdAutoHint sdAutoHint;
  /// Server-detected active picture crop (may be overridden by [pictureCropForPlayback]).
  final PictureCropInsets? pictureCropInsets;
  /// Confidence for [pictureCropInsets] from catalog metadata (0–1).
  final double pictureBoundsConfidence;
  /// On-demand cropdetect from playback preflight (session-scoped).
  final SessionPictureBounds? sessionPictureBounds;
  /// True after the session preflight attempt finished (success or failure).
  final bool sessionProbeSettled;
  final void Function(VlcPlaybackTick tick)? onTick;
  /// Non-empty messages from libVLC (e.g. open/decoder failures).
  final void Function(String message)? onPlaybackError;
  /// ffprobe absolute audio stream index from server probe.
  final int? audioStreamIndex;
  /// Maps [audioStreamIndex] to libVLC audio ordinal (`setAudioTrack`).
  final List<MediaStreamEntry>? audioStreams;
  /// ffprobe absolute subtitle index; omit suffix when null or negative.
  final int? subtitleStreamIndex;
  /// Theater mode: center letterboxing to fill the player pane.
  final bool fillWindow;
  final double volumePercent;
  /// Chrome bands carved out of the VIDEO sink so Flutter OVERLAY underneath
  /// shows through (title / transport). Zero when chrome is hidden.
  final EdgeInsets x11ChromeInsets;
  /// Local SRT path for libVLC `:input-slave=` on HTTP/file MRLs.
  final String? subtitleSideloadPath;
  /// When false, the pane must hide the shared X11 sink (route covered / leaving).
  final ValueListenable<bool>? sinkAllowed;

  @override
  State<PlayerVlcPane> createState() => PlayerVlcPaneState();
}

class PlayerVlcPaneState extends State<PlayerVlcPane> {
  /// Seeded from clock so Flutter hot restart does not reuse native dart_vlc
  /// player ids still registered in the surviving plugin process.
  static int _nextPlayerId =
      DateTime.now().microsecondsSinceEpoch & 0x3fffffff;

  late final int _id = _nextPlayerId++;
  late final vlc.Player _player;
  /// False until `_player = …` finishes in [initState]. Soft preferred sizing
  /// must not touch `_player` before then (LateInitializationError cascade).
  bool _playerReady = false;
  StreamSubscription<vlc.PositionState>? _positionSub;
  StreamSubscription<vlc.PlaybackState>? _playbackSub;
  StreamSubscription<double>? _bufferingSub;
  StreamSubscription<String>? _errorSub;
  StreamSubscription<vlc.VideoDimensions>? _videoDimSub;
  StreamSubscription<vlc.PlaybackState>? _audioTrackApplySub;
  Timer? _audioTrackApplyTimer;
  Timer? _audioTrackApplyRetry;
  Timer? _positionPoll;
  bool _disposed = false;
  bool _ownsNative = true;
  bool _volumeAppliedPlaying = false;
  /// Linux: native X11 sink (VAAPI) instead of CPU RGBA Flutter textures.
  bool _x11EmbedActive = false;
  int _x11Owner = 0;
  bool _releasingSink = false;
  /// Sticky once leave/dispose starts — blocks re-attach / `_open` for this State.
  bool _leftOrLeaving = false;
  Future<void>? _releaseFuture;
  /// Generation for in-flight setRect/scale work; bumped on leave/release.
  int _x11WorkGen = 0;
  /// True media size from [PlayerGetVideoSize] / libvlc_video_get_size.
  /// Soft Texture [Player.videoDimensions] is the preferred RGBA buffer (may
  /// differ in AR); layout/crop must use this polled size when available.
  int _mediaCodedW = 0;
  int _mediaCodedH = 0;
  String? _lastX11CropKey;
  /// Last geometry pushed to the native sink — skip identical setRect spam.
  int? _lastX11RectX;
  int? _lastX11RectY;
  int? _lastX11RectW;
  int? _lastX11RectH;
  EdgeInsets? _lastX11Insets;
  final GlobalKey _videoBoxKey = GlobalKey(debugLabel: 'vlcVideoBox');
  /// Last texture pixel size committed to dart_vlc. Resize drags must not
  /// reallocate the GL texture every frame — that SEGV'd the Linux embedder.
  Size? _committedVideoBox;
  Timer? _videoBoxResizeTimer;
  static const Duration _kVideoBoxSettle = Duration(milliseconds: 160);
  static const double _kVideoBoxQuant = 8;
  /// Last preferred Soft Texture RGBA size pushed to dart_vlc (cuts upload BW).
  int? _softPreferredW;
  int? _softPreferredH;

  vlc.PlaybackState _playback = vlc.PlaybackState();
  double _buffering = 0;

  static const MethodChannel _dartVlcChannel = MethodChannel('dart_vlc');

  /// Native X11 sink (VAAPI). Opt-in via [homecinemaVlcX11SinkEnabled]
  /// — the Flutter Texture path is CPU RGBA and lags. Chrome/subtitle bands are
  /// carved out of the sink rect so Flutter overlays stay visible.
  bool get _useX11Embed =>
      !kIsWeb &&
      Platform.isLinux &&
      VlcX11Sink.isSupported &&
      homecinemaVlcX11SinkEnabled();

  int? _vlcAudioOrdinal() {
    final idx = widget.audioStreamIndex;
    if (idx == null) return null;
    final streams = widget.audioStreams;
    // ffprobe indexes are not VLC ordinals — never pass them through raw.
    if (streams == null || streams.isEmpty) return null;
    return vlcAudioOrdinalFromFfprobeIndex(idx, streams);
  }

  int get _codedW {
    if (_mediaCodedW > 0) return _mediaCodedW;
    if (!_playerReady) return 0;
    final vd = _player.videoDimensions.width;
    return vd > 0 ? vd : 0;
  }

  int get _codedH {
    if (_mediaCodedH > 0) return _mediaCodedH;
    if (!_playerReady) return 0;
    final vd = _player.videoDimensions.height;
    return vd > 0 ? vd : 0;
  }

  /// Soft Texture RGBA buffer size (preferred), not necessarily media size.
  Size get _softBufferSize {
    if (!_playerReady) return Size.zero;
    final w = _player.videoDimensions.width;
    final h = _player.videoDimensions.height;
    if (w <= 0 || h <= 0) return Size.zero;
    return Size(w.toDouble(), h.toDouble());
  }

  void _emit() {
    if (_disposed || !mounted || !_playerReady) return;
    final pos = _player.position.position ?? Duration.zero;
    final dur = _player.position.duration ?? Duration.zero;
    final tick = VlcPlaybackTick(
      position: pos,
      duration: dur,
      isPlaying: _playback.isPlaying,
      bufferingProgress: _buffering,
      videoWidth: _codedW,
      videoHeight: _codedH,
      volume: widget.volumePercent,
    );
    try {
      final prev = widget.tickNotifier.value;
      if (prev != null) {
        final samePlay = prev.isPlaying == tick.isPlaying;
        final posDeltaMs =
            (prev.position.inMilliseconds - tick.position.inMilliseconds).abs();
        // Coalesce polls: transport only needs ~2 Hz; denser notifies wake the
        // whole player chrome and contend with dart_vlc texture uploads.
        if (samePlay &&
            posDeltaMs < 500 &&
            prev.duration == tick.duration &&
            (prev.bufferingProgress - tick.bufferingProgress).abs() < 0.004 &&
            prev.videoWidth == tick.videoWidth &&
            prev.videoHeight == tick.videoHeight &&
            (prev.volume - tick.volume).abs() < 0.5) {
          // Still drive subtitle cue clock — coalescing skipped onTick before.
          widget.onTick?.call(tick);
          return;
        }
      }
      final phase = SchedulerBinding.instance.schedulerPhase;
      // Never notify ValueListenableBuilders mid-build (e.g. didUpdateWidget →
      // reopen after subtitle sideload path changes during parent setState).
      if (phase == SchedulerPhase.idle ||
          phase == SchedulerPhase.postFrameCallbacks) {
        widget.tickNotifier.value = tick;
      } else {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || _disposed) return;
          try {
            widget.tickNotifier.value = tick;
          } catch (_) {}
        });
      }
    } catch (_) {
      // Parent may dispose [tickNotifier] while a poll/stream is in flight.
      return;
    }
    widget.onTick?.call(tick);
  }

  /// Keep texture dims stable while the window is being dragged; apply the new
  /// size once after settle so libVLC/OpenGL is not reallocated every pixel.
  ///
  /// X11/VAAPI sink path: apply immediately — there is no GL texture realloc,
  /// and a settle delay made crop/letterbox lag badly on resize.
  Size _stableVideoBoxSize(double fitW, double fitH) {
    final qw = ((fitW / _kVideoBoxQuant).round() * _kVideoBoxQuant)
        .clamp(1.0, 100000.0);
    final qh = ((fitH / _kVideoBoxQuant).round() * _kVideoBoxQuant)
        .clamp(1.0, 100000.0);
    final desired = Size(qw, qh);
    if (_x11EmbedActive) {
      _committedVideoBox = desired;
      return desired;
    }
    final cur = _committedVideoBox;
    if (cur == null) {
      _committedVideoBox = desired;
      return desired;
    }
    if ((cur.width - desired.width).abs() < 0.5 &&
        (cur.height - desired.height).abs() < 0.5) {
      return cur;
    }
    _videoBoxResizeTimer?.cancel();
    _videoBoxResizeTimer = Timer(_kVideoBoxSettle, () {
      if (_disposed || !mounted) return;
      setState(() => _committedVideoBox = desired);
      // Preferred RGBA is applied once before Soft Texture open; mid-play
      // SetVideoWidth does not renegotiate libVLC format (and caused spam).
    });
    return cur;
  }

  /// Soft Texture preferred RGBA must keep **storage/stream AR**.
  ///
  /// Changing AR (window or classic 1.51) makes libVLC bake letterbox/pillarbox
  /// into the buffer — Flutter then cannot height-fill without gutters.
  /// Classic TV crop is Flutter-side ([applyPictureBoundsClip] / cover).
  vlc.VideoDimensions _softPreferredFromPhysical(
    int physW,
    int physH, {
    required double storageAr,
  }) {
    final paneW = physW.clamp(2, 3840).toDouble();
    final paneH = physH.clamp(2, 2160).toDouble();
    final ar = (storageAr.isFinite && storageAr > 0.05) ? storageAr : (16 / 9);
    final fitted = containRectForAspect(Size(paneW, paneH), ar);
    var w = math.max(2, fitted.width.round());
    var h = math.max(2, fitted.height.round());
    final longEdge = math.max(w, h);
    // Bound Soft Texture RGBA upload (1080p full-window still lags on Wayland).
    const maxLong = 1280;
    if (longEdge > maxLong) {
      final s = maxLong / longEdge;
      w = math.max(2, (w * s).round());
      h = math.max(2, (h * s).round());
    }
    w &= ~1;
    h &= ~1;
    return vlc.VideoDimensions(w, h);
  }

  /// Stream/storage AR for Soft preferred (never classic picture AR).
  double _softPreferredStorageAspect() {
    if (_mediaCodedW > 0 && _mediaCodedH > 0) {
      return _mediaCodedW / _mediaCodedH;
    }
    // Until libvlc reports size: 16:9 canvas. True 4:3 is pillarboxed inside;
    // Flutter crop + height-first layout removes side bars without letterbox.
    return 16 / 9;
  }

  vlc.VideoDimensions _softPreferredFromView() {
    final views = WidgetsBinding.instance.platformDispatcher.views;
    final ar = _softPreferredStorageAspect();
    if (views.isEmpty) {
      final h = 720;
      final w = (h * ar).round().clamp(2, 1280);
      return vlc.VideoDimensions(w & ~1, h);
    }
    final phys = views.first.physicalSize;
    // Video pane is usually under the full window; leave headroom for chrome.
    final w = math.max(2, (phys.width * 0.92).round());
    final h = math.max(2, (phys.height * 0.85).round());
    return _softPreferredFromPhysical(w, h, storageAr: ar);
  }

  Future<void> _applySoftPreferredTextureSize({
    Size? logical,
    bool force = false,
  }) async {
    if (_disposed || _leftOrLeaving || _useX11Embed || _x11EmbedActive) {
      return;
    }
    final views = WidgetsBinding.instance.platformDispatcher.views;
    final dpr = views.isEmpty ? 1.0 : views.first.devicePixelRatio;
    final scale = dpr <= 0 ? 1.0 : dpr;
    Size? box = logical ?? _committedVideoBox;
    if (box == null) {
      final ro = _videoBoxKey.currentContext?.findRenderObject();
      if (ro is RenderBox && ro.hasSize) {
        box = ro.size;
      }
    }
    final storageAr = _softPreferredStorageAspect();
    final vlc.VideoDimensions pref;
    if (box != null && box.width >= 2 && box.height >= 2) {
      pref = _softPreferredFromPhysical(
        (box.width * scale).round(),
        (box.height * scale).round(),
        storageAr: storageAr,
      );
    } else {
      pref = _softPreferredFromView();
    }
    if (!force &&
        _softPreferredW != null &&
        _softPreferredH != null &&
        (pref.width - _softPreferredW!).abs() <= 32 &&
        (pref.height - _softPreferredH!).abs() <= 32) {
      return;
    }
    _softPreferredW = pref.width;
    _softPreferredH = pref.height;
    try {
      await _dartVlcChannel.invokeMethod<void>(
        'PlayerSetPreferredVideoSize',
        {
          'playerId': _id,
          'width': pref.width,
          'height': pref.height,
        },
      );
    } catch (_) {
      /* plugin may not be rebuilt yet — Player() ctor dims still apply */
    }
    if (kDebugMode) {
      debugPrint(
        '[Home Cinema] Soft Texture preferred RGBA=${pref.width}×${pref.height}',
      );
    }
  }

  /// Parent owns [tickNotifier] lifetime. Never write it from a post-frame
  /// callback after [dispose] — that raced [LibraryPlayerScreen] disposing the
  /// notifier and crashed the route pop.

  bool get _sinkAllowedNow => widget.sinkAllowed?.value ?? true;

  void _onSinkAllowedChanged() {
    if (_disposed ||
        _leftOrLeaving ||
        _releasingSink ||
        !_x11EmbedActive ||
        _x11Owner == 0) {
      return;
    }
    if (_sinkAllowedNow) {
      unawaited(VlcX11Sink.setVisible(_x11Owner, true));
      _syncChromeInsets(force: true);
    } else {
      unawaited(VlcX11Sink.setVisible(_x11Owner, false));
    }
  }

  /// Stop decode + release shared X11 sink. Safe to call at pop (before dispose).
  void releaseForLeave() {
    _leftOrLeaving = true;
    unawaited(_ensureRelease());
  }

  Future<void> _ensureRelease() {
    _leftOrLeaving = true;
    final existing = _releaseFuture;
    if (existing != null) return existing;
    final fut = _releaseSink();
    _releaseFuture = fut;
    return fut;
  }

  Future<void> _attachX11Embed() async {
    if (_disposed || _leftOrLeaving || !_useX11Embed || _releasingSink) {
      return;
    }
    // dart_vlc always registers a pixel-buffer texture; drop it so VAAPI can attach.
    try {
      await _dartVlcChannel.invokeMethod<void>(
        'PlayerUnregisterTexture',
        {'playerId': _id},
      );
    } catch (_) {
      /* may already be unregistered */
    }
    if (_disposed || _leftOrLeaving || _releasingSink) return;
    final owner = await VlcX11Sink.acquire();
    if (_disposed || _leftOrLeaving || _releasingSink || owner == 0) {
      debugPrint('[Home Cinema] VLC X11 sink acquire failed');
      if (owner != 0 && (_disposed || _leftOrLeaving)) {
        await VlcX11Sink.release(owner);
      }
      return;
    }
    _x11Owner = owner;
    final xid = await VlcX11Sink.xid();
    if (_disposed || _leftOrLeaving || _releasingSink || xid == null || xid == 0) {
      debugPrint(
        '[Home Cinema] VLC X11 sink unavailable (need GDK_BACKEND=x11 + '
        'native child XID); falling back to software texture path',
      );
      await VlcX11Sink.release(owner);
      _x11Owner = 0;
      return;
    }
    try {
      _player.setHWND(xid);
      _x11EmbedActive = true;
      if (_sinkAllowedNow) {
        await VlcX11Sink.setVisible(owner, true);
      }
      if (mounted && !_leftOrLeaving) setState(() {});
      _syncChromeInsets(force: true);
      _syncX11SinkRect();
      await _forceX11ScaleToWindow();
      unawaited(_pollMediaVideoSize());
      debugPrint('[Home Cinema] libVLC X11 embed xid=$xid (VAAPI path)');
    } catch (e) {
      debugPrint('[Home Cinema] libVLC X11 embed failed: $e');
      await _ensureRelease();
    }
  }

  void _syncX11SinkRect() {
    if (!_x11EmbedActive ||
        _disposed ||
        _leftOrLeaving ||
        _x11Owner == 0 ||
        _releasingSink) {
      return;
    }
    final ctx = _videoBoxKey.currentContext;
    if (ctx == null) return;
    final box = ctx.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    RenderObject? ancestor = box;
    while (ancestor != null && ancestor is! RenderView) {
      ancestor = ancestor.parent;
    }
    final Offset topLeft;
    if (ancestor is RenderView) {
      topLeft = box.localToGlobal(Offset.zero, ancestor: ancestor);
    } else {
      topLeft = box.localToGlobal(Offset.zero);
    }
    // Physical chrome gutters only — VAAPI ignores XShape, so never cover the
    // top/bottom FlView chrome bands with a full-pane sink.
    final pane = box.size;
    final codedW = _codedW;
    final codedH = _codedH;
    final contentAr = _contentAspectForSink(codedW, codedH);
    final chrome = widget.x11ChromeInsets;
    final availH =
        (pane.height - chrome.top - chrome.bottom).clamp(1.0, pane.height);
    final availW =
        (pane.width - chrome.left - chrome.right).clamp(1.0, pane.width);
    // Theater + split: proportional contain in the chrome band. Ultrawide
    // panes pillarbox 16:9 instead of stretching the sink to full width.
    final avail = Size(availW, availH);
    final pic = containRectForAspect(avail, contentAr);
    final w = pic.width.round().clamp(1, 100000);
    final h = pic.height.round().clamp(1, 100000);
    final x = topLeft.dx.round() +
        chrome.left.round() +
        ((availW - w) / 2).round();
    final y = topLeft.dy.round() +
        chrome.top.round() +
        ((availH - h) / 2).round();
    // Ignore 1–2px jitter from layout/DPI rounding (prevents move_resize blink).
    if (_lastX11RectX != null &&
        _lastX11RectY != null &&
        _lastX11RectW != null &&
        _lastX11RectH != null &&
        (x - _lastX11RectX!).abs() <= 2 &&
        (y - _lastX11RectY!).abs() <= 2 &&
        (w - _lastX11RectW!).abs() <= 2 &&
        (h - _lastX11RectH!).abs() <= 2) {
      return;
    }
    _lastX11RectX = x;
    _lastX11RectY = y;
    _lastX11RectW = w;
    _lastX11RectH = h;
    if (kDebugMode) {
      debugPrint(
        '[Home Cinema] X11 sink=$w×$h@($x,$y) '
        'ar=${contentAr.toStringAsFixed(3)} '
        'chrome=t${chrome.top.round()} b${chrome.bottom.round()} '
        'contain (VAAPI)',
      );
    }
    final owner = _x11Owner;
    final gen = ++_x11WorkGen;
    unawaited(() async {
      await VlcX11Sink.setRect(owner: owner, x: x, y: y, w: w, h: h);
      if (_disposed ||
          _leftOrLeaving ||
          _releasingSink ||
          !_x11EmbedActive ||
          gen != _x11WorkGen) {
        return;
      }
      // Established contract: never XShape the VAAPI sink for chrome.
      _lastX11Insets = EdgeInsets.zero;
      await VlcX11Sink.setChromeInsets(owner, EdgeInsets.zero);
      if (_disposed ||
          _leftOrLeaving ||
          _releasingSink ||
          !_x11EmbedActive ||
          gen != _x11WorkGen) {
        return;
      }
      await _applyX11CropAndAspect(force: true);
    }());
  }

  Future<void> _forceX11ScaleToWindow() async {
    if (!_x11EmbedActive || _disposed || _leftOrLeaving || _releasingSink) {
      return;
    }
    try {
      await _dartVlcChannel.invokeMethod<void>(
        'PlayerSetScale',
        {'playerId': _id, 'scale': 0.0},
      );
    } catch (_) {
      /* plugin may not be rebuilt yet */
    }
  }

  void _syncChromeInsets({bool force = false}) {
    // Physical setRect gutters only — keep XShape cleared (VAAPI ignores holes).
    if (_disposed || _leftOrLeaving || _x11Owner == 0 || _releasingSink) {
      return;
    }
    if (!force && _lastX11Insets == EdgeInsets.zero) {
      _syncX11SinkRect();
      return;
    }
    _lastX11Insets = EdgeInsets.zero;
    unawaited(VlcX11Sink.setChromeInsets(_x11Owner, EdgeInsets.zero));
    _syncX11SinkRect();
  }

  Future<void> _pollMediaVideoSize() async {
    if (_disposed || _leftOrLeaving || _releasingSink) return;
    if (!_playerReady) return;
    try {
      final raw = await _dartVlcChannel.invokeMethod<dynamic>(
        'PlayerGetVideoSize',
        {'playerId': _id},
      );
      if (_disposed || raw is! Map) return;
      final w = (raw['width'] as num?)?.toInt() ?? 0;
      final h = (raw['height'] as num?)?.toInt() ?? 0;
      if (w <= 0 || h <= 0) return;
      if (w == _mediaCodedW && h == _mediaCodedH) return;
      _mediaCodedW = w;
      _mediaCodedH = h;
      if (_x11EmbedActive) {
        await _applyX11CropAndAspect();
      }
      if (!_disposed && mounted) setState(() {});
      _emit();
    } catch (_) {
      /* method may be missing until plugin rebuild */
    }
  }

  /// True when this title should use classic-TV side crop / 4:3 sink sizing.
  bool get _preferClassicTvPicture {
    if (widget.sdAspectMode == HomeCinemaSdAspectMode.tv43) return true;
    if (widget.sdAspectMode == HomeCinemaSdAspectMode.widescreen169) {
      return false;
    }
    return widget.sdAutoHint == HomeCinemaSdAutoHint.tv43Likely;
  }

  /// Picture AR for Soft Texture preferred size + Soft Stack layout.
  ///
  /// Prefer active-picture AR from coded/crop when known. When Soft Texture
  /// preferred has already forced a widescreen buffer, fall back to the SD
  /// classic/widescreen hint so layout still height-fills (pillar only).
  /// Before [_playerReady], uses SD/classic hints only (no `_player` access).
  double _softLayoutContentAspect() {
    if (!_playerReady) {
      return _contentAspectForSink(0, 0);
    }
    final cw = _codedW;
    final ch = _codedH;
    if (cw > 0 && ch > 0) {
      final disp = vlcDisplaySizeForCodedFrame(
        cw,
        ch,
        widget.sdAspectMode,
        widget.sdAutoHint,
      );
      final dispAr = disp.width / disp.height;
      final allowClassicSideCrop =
          widget.sdAspectMode == HomeCinemaSdAspectMode.tv43;
      final crop = pictureCropForPlayback(
        coded: Size(cw.toDouble(), ch.toDouble()),
        sessionBounds: widget.sessionPictureBounds,
        serverCrop: widget.pictureCropInsets,
        serverConfidence: widget.pictureBoundsConfidence,
        allowClassicSideCrop: allowClassicSideCrop,
        aspectMode: widget.sdAspectMode,
        autoHint: widget.sdAutoHint,
        sessionProbeSettled: widget.sessionProbeSettled,
      );
      if (crop != null && crop.isSignificantOn(Size(cw.toDouble(), ch.toDouble()))) {
        final active = activePictureSize(Size(cw.toDouble(), ch.toDouble()), crop);
        final ar = active.width / active.height;
        if (ar.isFinite && ar > 0.05) return ar;
      }
      // Soft Texture preferred may report window AR; trust classic hint instead.
      if (_preferClassicTvPicture && !isSquarishVideoAspect(dispAr)) {
        return _contentAspectForSink(0, 0);
      }
      if (dispAr.isFinite && dispAr > 0.05) return dispAr;
    }
    return _contentAspectForSink(0, 0);
  }

  /// Layout frame for Soft Stack Soft Texture (picture AR, not buffer AR).
  Size _softLayoutFrameSize(Size coded, Size disp) {
    final allowClassicSideCrop =
        widget.sdAspectMode == HomeCinemaSdAspectMode.tv43;
    final crop = pictureCropForPlayback(
      coded: coded,
      sessionBounds: widget.sessionPictureBounds,
      serverCrop: widget.pictureCropInsets,
      serverConfidence: widget.pictureBoundsConfidence,
      allowClassicSideCrop: allowClassicSideCrop,
      aspectMode: widget.sdAspectMode,
      autoHint: widget.sdAutoHint,
      sessionProbeSettled: widget.sessionProbeSettled,
    );
    if (crop != null) {
      return layoutFrameSizeForCrop(
        disp,
        cropSideBars: true,
        coded: coded,
        serverCrop: crop,
      );
    }
    final ar = _softLayoutContentAspect();
    if (disp.height > 0 &&
        _preferClassicTvPicture &&
        !isSquarishVideoAspect(disp.width / disp.height)) {
      // Buffer is widescreen Soft Texture preferred; layout as classic picture.
      return Size(disp.height * ar, disp.height);
    }
    if (disp.width > 0 && disp.height > 0) return disp;
    return Size(720 * ar, 720);
  }

  /// DAR used to size the VAAPI sink. Widescreen → coded/display AR. Classic
  /// TV → Soft Texture open-matte (~1.51 after [classicTvCenterCropInsets]),
  /// never a forced 4:3 that over-crops the picture to fill the drawable.
  double _contentAspectForSink(int codedW, int codedH) {
    if (codedW <= 0 || codedH <= 0) {
      return _preferClassicTvPicture ? 1.51 : 16 / 9;
    }
    final disp = vlcDisplaySizeForCodedFrame(
      codedW,
      codedH,
      widget.sdAspectMode,
      widget.sdAutoHint,
    );
    final dispAr = disp.width / disp.height;
    if (!_preferClassicTvPicture) return dispAr;
    if (isSquarishVideoAspect(dispAr)) return dispAr;
    final crop = classicTvCenterCropInsets(
      Size(codedW.toDouble(), codedH.toDouble()),
    );
    final aw =
        (codedW - crop.left - crop.right).clamp(1, codedW).toDouble();
    final ah =
        (codedH - crop.top - crop.bottom).clamp(1, codedH).toDouble();
    final picAr = aw / ah;
    return isSquarishVideoAspect(picAr) ? picAr : 1.51;
  }

  Future<void> _applyX11CropAndAspect({bool force = false}) async {
    if (!_x11EmbedActive || _disposed || _leftOrLeaving || _releasingSink) {
      return;
    }
    final codedW = _codedW;
    final codedH = _codedH;
    if (codedW <= 0 || codedH <= 0) return;
    final coded = Size(codedW.toDouble(), codedH.toDouble());
    final disp = vlcDisplaySizeForCodedFrame(
      codedW,
      codedH,
      widget.sdAspectMode,
      widget.sdAutoHint,
    );
    final pictureAr = _contentAspectForSink(codedW, codedH);
    final theaterWide =
        widget.fillWindow && !isSquarishVideoAspect(pictureAr);
    // Theater true-widescreen: ignore oscillating session probes. Classic 4:3
    // keeps side-crop so the picture fills the contained sink.
    final allowClassicSideCrop = _preferClassicTvPicture;
    final crop = theaterWide
        ? null
        : pictureCropForPlayback(
            coded: coded,
            sessionBounds: widget.sessionPictureBounds,
            serverCrop: widget.pictureCropInsets,
            serverConfidence: widget.pictureBoundsConfidence,
            allowClassicSideCrop: allowClassicSideCrop,
            aspectMode: widget.sdAspectMode,
            autoHint: widget.sdAutoHint,
            sessionProbeSettled: widget.sessionProbeSettled,
          );
    var left = (crop?.left ?? 0).round().clamp(0, codedW);
    var right = (crop?.right ?? 0).round().clamp(0, codedW);
    var top = (crop?.top ?? 0).round().clamp(0, codedH);
    var bottom = (crop?.bottom ?? 0).round().clamp(0, codedH);
    var activeW = (codedW - left - right).clamp(1, codedW);
    var activeH = (codedH - top - bottom).clamp(1, codedH);
    // Widescreen theater only: cover-crop to the gutter-band sink. Classic TV
    // keeps Soft Texture open-matte crop (~1.51) — forcing 4:3 cut off sides.
    final sinkW = _lastX11RectW;
    final sinkH = _lastX11RectH;
    final matchSink = theaterWide &&
        sinkW != null &&
        sinkH != null &&
        sinkW > 1 &&
        sinkH > 1;
    if (matchSink) {
      final sinkAr = sinkW / sinkH;
      final activeAr = activeW / activeH;
      if (activeAr < sinkAr - 0.002) {
        final targetH = (activeW / sinkAr).floor().clamp(1, activeH);
        final extra = activeH - targetH;
        final addTop = extra ~/ 2;
        final addBot = extra - addTop;
        top = (top + addTop).clamp(0, codedH);
        bottom = (bottom + addBot).clamp(0, codedH);
        activeH = (codedH - top - bottom).clamp(1, codedH);
      } else if (activeAr > sinkAr + 0.002) {
        final targetW = (activeH * sinkAr).floor().clamp(1, activeW);
        final extra = activeW - targetW;
        final addL = extra ~/ 2;
        final addR = extra - addL;
        left = (left + addL).clamp(0, codedW);
        right = (right + addR).clamp(0, codedW);
        activeW = (codedW - left - right).clamp(1, codedW);
      }
    }
    // Natural DAR only — never aspect=sink (stretch). After sink-matched crop
    // the active frame fills the drawable.
    final String aspect;
    if (matchSink) {
      aspect = '';
    } else if ((disp.width - codedW).abs() > 1 ||
        (disp.height - codedH).abs() > 1) {
      aspect = '${disp.width.round()}:${disp.height.round()}';
    } else {
      aspect = '';
    }
    final key = '$left,$right,$top,$bottom|$aspect|$activeW,$activeH';
    if (!force && key == _lastX11CropKey) return;
    _lastX11CropKey = key;
    try {
      await _dartVlcChannel.invokeMethod<void>(
        'PlayerSetCropBorder',
        {
          'playerId': _id,
          'left': left,
          'right': right,
          'top': top,
          'bottom': bottom,
          'codedWidth': codedW,
          'codedHeight': codedH,
        },
      );
      await _dartVlcChannel.invokeMethod<void>(
        'PlayerSetAspectRatio',
        {'playerId': _id, 'aspect': aspect},
      );
      await _forceX11ScaleToWindow();
      if (kDebugMode) {
        debugPrint(
          '[Home Cinema] X11 contain LRTB=$left,$right,$top,$bottom '
          'coded=${codedW}x$codedH active=${activeW}x$activeH '
          'aspect="$aspect" scale=0',
        );
      }
    } catch (e) {
      debugPrint('[Home Cinema] X11 crop/aspect failed: $e');
      _lastX11CropKey = null;
    }
  }

  Future<void> _releaseSink() async {
    _leftOrLeaving = true;
    if (_releasingSink) {
      // Another release in flight — wait for the shared future if present.
      final existing = _releaseFuture;
      if (existing != null) await existing;
      return;
    }
    _releasingSink = true;
    _x11WorkGen++;
    try {
      _player.pause();
    } catch (_) {}
    try {
      _player.stop();
    } catch (_) {}
    final owner = _x11Owner;
    _x11EmbedActive = false;
    _x11Owner = 0;
    _lastX11RectX = _lastX11RectY = _lastX11RectW = _lastX11RectH = null;
    _lastX11Insets = null;
    try {
      _player.setHWND(0);
    } catch (_) {}
    if (owner != 0) {
      try {
        await VlcX11Sink.release(owner);
      } catch (_) {}
    }
    // Keep _releasingSink true for this State's lifetime once leave started —
    // clearing it allowed attach/_open to re-enter during the pop fade.
  }

  @override
  void initState() {
    super.initState();
    widget.sinkAllowed?.addListener(_onSinkAllowedChanged);
    final netMs = homecinemaVlcNetworkCachingMs();
    final urlLower = widget.url.toLowerCase();
    final isHttpUrl =
        urlLower.startsWith('http://') || urlLower.startsWith('https://');
    final isRemoteDirect = urlLower.startsWith('ssh://') ||
        urlLower.startsWith('sftp://') ||
        urlLower.startsWith('smb://');
    // SFTP/SMB underruns show up as hitch spikes on the CPU texture path —
    // keep file cache at the full network budget (not net/3).
    final fileCacheMs = (isHttpUrl || isRemoteDirect)
        ? netMs
        : (netMs / 3).round().clamp(1000, 60000);
    // Do NOT pass --codec=avcodec (music-only — forces soft H.264).
    // Do NOT pass --drop-late-frames / --skip-frames on the texture path —
    // that looks like judder/"bad quality". Soft Texture present is owned
    // double-buffer RGBA (see patch-flutter-linux-plugins.sh) — still CPU
    // upload, but without racing libVLC's live frame pointer.
    final vlcArgs = <String>[
      '--quiet',
      '--verbose=0',
      '--no-metadata-network-access',
      '--no-volume-save',
      // Fit decoded frames to the drawable / preferred Soft Texture size.
      '--autoscale',
      '--network-caching=$netMs',
      '--file-caching=$fileCacheMs',
    ];
    if (homecinemaVlcDisableAudio()) {
      vlcArgs.add('--no-audio');
    }
    if (!kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.linux ||
            defaultTargetPlatform == TargetPlatform.windows)) {
      // Keep as its own argv element (never adjacent-string-concat onto caching).
      vlcArgs.add('--no-spdif');
    }
    // Linux Soft Stack: prefer any HW decode (VAAPI/NVDEC/…) then soft.
    // X11 opt-in keeps explicit vaapi. Soft Texture still presents via RGBA.
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.linux) {
      vlcArgs.add(_useX11Embed ? '--avcodec-hw=vaapi' : '--avcodec-hw=any');
    }
    if (urlLower.startsWith('smb://')) {
      vlcArgs.addAll(homecinemaVlcCredentialArgv());
    }
    // Video: raw extras only — never normvol/compressor (music/mpv normalize path).
    final extra = homecinemaVlcExtraArgsRaw();
    if (extra.isNotEmpty) {
      vlcArgs.addAll(extra.split(RegExp(r'\s+')).where((s) => s.isNotEmpty));
    }
    // AFTER extras so env cannot re-enable SPU. Native SubtitleX11Overlay owns
    // cues — VLC's opaque right-aligned black bars must never paint into VAAPI.
    if (_useX11Embed) {
      vlcArgs.removeWhere(
        (a) =>
            a == '--spu' ||
            a == '--osd' ||
            a.startsWith('--sub-autodetect') ||
            a.startsWith('--sub-file'),
      );
      vlcArgs.addAll([
        '--no-spu',
        '--no-osd',
        '--no-sub-autodetect-file',
      ]);
    }
    debugPrint(
      '[Home Cinema] libVLC argv: ${vlcArgs.map((a) => '[$a]').join(' ')}',
    );
    // Soft Texture: prefer display-sized RGBA from the first format callback
    // (hard cap 1280 long edge — full-window preferred was still ~1080p upload).
    final softPref =
        (!_useX11Embed) ? _softPreferredFromView() : null;
    if (softPref != null) {
      _softPreferredW = softPref.width;
      _softPreferredH = softPref.height;
    }
    _player = vlc.Player(
      id: _id,
      videoDimensions: softPref,
      commandlineArguments: List<String>.from(vlcArgs),
    );
    _playerReady = true;
    widget.onPlayerReady(
      _player,
      releaseOwnership: () {
        _ownsNative = false;
      },
    );
    _applyLibvlcVolume();
    _positionSub = _player.positionStream.listen((_) => _emit());
    var x11FitOnPlayDone = false;
    _playbackSub = _player.playbackStream.listen((s) {
      _playback = s;
      if (s.isPlaying && !_volumeAppliedPlaying) {
        _volumeAppliedPlaying = true;
        _applyLibvlcVolume();
      }
      // VAAPI often ignores pre-play set_scale(0); re-fit once frames flow.
      if (s.isPlaying && _x11EmbedActive && !x11FitOnPlayDone) {
        x11FitOnPlayDone = true;
        unawaited(_applyX11CropAndAspect(force: true));
      }
      if (!s.isPlaying) {
        x11FitOnPlayDone = false;
      }
      _emit();
    });
    _bufferingSub = _player.bufferingProgressStream.listen((d) {
      _buffering = d;
      _emit();
    });
    _errorSub = _player.errorStream.listen((msg) {
      if (msg.trim().isEmpty) return;
      widget.onPlaybackError?.call(msg);
    });
    var lastDimW = 0;
    var lastDimH = 0;
    _videoDimSub = _player.videoDimensionsStream.listen((d) {
      if (!mounted) return;
      if (d.width == lastDimW && d.height == lastDimH) return;
      lastDimW = d.width;
      lastDimH = d.height;
      setState(() {});
      _emit();
    });
    /* dart_vlc positionStream can be sparse; poll so transport + resume stay in sync.
     * Soft Texture also polls libvlc media size — videoDimensions is the RGBA
     * buffer, not the storage frame used for classic-TV crop / height-fill. */
    _positionPoll = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (!mounted) return;
      unawaited(_pollMediaVideoSize());
      _emit();
    });
    // set_xwindow must land before playback starts for VAAPI to attach.
    // Soft Texture: wait one layout pass so preferred RGBA matches the pane.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (_disposed || _leftOrLeaving) return;
      if (_useX11Embed) {
        await _attachX11Embed();
        if (!_disposed && !_leftOrLeaving) {
          await _open(widget.url);
        }
        return;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (_disposed || _leftOrLeaving) return;
        await _applySoftPreferredTextureSize(force: true);
        if (!_disposed && !_leftOrLeaving) {
          await _open(widget.url);
        }
        // Media size often lands shortly after open — poll a few times.
        for (var i = 0; i < 8 && !_disposed && !_leftOrLeaving; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 200));
          if (_disposed || _leftOrLeaving) return;
          await _pollMediaVideoSize();
          if (_mediaCodedW > 0 && _mediaCodedH > 0) break;
        }
      });
    });
  }

  void _applyLibvlcVolume() {
    if (_disposed) return;
    try {
      _player.setVolume((widget.volumePercent / 100.0).clamp(0.0, 1.0));
    } catch (_) {}
  }

  void _cancelAudioTrackApply() {
    _audioTrackApplySub?.cancel();
    _audioTrackApplySub = null;
    _audioTrackApplyTimer?.cancel();
    _audioTrackApplyTimer = null;
    _audioTrackApplyRetry?.cancel();
    _audioTrackApplyRetry = null;
  }

  void _trySetAudioTrack(int trackIndex) {
    if (_disposed) return;
    final id = vlcLibvlcAudioSetTrackIdFromOrdinal(trackIndex);
    if (id == null) return;
    try {
      _player.setAudioTrack(id);
    } catch (_) {
      /* best-effort — VLC may not have enumerated tracks yet */
    }
  }

  void _scheduleAudioTrackAfterOpen(int? trackIndex) {
    _cancelAudioTrackApply();
    if (trackIndex == null) return;
    // Do not wait for isPlaying: a failed Pulse passthrough can leave video
    // “playing” with a dead aout, or never flip isPlaying.
    _audioTrackApplySub = _player.playbackStream.listen((_) {
      _trySetAudioTrack(trackIndex);
      _audioTrackApplySub?.cancel();
      _audioTrackApplySub = null;
    });
    _audioTrackApplyTimer =
        Timer(const Duration(milliseconds: 200), () => _trySetAudioTrack(trackIndex));
    _audioTrackApplyRetry =
        Timer(const Duration(milliseconds: 1200), () => _trySetAudioTrack(trackIndex));
  }

  void _applyAudioTrackOnly(int? audioIndex) {
    if (audioIndex == null) return;
    try {
      _trySetAudioTrack(audioIndex);
    } catch (_) {
      _scheduleAudioTrackAfterOpen(audioIndex);
    }
  }

  Future<void> _open(String url) async {
    if (!mounted || url.isEmpty || _disposed || _leftOrLeaving) return;
    _cancelAudioTrackApply();
    _volumeAppliedPlaying = false;
    _buffering = 0;
    _emit();

    final cred = homecinemaLibrarySshUserPass();
    final target = buildVlcOpenTarget(
      url: url,
      subtitleStreamIndex: widget.subtitleStreamIndex,
      subtitleSideloadPath: widget.subtitleSideloadPath,
      sshUser: cred.user,
      sshPassword: cred.pass,
    );
    if (target.mrl.isEmpty) return;

    final resumeAt = _pendingReopenSec;
    _pendingReopenSec = null;
    try {
      _player.stop();
    } catch (_) {
      /* first open or already stopped */
    }
    if (!mounted || _disposed || _leftOrLeaving) return;
    try {
      _player.open(vlc.Media.network(target.mrl), autoStart: true);
    } catch (e) {
      widget.onPlaybackError?.call('VLC open failed: $e');
      return;
    }
    _applyLibvlcVolume();

    if (resumeAt != null && resumeAt >= 0.05) {
      Future<void>.delayed(const Duration(milliseconds: 400), () {
        if (!mounted || _disposed || _leftOrLeaving) return;
        try {
          _player.seek(Duration(milliseconds: (resumeAt * 1000).round()));
        } catch (_) {}
      });
    }
  }

  double? _pendingReopenSec;

  bool _subtitleChangeNeedsVlcReopen(String url) {
    return vlcMrlSupportsInputSuffixes(url);
  }

  void _reopenPreservingPosition() {
    final pos = _player.position.position;
    _pendingReopenSec = pos != null && pos.inMilliseconds >= 50
        ? pos.inMilliseconds / 1000.0
        : null;
    // Defer out of didUpdateWidget / build so tickNotifier cannot markNeedsBuild.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _disposed || _leftOrLeaving) return;
      unawaited(_open(widget.url));
    });
  }

  bool _shouldReopenForSubtitleSideload() {
    final path = widget.subtitleSideloadPath?.trim() ?? '';
    if (path.isEmpty) return false;
    // SFTP/SMB cannot take :input-slave= — overlay owns captions there.
    return vlcMrlSupportsInputSlave(widget.url);
  }

  @override
  void didUpdateWidget(covariant PlayerVlcPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sinkAllowed != widget.sinkAllowed) {
      oldWidget.sinkAllowed?.removeListener(_onSinkAllowedChanged);
      widget.sinkAllowed?.addListener(_onSinkAllowedChanged);
      _onSinkAllowedChanged();
    }
    if (_x11EmbedActive &&
        !_leftOrLeaving &&
        oldWidget.x11ChromeInsets != widget.x11ChromeInsets) {
      // Stable gutter constants / pane height changed — not chrome fade.
      _lastX11RectX = _lastX11RectY = _lastX11RectW = _lastX11RectH = null;
      _syncChromeInsets(force: true);
    }
    final audioChanged =
        oldWidget.audioStreamIndex != widget.audioStreamIndex;
    final subtitleChanged =
        oldWidget.subtitleStreamIndex != widget.subtitleStreamIndex ||
        oldWidget.subtitleSideloadPath != widget.subtitleSideloadPath;
    if (oldWidget.url != widget.url) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _disposed || _leftOrLeaving) return;
        unawaited(_open(widget.url));
      });
    } else if (audioChanged && !subtitleChanged) {
      if (vlcMrlSupportsInputSuffixes(widget.url)) {
        _applyAudioTrackOnly(_vlcAudioOrdinal());
      }
    } else if (subtitleChanged && !audioChanged) {
      if (_subtitleChangeNeedsVlcReopen(widget.url) ||
          _shouldReopenForSubtitleSideload()) {
        _reopenPreservingPosition();
      }
      /* SFTP/SMB: parent renders SRT overlay — no VLC reopen. */
    } else if (audioChanged && subtitleChanged) {
      if (_subtitleChangeNeedsVlcReopen(widget.url) ||
          _shouldReopenForSubtitleSideload()) {
        _reopenPreservingPosition();
      } else if (vlcMrlSupportsInputSuffixes(widget.url)) {
        _applyAudioTrackOnly(_vlcAudioOrdinal());
      }
    } else if (oldWidget.sdAspectMode != widget.sdAspectMode ||
        oldWidget.sdAutoHint != widget.sdAutoHint ||
        oldWidget.pictureCropInsets != widget.pictureCropInsets ||
        oldWidget.pictureBoundsConfidence != widget.pictureBoundsConfidence ||
        oldWidget.sessionPictureBounds != widget.sessionPictureBounds ||
        oldWidget.sessionProbeSettled != widget.sessionProbeSettled ||
        oldWidget.fillWindow != widget.fillWindow) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _disposed) return;
        setState(() {});
      });
    }
    if ((oldWidget.volumePercent - widget.volumePercent).abs() >= 0.5) {
      _applyLibvlcVolume();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _disposed) return;
        _emit();
      });
    }
    if (_x11EmbedActive &&
        (oldWidget.sdAspectMode != widget.sdAspectMode ||
            oldWidget.sdAutoHint != widget.sdAutoHint ||
            oldWidget.pictureCropInsets != widget.pictureCropInsets ||
            oldWidget.pictureBoundsConfidence !=
                widget.pictureBoundsConfidence ||
            oldWidget.sessionPictureBounds != widget.sessionPictureBounds ||
            oldWidget.sessionProbeSettled != widget.sessionProbeSettled ||
            oldWidget.fillWindow != widget.fillWindow)) {
      _lastX11CropKey = null;
      _lastX11RectX = _lastX11RectY = _lastX11RectW = _lastX11RectH = null;
      // setRect first so aspect=sinkW:sinkH has real drawable size.
      _syncX11SinkRect();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _leftOrLeaving = true;
    widget.sinkAllowed?.removeListener(_onSinkAllowedChanged);
    _videoBoxResizeTimer?.cancel();
    _videoBoxResizeTimer = null;
    _positionPoll?.cancel();
    _positionPoll = null;
    _positionSub?.cancel();
    _playbackSub?.cancel();
    _bufferingSub?.cancel();
    _errorSub?.cancel();
    _videoDimSub?.cancel();
    _cancelAudioTrackApply();
    // Detach HWND + release sink BEFORE disposing the native Player — racing
    // setHWND(0)/stop with ~Player SEGV'd the Linux embedder on back.
    final release = _ensureRelease();
    final ownsNative = _ownsNative;
    _ownsNative = false;
    if (ownsNative) {
      unawaited(release.whenComplete(() {
        try {
          _player.dispose();
        } catch (_) {
          /* already freed by parent tear-down */
        }
      }));
    } else {
      unawaited(release);
    }
    super.dispose();
  }

  @override
  void reassemble() {
    // Hot reload: stop decode + sink, but do NOT dispose the native Player.
    // Disposing here races Soft Texture paint (Null check / LateInit on the
    // next build) and double-frees with [LibraryPlayerScreen.reassemble].
    // Hot restart relies on [resetDartVlcNativePlayers] in main() instead.
    super.reassemble();
    if (_disposed) return;
    try {
      _positionPoll?.cancel();
      _positionPoll = null;
      _leftOrLeaving = true;
      if (_playerReady) {
        try {
          _player.stop();
        } catch (_) {}
      }
      unawaited(_ensureRelease());
    } catch (_) {
      /* best-effort */
    }
  }

  /// Raw GPU [Texture] for the software path (non-Linux / X11 sink unavailable).
  Widget _vlcRawTexture() {
    if (!_playerReady || _disposed || _leftOrLeaving) {
      return const ColoredBox(color: Colors.black);
    }
    return ValueListenableBuilder<int?>(
      valueListenable: _player.textureId,
      builder: (context, textureId, _) {
        if (!_playerReady || _disposed || _leftOrLeaving || textureId == null) {
          return const ColoredBox(color: Colors.black);
        }
        return Texture(
          textureId: textureId,
          // Soft Texture is already display-sized; medium filtering costs GPU.
          filterQuality: FilterQuality.low,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final coded = Size(_codedW.toDouble(), _codedH.toDouble());
    final disp = vlcDisplaySizeForCodedFrame(
      _codedW,
      _codedH,
      widget.sdAspectMode,
      widget.sdAutoHint,
    );
    if (disp.width <= 0 || disp.height <= 0) {
      // X11 embed: fill the pane so the native sink has a rect (dims may stay 0
      // once RGBA format callbacks are cleared for VAAPI).
      if (_useX11Embed) {
        return LayoutBuilder(
          builder: (context, c) {
            final h = c.maxHeight.isFinite ? c.maxHeight : 720.0;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (_x11EmbedActive && !_leftOrLeaving) _syncX11SinkRect();
            });
            return SizedBox(
              key: _videoBoxKey,
              width: c.maxWidth,
              height: h,
              child: const ColoredBox(color: Colors.black),
            );
          },
        );
      }
      // Never pass null width/height — dart_vlc Video defaults to infinity and
      // thrash-resizes the OpenGL texture (infinite-height layout + FPS collapse).
      return const ColoredBox(color: Colors.black);
    }
    // X11 VAAPI: VLC owns the picture above FlView; this box is layout-only.
    if (_useX11Embed) {
      return ColoredBox(
        color: Colors.black,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final w = constraints.maxWidth.isFinite
                ? constraints.maxWidth
                : 1280.0;
            final h = constraints.maxHeight.isFinite
                ? constraints.maxHeight
                : 720.0;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (_x11EmbedActive && !_leftOrLeaving) _syncX11SinkRect();
            });
            return SizedBox(
              key: _videoBoxKey,
              width: w,
              height: h,
              child: const ColoredBox(color: Colors.black),
            );
          },
        ),
      );
    }

    final surface = _vlcRawTexture();
    final buffer = _softBufferSize;
    final allowClassicSideCrop =
        widget.sdAspectMode == HomeCinemaSdAspectMode.tv43;
    final resolvedCrop = pictureCropForPlayback(
      coded: coded,
      sessionBounds: widget.sessionPictureBounds,
      serverCrop: widget.pictureCropInsets,
      serverConfidence: widget.pictureBoundsConfidence,
      allowClassicSideCrop: allowClassicSideCrop,
      aspectMode: widget.sdAspectMode,
      autoHint: widget.sdAutoHint,
      sessionProbeSettled: widget.sessionProbeSettled,
    );
    // Classic Soft Stack: layout as strict 4:3 and cover-crop Soft Texture
    // into that rect. Open-matte 1.51 (X11 sink) needs ~13% more width to
    // height-fill — at common window sizes that forced letterbox+pillarbox
    // together (logs: heightFirst=false padTB>0 with ar=1.510).
    final sideCropOnly = resolvedCrop != null &&
        resolvedCrop.isSignificantOn(coded) &&
        resolvedCrop.top < coded.height * 0.01 &&
        resolvedCrop.bottom < coded.height * 0.01;
    final classic = _preferClassicTvPicture || sideCropOnly;
    final pictureAr = classic
        ? (4 / 3)
        : () {
            final frame = _softLayoutFrameSize(coded, disp);
            if (frame.height <= 0) return 16 / 9;
            return frame.width / frame.height;
          }();
    final layoutFrame = Size(pictureAr * 1000.0, 1000.0);

    return ColoredBox(
      color: Colors.black,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final pane = Size(constraints.maxWidth, constraints.maxHeight);
          final frameAr = layoutFrame.width / layoutFrame.height;
          // Soft Texture Soft Stack: compute contain ourselves so classic TV
          // always height-flushes when the pane is wide enough (pillar only).
          final widthAtFullHeight = pane.height * frameAr;
          final heightFirst = widthAtFullHeight <= pane.width + 0.5;
          final double fitW;
          final double fitH;
          final double padL;
          final double padR;
          final double padT;
          final double padB;
          if (classic && heightFirst) {
            fitH = pane.height;
            fitW = widthAtFullHeight;
            padL = ((pane.width - fitW) / 2).clamp(0.0, pane.width);
            padR = padL;
            padT = 0;
            padB = 0;
          } else if (classic) {
            // Pane too narrow for height-first — width-fill, letterbox.
            fitW = pane.width;
            fitH = pane.width / frameAr;
            padL = 0;
            padR = 0;
            padT = ((pane.height - fitH) / 2).clamp(0.0, pane.height);
            padB = padT;
          } else {
            final layout = computeVideoFrameLayout(
              pane,
              layoutFrame,
              fillWindow: widget.fillWindow,
              cropSideBars: false,
            );
            final availW = pane.width - layout.insets.horizontal;
            final availH = pane.height - layout.insets.vertical;
            if (layout.fit == BoxFit.fitHeight) {
              fitH = availH;
              fitW = availH * frameAr;
            } else {
              fitW = availW;
              fitH = availW / frameAr;
            }
            padL = layout.insets.left;
            padR = layout.insets.right;
            padT = layout.insets.top;
            padB = layout.insets.bottom;
          }
          final dpr = MediaQuery.devicePixelRatioOf(context);
          final boxW = ((fitW * dpr).round() / dpr).clamp(1.0, 100000.0);
          final boxH = ((fitH * dpr).round() / dpr).clamp(1.0, 100000.0);
          _stableVideoBoxSize(boxW, boxH);

          // Cover Soft Texture into the picture rect when buffer AR differs
          // (classic side-crop / baked pillars). Never BoxFit.fill — that
          // stretched 16:9 into ultrawide theater panes.
          final bufW = buffer.width > 0 ? buffer.width : boxW;
          final bufH = buffer.height > 0 ? buffer.height : boxH;
          final bufferAr = bufW / bufH;
          final cover = classic ||
              (frameAr.isFinite &&
                  bufferAr.isFinite &&
                  (bufferAr - frameAr).abs() > 0.04);
          final picture = FittedBox(
            fit: cover ? BoxFit.cover : BoxFit.contain,
            clipBehavior: Clip.hardEdge,
            child: SizedBox(
              width: bufW,
              height: bufH,
              child: surface,
            ),
          );

          if (kDebugMode) {
            debugPrint(
              '[Home Cinema] Soft Stack layout pane=${pane.width.toStringAsFixed(0)}×${pane.height.toStringAsFixed(0)} '
              'picture=${boxW.toStringAsFixed(0)}×${boxH.toStringAsFixed(0)} '
              'ar=${frameAr.toStringAsFixed(3)} classic=$classic '
              'heightFirst=$heightFirst '
              'padTB=${padT.toStringAsFixed(0)}/${padB.toStringAsFixed(0)} '
              'cover=$cover',
            );
          }

          return ClipRect(
            clipBehavior: Clip.hardEdge,
            child: Padding(
              padding: EdgeInsets.fromLTRB(padL, padT, padR, padB),
              child: Center(
                child: SizedBox(
                  key: _videoBoxKey,
                  width: boxW,
                  height: boxH,
                  child: RepaintBoundary(child: picture),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
