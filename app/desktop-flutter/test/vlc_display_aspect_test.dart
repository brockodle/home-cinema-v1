import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/playback/player_vlc_pane.dart';
import 'package:homecinema_desktop/playback/video_frame_layout.dart';

void main() {
  test('tv43 on 1080p keeps coded display; crop selects active window', () {
    expect(
      vlcDisplaySizeForCodedFrame(
        1920,
        1080,
        HomeCinemaSdAspectMode.tv43,
        HomeCinemaSdAutoHint.unknown,
      ),
      const Size(1920, 1080),
    );
  });

  test('tv43 on 1080p enables side-bar crop not squeeze', () {
    const coded = Size(1920, 1080);
    const display = Size(1920, 1080);
    expect(
      shouldCropSidePillarbox(
        coded,
        display,
        HomeCinemaSdAspectMode.tv43,
        HomeCinemaSdAutoHint.unknown,
      ),
      isTrue,
    );
    final crop = classicTvCenterCropInsets(coded);
    // ~145px/side @1080p (AR 1.51) — flush vs residual ~36px pane pillars.
    expect(crop.left, closeTo(145, 2));
    expect(crop.right, closeTo(crop.left, 0.5));
    expect(activePictureSize(coded, crop).width, closeTo(1630, 4));
    expect(activePictureSize(coded, crop).height, 1080);
  });

  test('tv43 on NTSC DVD still uses SD squeeze path', () {
    const coded = Size(720, 480);
    const display = Size(640, 480);
    expect(
      shouldCropSidePillarbox(
        coded,
        display,
        HomeCinemaSdAspectMode.tv43,
        HomeCinemaSdAutoHint.unknown,
      ),
      isFalse,
    );
    expect(display.width / coded.width, closeTo(640 / 720, 0.001));
  });

  test('auto tv43Likely on 1080p keeps coded display size until probe crops', () {
    expect(
      vlcDisplaySizeForCodedFrame(
        1920,
        1080,
        HomeCinemaSdAspectMode.auto,
        HomeCinemaSdAutoHint.tv43Likely,
      ),
      const Size(1920, 1080),
    );
  });

  test('auto on Blu-ray pillarbox does not heuristic-crop in auto mode', () {
    const coded = Size(1920, 1080);
    const display = Size(1920, 1080);
    expect(
      shouldCropSidePillarbox(
        coded,
        display,
        HomeCinemaSdAspectMode.auto,
        HomeCinemaSdAutoHint.tv43Likely,
      ),
      isFalse,
    );
    expect(
      pictureCropForPlayback(
        coded: coded,
        allowClassicSideCrop: false,
        aspectMode: HomeCinemaSdAspectMode.auto,
        autoHint: HomeCinemaSdAutoHint.widescreen169Likely,
        sessionProbeSettled: true,
      ),
      isNull,
    );
  });

  test('inferTvSdAutoHint defaults TV episodes without year to tv43Likely', () {
    expect(
      inferTvSdAutoHint({'path': 'Star Trek TNG/S01E15.mkv'}),
      HomeCinemaSdAutoHint.tv43Likely,
    );
  });

  test('inferTvSdAutoHint uses show firstAirDate when episode date missing', () {
    expect(
      inferTvSdAutoHint(
        {'kind': 'tv', 'title': 'TNG'},
        catalogSnapshot: {'firstAirDate': '1987-09-28'},
      ),
      HomeCinemaSdAutoHint.tv43Likely,
    );
    expect(
      inferTvSdAutoHint(
        {'kind': 'tv', 'firstAirDate': '2005-01-01'},
      ),
      HomeCinemaSdAutoHint.widescreen169Likely,
    );
  });

  test('mergePictureBoundsFields prefers higher-confidence catalog row', () {
    final meta = <String, dynamic>{'pictureBoundsConfidence': 0.2};
    mergePictureBoundsFields(meta, {
      'pictureCropLeft': 240,
      'pictureCropRight': 240,
      'pictureBoundsConfidence': 0.95,
    });
    expect(meta['pictureCropLeft'], 240);
    expect(meta['pictureBoundsConfidence'], 0.95);
  });

  test('layoutFrameSizeForCrop maps HD to softened classic active frame', () {
    const coded = Size(1920, 1080);
    final frame = layoutFrameSizeForCrop(
      const Size(1920, 1080),
      cropSideBars: true,
      coded: coded,
    );
    expect(frame, activePictureSize(coded, classicTvCenterCropInsets(coded)));
    expect(frame.width, greaterThan(1440));
    expect(frame.height, 1080);
  });
}
