import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/playback/sd_aspect_mode.dart';
import 'package:homecinema_desktop/playback/video_frame_layout.dart';

void main() {
  test('theater cropped 4:3 height-first fills height with side pillarbox only', () {
    const native = Size(1440, 1080);
    final layout = computeVideoFrameLayout(
      const Size(1600, 1080),
      native,
      fillWindow: true,
      cropSideBars: true,
    );
    expect(layout.fit, BoxFit.fitHeight);
    expect(layout.alignment, Alignment.center);
    expect(layout.insets.top, 0);
    expect(layout.insets.bottom, 0);
    expect(layout.insets.left, closeTo(80, 1));
    expect(layout.insets.right, closeTo(80, 1));
  });

  test('theater cropped 4:3 centers letterbox when width cannot fit at full height', () {
    const native = Size(1440, 1080);
    final layout = computeVideoFrameLayout(
      const Size(1200, 1080),
      native,
      fillWindow: true,
      cropSideBars: true,
    );
    expect(layout.fit, BoxFit.fitWidth);
    expect(layout.alignment, Alignment.center);
    expect(layout.insets.top, closeTo(90, 1));
    expect(layout.insets.bottom, closeTo(90, 1));
    expect(layout.insets.left, 0);
    expect(layout.insets.right, 0);
  });

  test('theater cropped 4:3 height-first when width-fill exceeds pane height', () {
    const native = Size(1440, 1080);
    final layout = computeVideoFrameLayout(
      const Size(1920, 1080),
      native,
      fillWindow: true,
      cropSideBars: true,
    );
    expect(layout.fit, BoxFit.fitHeight);
    expect(layout.insets.top, 0);
    expect(layout.insets.bottom, 0);
    expect(layout.insets.left, closeTo(240, 1));
    expect(layout.insets.right, closeTo(240, 1));
  });

  test('fillWindow + squarish uses width-first when height allows', () {
    const container = Size(1920, 1080);
    const native = Size(640, 480);
    final layout = computeVideoFrameLayout(
      container,
      native,
      fillWindow: true,
      cropSideBars: true,
    );
    expect(layout.fit, BoxFit.fitHeight);
    expect(isSquarishVideoAspect(640 / 480), isTrue);
    expect(layout.insets.top, 0);
    expect(layout.insets.bottom, 0);
    expect(layout.insets.left, closeTo(240, 1));
  });

  test('server picture bounds drive layout frame for 1920x1080 pillarbox', () {
    const coded = Size(1920, 1080);
    const crop = PictureCropInsets(left: 240, right: 240, top: 0, bottom: 0);
    expect(crop.isSignificantOn(coded), isTrue);
    expect(activePictureSize(coded, crop), const Size(1440, 1080));
    expect(
      layoutFrameSizeForCrop(
        coded,
        cropSideBars: true,
        coded: coded,
        serverCrop: crop,
      ),
      const Size(1440, 1080),
    );
    final layout = computeVideoFrameLayout(
      const Size(1920, 1080),
      const Size(1440, 1080),
      fillWindow: true,
      cropSideBars: true,
    );
    expect(layout.fit, BoxFit.fitHeight);
  });

  test('pictureCropInsetsFromMeta respects confidence threshold', () {
    final meta = {
      'pictureCropLeft': 240,
      'pictureCropRight': 240,
      'pictureBoundsConfidence': 0.95,
    };
    expect(pictureCropInsetsFromMeta(meta)?.left, 240);
    expect(
      pictureCropInsetsFromMeta({
        ...meta,
        'pictureBoundsConfidence': 0.5,
      }),
      isNull,
    );
  });

  test('theater horizontal crop uses center insets not stretch scale', () {
    const coded = Size(1920, 1080);
    const display = Size(1920, 1080);
    expect(isWidescreenStorageWithClassicTvPicture(coded, display), isTrue);
    final crop = classicTvCenterCropInsets(coded);
    expect(crop.isSignificantOn(coded), isTrue);
    // Open-matte ~1.51 — wider than 4:3, still clearly not full 16:9.
    final ar = activePictureSize(coded, crop).width /
        activePictureSize(coded, crop).height;
    expect(ar, closeTo(1.51, 0.01));
    expect(crop.left, closeTo(145, 2));
    expect(crop.right, closeTo(crop.left, 0.5));
  });

  test('theater cropped 4:3 narrows to height-first with side pillarbox only', () {
    const native = Size(1440, 1080);
    final layout = computeVideoFrameLayout(
      const Size(800, 400),
      native,
      fillWindow: true,
      cropSideBars: true,
    );
    expect(layout.fit, BoxFit.fitHeight);
    expect(layout.insets.top, 0);
    expect(layout.insets.bottom, 0);
    expect(layout.insets.left, greaterThan(0));
    expect(layout.insets.right, greaterThan(0));
  });

  test('fillWindow + 16:9 centers vertical letterbox when height allows', () {
    const container = Size(1920, 1200);
    const native = Size(1920, 1080);
    final layout = computeVideoFrameLayout(
      container,
      native,
      fillWindow: true,
    );
    expect(layout.fit, BoxFit.fitWidth);
    expect(layout.insets.top, closeTo(60, 1));
    expect(layout.insets.bottom, closeTo(60, 1));
    expect(layout.alignment, Alignment.center);
    expect(isSquarishVideoAspect(1920 / 1080), isFalse);
  });

  test('fillWindow uses centered letterbox for widescreen content', () {
    const container = Size(1400, 1200);
    const native = Size(1920, 1080);
    final layout = computeVideoFrameLayout(
      container,
      native,
      fillWindow: true,
    );
    expect(layout.fit, BoxFit.fitWidth);
    expect(layout.insets.top, closeTo(206.25, 0.5));
    expect(layout.insets.bottom, closeTo(206.25, 0.5));
    expect(layout.alignment, Alignment.center);
  });

  test('bottom-aligns letterbox on wide layouts (no inset below picture)', () {
    const container = Size(1920, 1080);
    const native = Size(1920, 800); // ~2.4:1 ultrawide content
    final layout = computeVideoFrameLayout(container, native);
    expect(layout.insets.bottom, 0);
    expect(layout.insets.top, greaterThan(0));
    expect(layout.alignment, Alignment.bottomCenter);
  });

  test('narrow 4:3 uses zero vertical insets when pane matches aspect', () {
    const container = Size(1200, 900);
    const native = Size(640, 480);
    final layout = computeVideoFrameLayout(container, native);
    expect(layout.fit, BoxFit.fitHeight);
    expect(layout.insets.left, 0);
    expect(layout.insets.right, 0);
    expect(layout.insets.top, 0);
    expect(layout.insets.bottom, 0);
    expect(layout.alignment, Alignment.center);
  });

  test('theater squarish fills window height in landscape', () {
    const native = Size(1440, 1080);
    final layout = computeVideoFrameLayout(
      const Size(1800, 1000),
      native,
      fillWindow: true,
      cropSideBars: true,
    );
    expect(layout.fit, BoxFit.fitHeight);
    expect(layout.insets.top, 0);
    expect(layout.insets.bottom, 0);
    expect(layout.insets.left, greaterThan(0));
    expect(layout.insets.right, greaterThan(0));
  });

  test('narrow squarish pillarboxes when pane height is capped', () {
    const container = Size(1000, 500);
    const native = Size(640, 480);
    final layout = computeVideoFrameLayout(container, native);
    expect(layout.fit, BoxFit.fitHeight);
    expect(layout.insets.top, 0);
    expect(layout.insets.bottom, 0);
    expect(layout.insets.left, greaterThan(0));
    expect(layout.insets.right, greaterThan(0));
    expect(layout.alignment, Alignment.center);
  });

  test('narrow square maximizes square in viewer', () {
    const container = Size(900, 700);
    const native = Size(1080, 1080);
    final layout = computeVideoFrameLayout(container, native);
    expect(layout.fit, BoxFit.fitHeight);
    expect(layout.insets.top, 0);
    expect(layout.insets.bottom, 0);
    expect(layout.insets.left, closeTo(100, 1));
    expect(layout.insets.right, closeTo(100, 1));
  });

  test('wide 16:9 on ultrawide container uses side pillarbox', () {
    const container = Size(1920, 800);
    const native = Size(1920, 1080);
    final layout = computeVideoFrameLayout(container, native);
    expect(layout.fit, BoxFit.fitHeight);
    expect(layout.insets.left, greaterThan(0));
    expect(layout.insets.right, greaterThan(0));
    expect(layout.insets.top, 0);
    expect(layout.insets.bottom, 0);
  });

  test('fillWindow widescreen width-fills on small chrome overflow', () {
    // 1920x1080 video in a 1920x1032 container (header ate 48px ≈ 4.4%).
    // Near-overflow still width-fills so theater stays edge-flush.
    const container = Size(1920, 1032);
    const native = Size(1920, 1080);
    final layout = computeVideoFrameLayout(
      container,
      native,
      fillWindow: true,
    );
    expect(layout.fit, BoxFit.fitWidth);
    expect(layout.insets.left, 0);
    expect(layout.insets.right, 0);
    expect(layout.insets.top, 0);
    expect(layout.insets.bottom, 0);
    expect(layout.alignment, Alignment.center);
  });

  test('fillWindow widescreen pillarboxes large height overflow', () {
    // Ultrawide / short pane: proportional contain (height-first + side pads).
    const container = Size(1920, 800);
    const native = Size(1920, 1080);
    final layout = computeVideoFrameLayout(
      container,
      native,
      fillWindow: true,
    );
    expect(layout.fit, BoxFit.fitHeight);
    expect(layout.insets.top, 0);
    expect(layout.insets.bottom, 0);
    expect(layout.insets.left, greaterThan(0));
    expect(layout.insets.right, greaterThan(0));
    expect(layout.alignment, Alignment.center);
  });

  test('fillWindow 16:9 on ultrawide pane uses side pillarbox', () {
    const container = Size(2560, 1080); // ~21:9
    const native = Size(1920, 1080); // 16:9
    final layout = computeVideoFrameLayout(
      container,
      native,
      fillWindow: true,
    );
    expect(layout.fit, BoxFit.fitHeight);
    expect(layout.insets.left, closeTo(320, 1));
    expect(layout.insets.right, closeTo(320, 1));
    expect(layout.insets.top, 0);
    expect(layout.insets.bottom, 0);
  });

  test('fillWindow squarish content still pillarboxes', () {
    // 4:3 content in a 16:9 container should pillarbox, not fill width.
    const container = Size(1920, 1080);
    const native = Size(640, 480);
    final layout = computeVideoFrameLayout(
      container,
      native,
      fillWindow: true,
      cropSideBars: true,
    );
    expect(layout.fit, BoxFit.fitHeight);
    expect(layout.insets.left, greaterThan(0));
    expect(layout.insets.right, greaterThan(0));
  });

  test('wide split-view pane height avoids top letterbox for cropped 4:3', () {
    const native = Size(1440, 1080);
    const paneW = 1600.0;
    const maxVideoH = 900.0;
    final paneH = computeVideoPaneHeight(
      maxWidth: paneW,
      maxHeight: maxVideoH,
      native: native,
    );
    expect(paneH, closeTo(900, 0.5));
    final layout = computeVideoFrameLayout(Size(paneW, paneH!), native);
    expect(layout.insets.top, 0);
    expect(layout.insets.bottom, 0);
    expect(layout.fit, BoxFit.fitHeight);
  });

  test('computeVideoPaneHeight sizes pane to aspect at any width', () {
    const native = Size(640, 480);
    expect(
      computeVideoPaneHeight(
        maxWidth: 1200,
        maxHeight: 1000,
        native: native,
      ),
      closeTo(900, 0.5),
    );
    expect(
      computeVideoPaneHeight(
        maxWidth: 1200,
        maxHeight: 800,
        native: native,
      ),
      800,
    );
    expect(
      computeVideoPaneHeight(
        maxWidth: 1080,
        maxHeight: 900,
        native: const Size(1080, 1080),
      ),
      900,
    );
    expect(
      computeVideoPaneHeight(
        maxWidth: 1920,
        maxHeight: 1080,
        native: native,
      ),
      closeTo(1080, 0.5),
    );
    expect(
      computeVideoPaneHeight(
        maxWidth: 2400,
        maxHeight: 1900,
        native: native,
      ),
      1800,
    );
  });

  test('coverCropInsetsToSink fills ultrawide sink from 16:9 coded', () {
    const coded = Size(1920, 1080);
    final covered = coverCropInsetsToSink(
      coded: coded,
      base: null,
      sink: const Size(2560, 1038),
    );
    final aw = coded.width - covered.left - covered.right;
    final ah = coded.height - covered.top - covered.bottom;
    expect(aw / ah, closeTo(2560 / 1038, 0.02));
    expect(covered.left, closeTo(covered.right, 1));
    expect(covered.top, greaterThan(100));
  });

  test('coverCropInsetsToSink keeps 4:3 after side crop then covers sink', () {
    const coded = Size(1920, 1080);
    const base = PictureCropInsets(left: 145, right: 145, top: 0, bottom: 0);
    final covered = coverCropInsetsToSink(
      coded: coded,
      base: base,
      sink: const Size(2560, 1038),
    );
    final aw = coded.width - covered.left - covered.right;
    final ah = coded.height - covered.top - covered.bottom;
    expect(aw / ah, closeTo(2560 / 1038, 0.02));
    expect(covered.left, greaterThanOrEqualTo(145));
  });

  test('pictureCropForPlayback auto ignores drifting server without classic fallback', () {
    const coded = Size(1920, 1080);
    const badServer = PictureCropInsets(left: 120, right: 120, top: 0, bottom: 0);
    final crop = pictureCropForPlayback(
      coded: coded,
      serverCrop: badServer,
      serverConfidence: 0.95,
      allowClassicSideCrop: true,
      aspectMode: HomeCinemaSdAspectMode.auto,
    );
    expect(crop?.left, 120);
    expect(crop?.right, 120);
  });

  test('pictureCropForPlayback auto does not crop modern widescreen TV', () {
    const coded = Size(1920, 1080);
    expect(
      pictureCropForPlayback(
        coded: coded,
        allowClassicSideCrop: true,
        aspectMode: HomeCinemaSdAspectMode.auto,
        autoHint: HomeCinemaSdAutoHint.widescreen169Likely,
        sessionProbeSettled: true,
      ),
      isNull,
    );
  });

  test('pictureCropForPlayback auto crops TNG-style HD while probe pending', () {
    const coded = Size(1920, 1080);
    final crop = pictureCropForPlayback(
      coded: coded,
      allowClassicSideCrop: false,
      aspectMode: HomeCinemaSdAspectMode.auto,
      autoHint: HomeCinemaSdAutoHint.tv43Likely,
      sessionProbeSettled: false,
    );
    expect(crop?.left, closeTo(classicTvCenterCropInsets(coded).left, 0.5));
    expect(crop?.right, closeTo(classicTvCenterCropInsets(coded).right, 0.5));
  });

  test('pictureCropForPlayback uses server probe when near 4:3', () {
    const coded = Size(1920, 1080);
    const server = PictureCropInsets(left: 238, right: 242, top: 0, bottom: 0);
    final crop = pictureCropForPlayback(
      coded: coded,
      serverCrop: server,
      serverConfidence: 0.92,
      allowClassicSideCrop: true,
      aspectMode: HomeCinemaSdAspectMode.auto,
    );
    expect(crop?.left, 238);
    expect(crop?.right, 242);
  });

  test('pictureCropForPlayback falls back to classic without server bounds', () {
    const coded = Size(1920, 1080);
    final crop = pictureCropForPlayback(
      coded: coded,
      allowClassicSideCrop: true,
      aspectMode: HomeCinemaSdAspectMode.tv43,
    );
    expect(crop, classicTvCenterCropInsets(coded));
    expect(activePictureSize(coded, crop!).width, closeTo(1630, 4));
  });

  test('pictureCropForPlayback never crops in widescreen169 mode', () {
    const coded = Size(1920, 1080);
    const session = SessionPictureBounds(
      crop: PictureCropInsets(left: 240, right: 240, top: 0, bottom: 0),
      confidence: 0.95,
    );
    expect(
      pictureCropForPlayback(
        coded: coded,
        sessionBounds: session,
        allowClassicSideCrop: true,
        aspectMode: HomeCinemaSdAspectMode.widescreen169,
      ),
      isNull,
    );
  });

  test('pictureCropForPlayback tv43 prefers milder session probe over classic', () {
    const coded = Size(1920, 1080);
    final crop = pictureCropForPlayback(
      coded: coded,
      sessionBounds: const SessionPictureBounds(
        crop: PictureCropInsets(left: 120, right: 120, top: 0, bottom: 0),
        confidence: 0.95,
      ),
      allowClassicSideCrop: true,
      aspectMode: HomeCinemaSdAspectMode.tv43,
    );
    expect(crop?.left, 120);
    expect(crop?.right, 120);
  });

  test('pictureCropForPlayback tv43 clamps probe harder than classic', () {
    const coded = Size(1920, 1080);
    final classic = classicTvCenterCropInsets(coded);
    final crop = pictureCropForPlayback(
      coded: coded,
      sessionBounds: const SessionPictureBounds(
        crop: PictureCropInsets(left: 320, right: 320, top: 0, bottom: 0),
        confidence: 0.95,
      ),
      allowClassicSideCrop: true,
      aspectMode: HomeCinemaSdAspectMode.tv43,
    );
    expect(crop?.left, classic.left);
    expect(crop?.right, classic.right);
  });

  test('applyPictureBoundsClip uses active picture dimensions', () {
    const coded = Size(1920, 1080);
    const crop = PictureCropInsets(left: 240, right: 240, top: 0, bottom: 0);
    final widget = applyPictureBoundsClip(
      coded: coded,
      crop: crop,
      child: const SizedBox(width: 1920, height: 1080),
    );
    expect(
      widget,
      isA<SizedBox>(),
    );
    final box = widget as SizedBox;
    expect(box.width, 1440);
    expect(box.height, 1080);
  });

  test('applyPictureBoundsClip centers symmetric side crop', () {
    const coded = Size(1920, 1080);
    const crop = PictureCropInsets(left: 240, right: 240, top: 0, bottom: 0);
    final widget = applyPictureBoundsClip(
      coded: coded,
      crop: crop,
      child: const SizedBox(width: 1920, height: 1080),
    ) as SizedBox;
    final clip = widget.child! as ClipRect;
    final fitted = clip.child! as FittedBox;
    expect(fitted.fit, BoxFit.cover);
    expect(fitted.alignment, Alignment.center);
  });

  test('pictureCropForPlayback prefers session crop over server in auto', () {
    const coded = Size(1920, 1080);
    final crop = pictureCropForPlayback(
      coded: coded,
      sessionBounds: const SessionPictureBounds(
        crop: PictureCropInsets(left: 236, right: 244, top: 0, bottom: 0),
        confidence: 0.9,
      ),
      serverCrop: const PictureCropInsets(left: 120, right: 120, top: 0, bottom: 0),
      serverConfidence: 0.95,
      allowClassicSideCrop: true,
      aspectMode: HomeCinemaSdAspectMode.auto,
    );
    expect(crop?.left, 236);
    expect(crop?.right, 244);
  });

  test('session crop drives height-first theater layout for 4:3', () {
    const native = Size(1440, 1080);
    final layout = computeVideoFrameLayout(
      const Size(1800, 1000),
      native,
      fillWindow: true,
      cropSideBars: true,
    );
    expect(layout.fit, BoxFit.fitHeight);
    expect(layout.insets.top, 0);
    expect(layout.insets.bottom, 0);
  });

  test('aspect helpers', () {
    expect(isSquarishVideoAspect(4 / 3), isTrue);
    expect(isSquarishVideoAspect(1.0), isTrue);
    expect(isSquarishVideoAspect(16 / 9), isFalse);
    expect(isSquareVideoAspect(1.0), isTrue);
    expect(isSquareVideoAspect(1080 / 1080), isTrue);
    expect(isSquareVideoAspect(4 / 3), isFalse);
  });

  test('classic picture contain in wide pane is height-flush (pillar only)', () {
    // Soft Stack layout frame for 4:3 in a wide pane must meet top/bottom.
    final pane = const Size(1920, 1000);
    final fitted = containRectForAspect(pane, 4 / 3);
    expect(fitted.top, 0);
    expect(fitted.bottom, 1000);
    expect(fitted.height, 1000);
    expect(fitted.width, closeTo(1000 * 4 / 3, 1));
    expect(fitted.left, closeTo((1920 - fitted.width) / 2, 1));
  });

  test('classic 4:3 in ultra-wide theater is pillar-only (no letterbox)', () {
    final layout = computeVideoFrameLayout(
      const Size(1920, 900),
      const Size(1200, 900), // 4:3 picture
      fillWindow: true,
      cropSideBars: true,
    );
    expect(layout.fit, BoxFit.fitHeight);
    expect(layout.insets.top, 0);
    expect(layout.insets.bottom, 0);
    expect(layout.insets.left, greaterThan(0));
    expect(layout.insets.right, greaterThan(0));
  });

  test('open-matte 1.51 needs more width than 4:3 to height-fill', () {
    // Regression: Soft Texture Soft Stack used 1.51 and letterboxed at widths
    // where true 4:3 would already pillar-only (e.g. 1858×1346).
    const pane = Size(1858, 1346);
    final openMatte = computeVideoFrameLayout(
      pane,
      const Size(1510, 1000),
      fillWindow: true,
      cropSideBars: true,
    );
    final fourThree = computeVideoFrameLayout(
      pane,
      const Size(4000 / 3, 1000),
      fillWindow: true,
      cropSideBars: true,
    );
    expect(openMatte.fit, BoxFit.fitWidth); // letterbox
    expect(openMatte.insets.top, greaterThan(0));
    expect(fourThree.fit, BoxFit.fitHeight); // pillar only
    expect(fourThree.insets.top, 0);
    expect(fourThree.insets.bottom, 0);
  });
}
