import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/cast_sse_client.dart';
import '../api/homecinema_client.dart';
import '../catalog/playback_progress_repository.dart';
import 'cast_playback_state.dart';

/// Global Chromecast session state + SSE/poll sync (survives navigation away from player).
class CastPlaybackController {
  CastPlaybackController._();

  static final CastPlaybackController instance = CastPlaybackController._();

  final ValueNotifier<CastPlaybackState?> snapshot =
      ValueNotifier<CastPlaybackState?>(null);

  /// Bumped each second while playing so listeners can repaint interpolated position.
  final ValueNotifier<int> positionTick = ValueNotifier(0);

  /// Fired when TV episode handoff changes path (player screen reloads metadata).
  final ValueNotifier<int> episodeHandoffGeneration = ValueNotifier(0);

  /// Fired when playback ends with an empty queue (player may show end sheet).
  final ValueNotifier<int> playbackEndedGeneration = ValueNotifier(0);

  /// Last session map when playback ended (for end sheet).
  Map<String, dynamic>? lastEndedSession;

  HomeCinemaClient? _client;
  CastSseClient? _sseClient;
  Timer? _pollTimer;
  Timer? _positionTickTimer;
  Timer? _progressFlushTimer;
  DateTime? _positionReceivedAt;
  bool _sseConnected = false;
  bool _endedHandled = false;
  bool _syncRunning = false;
  double? _lastProgressPutSec;

  HomeCinemaClient? get client => _client;

  void attach(HomeCinemaClient client, CastPlaybackState state) {
    _client = client;
    _endedHandled = false;
    snapshot.value = state;
    _ensureSyncRunning();
  }

  /// Updates snapshot without restarting sync (e.g. merge from play result).
  void updateState(CastPlaybackState state) {
    snapshot.value = state;
    _ensureSyncRunning();
  }

  Future<void> restoreActiveSession(HomeCinemaClient client) async {
    if (snapshot.value?.isActive == true) {
      _client = client;
      _ensureSyncRunning();
      return;
    }
    try {
      final resp = await client.castSessionGet();
      final session = resp['session'];
      if (session is! Map) return;
      final path = '${session['path'] ?? ''}';
      if (path.isEmpty) return;
      final root = (session['root'] as num?)?.toInt() ?? 0;
      final deviceName =
          session['deviceName'] is String
              ? session['deviceName'] as String
              : 'Chromecast';
      attach(
        client,
        CastPlaybackState.fromSessionMap(
          Map<String, dynamic>.from(session),
          root: root,
          relativePath: path,
          title: (session['title'] as String?)?.trim().isNotEmpty == true
              ? (session['title'] as String).trim()
              : path.split('/').last,
          subtitle: (session['subtitle'] as String?)?.trim(),
          posterUrl: session['posterUrl'] as String?,
          deviceName: deviceName,
        ),
      );
    } catch (_) {
      /* offline */
    }
  }

  Future<bool> restoreIfMatches(
    HomeCinemaClient client, {
    required int root,
    required String path,
  }) async {
    if (snapshot.value?.isActive == true) return true;
    try {
      final resp = await client.castSessionGet();
      final session = resp['session'];
      if (session is! Map) return false;
      final sessionPath = '${session['path'] ?? ''}';
      final sessionRoot = (session['root'] as num?)?.toInt() ?? 0;
      if (sessionPath != path || sessionRoot != root) return false;
      await restoreActiveSession(client);
      return snapshot.value?.isActive == true;
    } catch (_) {
      return false;
    }
  }

  Future<void> stop() async {
    await _flushCastProgress(force: true);
    _stopSync();
    final c = _client;
    if (c != null) {
      try {
        await c.castSessionClear();
      } catch (_) {}
    }
    snapshot.value = null;
    _endedHandled = false;
  }

  /// Persist TV progress for the active cast before switching to another title.
  Future<void> flushProgressBeforeHandoff() async {
    await _flushCastProgress(force: true);
    _lastProgressPutSec = null;
    _positionReceivedAt = null;
  }

  double? effectivePositionSec([CastPlaybackState? state]) {
    final cast = state ?? snapshot.value;
    if (cast == null) return null;
    final base = cast.positionSec;
    if (base == null) return null;
    if (cast.sessionState != 'playing') return base;
    final receivedAt = cast.positionUpdatedAt ?? _positionReceivedAt;
    if (receivedAt == null) return base;
    final elapsed =
        DateTime.now().difference(receivedAt).inMilliseconds / 1000.0;
    if (elapsed <= 0) return base;
    final dur = cast.durationSec;
    final interpolated = base + elapsed;
    if (dur != null && dur > 0) return interpolated.clamp(0, dur);
    return interpolated;
  }

  double? effectiveProgressFraction([CastPlaybackState? state]) {
    final cast = state ?? snapshot.value;
    if (cast == null) return null;
    final pos = effectivePositionSec(cast);
    final dur = cast.durationSec;
    if (pos == null || dur == null || dur <= 0) return null;
    return (pos / dur).clamp(0.0, 1.0);
  }

  Map<String, dynamic> posterItemFor(CastPlaybackState cast) {
    return {
      'root': cast.root,
      'path': cast.relativePath,
      if (cast.posterUrl != null) 'posterUrl': cast.posterUrl,
      'title': cast.title,
    };
  }

