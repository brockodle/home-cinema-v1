import 'dart:io';

/// Linux Steam games expose `SteamAppId` / `SteamGameId` in `/proc/<pid>/environ`.
/// Returns true when any readable process matches [steamAppId].
bool anySteamAppProcessAlive(String steamAppId, {int? excludePid}) {
  final id = steamAppId.trim();
  if (id.isEmpty || !Platform.isLinux) return false;

  final needleApp = 'SteamAppId=$id';
  final needleGame = 'SteamGameId=$id';
  final self = excludePid ?? pid;

  try {
    for (final entity in Directory('/proc').listSync(followLinks: false)) {
      if (entity is! Directory) continue;
      final name = entity.path.split(Platform.pathSeparator).last;
      final procPid = int.tryParse(name);
      if (procPid == null || procPid == self) continue;
      final environPath = '${entity.path}/environ';
      try {
        final bytes = File(environPath).readAsBytesSync();
        if (_environContains(bytes, needleApp) ||
            _environContains(bytes, needleGame)) {
          return true;
        }
      } on FileSystemException {
        continue;
      } catch (_) {
        continue;
      }
    }
  } catch (_) {
    return false;
  }
  return false;
}

bool _environContains(List<int> bytes, String needle) {
  if (bytes.isEmpty || needle.isEmpty) return false;
  final n = needle.codeUnits;
  outer:
  for (var i = 0; i <= bytes.length - n.length; i++) {
    for (var j = 0; j < n.length; j++) {
      if (bytes[i + j] != n[j]) continue outer;
    }
    return true;
  }
  return false;
}
