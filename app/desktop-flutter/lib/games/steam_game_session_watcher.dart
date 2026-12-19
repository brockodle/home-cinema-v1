import 'dart:async';
import 'dart:io';

import '../api/homecinema_client.dart';
import 'steam_game_process.dart';

/// Tracks a Steam game launched from Home Cinema: heartbeat NP while the
/// process lives, then [gamesMarkStopped] after a short gone-grace.
class SteamGameSessionWatcher {
  SteamGameSessionWatcher._();
  static final SteamGameSessionWatcher instance = SteamGameSessionWatcher._();

  static const Duration pollInterval = Duration(seconds: 2);
  static const Duration awaitProcessTimeout = Duration(minutes: 3);
  static const Duration goneGrace = Duration(seconds: 45);
  static const Duration heartbeatEvery = Duration(seconds: 60);

  HomeCinemaClient? _client;
  String? _appId;
  Timer? _timer;
  DateTime? _watchStartedAt;
  DateTime? _goneSince;
  DateTime? _lastHeartbeatAt;
  bool _everSeen = false;
  int _gen = 0;

  String? get activeAppId => _appId;

  /// Start (or replace) watching [steamAppId]. Stops the previous session first.
  void watch(HomeCinemaClient client, String steamAppId) {
    final id = steamAppId.trim();
    if (id.isEmpty || !Platform.isLinux) return;

    if (_appId != null && _appId != id) {
      final prev = _appId!;
      final prevClient = _client;
      _clearLocal();
      if (prevClient != null) {
        unawaited(prevClient.gamesMarkStopped(prev));
      }
    }

    _client = client;
    _appId = id;
    _watchStartedAt = DateTime.now();
    _goneSince = null;
    _lastHeartbeatAt = null;
    _everSeen = false;
    final gen = ++_gen;
    _timer?.cancel();
    _timer = Timer.periodic(pollInterval, (_) => _tick(gen));
    // Immediate sample so short sessions still get a first heartbeat cadence.
    unawaited(Future<void>.microtask(() => _tick(gen)));
  }

  /// Cancel local watch without calling stop (e.g. app shutdown).
  void detach() {
    _clearLocal();
  }

  /// Cancel watch and mark the active game stopped (best-effort).
  Future<void> stopActive() async {
    final id = _appId;
    final client = _client;
    _clearLocal();
    if (id != null && client != null) {
      await client.gamesMarkStopped(id);
    }
  }

  void _clearLocal() {
    _timer?.cancel();
    _timer = null;
    _client = null;
    _appId = null;
    _watchStartedAt = null;
    _goneSince = null;
    _lastHeartbeatAt = null;
    _everSeen = false;
    _gen++;
  }

  void _tick(int gen) {
    if (gen != _gen) return;
    final id = _appId;
    final client = _client;
    final started = _watchStartedAt;
    if (id == null || client == null || started == null) return;

    final alive = anySteamAppProcessAlive(id);
    final now = DateTime.now();

    if (alive) {
      _everSeen = true;
      _goneSince = null;
      final lastHb = _lastHeartbeatAt;
      if (lastHb == null || now.difference(lastHb) >= heartbeatEvery) {
        _lastHeartbeatAt = now;
        unawaited(client.gamesMarkHeartbeat(id));
      }
      return;
    }

    // Still waiting for Steam to spawn the game process.
    if (!_everSeen) {
      if (now.difference(started) > awaitProcessTimeout) {
        // Launch never produced a process — clear NP so it does not linger.
        final stopId = id;
        final stopClient = client;
        _clearLocal();
        unawaited(stopClient.gamesMarkStopped(stopId));
      }
      return;
    }

    _goneSince ??= now;
    if (now.difference(_goneSince!) >= goneGrace) {
      final stopId = id;
      final stopClient = client;
      _clearLocal();
      unawaited(stopClient.gamesMarkStopped(stopId));
    }
  }
}
