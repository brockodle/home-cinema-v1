import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:dart_vlc/dart_vlc.dart' as vlc;
import 'package:media_kit/media_kit.dart' as mk;

import '../api/homecinema_client.dart';
import '../catalog/music_album_display.dart';
import '../catalog/music_errored_tracks_store.dart';
import '../config.dart';
import '../playback/music_queue.dart';
import '../playback/playback_dock.dart';
import '../library/direct_play_url.dart';
import '../library/ssh_direct_play_url.dart';
import '../playback/vlc_audio_track.dart';
import '../storage/direct_play_resolver.dart';
import '../widgets/music_track_table.dart';
import '../input/mpris_playback_service.dart';

class MusicPlaybackSnapshot {
  MusicPlaybackSnapshot({
    required this.title,
    required this.artist,
    required this.album,
    required this.artItem,
    required this.rootId,
    required this.relativePath,
    required this.position,
    required this.duration,
    required this.playing,
    this.contextLabel,
    this.contextSource = MusicQueueSource.album,
    this.queueIndex = 0,
    this.queueLength = 1,
    this.repeatMode = MusicRepeatMode.off,
    this.shuffleEnabled = false,
    this.hasNext = false,
    this.hasPrevious = false,
    this.contextYear,
    this.playbackError,
    this.volume = 100.0,
  });

  final String title;
  final String? artist;
  final String? album;
  final String? contextYear;
  final Map<String, dynamic> artItem;
  final int rootId;
  final String relativePath;
  final Duration position;
  final Duration duration;
  final bool playing;
  final String? contextLabel;
  final MusicQueueSource contextSource;
  final int queueIndex;
  final int queueLength;
  final MusicRepeatMode repeatMode;
  final bool shuffleEnabled;
  final bool hasNext;
  final bool hasPrevious;
  final String? playbackError;
  final double volume;

  double get progressFraction {
    final d = duration.inMilliseconds;
    if (d <= 0) return 0;
    return (position.inMilliseconds / d).clamp(0.0, 1.0);
  }

  String get timelineLabel {
    String fmt(Duration x) {
      if (x.isNegative) x = Duration.zero;
      final total = x.inSeconds;
      final m = total ~/ 60;
      final s = total % 60;
      return '$m:${s.toString().padLeft(2, '0')}';
    }

    return '${fmt(position)} / ${fmt(duration)}';
  }

  MusicPlaybackSnapshot copyWith({
    String? title,
    String? artist,
    String? album,
    Map<String, dynamic>? artItem,
    int? rootId,
    String? relativePath,
    Duration? position,
    Duration? duration,
    bool? playing,
    String? contextLabel,
    MusicQueueSource? contextSource,
    int? queueIndex,
    int? queueLength,
    MusicRepeatMode? repeatMode,
    bool? shuffleEnabled,
    bool? hasNext,
    bool? hasPrevious,
    String? contextYear,
    String? playbackError,
    bool clearPlaybackError = false,
    double? volume,
  }) {
    return MusicPlaybackSnapshot(
      title: title ?? this.title,
      artist: artist ?? this.artist,
      album: album ?? this.album,
      artItem: artItem ?? this.artItem,
      rootId: rootId ?? this.rootId,
      relativePath: relativePath ?? this.relativePath,
      position: position ?? this.position,
      duration: duration ?? this.duration,
      playing: playing ?? this.playing,
      contextLabel: contextLabel ?? this.contextLabel,
      contextSource: contextSource ?? this.contextSource,
      queueIndex: queueIndex ?? this.queueIndex,
      queueLength: queueLength ?? this.queueLength,
      repeatMode: repeatMode ?? this.repeatMode,
      shuffleEnabled: shuffleEnabled ?? this.shuffleEnabled,
      hasNext: hasNext ?? this.hasNext,
      hasPrevious: hasPrevious ?? this.hasPrevious,
      contextYear: contextYear ?? this.contextYear,
      playbackError: clearPlaybackError
          ? null
          : (playbackError ?? this.playbackError),
      volume: volume ?? this.volume,
    );
  }
}

