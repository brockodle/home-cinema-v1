import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

const _apiKeyStorageKey = 'immich_api_key';

/// Persists Immich API key (secure) and optional base URL override (JSON).
class ImmichSettingsStore {
  ImmichSettingsStore({FlutterSecureStorage? secureStorage})
      : _secure = secureStorage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(encryptedSharedPreferences: true),
            );

  final FlutterSecureStorage _secure;

  String? _cachedApiKey;
  String? _cachedBaseUrlOverride;
  bool _loaded = false;

  String? get cachedApiKey => _cachedApiKey;
  String? get cachedBaseUrlOverride => _cachedBaseUrlOverride;
  bool get isLoaded => _loaded;

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    try {
      _cachedApiKey = await _secure.read(key: _apiKeyStorageKey);
    } catch (_) {
      _cachedApiKey = null;
    }
    _cachedBaseUrlOverride = await _readBaseUrlOverride();
    _loaded = true;
  }

  Future<File> _prefsFile() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/immich_settings.json');
  }

  Future<String?> _readBaseUrlOverride() async {
    try {
      final f = await _prefsFile();
      if (!await f.exists()) return null;
      final j = jsonDecode(await f.readAsString());
      if (j is! Map) return null;
      final raw = j['baseUrlOverride'];
      if (raw is! String) return null;
      final t = raw.trim();
      return t.isEmpty ? null : t;
    } catch (_) {
      return null;
    }
  }

  Future<void> saveApiKey(String key) async {
    final trimmed = key.trim();
    if (trimmed.isEmpty) {
      await _secure.delete(key: _apiKeyStorageKey);
      _cachedApiKey = null;
    } else {
      await _secure.write(key: _apiKeyStorageKey, value: trimmed);
      _cachedApiKey = trimmed;
    }
    _loaded = true;
  }

  Future<void> saveBaseUrlOverride(String? override) async {
    final trimmed = override?.trim() ?? '';
    final f = await _prefsFile();
    if (trimmed.isEmpty) {
      _cachedBaseUrlOverride = null;
      if (await f.exists()) {
        await f.writeAsString(jsonEncode({'baseUrlOverride': null}));
      }
      return;
    }
    _cachedBaseUrlOverride = trimmed;
    await f.writeAsString(jsonEncode({'baseUrlOverride': trimmed}));
  }

  Future<void> clearAll() async {
    await _secure.delete(key: _apiKeyStorageKey);
    _cachedApiKey = null;
    _cachedBaseUrlOverride = null;
    final f = await _prefsFile();
    if (await f.exists()) await f.delete();
    _loaded = true;
  }
}
