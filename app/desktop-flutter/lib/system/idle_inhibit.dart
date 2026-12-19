import 'dart:async';
import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

/// Prevents screen blanking / system idle while video playback (or similar) is active.
///
/// Holders are reference-counted by [tag]. Inhibit is active when the app is in
/// the foreground and at least one holder is registered.
///
/// On Linux desktop, "foreground" means not [AppLifecycleState.hidden] /
/// [AppLifecycleState.detached]. Mere [AppLifecycleState.inactive] (unfocused
/// window) must **not** drop inhibit — otherwise the monitor sleeps mid-video.
class IdleInhibit {
  IdleInhibit._();

  static final IdleInhibit instance = IdleInhibit._();

  final Set<String> _holders = {};
  bool _appInForeground = true;
  bool _enabled = false;
  _IdleInhibitBackend? _backend;
  Future<void> _syncChain = Future.value();
  int _syncGen = 0;

  @visibleForTesting
  void resetForTest() {
    _holders.clear();
    _appInForeground = true;
    _enabled = false;
    _backend = null;
    _syncChain = Future.value();
    _syncGen = 0;
  }

  /// Clears all holders and disables inhibit (app shutdown safety).
  Future<void> shutdown() async {
    _holders.clear();
    _appInForeground = false;
    await _sync();
  }

  void setAppInForeground(bool inForeground) {
    if (_appInForeground == inForeground) return;
    _appInForeground = inForeground;
    unawaited(_sync());
  }

  /// Map Flutter lifecycle → whether playback may keep the display awake.
  ///
  /// Only [hidden]/[detached] clear the hold. [inactive]/[paused] stay awake
  /// so an unfocused player window does not let the monitor sleep.
  void setFromAppLifecycle(AppLifecycleState state) {
    final inForeground = switch (state) {
      AppLifecycleState.resumed ||
      AppLifecycleState.inactive ||
      AppLifecycleState.paused =>
        true,
      AppLifecycleState.hidden || AppLifecycleState.detached => false,
    };
    setAppInForeground(inForeground);
  }

  void acquire(String tag) {
    if (_holders.add(tag)) {
      unawaited(_sync());
    }
  }

  void release(String tag) {
    if (_holders.remove(tag)) {
      unawaited(_sync());
    }
  }

  @visibleForTesting
  bool get shouldInhibitForTest => _appInForeground && _holders.isNotEmpty;

  Future<void> _sync() {
    final gen = ++_syncGen;
    _syncChain = _syncChain.catchError((_) {}).then((_) async {
      if (gen != _syncGen) return;
      final want = _appInForeground && _holders.isNotEmpty;
      if (want == _enabled) return;
      _backend ??= _createBackend();
      if (want) {
        await _backend!.enable();
      } else {
        await _backend!.disable();
      }
      if (gen != _syncGen) return;
      _enabled = want;
    });
    return _syncChain;
  }

  _IdleInhibitBackend _createBackend() {
    if (!kIsWeb && Platform.isLinux) {
      return _LinuxIdleInhibitBackend();
    }
    return _WakelockIdleInhibitBackend();
  }
}

abstract class _IdleInhibitBackend {
  Future<void> enable();
  Future<void> disable();
}

class _WakelockIdleInhibitBackend implements _IdleInhibitBackend {
  @override
  Future<void> enable() => WakelockPlus.enable();

  @override
  Future<void> disable() => WakelockPlus.disable();
}

/// Tries several D-Bus inhibit paths (any one succeeding is sufficient):
///  1. org.gnome.SessionManager.Inhibit  (GNOME)
///  2. org.freedesktop.ScreenSaver.Inhibit  (KDE/kwin, XFCE, MATE, …)
///  3. org.freedesktop.PowerManagement.Inhibit  (KDE PowerDevil sleep)
///  4. org.kde.Solid.PowerManagement.PolicyAgent  (KDE sleep + screen)
///  5. org.freedesktop.portal.Inhibit  (XDG Desktop Portal)
/// WakelockPlus is always called as a final fallback layer.
///
/// While enabled, also pokes [SimulateUserActivity] periodically — some KDE
/// Wayland builds honor that more reliably for monitor DPMS than Inhibit alone.
class _LinuxIdleInhibitBackend implements _IdleInhibitBackend {
  static const _tag = '[IdleInhibit]';

  DBusClient? _client;

  DBusRemoteObject? _gnomeSession;
  int? _gnomeCookie;

  DBusRemoteObject? _fdoScreenSaver;
  int? _fdoCookie;

  DBusRemoteObject? _powerInhibit;
  int? _powerCookie;

  DBusRemoteObject? _kdePolicy;
  int? _kdePolicyCookie;

  DBusRemoteObject? _xdgPortal;
  DBusObjectPath? _xdgRequestPath;
  static int _xdgRequestCounter = 0;

  Timer? _activityHeartbeat;

  DBusClient _sessionBus() => _client ??= DBusClient.session();

  // -- org.gnome.SessionManager -----------------------------------------------