class MusicPlaybackController {
  /// Clock-seeded so hot restart does not collide with surviving native players.
  static int _nextVlcId =
      (DateTime.now().microsecondsSinceEpoch & 0x3fffffff) ^ 0x100000;

  MusicPlaybackController() {
    _startPeriodicTick();
  }

  mk.Player? _mkPlayer;
  vlc.Player? _vlcPlayer;
  vlc.PlaybackState _vlcPlayback = vlc.PlaybackState();
  Timer? _vlcPoll;

  final ValueNotifier<MusicPlaybackSnapshot?> snapshot =
      ValueNotifier<MusicPlaybackSnapshot?>(null);

  StreamSubscription<dynamic>? _posSub;
  StreamSubscription<dynamic>? _durSub;
  StreamSubscription<dynamic>? _playingSub;
  StreamSubscription<bool>? _completedSub;
  Timer? _tick;
  StreamSubscription<vlc.PositionState>? _vlcPosSub;
  StreamSubscription<vlc.PlaybackState>? _vlcPlaybackSub;
  StreamSubscription<double>? _vlcBufferSub;
  StreamSubscription<String>? _vlcErrorSub;

  HomeCinemaClient? _client;
  MusicPlaybackQueue? _queue;
  MusicRepeatMode _repeatMode = MusicRepeatMode.off;
  bool _shuffleEnabled = false;
  bool _resumeAfterVideo = false;
  bool _handlingTrackEnd = false;
  /// Prevents duplicate end handling while VLC [PlaybackState.isCompleted] stays set.
  int? _handledEndQueueIndex;
  double _volume = 100.0;
  _MusicMprisBridge? _mprisBridge;

  final ValueNotifier<MusicPlaybackQueue?> queue =
      ValueNotifier<MusicPlaybackQueue?>(null);

  bool get isActive => snapshot.value != null;

