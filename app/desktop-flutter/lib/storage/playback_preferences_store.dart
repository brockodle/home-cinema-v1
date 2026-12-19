import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../playback/playback_preferences.dart';

String _apiBaseSlug(String apiBase) {
  final trimmed = apiBase.trim().replaceAll(RegExp(r'/+$'), '');
  final slug = trimmed
      .replaceAll(RegExp(r'[^a-zA-Z0-9]+'), '_')
      .replaceAll(RegExp(r'_+'), '_')
      .replaceAll(RegExp(r'^_|_$'), '');
  if (slug.isEmpty) return 'default';
  return slug.length > 80 ? slug.substring(0, 80) : slug;
}

Future<File> _prefsFile(String apiBase) async {
  final dir = await getApplicationSupportDirectory();
  final slug = _apiBaseSlug(apiBase);
  return File('${dir.path}/playback_preferences_$slug.json');
}

/// Persists [PlaybackPreferences] per stable catalog key (TMDB movie or path).
class PlaybackPreferencesStore {
  PlaybackPreferencesStore(this.apiBase);

  final String apiBase;

  Future<Map<String, dynamic>> _readRoot() async {
    try {
      final f = await _prefsFile(apiBase);
      if (!await f.exists()) return {};
      final j = jsonDecode(await f.readAsString());
      if (j is Map<String, dynamic>) return j;
      if (j is Map) return Map<String, dynamic>.from(j);
      return {};
    } catch (_) {
      return {};
    }
  }

  Future<void> _writeRoot(Map<String, dynamic> root) async {
    final f = await _prefsFile(apiBase);
    await f.writeAsString(jsonEncode(root));
  }

  Future<PlaybackPreferences?> load(String stableKey) async {
    final root = await _readRoot();
    final entry = root[stableKey];
    if (entry is! Map) return null;
    final m = entry is Map<String, dynamic>
        ? entry
        : Map<String, dynamic>.from(entry);
    if (m.isEmpty) return null;
    return PlaybackPreferences.fromJson(m);
  }

  Future<PlaybackPreferences?> loadForItem(Map<String, dynamic> item) async {
    final direct = await load(playbackPreferencesStableKey(item));
    if (direct != null) return direct;
    final showKey = playbackPreferencesTvShowStableKey(item);
    if (showKey == null) return null;
    final inherited = await load(showKey);
    if (inherited == null || !inherited.subtitlesUseSubdlOverlay) {
      return null;
    }
    return const PlaybackPreferences(subtitleDelivery: SubtitleDelivery.subdl);
  }

  Future<void> save(
    String stableKey,
    PlaybackPreferences prefs,
  ) async {
    final root = await _readRoot();
    final json = prefs.toJson();
    if (json.isEmpty) {
      root.remove(stableKey);
    } else {
      root[stableKey] = json;
    }
    await _writeRoot(root);
  }

  Future<void> saveForItem(
    Map<String, dynamic> item,
    PlaybackPreferences prefs,
  ) =>
      save(playbackPreferencesStableKey(item), prefs);
}