  Future<void> _flushCastProgress({
    bool force = false,
    CastPlaybackState? forState,
  }) async {
    final c = _client;
    final cast = forState ?? snapshot.value;
    if (c == null || cast == null || !cast.isActive) return;
    final pos = effectivePositionSec(cast);
    final dur = cast.durationSec;
    if (pos == null) return;
    if (!force && pos < 1) return;
    final completed = dur != null && dur > 10 && pos / dur > 0.92;
    if (!force && !completed) {
      final last = _lastProgressPutSec;
      if (last != null && (pos - last).abs() < 3) return;
    }
    try {
      await c.libraryPlaybackProgressPut(
        root: cast.root,
        path: cast.relativePath,
        positionSec: pos,
        durationSec: dur != null && dur > 0 ? dur : null,
        completed: completed,
        active: !completed,
        playing: !completed,
        paused: (cast.sessionState ?? '').toLowerCase() == 'paused',
        title: cast.title,
        subtitle: cast.subtitle,
        posterUrl: cast.posterUrl,
      );
      _lastProgressPutSec = pos;
      if (force || completed) {
        await playbackProgressRepository(c).refreshFromServer();
      }
    } catch (_) {
      /* offline */
    }
  }

  void _ensureSyncRunning() {
    if (_syncRunning) return;
    if (!(snapshot.value?.isActive ?? false)) return;
    _syncRunning = true;
    _endedHandled = false;
    _startPoll();
    _startPositionTick();
    _startProgressFlush();
    _sseClient?.disconnect();
    final c = _client;
    if (c == null) return;
    _sseClient = CastSseClient(
      eventsUri: () => c.castSessionEventsUri(),
      onCastSession: _onSessionUpdate,
      tokenProvider: c.tokenProvider,
      onConnected: () {
        _sseConnected = true;
      },
      onError: (_) {
        _sseConnected = false;
      },
    )..connect();
    unawaited(_pollOnce());
  }

  void _stopSync() {
    _syncRunning = false;
    _pollTimer?.cancel();
    _pollTimer = null;
    _positionTickTimer?.cancel();
    _positionTickTimer = null;
    _progressFlushTimer?.cancel();
    _progressFlushTimer = null;
    _lastProgressPutSec = null;
    _positionReceivedAt = null;
    _sseClient?.disconnect();
    _sseClient = null;
    _sseConnected = false;
  }

  void _startProgressFlush() {
    _progressFlushTimer?.cancel();
    _progressFlushTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      unawaited(_flushCastProgress());
    });
  }

  void _startPositionTick() {
    _positionTickTimer?.cancel();
    _positionTickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      final cast = snapshot.value;
      if (cast == null || !cast.isActive) return;
      if (cast.sessionState == 'playing') {
        positionTick.value++;
      }
    });
  }

  void _startPoll() {
    _schedulePoll();
  }

  void _schedulePoll() {
    _pollTimer?.cancel();
    final interval = snapshot.value?.isPreparing == true
        ? const Duration(seconds: 3)
        : const Duration(seconds: 10);
    _pollTimer = Timer.periodic(interval, (_) {
      unawaited(_pollOnce());
    });
  }

  Future<void> _pollOnce() async {
    if (!_syncRunning || !(snapshot.value?.isActive ?? false)) return;
    if (_sseConnected) return;
    final c = _client;
    if (c == null) return;
    try {
      final resp = await c.castSessionGet();
      final session = resp['session'];
      if (session == null) {
        await _onSessionUpdate(null);
        return;
      }
      if (session is Map) {
        await _onSessionUpdate(Map<String, dynamic>.from(session));
      }
    } catch (_) {}
  }

  Future<void> _onSessionUpdate(Map<String, dynamic>? session) async {
    if (!_syncRunning) return;
    final prev = snapshot.value;
    if (prev == null || !prev.isActive) return;

    if (session == null) {
      _stopSync();
      snapshot.value = null;
      return;
    }

    final sessionId = session['sessionId'] as String?;
    final path = '${session['path'] ?? ''}';
    final prevSessionId = prev.sessionId;
    final episodeChanged = prevSessionId != null &&
        sessionId != null &&
        (sessionId != prevSessionId || path != prev.relativePath);

    if (episodeChanged) {
      await _flushCastProgress(force: true, forState: prev);
      _endedHandled = false;
      _lastProgressPutSec = null;
      final deviceName = prev.deviceName;
      final fallback = prev.fallback;
      snapshot.value = CastPlaybackState.fromSessionMap(
        session,
        root: (session['root'] as num?)?.toInt() ?? prev.root,
        relativePath: path,
        title: (session['title'] as String?)?.trim().isNotEmpty == true
            ? (session['title'] as String).trim()
            : path.split('/').last,
        subtitle: (session['subtitle'] as String?)?.trim(),
        posterUrl: session['posterUrl'] as String?,
        deviceName: deviceName,
        fallback: fallback,
      );
      if (session['positionSec'] is num) {
        _positionReceivedAt = DateTime.now();
      }
      episodeHandoffGeneration.value++;
      _schedulePoll();
      return;
    }

    final state = '${session['state'] ?? ''}';
    if (state == 'ended') {
      final queue = CastPlaybackState.parseQueue(session['queue']);
      if (queue.isEmpty && !_endedHandled) {
        _endedHandled = true;
        await _flushCastProgress(force: true, forState: prev);
        lastEndedSession = session;
        final merged = prev.mergeSession(session);
        snapshot.value = merged;
        playbackEndedGeneration.value++;
        _stopSync();
        snapshot.value = null;
        return;
      }
    }

    final merged = prev.mergeSession(session);
    if (session['positionSec'] is num) {
      _positionReceivedAt = DateTime.now();
    }
    snapshot.value = merged;
    _schedulePoll();
  }

  void dispose() {
    _stopSync();
    snapshot.value = null;
  }
}

final castPlaybackController = CastPlaybackController.instance;
