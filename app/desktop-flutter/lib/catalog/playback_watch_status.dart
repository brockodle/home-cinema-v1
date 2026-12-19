import 'metadata_rematch_dialog.dart';

/// How a thumbnail should be decorated (unwatched → no overlay).
enum WatchDisplayKind {
  none,
  inProgress,
  watched,
}

/// Resolved watch state for one file or aggregate UI.
class WatchDisplayState {
  const WatchDisplayState({
    this.kind = WatchDisplayKind.none,
    this.progress = 0,
    this.completedCount,
    this.totalCount,
  });

  final WatchDisplayKind kind;
  /// 0–1 scrub position for [WatchDisplayKind.inProgress].
  final double progress;
  /// e.g. `3 / 24` for show-level overlays.
  final int? completedCount;
  final int? totalCount;

  static const none = WatchDisplayState();

  String? get countLabel {
    final c = completedCount;
    final t = totalCount;
    if (c == null || t == null || t <= 0) return null;
    return '$c / $t';
  }

  bool get showOverlay => kind != WatchDisplayKind.none || countLabel != null;
}

int playbackProgressRoot(dynamic v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse('$v') ?? 0;
}

/// Prefer explicit [root], then [smbRoot], then [fallbackRoot] (hub / browse row).
int playbackProgressRootFromItem(
  Map<String, dynamic> item, {
  int? fallbackRoot,
}) {
  final r = playbackProgressRoot(item['root']);
  if (r > 0) return r;
  final smb = playbackProgressRoot(item['smbRoot']);
  if (smb > 0) return smb;
  if (fallbackRoot != null && fallbackRoot > 0) return fallbackRoot;
  return 0;
}

bool _entryCompleted(Map<String, dynamic> e) {
  if (e['completed'] == true) return true;
  final pos = (e['positionSec'] as num?)?.toDouble() ?? 0;
  final dur = (e['durationSec'] as num?)?.toDouble() ?? 0;
  if (dur > 10 && pos / dur > 0.92) return true;
  return false;
}

bool _entryInProgress(Map<String, dynamic> e) {
  if (_entryCompleted(e)) return false;
  final pos = (e['positionSec'] as num?)?.toDouble() ?? 0;
  return pos >= 5;
}

double _entryProgress(Map<String, dynamic> e) {
  final pos = (e['positionSec'] as num?)?.toDouble() ?? 0;
  final dur = (e['durationSec'] as num?)?.toDouble() ?? 0;
  if (dur > 0) return (pos / dur).clamp(0.0, 1.0);
  return 0;
}

/// Fast lookup of server `playback-progress` rows by `root:path`.
class PlaybackProgressIndex {
  PlaybackProgressIndex._(this._byKey);

  final Map<String, Map<String, dynamic>> _byKey;

  factory PlaybackProgressIndex.fromEntries(
    Iterable<Map<String, dynamic>> entries,
  ) {
    final map = <String, Map<String, dynamic>>{};
    for (final e in entries) {
      final root = playbackProgressRoot(e['root']);
      final path = normalizeCatalogRelPath('${e['path'] ?? ''}');
      if (path.isEmpty) continue;
      map[_key(root, path)] = e;
    }
    return PlaybackProgressIndex._(map);
  }

  static String _key(int root, String path) => '$root:${normalizeCatalogRelPath(path)}';

  Map<String, dynamic>? entryFor({
    required int root,
    required String path,
    bool matchPathAcrossRoots = true,
  }) {
    final p = normalizeCatalogRelPath(path);
    if (p.isEmpty) return null;
    final direct = _byKey[_key(root, p)];
    if (direct != null) return direct;
    if (!matchPathAcrossRoots) return null;
    for (final e in _byKey.values) {
      if (normalizeCatalogRelPath('${e['path'] ?? ''}') == p) return e;
    }
    return null;
  }

  Map<String, dynamic>? entryForEpisode(
    Map<String, dynamic> episode, {
    int? fallbackRoot,
  }) {
    final root = playbackProgressRootFromItem(
      episode,
      fallbackRoot: fallbackRoot,
    );
    return entryFor(root: root, path: '${episode['path'] ?? ''}');
  }