  void _startPeriodicTick() {
    _tick?.cancel();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      _checkPlaybackNearEnd();
      _publish();
    });
  }

  void _ensureMkPlayer() {
    if (_mkPlayer != null || _useVlcEngine) return;
    mk.MediaKit.ensureInitialized();
    _mkPlayer = mk.Player(
      configuration: mk.PlayerConfiguration(
        title: 'Home Cinema (music)',
        bufferSize: homecinemaMpvMediaKitBufferBytes(),
      ),
    );
    _posSub = _mkPlayer!.stream.position.listen((_) {
      _checkPlaybackNearEnd();
      _publish();
    });
    _durSub = _mkPlayer!.stream.duration.listen((_) => _publish());
    _playingSub = _mkPlayer!.stream.playing.listen((_) => _publish());
    _completedSub = _mkPlayer!.stream.completed.listen((done) {
      if (done) unawaited(_onTrackFinished());
    });
  }

  Map<String, dynamic> _artItemFromTrack(Map<String, dynamic> t) {
    return <String, dynamic>{
      if (t['posterLocalKey'] != null) 'posterLocalKey': t['posterLocalKey'],
      if (t['posterUrl'] != null) 'posterUrl': t['posterUrl'],
    };
  }

  MusicPlaybackSnapshot _snapshotFromEntry(
    MusicQueueEntry entry, {
    Duration position = Duration.zero,
    Duration duration = Duration.zero,
    bool playing = false,
    String? playbackError,
    bool clearPlaybackError = false,
  }) {
    final track = entry.track;
    final title = catalogTrackTitle(track);
    final artist = '${track['artist'] ?? _queue?.artistName ?? ''}'.trim();
    final album = '${track['album'] ?? _queue?.albumName ?? ''}'.trim();
    final q = _queue;
    final idx = q?.currentIndex ?? 0;
    final len = q?.length ?? 1;
    final contextYear = q?.albumYear ?? musicTrackDisplayYear(track);
    return MusicPlaybackSnapshot(
      title: title,
      artist: artist.isNotEmpty ? artist : null,
      album: album.isNotEmpty ? album : null,
      contextYear: contextYear,
      artItem: q?.artItem.isNotEmpty == true
          ? q!.artItem
          : _artItemFromTrack(track),
      rootId: entry.rootId,
      relativePath: entry.normalizedPath,
      position: position,
      duration: duration,
      playing: playing,
      contextLabel: q?.contextLabel,
      contextSource: q?.source ?? MusicQueueSource.album,
      queueIndex: idx,
      queueLength: len,
      repeatMode: _repeatMode,
      shuffleEnabled: _shuffleEnabled,
      hasNext: queueHasNext(
        currentIndex: idx,
        length: len,
        repeat: _repeatMode,
      ),
      hasPrevious: queueHasPrevious(
        currentIndex: idx,
        length: len,
        repeat: _repeatMode,
      ),
      playbackError: clearPlaybackError ? null : playbackError,
      volume: _volume,
    );
  }

  Future<void> _markEntryErrored(
    MusicQueueEntry entry,
    String reason,
  ) async {
    final client = _client;
    if (client == null) return;
    final store = musicErroredTracksStoreFor(client.base);
    await store.markErrored(entry.rootId, entry.normalizedPath, reason: reason);
  }

  Duration? _lastPublishedPos;
  bool? _lastPublishedPlaying;

  void _publish({bool force = false}) {
    final cur = snapshot.value;
    if (cur == null) return;
    if (_vlcPlayer != null) {
      final pos = _vlcPlayer!.position.position ?? Duration.zero;
      final dur = _vlcPlayer!.position.duration ?? Duration.zero;
      final playing = _vlcPlayback.isPlaying;
      if (!force &&
          _lastPublishedPlaying == playing &&
          _lastPublishedPos != null &&
          (pos - _lastPublishedPos!).inMilliseconds.abs() < 250) {
        return;
      }
      _lastPublishedPos = pos;
      _lastPublishedPlaying = playing;
      snapshot.value = cur.copyWith(
        position: pos,
        duration: dur,
        playing: playing,
        repeatMode: _repeatMode,
        shuffleEnabled: _shuffleEnabled,
        hasNext: queueHasNext(
          currentIndex: cur.queueIndex,
          length: cur.queueLength,
          repeat: _repeatMode,
        ),
        hasPrevious: queueHasPrevious(
          currentIndex: cur.queueIndex,
          length: cur.queueLength,
          repeat: _repeatMode,
        ),
        volume: _volume,
      );
      _syncMpris();
      return;
    }
    final p = _mkPlayer;
    if (p == null) return;
    snapshot.value = cur.copyWith(
      position: p.state.position,
      duration: p.state.duration,
      playing: p.state.playing,
      repeatMode: _repeatMode,
      shuffleEnabled: _shuffleEnabled,
      hasNext: queueHasNext(
        currentIndex: cur.queueIndex,
        length: cur.queueLength,
        repeat: _repeatMode,
      ),
      hasPrevious: queueHasPrevious(
        currentIndex: cur.queueIndex,
        length: cur.queueLength,
        repeat: _repeatMode,
      ),
      volume: _volume,
    );
    _syncMpris();
  }

  void _syncMpris() {
    if (!Platform.isLinux) return;
    final playing = snapshot.value?.playing ?? false;
    if (playing) {
      _mprisBridge ??= _MusicMprisBridge(this);
      unawaited(mprisPlaybackService.attach(_mprisBridge!));
    }
  }

  Duration _catalogDurationForCurrentEntry() {
    final track = _queue?.current?.track;
    if (track == null) return Duration.zero;
    final raw = track['durationSec'];
    double? sec;
    if (raw is num) {
      sec = raw.toDouble();
    } else {
      sec = double.tryParse('$raw');
    }
    if (sec == null || !sec.isFinite || sec <= 0) return Duration.zero;
    return Duration(milliseconds: (sec * 1000).round());
  }

  Duration _effectiveVlcDuration() {
    final reported = _vlcPlayer?.position.duration ?? Duration.zero;
    if (reported > Duration.zero) return reported;
    return _catalogDurationForCurrentEntry();
  }

  void _checkPlaybackNearEnd() {
    if (_handlingTrackEnd) return;
    if (_vlcPlayer != null) {
      _checkVlcNearEnd();
      return;
    }
    _checkMkNearEnd();
  }

  void _checkVlcNearEnd() {
    if (_vlcPlayer == null || _handlingTrackEnd) return;
    if (_vlcPlayback.isCompleted) {
      unawaited(_onTrackFinished());
      return;
    }
    final pos = _vlcPlayer!.position.position ?? Duration.zero;
    final dur = _effectiveVlcDuration();
    final playing = _vlcPlayback.isPlaying;
    if (dur > const Duration(seconds: 2) &&
        pos >= dur - const Duration(milliseconds: 1200) &&
        !playing) {
      unawaited(_onTrackFinished());
    }
  }

  void _checkMkNearEnd() {
    final p = _mkPlayer;
    if (p == null || snapshot.value == null) return;
    if (p.state.completed) {
      unawaited(_onTrackFinished());
      return;
    }
    final pos = p.state.position;
    var dur = p.state.duration;
    if (dur <= Duration.zero) {
      dur = _catalogDurationForCurrentEntry();
    }
    if (dur > const Duration(seconds: 2) &&
        pos >= dur - const Duration(milliseconds: 500) &&
        !p.state.playing) {
      unawaited(_onTrackFinished());
    }
  }

  Future<void> _onTrackFinished() async {
    if (_handlingTrackEnd || _client == null || _queue == null) return;
    final idx = _queue!.currentIndex;
    if (_handledEndQueueIndex == idx) return;
    _handlingTrackEnd = true;
    _handledEndQueueIndex = idx;
    try {
      if (_repeatMode == MusicRepeatMode.one) {
        final entry = _queue!.current;
        if (entry != null) {
          await _playEntry(_client!, entry, optimistic: true);
        }
        return;
      }
      final next = nextQueueIndex(
        currentIndex: _queue!.currentIndex,
        length: _queue!.length,
        repeat: _repeatMode,
      );
      if (next == null) {
        final cur = snapshot.value;
        if (cur != null) {
          snapshot.value = cur.copyWith(playing: false);
        }
        try {
          _stopVlcOnly();
          await _mkPlayer?.pause();
        } catch (_) {}
        return;
      }
      await _playQueueIndex(_client!, next);
    } finally {
      _handlingTrackEnd = false;
    }
  }

  bool get _useVlcEngine =>
      homecinemaPlayerEngine() == HomeCinemaPlayerEngine.vlc &&
      (Platform.isLinux || Platform.isWindows);

  Future<void> _disposeVlcPlayer() async {
    final hadPlayer = _vlcPlayer != null;
    if (_vlcPlayer != null) {
      try {
        _vlcPlayer!.stop();
      } catch (_) {}
    }
    _vlcPoll?.cancel();
    _vlcPoll = null;
    await _vlcPosSub?.cancel();
    await _vlcPlaybackSub?.cancel();
    await _vlcBufferSub?.cancel();
    await _vlcErrorSub?.cancel();
    _vlcPosSub = null;
    _vlcPlaybackSub = null;
    _vlcBufferSub = null;
    _vlcErrorSub = null;
    try {
      _vlcPlayer?.dispose();
    } catch (_) {}
    _vlcPlayer = null;
    _vlcPlayback = vlc.PlaybackState();
    if (hadPlayer) {
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
  }

  void _ensureVlcMusicPlayer() {
    if (_vlcPlayer != null) return;
    final baseNet = homecinemaVlcNetworkCachingMs();
    final netMs = (baseNet * 2).clamp(28000, 120000);
    final fileCacheMs = (netMs * 2).clamp(20000, 120000);
    final vlcArgs = <String>[
      '--quiet',
      '--verbose=0',
      '--no-metadata-network-access',
      '--no-volume-save',
      '--network-caching=$netMs',
      '--file-caching=$fileCacheMs',
      ...vlcForcePcmDecodeArgv,
    ];
    if (homecinemaVlcDisableAudio()) {
      vlcArgs.add('--no-audio');
    }
    vlcArgs.addAll(homecinemaVlcCredentialArgv());
    _vlcPlayer = vlc.Player(
      id: _nextVlcId++,
      commandlineArguments: vlcArgs,
    );
    _vlcPlayer!.setVolume(_volume / 100.0);
    _vlcPosSub = _vlcPlayer!.positionStream.listen((_) {
      _checkPlaybackNearEnd();
      _publish();
    });
    _vlcPlaybackSub = _vlcPlayer!.playbackStream.listen((s) {
      _vlcPlayback = s;
      if (s.isCompleted) {
        unawaited(_onTrackFinished());
      }
      _publish();
    });
    _vlcBufferSub = _vlcPlayer!.bufferingProgressStream.listen((_) {
      _publish();
    });
    _vlcErrorSub = _vlcPlayer!.errorStream.listen((msg) {
      if (msg.trim().isEmpty) return;
      if (kDebugMode) {
        debugPrint('[Home Cinema] music vlc error: $msg');
      }
      final entry = _queue?.current;
      if (entry != null && !_vlcPlayback.isPlaying) {
        unawaited(_markEntryErrored(entry, msg.trim()));
        snapshot.value = _snapshotFromEntry(
          entry,
          playing: false,
          playbackError: msg.trim(),
        );
      }
    });
    _vlcPoll?.cancel();
    _vlcPoll = Timer.periodic(const Duration(milliseconds: 250), (_) {
      _checkPlaybackNearEnd();
      _publish();
    });
  }

  void _stopVlcOnly() {
    try {
      _vlcPlayer?.stop();
    } catch (_) {}
  }

  void _openVlcNetworkUrl(String url, {required String debugLabel}) {
    _ensureVlcMusicPlayer();
    _stopVlcOnly();
    var mrl = url;
    final lower = mrl.toLowerCase();
    if (lower.startsWith('ssh://') || lower.startsWith('sftp://')) {
      final cred = homecinemaLibrarySshUserPass();
      mrl = directPlayUrlToVlcMrl(
        mrl,
        sshUser: cred.user,
        sshPassword: cred.pass,
      );
    }
    if (kDebugMode) {
      debugPrint('[Home Cinema] music open (vlc $debugLabel): $mrl');
    }
    _vlcPlayer!.open(vlc.Media.network(mrl), autoStart: true);
  }

  Future<bool> _waitVlcStart({required Duration timeout}) async {
    final p = _vlcPlayer;
    if (p == null) return false;
    try {
      await Future.any([
        p.playbackStream.firstWhere((s) => s.isPlaying),
        p.positionStream.firstWhere(
          (ps) => (ps.position ?? Duration.zero) > Duration.zero,
        ),
      ]).timeout(timeout);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _openVlcPreferDirectThenHttp({
    required String directPlayUrl,
    required String httpUrl,
  }) async {
    _openVlcNetworkUrl(directPlayUrl, debugLabel: 'direct');
    final okDirect = await _waitVlcStart(timeout: const Duration(seconds: 4));
    if (okDirect) return;

    if (kDebugMode) {
      debugPrint(
        '[Home Cinema] music direct play start failed; falling back to HTTP: $httpUrl',
      );
    }
    _openVlcNetworkUrl(httpUrl, debugLabel: 'http');
    final okHttp = await _waitVlcStart(timeout: const Duration(seconds: 20));
    if (!okHttp) {
      throw StateError('vlc_http_start_failed');
    }
  }

  Future<void> playQueue(
    HomeCinemaClient client,
    MusicPlaybackQueue playbackQueue, {
    int? startIndex,
  }) async {
    _client = client;
    var q = playbackQueue;
    if (startIndex != null) {
      q = q.copyWith(
        currentIndex: startIndex.clamp(0, q.length > 0 ? q.length - 1 : 0),
      );
    }
    if (_shuffleEnabled) {
      q = applyShuffleToQueue(q, shuffleEnabled: true, seed: DateTime.now().millisecondsSinceEpoch);
    }
    _queue = q;
    queue.value = q;
    await _playQueueIndex(client, q.currentIndex);
  }

  Future<void> playAlbum(
    HomeCinemaClient client, {
    required List<Map<String, dynamic>> tracks,
    required String albumName,
    required String artistName,
    required int startIndex,
    required int rootId,
  }) async {
    final q = buildAlbumQueue(
      tracks: tracks,
      startIndex: startIndex,
      albumName: albumName,
      artistName: artistName,
      fallbackRootId: rootId,
    );
    if (q.isEmpty) return;
    await playQueue(client, q);
  }

  Future<void> playArtist(
    HomeCinemaClient client, {
    required List<Map<String, dynamic>> tracks,
    required String artistName,
    int startIndex = 0,
  }) async {
    final q = buildArtistQueue(
      tracks: tracks,
      startIndex: startIndex,
      artistName: artistName,
    );
    if (q.isEmpty) return;
    await playQueue(client, q);
  }

  Future<void> playTrack(
    HomeCinemaClient client,
    Map<String, dynamic> track, {
    required int rootId,
  }) async {
    final rel = <String>[
      '${track['path'] ?? ''}'.trim(),
      '${track['smbPath'] ?? ''}'.trim(),
      '${track['relPath'] ?? ''}'.trim(),
    ].firstWhere((s) => s.isNotEmpty, orElse: () => '');
    if (rel.isEmpty) return;

    int effectiveRoot = rootId;
    if (effectiveRoot <= 0) {
      final r = track['root'] ?? track['smbRoot'];
      if (r is int) effectiveRoot = r;
      if (r is num) effectiveRoot = r.toInt();
      if (effectiveRoot <= 0) effectiveRoot = int.tryParse('$r') ?? 0;
    }
    if (effectiveRoot <= 0) return;

    final album = '${track['pathAlbum'] ?? track['album'] ?? ''}'.trim();
    final artist = '${track['pathArtist'] ?? track['artist'] ?? ''}'.trim();
    final q = buildAlbumQueue(
      tracks: [track],
      startIndex: 0,
      albumName: album.isNotEmpty ? album : 'Unknown album',
      artistName: artist.isNotEmpty ? artist : 'Unknown artist',
      fallbackRootId: effectiveRoot,
    );
    await playQueue(client, q);
  }

  Future<void> _playQueueIndex(HomeCinemaClient client, int index) async {
    final q = _queue;
    if (q == null || index < 0 || index >= q.length) return;
    _queue = q.copyWith(currentIndex: index);
    queue.value = _queue;
    final entry = _queue!.entries[index];
    await _playEntry(client, entry, optimistic: true);
  }

  Future<void> _playEntry(
    HomeCinemaClient client,
    MusicQueueEntry entry, {
    required bool optimistic,
  }) async {
    _handledEndQueueIndex = null;
    playbackDockClear();
    final track = entry.track;
    final normRel = entry.normalizedPath;
    final effectiveRoot = entry.rootId;

    if (optimistic) {
      snapshot.value = _snapshotFromEntry(entry, playing: false, clearPlaybackError: true);
    }

    final httpUrl = client.libraryFilePlaybackUrl(
      normRel,
      root: effectiveRoot,
      remux: false,
    );

    final verifyErr = await client.verifyLibraryFilePlayback(
      normRel,
      root: effectiveRoot,
      requestTimeout: const Duration(seconds: 20),
    );
    if (verifyErr != null) {
      await _markEntryErrored(entry, verifyErr);
      snapshot.value = _snapshotFromEntry(
        entry,
        playing: false,
        playbackError: verifyErr,
      );
      return;
    }

    try {
      if (_useVlcEngine) {
        final resolver = DirectPlayResolver(client.base);
        final directFromTrack = clientUsableDirectPlayUrl(
          track['directPlayUrl'] is String
              ? track['directPlayUrl'] as String
              : null,
        );
        final directUrl = directFromTrack != null && directFromTrack.isNotEmpty
            ? directFromTrack
            : (await resolver.resolve(
                  rootId: effectiveRoot,
                  relativePath: normRel,
                  client: client,
                ))
                ?.trim() ??
                '';
        if (directUrl.isNotEmpty) {
          await _openVlcPreferDirectThenHttp(
            directPlayUrl: directUrl,
            httpUrl: httpUrl,
          );
        } else {
          _openVlcNetworkUrl(httpUrl, debugLabel: 'http');
          final ok = await _waitVlcStart(timeout: const Duration(seconds: 20));
          if (!ok) throw StateError('vlc_http_start_failed');
        }
        _publish();
        return;
      }

      await _disposeVlcPlayer();

      _ensureMkPlayer();
      final p = _mkPlayer;
      if (p == null) return;
      if (kDebugMode) debugPrint('[Home Cinema] music open (mpv): $httpUrl');
      await p.open(mk.Media(httpUrl), play: true);
      p.setVolume(_volume);
      if (p.state.duration <= Duration.zero) {
        try {
          await p.stream.duration
              .firstWhere((x) => x > Duration.zero)
              .timeout(const Duration(seconds: 8));
        } catch (_) {
          if (!p.state.playing) {
            throw StateError('mpv_start_failed');
          }
        }
      }
      _publish();
    } catch (e, st) {
      debugPrint('[Home Cinema] music play failed: $e');
      if (kDebugMode) debugPrint('$st');
      final msg = e.toString();
      await _markEntryErrored(entry, msg);
      snapshot.value = _snapshotFromEntry(
        entry,
        playing: false,
        playbackError: msg,
      );
    }
  }

  Future<void> skipNext() async {
    final client = _client;
    final q = _queue;
    if (client == null || q == null) return;
    final next = nextQueueIndex(
      currentIndex: q.currentIndex,
      length: q.length,
      repeat: _repeatMode,
    );
    if (next == null) return;
    await _playQueueIndex(client, next);
  }

  Future<void> skipPrevious() async {
    final client = _client;
    final q = _queue;
    if (client == null || q == null) return;

    final cur = snapshot.value;
    if (cur != null && cur.position > const Duration(seconds: 3)) {
      await seekToFraction(0);
      return;
    }

    final prev = previousQueueIndex(
      currentIndex: q.currentIndex,
      length: q.length,
      repeat: _repeatMode,
    );
    if (prev == null) return;
    await _playQueueIndex(client, prev);
  }

  void cycleRepeatMode() {
    _repeatMode = cycleMusicRepeatMode(_repeatMode);
    _publish();
  }

  Future<void> toggleShuffle() async {
    final client = _client;
    final q = _queue;
    if (client == null || q == null) return;
    _shuffleEnabled = !_shuffleEnabled;
    final current = q.current;
    final updated = applyShuffleToQueue(
      q,
      shuffleEnabled: _shuffleEnabled,
      seed: DateTime.now().millisecondsSinceEpoch,
    );
    var newIndex = updated.currentIndex;
    if (current != null) {
      newIndex = updated.entries.indexWhere(
        (e) =>
            e.rootId == current.rootId &&
            e.normalizedPath == current.normalizedPath,
      );
      if (newIndex < 0) newIndex = 0;
    }
    _queue = updated.copyWith(currentIndex: newIndex);
    queue.value = _queue;
    _publish();
  }

  bool isPlayingTrack(int rootId, String relativePath) {
    final cur = snapshot.value;
    if (cur == null) return false;
    final norm = relativePath.replaceAll(r'\', '/');
    return cur.rootId == rootId && cur.relativePath == norm;
  }

  Future<void> togglePlayPause() async {
    if (_vlcPlayer != null) {
      if (_vlcPlayback.isPlaying) {
        _vlcPlayer!.pause();
      } else {
        _vlcPlayer!.play();
      }
      _publish();
      return;
    }
    final p = _mkPlayer;
    if (p != null) {
      if (p.state.playing) {
        await p.pause();
      } else {
        await p.play();
      }
      _publish();
      return;
    }
    // Decoder was freed (e.g. video player suspend) — reopen current entry.
    final client = _client;
    final q = _queue;
    if (client != null && q != null && q.current != null) {
      _resumeAfterVideo = false;
      await _playQueueIndex(client, q.currentIndex);
    }
  }

  Future<void> seekToFraction(double f) async {
    if (_vlcPlayer != null) {
      final d = _vlcPlayer!.position.duration ?? Duration.zero;
      if (d <= Duration.zero) return;
      final ms = (d.inMilliseconds * f.clamp(0.0, 1.0)).round();
      _vlcPlayer!.seek(Duration(milliseconds: ms));
      _publish();
      return;
    }
    final p = _mkPlayer;
    if (p == null) return;
    final d = p.state.duration;
    if (d <= Duration.zero) return;
    final ms = (d.inMilliseconds * f.clamp(0.0, 1.0)).round();
    await p.seek(Duration(milliseconds: ms));
    _publish();
  }

  void setVolume(double volume) {
    _volume = volume.clamp(0.0, 100.0);
    if (_vlcPlayer != null) {
      _vlcPlayer!.setVolume(_volume / 100.0);
    }
    _mkPlayer?.setVolume(_volume);
    final cur = snapshot.value;
    if (cur != null) {
      snapshot.value = cur.copyWith(volume: _volume);
    }
    _publish();
  }

  Future<void> stop() async {
    snapshot.value = null;
    _queue = null;
    queue.value = null;
    _client = null;
    try {
      _stopVlcOnly();
      final p = _mkPlayer;
      if (p != null) await p.stop();
    } catch (_) {}
    await _disposeVlcPlayer();
    if (Platform.isLinux) {
      mprisPlaybackService.detach();
    }
  }

  /// Pause music and free the embedded libVLC instance so video playback does
  /// not run a second native VLC in-process (common crash class on Linux).
  /// Keeps queue/snapshot so the dock can resume after the video route pops.
  Future<void> suspendForVideoPlayer() async {
    final cur = snapshot.value;
    _resumeAfterVideo = cur != null && cur.playing;
    if (cur != null && cur.playing) {
      snapshot.value = cur.copyWith(playing: false);
    }
    try {
      _stopVlcOnly();
      final p = _mkPlayer;
      if (p != null) await p.pause();
    } catch (_) {}
    await _disposeVlcPlayer();
  }

  /// Re-open the current track after the video player route is gone.
  Future<void> resumeAfterVideoPlayer() async {
    if (!_resumeAfterVideo) return;
    _resumeAfterVideo = false;
    final client = _client;
    final q = _queue;
    if (client == null || q == null || q.current == null) return;
    await _playQueueIndex(client, q.currentIndex);
  }

  Future<void> dispose() async {
    _tick?.cancel();
    _tick = null;
    await _posSub?.cancel();
    await _durSub?.cancel();
    await _playingSub?.cancel();
    await _completedSub?.cancel();
    _posSub = null;
    _durSub = null;
    _playingSub = null;
    _completedSub = null;
    await _vlcPosSub?.cancel();
    await _vlcPlaybackSub?.cancel();
    await _vlcBufferSub?.cancel();
    await _vlcErrorSub?.cancel();
    _vlcPosSub = null;
    _vlcPlaybackSub = null;
    _vlcBufferSub = null;
    _vlcErrorSub = null;
    _vlcPoll?.cancel();
    _vlcPoll = null;
    try {
      await _mkPlayer?.dispose();
      _mkPlayer = null;
      await _disposeVlcPlayer();
    } catch (_) {}
    if (Platform.isLinux) {
      mprisPlaybackService.detach();
    }
  }
}

class _MusicMprisBridge implements MprisTransport {
  _MusicMprisBridge(this._controller);

  final MusicPlaybackController _controller;

  MusicPlaybackSnapshot? get _snap => _controller.snapshot.value;

  @override
  bool get canControl => _snap != null && _snap!.playbackError == null;

  @override
  Duration get duration => _snap?.duration ?? Duration.zero;

  @override
  bool get isPlaying => _snap?.playing ?? false;

  @override
  Duration get position => _snap?.position ?? Duration.zero;

  @override
  String get title => _snap?.title ?? '';

  @override
  String get artistOrShow =>
      _snap?.artist ?? _snap?.album ?? '';

  @override
  double get volume => (_snap?.volume ?? 100.0) / 100.0;

  @override
  Future<void> pause() async {
    if (isPlaying) await _controller.togglePlayPause();
  }

  @override
  Future<void> play() async {
    if (!isPlaying) await _controller.togglePlayPause();
  }

  @override
  Future<void> playPause() => _controller.togglePlayPause();

  @override
  Future<void> seek(Duration position) async {
    final d = duration;
    if (d <= Duration.zero) return;
    await _controller.seekToFraction(
      position.inMilliseconds / d.inMilliseconds,
    );
  }

  @override
  Future<void> setVolume(double volume) {
    _controller.setVolume(volume * 100.0);
    return Future.value();
  }

  @override
  Future<void> skipNext() => _controller.skipNext();

  @override
  Future<void> stop() => _controller.stop();
}

final MusicPlaybackController musicPlaybackController = MusicPlaybackController();
