import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../catalog/metadata_rematch_dialog.dart';

/// Persisted playback/source errors for music catalog rows (missing file, HTTP 502, etc.).
class MusicErroredTrackEntry {
  const MusicErroredTrackEntry({
    required this.root,
    required this.path,
    required this.reason,
    required this.updatedAt,
  });

  final int root;
  final String path;
  final String reason;
  final String updatedAt;

  Map<String, dynamic> toJson() => {
        'root': root,
        'path': path,
        'reason': reason,
        'updatedAt': updatedAt,
      };

  static MusicErroredTrackEntry? fromJson(Map<String, dynamic> j) {
    final root = j['root'];
    final path = j['path'];
    if (root is! int && root is! num) return null;
    if (path is! String || path.trim().isEmpty) return null;
    return MusicErroredTrackEntry(
      root: root is int ? root : root.toInt(),
      path: normalizeCatalogRelPath(path),
      reason: '${j['reason'] ?? ''}'.trim(),
      updatedAt: '${j['updatedAt'] ?? ''}'.trim(),
    );
  }
}

String musicErroredTrackKey(int root, String path) {
  final p = normalizeCatalogRelPath(path);
  return '$root|$p';
}

class MusicErroredTracksStore {
  MusicErroredTracksStore({required this.apiBase});

  final String apiBase;

  final ValueNotifier<int> revision = ValueNotifier<int>(0);

  Map<String, MusicErroredTrackEntry> _entries = {};
  bool _loaded = false;

  Future<File> _file() async {
    final dir = await getApplicationSupportDirectory();
    final slug = apiBase
        .trim()
        .replaceAll(RegExp(r'/+$'), '')
        .replaceAll(RegExp(r'[^a-zA-Z0-9]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_|_$'), '');
    final safe = slug.isEmpty ? 'default' : slug;
    return File('${dir.path}/music_errored_tracks_$safe.json');
  }

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final file = await _file();
      final raw = await file.readAsString();
      final j = jsonDecode(raw);
      if (j is Map) {
        final next = <String, MusicErroredTrackEntry>{};
        for (final e in j.values) {
          if (e is! Map) continue;
          final entry = MusicErroredTrackEntry.fromJson(
            Map<String, dynamic>.from(e),
          );
          if (entry == null) continue;
          next[musicErroredTrackKey(entry.root, entry.path)] = entry;
        }
        _entries = next;
      }
    } catch (_) {
      _entries = {};
    }
    revision.value++;
  }

  Future<void> _persist() async {
    final map = <String, dynamic>{};
    for (final e in _entries.values) {
      map[musicErroredTrackKey(e.root, e.path)] = e.toJson();
    }
    final file = await _file();
    await file.writeAsString(jsonEncode(map), flush: true);
    revision.value++;
  }

  bool isErrored(int root, String path) {
    return _entries.containsKey(musicErroredTrackKey(root, path));
  }

  String? reasonFor(int root, String path) {
    return _entries[musicErroredTrackKey(root, path)]?.reason;
  }

  Future<void> markErrored(
    int root,
    String path, {
    String reason = 'playback_failed',
  }) async {
    await ensureLoaded();
    final norm = normalizeCatalogRelPath(path);
    if (norm.isEmpty) return;
    final key = musicErroredTrackKey(root, norm);
    _entries[key] = MusicErroredTrackEntry(
      root: root,
      path: norm,
      reason: reason.trim().isNotEmpty ? reason.trim() : 'playback_failed',
      updatedAt: DateTime.now().toIso8601String(),
    );
    await _persist();
  }

  Future<void> clear(int root, String path) async {
    await ensureLoaded();
    final key = musicErroredTrackKey(root, path);
    if (!_entries.containsKey(key)) return;
    _entries.remove(key);
    await _persist();
  }

  Future<void> clearAll() async {
    await ensureLoaded();
    if (_entries.isEmpty) return;
    _entries = {};
    await _persist();
  }
}

final Map<String, MusicErroredTracksStore> _storesByApiBase = {};

MusicErroredTracksStore musicErroredTracksStoreFor(String apiBase) {
  final base = apiBase.trim();
  return _storesByApiBase.putIfAbsent(
    base,
    () => MusicErroredTracksStore(apiBase: base),
  );
}
