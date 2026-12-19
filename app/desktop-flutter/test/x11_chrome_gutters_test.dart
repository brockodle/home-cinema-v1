import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/playback/video_frame_layout.dart';
import 'package:homecinema_desktop/playback/vlc_x11_sink.dart';

void main() {
  test('containRectForAspect fills height on ultrawide for 16:9', () {
    final r = containRectForAspect(const Size(2560, 1080), 16 / 9);
    expect(r.top, 0);
    expect(r.height, 1080);
    expect(r.width, closeTo(1080 * 16 / 9, 1));
    expect(r.left, closeTo((2560 - r.width) / 2, 1));
  });

  test('containRectForAspect fills width on tall pane for 16:9', () {
    final r = containRectForAspect(const Size(1280, 1200), 16 / 9);
    expect(r.left, 0);
    expect(r.width, 1280);
    expect(r.height, closeTo(1280 * 9 / 16, 1));
  });

  test('stableX11ChromeGutters ignores chrome visibility (same for both states)', () {
    const paneH = 1200.0;
    final a = stableX11ChromeGutters(paneHeight: paneH);
    final b = stableX11ChromeGutters(paneHeight: paneH);
    // Helper has no chromeVisible param — hide/show must not change gutters.
    expect(a, b);
    expect(a.top, kX11ChromeGutterTop);
    expect(a.bottom, kX11ChromeGutterBottom);
    expect(a.left, 0);
    expect(a.right, 0);
  });

  test('stableX11ChromeGutters clamps on short panes but keeps min top', () {
    final short = stableX11ChromeGutters(paneHeight: 400);
    expect(short.top + short.bottom, lessThanOrEqualTo(400 * 0.35 + 1));
    expect(short.top, greaterThan(0));
    // Prefer keeping a usable top band when possible.
    expect(short.top, greaterThanOrEqualTo(1));
  });

  test('clampX11ChromeInsets steals from bottom before collapsing top below min', () {
    final e = clampX11ChromeInsets(
      wantTop: 88,
      wantBottom: 100,
      paneHeight: 500,
      minPictureHeight: 300,
      minTop: 72,
    );
    expect(e.top, greaterThanOrEqualTo(72));
    expect(e.top + e.bottom, lessThanOrEqualTo(200));
  });

  test('stable gutters are EdgeInsets.only top/bottom', () {
    final e = stableX11ChromeGutters(paneHeight: 1080);
    expect(e, isA<EdgeInsets>());
    expect(e.left, 0);
    expect(e.right, 0);
  });
}
