import 'dart:io';

/// Keys loaded from an install `.env` when the packaged binary is launched
/// directly (without `deploy/bin/homecinema-app` sourcing env vars).
final Map<String, String> _installEnv = {};

bool installEnvLoaded = false;

/// Resolve install `.env` from `Platform.resolvedExecutable`:
/// `…/desktop/bundle/homecinema_desktop` → `…/.env`.
String? resolveInstallEnvFilePath() {
  try {
    final exe = Platform.resolvedExecutable;
    final bundleDir = File(exe).parent;
    final installDir = bundleDir.parent.parent;
    final envFile = File('${installDir.path}/.env');
    if (envFile.existsSync()) return envFile.path;
  } catch (_) {
    /* best-effort */
  }
  return null;
}

/// Parse `KEY=VALUE` lines (supports `#` comments and quoted values).
Map<String, String> parseInstallEnvText(String text) {
  final out = <String, String>{};
  for (final rawLine in text.split('\n')) {
    var line = rawLine.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    if (line.startsWith('export ')) {
      line = line.substring(7).trim();
    }
    final eq = line.indexOf('=');
    if (eq <= 0) continue;
    final key = line.substring(0, eq).trim();
    if (key.isEmpty) continue;
    var value = line.substring(eq + 1).trim();
    if (value.length >= 2) {
      final a = value[0];
      final b = value[value.length - 1];
      if ((a == '"' && b == '"') || (a == "'" && b == "'")) {
        value = value.substring(1, value.length - 1);
      }
    }
    out[key] = value;
  }
  return out;
}

/// Load install `.env` once; does not override [Platform.environment].
void loadInstallEnv({String? envFilePath}) {
  if (installEnvLoaded) return;
  installEnvLoaded = true;
  _installEnv.clear();

  final path = envFilePath ?? resolveInstallEnvFilePath();
  if (path == null) return;
  try {
    final file = File(path);
    if (!file.existsSync()) return;
    _installEnv.addAll(parseInstallEnvText(file.readAsStringSync()));
  } catch (_) {
    /* best-effort */
  }
}

/// Install `.env` value when not set in the process environment.
String installEnvLookup(String key) {
  final fromPlatform = Platform.environment[key];
  if (fromPlatform != null && fromPlatform.trim().isNotEmpty) {
    return fromPlatform;
  }
  return _installEnv[key]?.trim() ?? '';
}

/// Directory containing the loaded `.env` (for relative password file paths).
String? installEnvDirectory() {
  final path = resolveInstallEnvFilePath();
  if (path == null) return null;
  return File(path).parent.path;
}
