import 'dart:async';
import 'dart:io';

import '../api/homecinema_client.dart';
import '../config/install_env.dart';
import 'games_models.dart';
import 'games_local_store.dart';
import 'steam_game_session_watcher.dart';
import 'steam_scanner_service.dart';

class GamesLibraryService {
  GamesLibraryService(this.client) : _local = GamesLocalStore(client.base);

  final HomeCinemaClient client;
  final GamesLocalStore _local;
  final SteamScannerService _scanner = SteamScannerService();

  List<GameLibraryItem> _games = [];
  bool _loading = false;
  Object? _lastError;
  String? _statusNote;

  List<GameLibraryItem> get games => List.unmodifiable(_games);
  bool get loading => _loading;
  Object? get lastError => _lastError;
  String? get statusNote => _statusNote;

  Future<List<GameLibraryItem>> refreshFromServer() async {
    _loading = true;
    _lastError = null;
    _statusNote = null;
    try {
      final raw = await client.gamesList();
      _games = raw.map(GameLibraryItem.fromJson).toList();
      await _local.write(_games);
      return _games;
    } catch (e) {
      _lastError = e;
      if (gamesApiUnavailableError(e)) {
        _games = await _local.read();
        if (_games.isNotEmpty) {
          _statusNote = gamesApiUnavailableMessage;
          _lastError = null;
          return _games;
        }
      }
      rethrow;
    } finally {
      _loading = false;
    }
  }

  Future<({List<GameLibraryItem> games, SteamScanSummary summary})> rescanAndSync() async {
    final scan = await _scanner.scan();
    final localGames = GamesLocalStore.fromInstalledRows(scan.rows);
    try {
      await client.gamesSync(
        scan.rows.map((r) => r.toJson()).toList(),
      );
      final games = await refreshFromServer();
      return (games: games, summary: scan.summary);
    } catch (e) {
      if (gamesApiUnavailableError(e)) {
        _games = localGames;
        await _local.write(localGames);
        _statusNote = gamesApiUnavailableMessage;
        _lastError = null;
        return (games: localGames, summary: scan.summary);
      }
      rethrow;
    }
  }
}

String steamExecutableFromEnv() {
  loadInstallEnv();
  final raw = installEnvLookup('STEAM_EXECUTABLE');
  return raw.isNotEmpty ? raw : 'steam';
}

class GameLaunchService {
  GameLaunchService(this.client, {String? steamExecutable})
      : steamExecutable = steamExecutable ?? steamExecutableFromEnv();

  final HomeCinemaClient client;
  final String steamExecutable;

  Future<bool> launch(String steamAppId) async {
    final uri = 'steam://rungameid/$steamAppId';
    try {
      await Process.start(
        steamExecutable,
        [uri],
        mode: ProcessStartMode.detached,
      );
      unawaited(client.gamesMarkLaunched(steamAppId));
      SteamGameSessionWatcher.instance.watch(client, steamAppId);
      return true;
    } on ProcessException {
      return false;
    }
  }
}