  WatchDisplayState displayForEpisode(
    Map<String, dynamic> episode, {
    int? fallbackRoot,
  }) {
    final e = entryForEpisode(episode, fallbackRoot: fallbackRoot);
    if (e == null) return WatchDisplayState.none;
    if (_entryCompleted(e)) {
      return const WatchDisplayState(kind: WatchDisplayKind.watched);
    }
    if (_entryInProgress(e)) {
      return WatchDisplayState(
        kind: WatchDisplayKind.inProgress,
        progress: _entryProgress(e),
      );
    }
    return WatchDisplayState.none;
  }

  WatchDisplayState displayForSeason(
    List<Map<String, dynamic>> episodes, {
    int? fallbackRoot,
  }) {
    if (episodes.isEmpty) return WatchDisplayState.none;
    var watched = 0;
    Map<String, dynamic>? active;
    for (final ep in episodes) {
      final e = entryForEpisode(ep, fallbackRoot: fallbackRoot);
      if (e == null) continue;
      if (_entryCompleted(e)) {
        watched++;
        continue;
      }
      if (_entryInProgress(e)) {
        if (active == null || _isNewer(e, active)) active = e;
      }
    }
    final total = episodes.length;
    if (watched >= total) {
      return const WatchDisplayState(kind: WatchDisplayKind.watched);
    }
    if (active != null) {
      return WatchDisplayState(
        kind: WatchDisplayKind.inProgress,
        progress: _entryProgress(active),
        completedCount: watched,
        totalCount: total,
      );
    }
    if (watched > 0) {
      return WatchDisplayState(
        kind: WatchDisplayKind.inProgress,
        progress: watched / total,
        completedCount: watched,
        totalCount: total,
      );
    }
    return WatchDisplayState.none;
  }

  WatchDisplayState displayForShow(
    List<Map<String, dynamic>> episodes, {
    int? fallbackRoot,
  }) {
    if (episodes.isEmpty) return WatchDisplayState.none;
    var watched = 0;
    var inProgress = 0;
    for (final ep in episodes) {
      final e = entryForEpisode(ep, fallbackRoot: fallbackRoot);
      if (e == null) continue;
      if (_entryCompleted(e)) {
        watched++;
      } else if (_entryInProgress(e)) {
        inProgress++;
      }
    }
    final total = episodes.length;
    if (watched >= total) {
      return WatchDisplayState(
        kind: WatchDisplayKind.watched,
        completedCount: watched,
        totalCount: total,
      );
    }
    if (watched > 0 || inProgress > 0) {
      return WatchDisplayState(
        kind: WatchDisplayKind.inProgress,
        progress: watched / total,
        completedCount: watched,
        totalCount: total,
      );
    }
    return WatchDisplayState.none;
  }

  WatchDisplayState displayForMovie(Map<String, dynamic> item) {
    final paths = _movieProgressPaths(item);
    if (paths.isEmpty) return WatchDisplayState.none;

    Map<String, dynamic>? inProgressEntry;
    var allWatched = true;
    var anyRow = false;

    for (final p in paths) {
      final e = entryFor(root: p.$1, path: p.$2);
      if (e == null) {
        allWatched = false;
        continue;
      }
      anyRow = true;
      if (_entryCompleted(e)) continue;
      allWatched = false;
      if (_entryInProgress(e)) {
        if (inProgressEntry == null || _isNewer(e, inProgressEntry)) {
          inProgressEntry = e;
        }
      }
    }

    if (!anyRow) return WatchDisplayState.none;
    if (allWatched) {
      return const WatchDisplayState(kind: WatchDisplayKind.watched);
    }
    if (inProgressEntry != null) {
      return WatchDisplayState(
        kind: WatchDisplayKind.inProgress,
        progress: _entryProgress(inProgressEntry),
      );
    }
    return WatchDisplayState.none;
  }

  static List<(int root, String path)> _movieProgressPaths(
    Map<String, dynamic> item,
  ) {
    final root = playbackProgressRoot(item['root']);
    final out = <(int, String)>[];
    void addPath(String raw) {
      final p = normalizeCatalogRelPath(raw);
      if (p.isNotEmpty) out.add((root, p));
    }

    addPath('${item['path'] ?? ''}');
    final variants = item['_movieVariants'];
    if (variants is List) {
      for (final v in variants) {
        if (v is Map) addPath('${v['path'] ?? ''}');
      }
    }
    return out;
  }

  static bool _isNewer(Map<String, dynamic> a, Map<String, dynamic> b) {
    final ta = '${a['updatedAt'] ?? ''}';
    final tb = '${b['updatedAt'] ?? ''}';
    return ta.compareTo(tb) > 0;
  }
}
