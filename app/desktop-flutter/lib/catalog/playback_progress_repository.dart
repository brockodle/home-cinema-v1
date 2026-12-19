import 'package:flutter/foundation.dart';

import '../api/homecinema_client.dart';
import '../playback/tv_next_episode.dart';
import 'playback_watch_status.dart';

/// Single source for playback progress rows and [PlaybackProgressIndex].
class PlaybackProgressRepository extends ChangeNotifier {
  PlaybackProgressRepository(this.client);

  final HomeCinemaClient client;

  List<Map<String, dynamic>> _entries = const [];
  PlaybackProgressIndex _index = PlaybackProgressIndex.fromEntries(const []);
  String? lastError;
  DateTime? lastFetchAt;
  bool jellyfinImportReady = false;
  bool watchedImportSupported = false;
  bool jellyfinSyncInFlight = false;
  Future<Map<String, dynamic>>? _jellyfinImportFuture;

  List<Map<String, dynamic>> get entries => _entries;
  PlaybackProgressIndex get index => _index;
  int get entryCount => _entries.length;

  int get completedTvCount {
    var n = 0;
    for (final e in _entries) {
      if (e['completed'] != true) continue;
      final path = '${e['path'] ?? ''}';
      if (relativePathLooksLikeTvEpisode(path)) n++;
    }
    return n;
  }

  void _applyEntries(List<Map<String, dynamic>> list) {
    _entries = List<Map<String, dynamic>>.from(list);
    _index = PlaybackProgressIndex.fromEntries(_entries);
    lastFetchAt = DateTime.now();
    lastError = null;
    notifyListeners();
    updatePlaybackProgressStore(_entries);
  }

  static bool healthJellyfinImportReady(Map<String, dynamic> health) {
    final meta = health['metadata'];
    if (meta is! Map) return false;
    final jellyfin = meta['jellyfin'];
    if (jellyfin is! Map) return false;
    return jellyfin['importReady'] == true;
  }

  static bool healthWatchedImportSupported(Map<String, dynamic> health) {
    final meta = health['metadata'];
    if (meta is! Map) return false;
    final jellyfin = meta['jellyfin'];
    if (jellyfin is! Map) return false;
    return jellyfin['watchedImportSupported'] == true;
  }

  Future<void> refreshFromServer() async {
    try {
      final listFuture = client.libraryPlaybackProgressList();
      final healthFuture = client.health().catchError((_) => <String, dynamic>{});
      final batch = await Future.wait<Object?>([listFuture, healthFuture]);
      final list = batch[0]! as List<Map<String, dynamic>>;
      final health = batch[1]! as Map<String, dynamic>;
      jellyfinImportReady = healthJellyfinImportReady(health);
      watchedImportSupported = healthWatchedImportSupported(health);
      _applyEntries(list);
    } catch (e, st) {
      lastError = '$e';
      debugPrint('PlaybackProgressRepository.refreshFromServer: $e\n$st');
      notifyListeners();
      rethrow;
    }
  }

  /// Merge or replace local progress from Jellyfin UserData.
  ///
  /// Concurrent callers await the same in-flight import instead of failing.
  Future<Map<String, dynamic>> runJellyfinImport({bool replace = false}) async {
    final inFlight = _jellyfinImportFuture;
    if (inFlight != null) return inFlight;

    late final Future<Map<String, dynamic>> future;
    future = _runJellyfinImportOnce(replace: replace);
    _jellyfinImportFuture = future;
    jellyfinSyncInFlight = true;
    notifyListeners();
    try {
      return await future;
    } finally {
      if (identical(_jellyfinImportFuture, future)) {
        _jellyfinImportFuture = null;
        jellyfinSyncInFlight = false;
        notifyListeners();
      }
    }
  }

  Future<Map<String, dynamic>> _runJellyfinImportOnce({
    required bool replace,
  }) async {
    try {
      final result =
          await client.libraryPlaybackProgressJellyfinImport(replace: replace);
      await refreshFromServer();
      return result;
    } catch (e, st) {
      lastError = '$e';
      debugPrint('PlaybackProgressRepository.runJellyfinImport: $e\n$st');
      rethrow;
    }
  }

  /// Launch sync: replace once when store lacks TV completed rows on a capable server.
  Future<Map<String, dynamic>?> syncFromJellyfinOnLaunch() async {
    if (!jellyfinImportReady) return null;
    final useReplace =
        watchedImportSupported && completedTvCount < 1;
    return runJellyfinImport(replace: useReplace);
  }
}

/// App-wide repository instance — screens listen instead of duplicating fetches.
PlaybackProgressRepository? _globalPlaybackProgressRepository;

PlaybackProgressRepository playbackProgressRepository(HomeCinemaClient client) {
  final existing = _globalPlaybackProgressRepository;
  if (existing != null && identical(existing.client, client)) {
    return existing;
  }
  final repo = PlaybackProgressRepository(client);
  _globalPlaybackProgressRepository = repo;
  return repo;
}

/// Legacy notifier — updated whenever [PlaybackProgressRepository] applies rows.
final ValueNotifier<List<Map<String, dynamic>>> playbackProgressStore =
    ValueNotifier<List<Map<String, dynamic>>>(const []);

void updatePlaybackProgressStore(List<Map<String, dynamic>> entries) {
  playbackProgressStore.value = List<Map<String, dynamic>>.from(entries);
}
