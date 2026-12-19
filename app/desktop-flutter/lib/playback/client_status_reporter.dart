import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../api/homecinema_client.dart';
import '../cast/cast_playback_controller.dart';
import '../catalog/catalog_poster_uri.dart';
import '../catalog/library_user_priority_gate.dart';
import 'music_playback_controller.dart';

/// Optional keepalive for music / cast when resume-progress PUTs are idle.
///
/// Video Now Playing is server-authoritative via library playback-progress
/// upserts (~2s). This reporter must never DELETE the shared `desktop:*`
/// clientId — that wiped NP every 15s when the dock was briefly null.
class ClientStatusReporter with WidgetsBindingObserver {
  ClientStatusReporter(this._client);

  final HomeCinemaClient _client;
  Timer? _timer;
  bool _started = false;
  bool _pushing = false;
  String? _lastPayloadKey;

  /// Sparse keepalive for music/cast TTL.
  static const _interval = Duration(seconds: 15);

  String get clientId {
    try {
      final host = Platform.localHostname.trim();
      if (host.isNotEmpty) return 'desktop:$host';
    } catch (_) {}
    return 'desktop:homecinema';
  }

  String get deviceName {
    try {
      final host = Platform.localHostname.trim();
      if (host.isNotEmpty) return host;
    } catch (_) {}
    return 'Home Cinema Desktop';
  }

  /// Separate client ids so music/cast heartbeats never collide with video NP.
  String get _musicClientId => '$clientId:music';
  String get _castClientId => '$clientId:cast';

  void start() {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    musicPlaybackController.snapshot.addListener(_onChanged);
    castPlaybackController.snapshot.addListener(_onChanged);
    castPlaybackController.positionTick.addListener(_onChanged);
    _timer = Timer.periodic(_interval, (_) => unawaited(_push(force: true)));
    unawaited(_push(force: true));
  }

  Future<void> stop() async {
    if (!_started) return;
    _started = false;
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _timer = null;
    musicPlaybackController.snapshot.removeListener(_onChanged);
    castPlaybackController.snapshot.removeListener(_onChanged);
    castPlaybackController.positionTick.removeListener(_onChanged);
    await _endMusicAndCast();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_push(force: true));
    } else if (state == AppLifecycleState.detached) {
      // Music/cast only. Video NP is owned by the player screen — never DELETE
      // `desktop:$host` from here (focus / unmap / stop used to wipe live NP).
      unawaited(_endMusicAndCast());
    }
  }

  void _onChanged() {
    unawaited(_push());
  }

  String? _posterFromItem(Map<String, dynamic> item) {
    final local = resolveCatalogCachedImageUri(
      _client,
      '${item['posterLocalKey'] ?? ''}',
    );
    if (local != null && local.isNotEmpty) return local;
    final remote = '${item['posterUrl'] ?? ''}'.trim();
    return remote.isNotEmpty ? remote : null;
  }

  String _inferContentType({
    required String path,
    required bool isVideo,
    String? explicit,
  }) {
    if (explicit != null && explicit.isNotEmpty) return explicit;
    final blob = path.toLowerCase();
    if (!isVideo || blob.contains('/music/')) return 'music';
    if (RegExp(r's\d{1,2}e\d{1,3}').hasMatch(blob) ||
        blob.contains('/tv/') ||
        blob.contains('/tv shows/')) {
      return 'tv';
    }
    if (blob.contains('/movies/') || blob.contains('/movie/')) return 'movie';
    return isVideo ? 'video' : 'music';
  }

  Future<void> _push({bool force = false}) async {
    if (!_started || _pushing) return;
    final castPeek = castPlaybackController.snapshot.value;
    final musicPeek = musicPlaybackController.snapshot.value;
    final mediaActive = (castPeek != null && castPeek.isActive) ||
        (musicPeek != null && musicPeek.relativePath.trim().isNotEmpty);
    // Keepalive while music/cast is live; otherwise defer behind UI chrome.
    if (!force &&
        !mediaActive &&
        !LibraryUserPriorityGate.instance.canRunHeavyBackgroundWork) {
      return;
    }
    _pushing = true;
    try {
      final cast = castPlaybackController.snapshot.value;
      final music = musicPlaybackController.snapshot.value;

      if (cast != null && cast.isActive && cast.relativePath.trim().isNotEmpty) {
        final state = (cast.sessionState ?? '').toLowerCase();
        final paused = state == 'paused' || state == 'idle';
        await _putMedia(
          path: cast.relativePath,
          root: cast.root,
          title: cast.title,
          subtitle: cast.subtitle,
          posterUrl: cast.posterUrl,
          positionSec: castPlaybackController.effectivePositionSec(),
          durationSec: cast.durationSec,
          playing: !paused,
          paused: paused,
          contentType: _inferContentType(
            path: cast.relativePath,
            isVideo: true,
          ),
          clientIdOverride: _castClientId,
          force: force,
        );
        return;
      }

      if (music != null && music.relativePath.trim().isNotEmpty) {
        final artist = (music.artist ?? '').trim();
        final album = (music.album ?? '').trim();
        String? subtitle;
        if (artist.isNotEmpty && album.isNotEmpty) {
          subtitle = '$artist · $album';
        } else if (artist.isNotEmpty) {
          subtitle = artist;
        } else if (album.isNotEmpty) {
          subtitle = album;
        }
        await _putMedia(
          path: music.relativePath,
          root: music.rootId,
          title: music.title,
          subtitle: subtitle,
          posterUrl: _posterFromItem(music.artItem),
          positionSec: music.position.inMilliseconds / 1000.0,
          durationSec: music.duration.inMilliseconds > 0
              ? music.duration.inMilliseconds / 1000.0
              : null,
          playing: music.playing,
          paused: !music.playing,
          contentType: 'music',
          clientIdOverride: _musicClientId,
          force: force,
        );
        return;
      }

      // Idle for music/cast — clear only those ids, never desktop video.
      await _endMusicAndCast();
    } finally {
      _pushing = false;
    }
  }

  Future<void> _putMedia({
    required String path,
    required int root,
    required String title,
    String? subtitle,
    String? posterUrl,
    double? positionSec,
    double? durationSec,
    required bool playing,
    required bool paused,
    required String contentType,
    required String clientIdOverride,
    bool force = false,
  }) async {
    final key = [
      clientIdOverride,
      path,
      root,
      title,
      subtitle ?? '',
      playing,
      paused,
      contentType,
      (positionSec ?? 0).round(),
    ].join('|');
    if (!force && key == _lastPayloadKey) return;
    _lastPayloadKey = key;
    try {
      await _client.nowPlayingSessionPut(
        path: path,
        root: root,
        active: true,
        playing: playing,
        paused: paused,
        clientId: clientIdOverride,
        deviceName: deviceName,
        title: title,
        subtitle: subtitle,
        posterUrl: posterUrl,
        positionSec: positionSec,
        durationSec: durationSec,
        contentType: contentType,
      );
    } catch (e) {
      _lastPayloadKey = null;
      if (kDebugMode) {
        debugPrint('[Home Cinema] client status PUT failed: $e');
      }
    }
  }

  Future<void> _endMusicAndCast() async {
    _lastPayloadKey = null;
    for (final id in [_musicClientId, _castClientId]) {
      try {
        await _client.nowPlayingSessionEnd(clientId: id);
      } catch (e) {
        if (kDebugMode) {
          debugPrint('[Home Cinema] client status end failed ($id): $e');
        }
      }
    }
  }

}
