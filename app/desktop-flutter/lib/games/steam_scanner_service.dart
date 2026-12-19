import 'dart:io';

import '../config/install_env.dart';
import 'games_models.dart';
import 'steam_vdf_parser.dart';

List<String> steamLibraryPathsFromEnv() {
  loadInstallEnv();
  final raw = installEnvLookup('STEAM_LIBRARY_PATHS');
  if (raw.isEmpty) {
    final home = Platform.environment['HOME'] ?? '';
    if (home.isNotEmpty) {
      return [pJoin(home, '.local', 'share', 'Steam')];
    }
    return [];
  }
  return raw
      .split(RegExp(r'[;,]'))
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();
}

String pJoin(String a, String b, [String? c, String? d]) {
  var path = '$a${Platform.pathSeparator}$b';
  if (c != null) path += '${Platform.pathSeparator}$c';
  if (d != null) path += '${Platform.pathSeparator}$d';
  return path;
}

List<String> _parseLibraryPathsFromVdf(String libraryFoldersPath, String content) {
  final parsed = parseVdf(content);
  final root = vdfRootInner(parsed);
  final paths = <String>[];
  for (final val in root.values) {
    if (val is! Map<String, Object?>) continue;
    final folder = val as VdfObject;
    final p = vdfChildString(folder, 'path');
    if (p != null && p.isNotEmpty) paths.add(p);
  }
  if (paths.isEmpty) {
    paths.add(Directory(libraryFoldersPath).parent.path);
  }
  return paths;
}

List<String> _resolveSteamappsDirs(List<String> roots) {
  final dirs = <String>{};
  for (final root in roots) {
    final trimmed = root.trim();
    if (trimmed.isEmpty) continue;
    final base = Directory(trimmed).absolute.path;
    if (base.endsWith('${Platform.pathSeparator}steamapps')) {
      dirs.add(base);
      continue;
    }
    dirs.add(pJoin(base, 'steamapps'));
    if (base.endsWith('${Platform.pathSeparator}Steam')) {
      dirs.add(pJoin(base, 'steamapps'));
    }
  }
  return dirs.toList();
}

Future<GameInstalledRow?> _parseAppManifest(
  String manifestPath,
  String libraryFolder,
) async {
  final raw = await File(manifestPath).readAsString();
  final parsed = parseVdf(raw);
  final state = vdfRootInner(parsed);
  final appid = vdfChildString(state, 'appid');
  final name = vdfChildString(state, 'name');
  final installdir = vdfChildString(state, 'installdir');
  if (appid == null || installdir == null) return null;
  final stateFlagsRaw = vdfChildString(state, 'StateFlags');
  final stateFlags = stateFlagsRaw != null ? int.tryParse(stateFlagsRaw) : null;
  final steamapps = pJoin(libraryFolder, 'steamapps');
  final installPath = pJoin(steamapps, 'common', installdir);
  return GameInstalledRow(
    steamAppId: appid,
    name: name?.trim().isNotEmpty == true ? name!.trim() : 'Steam $appid',
    installDir: installdir,
    installPath: installPath,
    libraryFolder: libraryFolder,
    stateFlags: stateFlags,
  );
}

class SteamScanSummary {
  SteamScanSummary({
    this.librariesFound = 0,
    this.manifestsParsed = 0,
    this.manifestsSkipped = 0,
    List<String>? errors,
  }) : errors = errors ?? <String>[];

  int librariesFound;
  int manifestsParsed;
  int manifestsSkipped;
  final List<String> errors;
}

class SteamScannerService {
  Future<({List<GameInstalledRow> rows, SteamScanSummary summary})> scan({
    List<String>? extraRoots,
  }) async {
    final summary = SteamScanSummary();
    final envRoots = steamLibraryPathsFromEnv();
    final roots = [...envRoots, ...?extraRoots];
    final steamappsDirs = _resolveSteamappsDirs(roots);
    final seenAppIds = <String>{};
    final rows = <GameInstalledRow>[];

    for (final steamappsDir in steamappsDirs) {
      final libraryFolders = pJoin(steamappsDir, 'libraryfolders.vdf');
      var scanDirs = [steamappsDir];
      final lf = File(libraryFolders);
      if (await lf.exists()) {
        try {
          final content = await lf.readAsString();
          final libPaths = _parseLibraryPathsFromVdf(libraryFolders, content);
          scanDirs = libPaths.map((p) => pJoin(p, 'steamapps')).toList();
          summary.librariesFound += libPaths.length;
        } catch (e) {
          summary.errors.add('libraryfolders.vdf: $e');
          summary.librariesFound++;
        }
      } else {
        summary.librariesFound++;
      }

      final uniqueDirs = scanDirs.map((d) => Directory(d).absolute.path).toSet();
      for (final dir in uniqueDirs) {
        final dirFile = Directory(dir);
        if (!await dirFile.exists()) {
          summary.errors.add('steamapps missing: $dir');
          continue;
        }
        await for (final entity in dirFile.list()) {
          if (entity is! File) continue;
          final name = entity.uri.pathSegments.last;
          if (!RegExp(r'^appmanifest_\d+\.acf$', caseSensitive: false)
              .hasMatch(name)) {
            continue;
          }
          try {
            final row = await _parseAppManifest(
              entity.path,
              Directory(dir).parent.path,
            );
            if (row != null) {
              if (!seenAppIds.contains(row.steamAppId)) {
                seenAppIds.add(row.steamAppId);
                rows.add(row);
              }
              summary.manifestsParsed++;
            } else {
              summary.manifestsSkipped++;
            }
          } catch (e) {
            summary.manifestsSkipped++;
            summary.errors.add('$name: $e');
          }
        }
      }
    }
    return (rows: rows, summary: summary);
  }
}