  Future<bool> _gnomeInhibit() async {
    try {
      _gnomeSession ??= DBusRemoteObject(
        _sessionBus(),
        name: 'org.gnome.SessionManager',
        path: DBusObjectPath('/org/gnome/SessionManager'),
      );
      final response = await _gnomeSession!.callMethod(
        'org.gnome.SessionManager',
        'Inhibit',
        [
          DBusString('Home Cinema'),
          DBusUint32(0),
          DBusString('Video playback'),
          DBusUint32(12), // idle blanking + auto suspend
        ],
        replySignature: DBusSignature.uint32,
      );
      _gnomeCookie = response.returnValues.single.asUint32();
      debugPrint(
        '$_tag GNOME SessionManager inhibit acquired (cookie=$_gnomeCookie)',
      );
      return true;
    } catch (e) {
      debugPrint('$_tag GNOME SessionManager inhibit failed: $e');
      return false;
    }
  }

  Future<void> _gnomeUninhibit() async {
    if (_gnomeCookie == null || _gnomeSession == null) return;
    try {
      await _gnomeSession!.callMethod(
        'org.gnome.SessionManager',
        'Uninhibit',
        [DBusUint32(_gnomeCookie!)],
        replySignature: DBusSignature.empty,
      );
      debugPrint('$_tag GNOME SessionManager inhibit released');
    } catch (e) {
      debugPrint('$_tag GNOME SessionManager uninhibit failed: $e');
    }
    _gnomeCookie = null;
  }

  // -- org.freedesktop.ScreenSaver --------------------------------------------

  Future<bool> _fdoInhibit() async {
    for (final path in [
      '/org/freedesktop/ScreenSaver',
      '/ScreenSaver',
    ]) {
      try {
        final obj = DBusRemoteObject(
          _sessionBus(),
          name: 'org.freedesktop.ScreenSaver',
          path: DBusObjectPath(path),
        );
        final response = await obj.callMethod(
          'org.freedesktop.ScreenSaver',
          'Inhibit',
          [
            DBusString('Home Cinema'),
            DBusString('Video playback'),
          ],
          replySignature: DBusSignature.uint32,
        );
        _fdoScreenSaver = obj;
        _fdoCookie = response.returnValues.single.asUint32();
        debugPrint(
          '$_tag freedesktop ScreenSaver inhibit acquired '
          '(path=$path cookie=$_fdoCookie)',
        );
        return true;
      } catch (e) {
        debugPrint('$_tag freedesktop ScreenSaver inhibit failed ($path): $e');
      }
    }
    return false;
  }

  Future<void> _fdoUninhibit() async {
    if (_fdoCookie == null || _fdoScreenSaver == null) return;
    try {
      await _fdoScreenSaver!.callMethod(
        'org.freedesktop.ScreenSaver',
        'UnInhibit',
        [DBusUint32(_fdoCookie!)],
        replySignature: DBusSignature.empty,
      );
      debugPrint('$_tag freedesktop ScreenSaver inhibit released');
    } catch (e) {
      debugPrint('$_tag freedesktop ScreenSaver uninhibit failed: $e');
    }
    _fdoCookie = null;
  }

  Future<void> _simulateUserActivity() async {
    final obj = _fdoScreenSaver ??
        DBusRemoteObject(
          _sessionBus(),
          name: 'org.freedesktop.ScreenSaver',
          path: DBusObjectPath('/org/freedesktop/ScreenSaver'),
        );
    try {
      await obj.callMethod(
        'org.freedesktop.ScreenSaver',
        'SimulateUserActivity',
        [],
        replySignature: DBusSignature.empty,
      );
    } catch (_) {
      /* optional; kwin may not implement it */
    }
  }

  // -- org.freedesktop.PowerManagement.Inhibit (KDE PowerDevil) ---------------

  Future<bool> _powerInhibitAcquire() async {
    try {
      _powerInhibit ??= DBusRemoteObject(
        _sessionBus(),
        name: 'org.freedesktop.PowerManagement.Inhibit',
        path: DBusObjectPath('/org/freedesktop/PowerManagement/Inhibit'),
      );
      final response = await _powerInhibit!.callMethod(
        'org.freedesktop.PowerManagement.Inhibit',
        'Inhibit',
        [
          DBusString('Home Cinema'),
          DBusString('Video playback'),
        ],
        replySignature: DBusSignature.uint32,
      );
      _powerCookie = response.returnValues.single.asUint32();
      debugPrint(
        '$_tag PowerManagement inhibit acquired (cookie=$_powerCookie)',
      );
      return true;
    } catch (e) {
      debugPrint('$_tag PowerManagement inhibit failed: $e');
      return false;
    }
  }

  Future<void> _powerUninhibit() async {
    if (_powerCookie == null || _powerInhibit == null) return;
    try {
      await _powerInhibit!.callMethod(
        'org.freedesktop.PowerManagement.Inhibit',
        'UnInhibit',
        [DBusUint32(_powerCookie!)],
        replySignature: DBusSignature.empty,
      );
      debugPrint('$_tag PowerManagement inhibit released');
    } catch (e) {
      debugPrint('$_tag PowerManagement uninhibit failed: $e');
    }
    _powerCookie = null;
  }

  // -- org.kde.Solid.PowerManagement.PolicyAgent ------------------------------

