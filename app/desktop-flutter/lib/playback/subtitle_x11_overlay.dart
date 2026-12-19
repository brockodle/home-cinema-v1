import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Native transparent subtitle layer stacked **above** the VAAPI VIDEO sink.
///
/// Flutter [OverlayEntry] / in-tree Stack captions sit under the sink and stay
/// invisible on SFTP/VAAPI — this channel paints cues on top of the picture.
class SubtitleX11Overlay {
  SubtitleX11Overlay._();

  static const MethodChannel _channel =
      MethodChannel('homecinema/subtitle_x11_overlay');

  static bool get isSupported =>
      !kIsWeb && Platform.isLinux;

  static String? _lastText;
  static int? _lastX;
  static int? _lastY;
  static int? _lastW;
  static int? _lastH;
  static bool? _lastVisible;

  static Future<void> setVisible(bool visible) async {
    if (!isSupported) return;
    if (_lastVisible == visible) return;
    _lastVisible = visible;
    try {
      await _channel.invokeMethod<void>('setVisible', {'visible': visible});
    } catch (e) {
      debugPrint('[Home Cinema] SubtitleX11Overlay.setVisible failed: $e');
    }
  }

  static Future<void> setRect({
    required int x,
    required int y,
    required int w,
    required int h,
  }) async {
    if (!isSupported) return;
    if (_lastX == x && _lastY == y && _lastW == w && _lastH == h) return;
    _lastX = x;
    _lastY = y;
    _lastW = w;
    _lastH = h;
    try {
      await _channel.invokeMethod<void>('setRect', {
        'x': x,
        'y': y,
        'w': w,
        'h': h,
      });
    } catch (e) {
      debugPrint('[Home Cinema] SubtitleX11Overlay.setRect failed: $e');
    }
  }

  static Future<void> setText(String text) async {
    if (!isSupported) return;
    if (_lastText == text) return;
    _lastText = text;
    try {
      await _channel.invokeMethod<void>('setText', {'text': text});
    } catch (e) {
      debugPrint('[Home Cinema] SubtitleX11Overlay.setText failed: $e');
    }
  }

  /// Wipe glyphs only — keeps the native window mapped (no VAAPI blink).
  static Future<void> clear() async {
    if (!isSupported) return;
    _lastText = null;
    _lastVisible = false;
    try {
      await _channel.invokeMethod<void>('clear');
    } catch (_) {}
  }

  /// Unmap the overlay when leaving the player (browse UI must not stay covered).
  static Future<void> release() async {
    if (!isSupported) return;
    _lastText = null;
    _lastVisible = false;
    _lastX = _lastY = _lastW = _lastH = null;
    try {
      await _channel.invokeMethod<void>('release');
    } catch (_) {}
  }
}
