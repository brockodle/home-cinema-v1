import 'dart:io';

import '../config.dart';
import 'install_env.dart';

/// Effective Immich API key: env / install .env → dart-define → secure store cache.
String immichApiKeyFromEnv() {
  final env = installEnvLookup('IMMICH_API_KEY');
  if (env.isNotEmpty) return env;
  const fromDefine = String.fromEnvironment(
    'IMMICH_API_KEY',
    defaultValue: '',
  );
  if (fromDefine.isNotEmpty) return fromDefine.trim();
  return Platform.environment['IMMICH_API_KEY']?.trim() ?? '';
}

/// Immich base URL from env / dart-define only (not settings override).
String immichBaseUrlFromEnv() {
  final env = installEnvLookup('IMMICH_BASE_URL');
  if (env.isNotEmpty) {
    return _normalizeImmichBase(env);
  }
  const fromDefine = String.fromEnvironment(
    'IMMICH_BASE_URL',
    defaultValue: '',
  );
  if (fromDefine.isNotEmpty) {
    return _normalizeImmichBase(fromDefine);
  }
  final platform = Platform.environment['IMMICH_BASE_URL']?.trim() ?? '';
  if (platform.isNotEmpty) return _normalizeImmichBase(platform);
  return '';
}

/// Derive `{scheme}://{host}[:port]/api` from the Home Cinema API origin.
///
/// Immich is reached at the same origin (Home Cinema proxies `/api/*` to the
/// Immich container — see `IMMICH_UPSTREAM_URL` on the server).
String deriveImmichBaseFromHomeCinema(String homeCinemaBase) {
  final trimmed = homeCinemaBase.trim().replaceAll(RegExp(r'/+$'), '');
  if (trimmed.isEmpty) return '';
  final origin = trimmed.split('/api').first;
  final uri = Uri.parse(origin);
  if (!uri.hasScheme || uri.host.isEmpty) return '';
  final portPart = uri.hasPort ? ':${uri.port}' : '';
  return '${uri.scheme}://${uri.host}$portPart/api';
}

String _normalizeImmichBase(String raw) {
  var s = raw.trim().replaceAll(RegExp(r'/+$'), '');
  if (s.isEmpty) return '';
  if (!s.endsWith('/api')) {
    s = '$s/api';
  }
  return s;
}

/// Resolve Immich API base: override → env → derive from [homecinemaBaseUrl].
String resolveImmichBaseUrl({
  String? settingsOverride,
  String homeCinemaBase = '',
}) {
  final fromSettings = (settingsOverride ?? '').trim();
  if (fromSettings.isNotEmpty) return _normalizeImmichBase(fromSettings);
  final fromEnv = immichBaseUrlFromEnv();
  if (fromEnv.isNotEmpty) return fromEnv;
  final hc = homeCinemaBase.isNotEmpty ? homeCinemaBase : homecinemaBaseUrl();
  return deriveImmichBaseFromHomeCinema(hc);
}

bool photosConfiguredWithKey(String? apiKey) =>
    (apiKey ?? immichApiKeyFromEnv()).trim().isNotEmpty;
