import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../games/games_models.dart';

Future<File> _gamesCacheFile(String apiBase) async {
  final dir = await getApplicationSupportDirectory();
  final slug = apiBase
      .trim()
      .replaceAll(RegExp(r'/+$'), '')
      .replaceAll(RegExp(r'[^a-zA-Z0-9]+'), '_')
      .replaceAll(RegExp(r'_+'), '_')
      .replaceAll(RegExp(r'^_|_$'), '');
  final name = slug.isEmpty ? 'default' : slug.substring(0, slug.length.clamp(0, 80));
  return File('${dir.path}/games_library_$name.json');
}

class GamesLocalStore {
  GamesLocalStore(this.apiBase);

  final String apiBase;

  Future<List<GameLibraryItem>> read() async {
    try {
      final f = await _gamesCacheFile(apiBase);
      if (!await f.exists()) return [];
      final raw = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      final games = raw['games'];
      if (games is! List) return [];
      return games
          .whereType<Map>()
          .map((e) => GameLibraryItem.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> write(List<GameLibraryItem> games) async {
    final f = await _gamesCacheFile(apiBase);
    await f.parent.create(recursive: true);
    await f.writeAsString(
      jsonEncode({
        'updatedAt': DateTime.now().toUtc().toIso8601String(),
        'games': games.map((g) => g.toJsonMap()).toList(),
      }),
      flush: true,
    );
  }

  static List<GameLibraryItem> fromInstalledRows(
    List<GameInstalledRow> rows,
  ) {
    return rows
        .map(
          (r) => GameLibraryItem(
            steamAppId: r.steamAppId,
            name: r.name,
            title: r.name,
            installPath: r.installPath,
            installDir: r.installDir,
            libraryFolder: r.libraryFolder,
          ),
        )
        .toList()
      ..sort(
        (a, b) => a.title.compareTo(b.title),
      );
  }
}

bool gamesApiUnavailableError(Object e) {
  final s = e.toString();
  return s.contains('404') || s.contains('not_found');
}

const gamesApiUnavailableMessage =
    'Games API is not on the server yet. Rebuild and restart the Home Cinema '
    'server (npm run build in server/, then restart), then tap Retry.';
