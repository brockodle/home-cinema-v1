import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

import 'auth_models.dart';

const _tokenKey = 'homecinema.auth.token';
const _userKey = 'homecinema.auth.user';

/// Persists JWT + user (secure) and optional API base URL override (JSON).
class AuthSessionStore {
  AuthSessionStore({FlutterSecureStorage? secureStorage})
      : _secure = secureStorage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(encryptedSharedPreferences: true),
            );

  final FlutterSecureStorage _secure;

  String? _cachedToken;
  AuthUser? _cachedUser;
  String? _cachedBaseUrlOverride;
  bool _loaded = false;

  String? get cachedToken => _cachedToken;
  AuthUser? get cachedUser => _cachedUser;
  String? get cachedBaseUrlOverride => _cachedBaseUrlOverride;
  bool get isLoaded => _loaded;

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    try {
      _cachedToken = await _secure.read(key: _tokenKey);
    } catch (_) {
      _cachedToken = null;
    }
    try {
      final raw = await _secure.read(key: _userKey);
      if (raw != null && raw.isNotEmpty) {
        final j = jsonDecode(raw);
        if (j is Map<String, dynamic>) {
          _cachedUser = AuthUser.fromJson(j);
        }
      }
    } catch (_) {
      _cachedUser = null;
    }
    _cachedBaseUrlOverride = await _readBaseUrlOverride();
    _loaded = true;
  }

  Future<File> _prefsFile() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/homecinema_auth_settings.json');
  }

  Future<String?> _readBaseUrlOverride() async {
    try {
      final f = await _prefsFile();
      if (!await f.exists()) return null;
      final j = jsonDecode(await f.readAsString());
      if (j is! Map) return null;
      final raw = j['baseUrlOverride'];
      if (raw is! String) return null;
      final t = raw.trim().replaceAll(RegExp(r'/+$'), '');
      return t.isEmpty ? null : t;
    } catch (_) {
      return null;
    }
  }

  Future<void> saveSession(String token, AuthUser user) async {
    final t = token.trim();
    await _secure.write(key: _tokenKey, value: t);
    await _secure.write(key: _userKey, value: jsonEncode(user.toJson()));
    _cachedToken = t;
    _cachedUser = user;
    _loaded = true;
  }

  Future<void> saveUser(AuthUser user) async {
    await _secure.write(key: _userKey, value: jsonEncode(user.toJson()));
    _cachedUser = user;
  }

  Future<void> saveBaseUrlOverride(String? override) async {
    final trimmed = (override ?? '').trim().replaceAll(RegExp(r'/+$'), '');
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

  Future<void> clearSession() async {
    try {
      await _secure.delete(key: _tokenKey);
    } catch (_) {}
    try {
      await _secure.delete(key: _userKey);
    } catch (_) {}
    _cachedToken = null;
    _cachedUser = null;
    _loaded = true;
  }
}