  Future<bool> _kdePolicyInhibit() async {
    try {
      _kdePolicy ??= DBusRemoteObject(
        _sessionBus(),
        name: 'org.kde.Solid.PowerManagement.PolicyAgent',
        path: DBusObjectPath('/org/kde/Solid/PowerManagement/PolicyAgent'),
      );
      // flags: 1 = Sleep, 2 = Screen → 3 = both
      final response = await _kdePolicy!.callMethod(
        'org.kde.Solid.PowerManagement.PolicyAgent',
        'AddInhibition',
        [
          DBusUint32(3),
          DBusString('Home Cinema'),
          DBusString('Video playback'),
        ],
        replySignature: DBusSignature.uint32,
      );
      _kdePolicyCookie = response.returnValues.single.asUint32();
      debugPrint(
        '$_tag KDE PolicyAgent inhibit acquired (cookie=$_kdePolicyCookie)',
      );
      return true;
    } catch (e) {
      debugPrint('$_tag KDE PolicyAgent inhibit failed: $e');
      return false;
    }
  }

  Future<void> _kdePolicyUninhibit() async {
    if (_kdePolicyCookie == null || _kdePolicy == null) return;
    try {
      await _kdePolicy!.callMethod(
        'org.kde.Solid.PowerManagement.PolicyAgent',
        'ReleaseInhibition',
        [DBusUint32(_kdePolicyCookie!)],
        replySignature: DBusSignature.empty,
      );
      debugPrint('$_tag KDE PolicyAgent inhibit released');
    } catch (e) {
      debugPrint('$_tag KDE PolicyAgent uninhibit failed: $e');
    }
    _kdePolicyCookie = null;
  }

  // -- org.freedesktop.portal.Inhibit -----------------------------------------

  Future<bool> _portalInhibit() async {
    try {
      _xdgPortal ??= DBusRemoteObject(
        _sessionBus(),
        name: 'org.freedesktop.portal.Desktop',
        path: DBusObjectPath('/org/freedesktop/portal/desktop'),
      );
      final token = 'homecinema_idle_${_xdgRequestCounter++}';
      final response = await _xdgPortal!.callMethod(
        'org.freedesktop.portal.Inhibit',
        'Inhibit',
        [
          DBusString(''),
          // flags: 4 = suspend, 8 = idle
          DBusUint32(4 | 8),
          DBusDict.stringVariant({
            'handle_token': DBusString(token),
            'reason': DBusString('Video playback'),
          }),
        ],
        replySignature: DBusSignature('o'),
      );
      _xdgRequestPath = response.returnValues.single.asObjectPath();
      debugPrint('$_tag XDG Portal inhibit acquired (request=$_xdgRequestPath)');
      return true;
    } catch (e) {
      debugPrint('$_tag XDG Portal inhibit failed: $e');
      return false;
    }
  }

  Future<void> _portalUninhibit() async {
    if (_xdgRequestPath == null) return;
    try {
      final req = DBusRemoteObject(
        _sessionBus(),
        name: 'org.freedesktop.portal.Desktop',
        path: _xdgRequestPath!,
      );
      await req.callMethod(
        'org.freedesktop.portal.Request',
        'Close',
        [],
        replySignature: DBusSignature.empty,
      );
      debugPrint('$_tag XDG Portal inhibit released');
    } catch (e) {
      debugPrint('$_tag XDG Portal uninhibit failed: $e');
    }
    _xdgRequestPath = null;
  }

  void _startActivityHeartbeat() {
    _activityHeartbeat?.cancel();
    unawaited(_simulateUserActivity());
    _activityHeartbeat = Timer.periodic(const Duration(seconds: 45), (_) {
      unawaited(_simulateUserActivity());
    });
  }

  void _stopActivityHeartbeat() {
    _activityHeartbeat?.cancel();
    _activityHeartbeat = null;
  }

  // -- Backend API ------------------------------------------------------------

  @override
  Future<void> enable() async {
    final results = await Future.wait([
      if (_gnomeCookie == null) _gnomeInhibit(),
      if (_fdoCookie == null) _fdoInhibit(),
      if (_powerCookie == null) _powerInhibitAcquire(),
      if (_kdePolicyCookie == null) _kdePolicyInhibit(),
      if (_xdgRequestPath == null) _portalInhibit(),
    ]);
    final anyDbus = results.any((ok) => ok);
    if (!anyDbus) {
      debugPrint(
        '$_tag all D-Bus inhibit paths failed, relying on WakelockPlus only',
      );
    }
    try {
      await WakelockPlus.enable();
    } catch (e) {
      debugPrint('$_tag WakelockPlus.enable failed: $e');
    }
    _startActivityHeartbeat();
  }

  @override
  Future<void> disable() async {
    _stopActivityHeartbeat();
    await Future.wait([
      _gnomeUninhibit(),
      _fdoUninhibit(),
      _powerUninhibit(),
      _kdePolicyUninhibit(),
      _portalUninhibit(),
    ]);
    try {
      await WakelockPlus.disable();
    } catch (e) {
      debugPrint('$_tag WakelockPlus.disable failed: $e');
    }
  }
}
