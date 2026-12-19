import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'dart_vlc_native_reset.dart';
import 'playback_route_tracker.dart';
import 'subtitle_x11_overlay.dart';

/// Native window-close → Dart teardown. GTK delete-event invokes
/// `prepareQuit` and waits for this handler before destroying FlView / VAAPI.
abstract final class AppQuit {
  AppQuit._();

  static const MethodChannel _channel =
      MethodChannel('homecinema/app_quit');

  static bool _registered = false;

  static void register() {
    if (_registered) return;
    _registered = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'prepareQuit') return null;
      await _prepareQuit();
      return null;
    });
  }

  static Future<void> _prepareQuit() async {
    try {
      playbackRouteTracker.playerLeaving.value = true;
    } catch (_) {}
    try {
      await SubtitleX11Overlay.release();
    } catch (_) {}
    // Force-release shared X11 sink regardless of owner token.
    try {
      await const MethodChannel('homecinema/vlc_x11_sink')
          .invokeMethod<void>('shutdown');
    } catch (_) {
      /* older binary */
    }
    try {
      await resetDartVlcNativePlayers();
    } catch (e) {
      debugPrint('[Home Cinema] prepareQuit PlayersReset failed: $e');
    }
    // Brief yield so setHWND(0) / VAAPI detach settles before GTK destroy.
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}
