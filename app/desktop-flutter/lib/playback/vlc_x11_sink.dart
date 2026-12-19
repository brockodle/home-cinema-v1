import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';

/// Physical chrome bands above/below the VAAPI sink (sink is above FlView).
/// Sized for logo row + dense transport without RenderFlex overflow stripes.
const double kX11ChromeGutterTop = 88;
const double kX11ChromeGutterBottom = 92;
const double kX11ChromeGutterMinTop = 72;

/// Chrome band sizes for physical X11 VIDEO sink gutters (inset [setRect]).
///
/// libVLC/VAAPI ignores XShape; Dart insets the sink rect so Flutter chrome
/// shows in the uncovered FlView bands. When [paneHeight] is short (split view
/// / small windows), shrink chrome so the picture keeps most of the pane — but
/// never shrink the **top** band below [minTop] while space remains.
EdgeInsets clampX11ChromeInsets({
  required double wantTop,
  required double wantBottom,
  required double paneHeight,
  double minPictureHeight = 300,
  double minTop = 96,
}) {
  if (paneHeight <= 0) {
    return EdgeInsets.only(top: wantTop, bottom: wantBottom);
  }
  final want = wantTop + wantBottom;
  if (want <= 0) return EdgeInsets.zero;
  final floor = minPictureHeight < paneHeight * 0.65
      ? paneHeight * 0.65
      : minPictureHeight;
  final maxChrome = (paneHeight - floor).clamp(0.0, paneHeight);
  if (want <= maxChrome) {
    return EdgeInsets.only(top: wantTop, bottom: wantBottom);
  }
  if (maxChrome <= 0) return EdgeInsets.zero;
  // Steal from the transport band first; keep top chrome ≥ minTop when possible.
  final topUse = maxChrome >= minTop
      ? wantTop.clamp(minTop, maxChrome)
      : maxChrome.clamp(0.0, wantTop);
  final bottomUse = (maxChrome - topUse).clamp(0.0, wantBottom);
  return EdgeInsets.only(top: topUse, bottom: bottomUse);
}

/// Stable VAAPI chrome gutters — never tied to chrome auto-hide visibility.
EdgeInsets stableX11ChromeGutters({
  required double paneHeight,
  double wantTop = kX11ChromeGutterTop,
  double wantBottom = kX11ChromeGutterBottom,
  double minTop = kX11ChromeGutterMinTop,
}) {
  return clampX11ChromeInsets(
    wantTop: wantTop,
    wantBottom: wantBottom,
    paneHeight: paneHeight,
    minTop: minTop,
  );
}

/// Linux X11 VIDEO window for libVLC VAAPI (`set_xwindow`).
///
/// Hardware decode/display above FlView. Chrome uses **physical gutters**
/// (inset [setRect]); keep [setChromeInsets] at zero — VAAPI ignores XShape.
/// Requires `GDK_BACKEND=x11`.
///
/// All mutating calls require an [acquire]d owner token so leave/evict races
/// cannot hide another session's sink.
class VlcX11Sink {
  VlcX11Sink._();

  static const MethodChannel _channel = MethodChannel('homecinema/vlc_x11_sink');

  static bool get isSupported =>
      !Platform.isAndroid &&
      !Platform.isIOS &&
      Platform.isLinux;

  /// Claim exclusive ownership of the shared sink. Returns 0 on failure.
  static Future<int> acquire() async {
    if (!isSupported) return 0;
    try {
      final v = await _channel.invokeMethod<dynamic>('acquire');
      if (v is int) return v;
      if (v is num) return v.toInt();
      return int.tryParse('$v') ?? 0;
    } catch (e) {
      debugPrint('[Home Cinema] VlcX11Sink.acquire failed: $e');
      return 0;
    }
  }

  /// Hide, clear shape, reset geometry — only if [owner] still owns the sink.
  static Future<void> release(int owner) async {
    if (!isSupported || owner == 0) return;
    try {
      await _channel.invokeMethod<void>('release', {'owner': owner});
    } catch (_) {}
  }

  static Future<int?> xid() async {
    if (!isSupported) return null;
    try {
      final v = await _channel.invokeMethod<dynamic>('xid');
      if (v is int) return v;
      if (v is num) return v.toInt();
      return int.tryParse('$v');
    } catch (_) {
      return null;
    }
  }

  static Future<void> setVisible(int owner, bool visible) async {
    if (!isSupported || owner == 0) return;
    try {
      await _channel.invokeMethod<void>('setVisible', {
        'owner': owner,
        'visible': visible,
      });
    } catch (_) {}
  }

  static Future<void> setRect({
    required int owner,
    required int x,
    required int y,
    required int w,
    required int h,
  }) async {
    if (!isSupported || owner == 0) return;
    try {
      await _channel.invokeMethod<void>('setRect', {
        'owner': owner,
        'x': x,
        'y': y,
        'w': w,
        'h': h,
      });
    } catch (_) {}
  }

  /// Punch overlay holes in the VIDEO sink shape (logical px, sink-relative).
  /// Does not resize the sink — picture stays full-bleed.
  static Future<void> setChromeInsets(int owner, EdgeInsets insets) async {
    if (!isSupported || owner == 0) return;
    try {
      await _channel.invokeMethod<void>('setChromeInsets', {
        'owner': owner,
        'top': insets.top.round(),
        'right': insets.right.round(),
        'bottom': insets.bottom.round(),
        'left': insets.left.round(),
      });
    } catch (_) {}
  }
}
