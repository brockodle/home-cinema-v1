import 'package:flutter/foundation.dart';

import '../api/homecinema_client.dart';
import '../config.dart';
import 'auth_models.dart';
import 'auth_session_store.dart';

/// Desktop JWT session — mirrors RN AuthContext.
class AuthController extends ChangeNotifier {
  AuthController({
    AuthSessionStore? store,
    HomeCinemaClient? client,
  })  : _store = store ?? AuthSessionStore(),
        _client = client;

  final AuthSessionStore _store;
  HomeCinemaClient? _client;

  bool _ready = false;
  bool _busy = false;
  String? _token;
  AuthUser? _user;
  String? _error;
  bool _sessionExpired = false;
  bool _unauthorizedClearInFlight = false;

  bool get ready => _ready;
  bool get busy => _busy;
  bool get isAuthenticated => _token != null && _token!.isNotEmpty;
  String? get token => _token;
  AuthUser? get user => _user;
  String? get error => _error;
  /// True after a 401/403 cleared the session — login UI can show a hint.
  bool get sessionExpired => _sessionExpired;
  AuthSessionStore get store => _store;

  /// Effective API base: settings override → env / dart-define / default LAN.
  String effectiveBaseUrl() {
    final o = _store.cachedBaseUrlOverride?.trim();
    if (o != null && o.isNotEmpty) {
      return o.replaceAll(RegExp(r'/+$'), '');
    }
    return homecinemaBaseUrl();
  }

  void attachClient(HomeCinemaClient client) {
    _client = client;
  }

  Future<void> bootstrap() async {
    await _store.ensureLoaded();
    _token = _store.cachedToken;
    _user = _store.cachedUser;
    _ready = true;
    notifyListeners();

    final t = _token;
    final client = _client;
    if (t == null || t.isEmpty || client == null) return;

    try {
      final me = await client.authMe();
      _user = me;
      await _store.saveUser(me);
      notifyListeners();
    } on HomeCinemaHttpException catch (e) {
      if (e.isUnauthorized) {
        await clearLocal();
      }
    } catch (_) {
      /* keep cached session offline */
    }
  }

  Future<void> login(String email, String password) async {
    final client = _client;
    if (client == null) {
      throw StateError('HomeCinemaClient not attached');
    }
    _busy = true;
    _error = null;
    notifyListeners();
    try {
      final res = await client.authLogin(email.trim(), password);
      await _store.saveSession(res.token, res.user);
      _token = res.token;
      _user = res.user;
      _sessionExpired = false;
      notifyListeners();
    } on HomeCinemaHttpException catch (e) {
      _error = e.shortMessage;
      rethrow;
    } catch (e) {
      _error = '$e';
      rethrow;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<void> logout() async {
    final client = _client;
    try {
      await client?.authLogout();
    } catch (_) {}
    _sessionExpired = false;
    await clearLocal();
  }

  Future<void> clearLocal({bool sessionExpired = false}) async {
    await _store.clearSession();
    _token = null;
    _user = null;
    if (sessionExpired) _sessionExpired = true;
    _unauthorizedClearInFlight = false;
    notifyListeners();
  }

  Future<void> saveBaseUrlOverride(String? url) async {
    await _store.saveBaseUrlOverride(url);
    notifyListeners();
  }

  /// Called from [AuthInjectingClient] on 401/403 — debounced to one clear per burst.
  void handleUnauthorized() {
    if (_token == null || _unauthorizedClearInFlight) return;
    _unauthorizedClearInFlight = true;
    // ignore: discarded_futures
    clearLocal(sessionExpired: true);
  }
}
