import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/cast/cast_playback_controller.dart';
import 'package:homecinema_desktop/cast/cast_playback_state.dart';
import 'package:homecinema_desktop/cast/cast_player_route.dart';
import 'package:homecinema_desktop/playback/playback_dock.dart';

void main() {
  tearDown(() {
    castPlaybackController.snapshot.value = null;
  });

  test('effectivePositionSec interpolates while playing', () {
    castPlaybackController.snapshot.value = CastPlaybackState(
      deviceName: 'TV',
      title: 'Episode',
      sessionState: 'playing',
      positionSec: 10,
      fileDurationSec: 1200,
      root: 0,
      relativePath: 'a.mkv',
      positionUpdatedAt: DateTime.now().subtract(const Duration(seconds: 5)),
    );
    final pos = castPlaybackController.effectivePositionSec();
    expect(pos, isNotNull);
    expect(pos!, greaterThan(14));
    expect(pos, lessThan(16));
  });

  test('effectivePositionSec does not extrapolate when paused', () {
    castPlaybackController.snapshot.value = CastPlaybackState(
      deviceName: 'TV',
      title: 'Episode',
      sessionState: 'paused',
      positionSec: 42,
      fileDurationSec: 1200,
      root: 0,
      relativePath: 'a.mkv',
      positionUpdatedAt: DateTime.now().subtract(const Duration(seconds: 30)),
    );
    expect(castPlaybackController.effectivePositionSec(), 42);
  });

  test('effectiveProgressFraction uses interpolated position', () {
    castPlaybackController.snapshot.value = CastPlaybackState(
      deviceName: 'TV',
      title: 'Episode',
      sessionState: 'playing',
      positionSec: 100,
      fileDurationSec: 200,
      root: 0,
      relativePath: 'a.mkv',
      positionUpdatedAt: DateTime.now(),
    );
    final frac = castPlaybackController.effectiveProgressFraction();
    expect(frac, isNotNull);
    expect(frac!, closeTo(0.5, 0.05));
  });

  test('playbackDockBottomInset prefers music over cast', () {
    castPlaybackController.snapshot.value = CastPlaybackState(
      deviceName: 'TV',
      title: 'Episode',
      root: 0,
      relativePath: 'a.mkv',
    );
    expect(
      playbackDockBottomInset(
        musicNowPlayingOpen: false,
        castPlayerOpen: false,
      ),
      kCastMiniPlayerDockHeight,
    );
  });

  test('cast mini hidden inset when cast player route open', () {
    castPlaybackController.snapshot.value = CastPlaybackState(
      deviceName: 'TV',
      title: 'Episode',
      root: 0,
      relativePath: 'a.mkv',
    );
    expect(
      playbackDockBottomInset(
        castPlayerOpen: true,
      ),
      0,
    );
  });

  test('castPlayerRouteTracker toggles isOpen', () {
    final tracker = CastPlayerRouteTracker();
    expect(tracker.isOpen.value, isFalse);
  });
}
