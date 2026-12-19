import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'sd_aspect_mode.dart';

/// Server-detected active picture crop insets (coded pixel space).
class PictureCropInsets {
  const PictureCropInsets({
    required this.left,
    required this.right,
    required this.top,
    required this.bottom,
  });

  final double left;
  final double right;
  final double top;
  final double bottom;

  bool isSignificantOn(Size coded) {
    if (coded.width <= 0 || coded.height <= 0) return false;
    const edgeFrac = 0.02;
    return left / coded.width >= edgeFrac ||
        right / coded.width >= edgeFrac ||
        top / coded.height >= edgeFrac ||
        bottom / coded.height >= edgeFrac;
  }

  @override
  bool operator ==(Object other) {
    return other is PictureCropInsets &&
        other.left == left &&
        other.right == right &&
        other.top == top &&
        other.bottom == bottom;
  }

  @override
  int get hashCode => Object.hash(left, right, top, bottom);
}

/// Metadata / catalog keys for server-detected picture bounds.
const pictureBoundsFieldKeys = [
  'pictureCropLeft',
  'pictureCropRight',
  'pictureCropTop',
  'pictureCropBottom',
  'activePictureWidth',
  'activePictureHeight',
  'displayAspectRatio',
  'pictureBoundsConfidence',
  'pictureBoundsProbedAt',
];

/// Copy picture-bounds fields from [source] into [target] when the cache row lacks them.
void mergePictureBoundsFields(
  Map<String, dynamic> target,
  Map<String, dynamic>? source,
) {
  if (source == null) return;
  final srcConf = (source['pictureBoundsConfidence'] as num?)?.toDouble();
  final tgtConf = (target['pictureBoundsConfidence'] as num?)?.toDouble() ?? 0;
  final preferSource = srcConf != null && srcConf >= 0.5 && srcConf >= tgtConf;
  for (final key in pictureBoundsFieldKeys) {
    final v = source[key];
    if (v == null) continue;
    if (preferSource || target[key] == null) {
      target[key] = v;
    }
  }
}

/// Read server probe confidence from library metadata.
double pictureBoundsConfidenceFromMeta(Map<String, dynamic>? meta) {
  if (meta == null) return 0;
  return (meta['pictureBoundsConfidence'] as num?)?.toDouble() ?? 0;
}

/// Playback-time picture bounds from on-demand ffmpeg cropdetect preflight.
class SessionPictureBounds {
  const SessionPictureBounds({
    required this.crop,
    required this.confidence,
  });

  final PictureCropInsets crop;
  final double confidence;

  static SessionPictureBounds? fromJson(Map<String, dynamic>? json) {
    if (json == null) return null;
    double readInset(String key) {
      final v = json[key];
      if (v is num && v >= 0) return v.toDouble();
      return 0;
    }
    final crop = PictureCropInsets(
      left: readInset('pictureCropLeft'),
      right: readInset('pictureCropRight'),
      top: readInset('pictureCropTop'),
      bottom: readInset('pictureCropBottom'),
    );
    final conf = (json['pictureBoundsConfidence'] as num?)?.toDouble() ?? 0;
    return SessionPictureBounds(crop: crop, confidence: conf);
  }
}

/// Expand [base] crop so the remaining picture **covers** [sink] (BoxFit.cover).
///
/// Used on the X11/VAAPI path so the active picture fills the chrome band
/// instead of sitting as a letterboxed postage stamp inside a large drawable.
PictureCropInsets coverCropInsetsToSink({
  required Size coded,
  required PictureCropInsets? base,
  required Size sink,
}) {
  final left0 = base?.left ?? 0.0;
  final right0 = base?.right ?? 0.0;
  final top0 = base?.top ?? 0.0;
  final bottom0 = base?.bottom ?? 0.0;
  final activeW = (coded.width - left0 - right0).clamp(1.0, coded.width);
  final activeH = (coded.height - top0 - bottom0).clamp(1.0, coded.height);
  if (sink.width <= 0 || sink.height <= 0) {
    return PictureCropInsets(
      left: left0,
      right: right0,
      top: top0,
      bottom: bottom0,
    );
  }
  final sinkAr = sink.width / sink.height;
  final activeAr = activeW / activeH;
  late final double srcW;
  late final double srcH;
  if (activeAr > sinkAr) {
    // Wider than sink — crop left/right of the active picture.
    srcH = activeH;
    srcW = srcH * sinkAr;
  } else {
    // Taller / squarer than sink — crop top/bottom.
    srcW = activeW;
    srcH = srcW / sinkAr;
  }
  final padX = ((activeW - srcW) / 2).clamp(0.0, activeW);
  final padY = ((activeH - srcH) / 2).clamp(0.0, activeH);
  return PictureCropInsets(
    left: left0 + padX,
    right: right0 + padX,
    top: top0 + padY,
    bottom: bottom0 + padY,
  );
}

/// Resolve crop insets for playback: edge-detection probes in auto; manual overrides in tv43.
PictureCropInsets? pictureCropForPlayback({
  required Size coded,
  SessionPictureBounds? sessionBounds,
  PictureCropInsets? serverCrop,
  double serverConfidence = 0,
  required bool allowClassicSideCrop,
  required HomeCinemaSdAspectMode aspectMode,
  HomeCinemaSdAutoHint autoHint = HomeCinemaSdAutoHint.unknown,
  bool sessionProbeSettled = false,
}) {
  if (aspectMode == HomeCinemaSdAspectMode.widescreen169) return null;

  PictureCropInsets? probeCrop(
    PictureCropInsets? crop,
    double confidence, {
    required double minConfidence,
  }) {
    if (crop == null || !crop.isSignificantOn(coded)) return null;
    if (confidence < minConfidence) return null;
    return crop;
  }

  final classic = classicTvCenterCropInsets(coded);
  final widescreenStorage =
      coded.width > 0 &&
      coded.height > 0 &&
      coded.width / coded.height >= 1.45;
  final canClassicCrop =
      widescreenStorage && classic.isSignificantOn(coded) && allowClassicSideCrop;
  final codedDisplay = Size(coded.width, coded.height);
  final hdEmbeddedClassicTv = widescreenStorage &&
      isWidescreenStorageWithClassicTvPicture(coded, codedDisplay);

  final sessionCrop = sessionBounds?.crop;
  final sessionConfidence = sessionBounds?.confidence ?? 0;

  if (aspectMode == HomeCinemaSdAspectMode.tv43) {
    final probed = probeCrop(sessionCrop, sessionConfidence, minConfidence: 0.5) ??
        probeCrop(serverCrop, serverConfidence, minConfidence: 0.55);
    if (probed != null && canClassicCrop) {
      // Prefer edge-detect when milder; never crop harder than classic 4:3.
      return PictureCropInsets(
        left: math.min(probed.left, classic.left),
        right: math.min(probed.right, classic.right),
        top: math.min(probed.top, classic.top),
        bottom: math.min(probed.bottom, classic.bottom),
      );
    }
    if (probed != null) return probed;
    return canClassicCrop ? classic : null;
  }

  final fromSession =
      probeCrop(sessionCrop, sessionConfidence, minConfidence: 0.5);
  if (fromSession != null) return fromSession;

  final fromServer = probeCrop(serverCrop, serverConfidence, minConfidence: 0.7);
  if (fromServer != null) return fromServer;

  if (autoHint == HomeCinemaSdAutoHint.widescreen169Likely) return null;

  // Classic-TV HD masters (TNG-style): center crop when probe is pending or
  // inconclusive. Prefer this before trusting a "full frame" session probe —
  // cropdetect often misses soft pillarbox on filtered masters and would
  // otherwise disable crop (regression vs classic fallback).
  if (autoHint == HomeCinemaSdAutoHint.tv43Likely &&
      hdEmbeddedClassicTv &&
      classic.isSignificantOn(coded)) {
    return classic;
  }

  // Probe finished and confidently reports a native full frame — leave 16:9 alone.
  if (sessionProbeSettled &&
      sessionBounds != null &&
      sessionConfidence >= 0.85 &&
      (sessionCrop == null || !sessionCrop.isSignificantOn(coded))) {
    return null;
  }

  return null;
}

/// Read picture bounds from library metadata / catalog snapshot.
PictureCropInsets? pictureCropInsetsFromMeta(
  Map<String, dynamic>? meta, {
  double minConfidence = 0.7,
}) {
  if (meta == null) return null;
  final conf = (meta['pictureBoundsConfidence'] as num?)?.toDouble() ?? 0;
  if (conf < minConfidence) return null;
  double readInset(String key) {
    final v = meta[key];
    if (v is num && v >= 0) return v.toDouble();
    return 0;
  }
  return PictureCropInsets(
    left: readInset('pictureCropLeft'),
    right: readInset('pictureCropRight'),
    top: readInset('pictureCropTop'),
    bottom: readInset('pictureCropBottom'),
  );
}

/// Active picture size after removing embedded bars.
Size activePictureSize(Size coded, PictureCropInsets crop) {
  return Size(
    (coded.width - crop.left - crop.right).clamp(1.0, coded.width),
    (coded.height - crop.top - crop.bottom).clamp(1.0, coded.height),
  );
}

/// True viewport crop — no pixel stretch; clips to the active picture window.
///
/// Uses [FittedBox] [BoxFit.cover] so the coded frame scales uniformly and only
/// the active window is visible (works with dart_vlc's texture [FittedBox]).
Widget applyPictureBoundsClip({
  required Widget child,
  required Size coded,
  required PictureCropInsets crop,
}) {
  if (coded.width <= 0 || coded.height <= 0) return child;
  final active = activePictureSize(coded, crop);
  if (!crop.isSignificantOn(coded)) return child;

  final alignX = coded.width > active.width
      ? ((crop.left + active.width / 2) - coded.width / 2) /
          ((coded.width - active.width) / 2)
      : 0.0;
  final alignY = coded.height > active.height
      ? ((crop.top + active.height / 2) - coded.height / 2) /
          ((coded.height - active.height) / 2)
      : 0.0;

  return SizedBox(
    width: active.width,
    height: active.height,
    child: ClipRect(
      clipBehavior: Clip.hardEdge,
      child: FittedBox(
        fit: BoxFit.cover,
        alignment: Alignment(
          alignX.clamp(-1.0, 1.0),
          alignY.clamp(-1.0, 1.0),
        ),
        child: SizedBox(
          width: coded.width,
          height: coded.height,
          child: child,
        ),
      ),
    ),
  );
}

/// Layout for fitting decoded video into the player pane (insets + fit).
class VideoFrameLayout {
  const VideoFrameLayout({
    required this.insets,
    this.fit = BoxFit.contain,
    this.alignment = Alignment.center,
  });

  final EdgeInsets insets;
  final BoxFit fit;
  final Alignment alignment;
}

/// True for 4:3 and squarer masters (not 16:9 widescreen).
bool isSquarishVideoAspect(double aspectRatio) {
  if (!aspectRatio.isFinite || aspectRatio <= 0) return false;
  return aspectRatio < 16 / 9 - 0.06;
}

/// Largest rect of [contentAspect] that fits in [pane], centered (contain).
///
/// Used to size the X11 VAAPI sink to the **picture**, not the full pane — so
/// Flutter owns pillarbox/letterbox bands for chrome, and 16:9 meets the
/// limiting pane edges without artificial gutter letterboxing.
Rect containRectForAspect(Size pane, double contentAspect) {
  if (pane.width <= 0 ||
      pane.height <= 0 ||
      !contentAspect.isFinite ||
      contentAspect <= 0) {
    return Rect.fromLTWH(0, 0, pane.width.clamp(0, double.infinity),
        pane.height.clamp(0, double.infinity));
  }
  final paneAr = pane.width / pane.height;
  if (paneAr > contentAspect) {
    final h = pane.height;
    final w = h * contentAspect;
    return Rect.fromLTWH((pane.width - w) / 2, 0, w, h);
  }
  final w = pane.width;
  final h = w / contentAspect;
  return Rect.fromLTWH(0, (pane.height - h) / 2, w, h);
}

/// True for ~1:1 masters (e.g. 1080×1080).
bool isSquareVideoAspect(double aspectRatio) {
  if (!aspectRatio.isFinite || aspectRatio <= 0) return false;
  return (aspectRatio - 1.0).abs() < 0.04;
}

/// 4:3 (or squarer) display frame used for theater sizing when storage is widescreen.
Size classicTvTheaterFrameSize(Size native) {
  if (native.height <= 0 || !native.height.isFinite) return native;
  return Size((native.height * 4) / 3, native.height);
}

/// Widescreen storage (e.g. 1920×1080) with classic 4:3 picture centered inside.
bool isWidescreenStorageWithClassicTvPicture(Size coded, Size display) {
  if (coded.width <= 0 || coded.height <= 0) return false;
  final codedAr = coded.width / coded.height;
  if (codedAr < 1.45) return false;
  final dispAr =
      display.width > 0 && display.height > 0
          ? display.width / display.height
          : codedAr;
  final activeW = isSquarishVideoAspect(dispAr)
      ? display.width
      : (coded.height * 4) / 3;
  return coded.width > activeW * 1.02;
}

/// Center active-picture insets for widescreen HD masters with embedded side bars.
///
/// Pure geometric 4:3 (240px/side @1080p) still left ~36px black pillars on a
/// typical TNG pane. Target AR 1.51 (≈145px/side @1080p) was measured so those
/// bars go flush with the pane — equal crop both sides.
PictureCropInsets classicTvCenterCropInsets(Size coded) {
  if (coded.width <= 0 || coded.height <= 0) {
    return const PictureCropInsets(left: 0, right: 0, top: 0, bottom: 0);
  }
  // Open-matte classic TV (wider than strict 4:3=1.333, still well under 16:9).
  const targetAr = 1.51;
  final activeW = coded.height * targetAr;
  if (coded.width <= activeW * 1.02) {
    return const PictureCropInsets(left: 0, right: 0, top: 0, bottom: 0);
  }
  final side = (coded.width - activeW) / 2;
  return PictureCropInsets(left: side, right: side, top: 0, bottom: 0);
}

/// Zoom factor to crop embedded side bars (theater classic TV, height-first fill).
/// Prefer [classicTvCenterCropInsets] + [applyPictureBoundsClip] — scale stretches pixels.
double theaterHorizontalCropScale(Size coded, Size display) {
  if (!isWidescreenStorageWithClassicTvPicture(coded, display)) return 1.0;
  final dispAr =
      display.width > 0 && display.height > 0
          ? display.width / display.height
          : coded.width / coded.height;
  final activeW = isSquarishVideoAspect(dispAr)
      ? display.width
      : (coded.height * 4) / 3;
  if (activeW <= 0) return 1.0;
  return coded.width / activeW;
}

/// Frame size passed to [FittedBox] when cropping embedded side bars to 4:3.
Size layoutFrameSizeForCrop(
  Size display, {
  required bool cropSideBars,
  Size? coded,
  PictureCropInsets? serverCrop,
}) {
  if (serverCrop != null && coded != null && serverCrop.isSignificantOn(coded)) {
    return activePictureSize(coded, serverCrop);
  }
  if (!cropSideBars) return display;
  if (coded != null &&
      coded.width > 0 &&
      coded.height > 0 &&
      isWidescreenStorageWithClassicTvPicture(coded, display)) {
    // Match softened classic insets (not a hard 4:3 box).
    return activePictureSize(coded, classicTvCenterCropInsets(coded));
  }
  if (display.height > 0) {
    return classicTvTheaterFrameSize(display);
  }
  return display;
}

/// Center-crop widescreen storage to 4:3, or SD non-square-pixel squeeze (never both).
/// HD pillarbox uses [applyPictureBoundsClip] (no horizontal stretch).
Widget applyClassicTvHorizontalFrame({
  required Widget child,
  required Size coded,
  required Size display,
  required bool cropSideBars,
  PictureCropInsets? serverCrop,
}) {
  if (serverCrop != null && serverCrop.isSignificantOn(coded)) {
    return applyPictureBoundsClip(
      child: child,
      coded: coded,
      crop: serverCrop,
    );
  }
  if (cropSideBars &&
      isWidescreenStorageWithClassicTvPicture(coded, display)) {
    final crop = classicTvCenterCropInsets(coded);
    if (crop.isSignificantOn(coded)) {
      return applyPictureBoundsClip(
        child: child,
        coded: coded,
        crop: crop,
      );
    }
  }
  if (cropSideBars) {
    return child;
  }
  final sdSx = coded.width > 0 ? display.width / coded.width : 1.0;
  if (coded.width > 0 && (sdSx - 1.0).abs() > 0.01) {
    return ClipRect(
      child: Transform.scale(
        scaleX: sdSx,
        scaleY: 1,
        alignment: Alignment.center,
        filterQuality: FilterQuality.medium,
        child: child,
      ),
    );
  }
  return child;
}

/// Height for a split-view player pane so the picture fills width or height
/// without idle vertical letterboxing inside the pane.
///
/// Returns null when [native] is not yet known.
double? computeVideoPaneHeight({
  required double maxWidth,
  required double maxHeight,
  required Size native,
}) {
  if (native.width <= 0 ||
      native.height <= 0 ||
      !native.width.isFinite ||
      !native.height.isFinite) {
    return null;
  }
  if (maxHeight <= 0 || maxWidth <= 0) return null;

  final ar = native.width / native.height;

  if (isSquareVideoAspect(ar)) {
    return math.min(maxWidth, maxHeight);
  }

  if (isSquarishVideoAspect(ar)) {
    final widthAtFullHeight = maxHeight * ar;
    if (widthAtFullHeight <= maxWidth + 0.5) return maxHeight;
    return maxWidth / ar;
  }

  final byWidth = maxWidth / ar;
  if (byWidth <= maxHeight) return byWidth;
  return maxHeight;
}

@Deprecated('Use computeVideoPaneHeight')
double? computeNarrowVideoPaneHeight({
  required double maxWidth,
  required double maxHeight,
  required Size native,
}) =>
    computeVideoPaneHeight(
      maxWidth: maxWidth,
      maxHeight: maxHeight,
      native: native,
    );

/// Letterboxing for decoded video inside the player pane.
///
/// Squarish / cropped 4:3 prefers height-first (side pillarbox only). Otherwise
/// picks the limiting axis (standard contain): full width or full height. Theater
/// ([fillWindow]) centers any letterboxing; split view bottom-aligns when
/// width-limited so metadata sits flush under the picture.
VideoFrameLayout computeVideoFrameLayout(
  Size container,
  Size native, {
  bool fillWindow = false,
  bool cropSideBars = false,
}) {
  final cw = container.width;
  final ch = container.height;
  if (cw <= 0 ||
      ch <= 0 ||
      native.width <= 0 ||
      native.height <= 0 ||
      !native.width.isFinite ||
      !native.height.isFinite) {
    return const VideoFrameLayout(insets: EdgeInsets.zero);
  }

  final ar = native.width / native.height;
  final heightAtFullWidth = cw * native.height / native.width;
  final widthAtFullHeight = ch * native.width / native.height;
  final preferHeightFirst = isSquarishVideoAspect(ar) || cropSideBars;

  if (preferHeightFirst && widthAtFullHeight <= cw + 0.5) {
    final padH = ((cw - widthAtFullHeight) / 2).clamp(0.0, cw);
    return VideoFrameLayout(
      insets: EdgeInsets.fromLTRB(padH, 0, padH, 0),
      fit: BoxFit.fitHeight,
      alignment: Alignment.center,
    );
  }

  // Theater (fillWindow): proportional contain. Ultrawide panes get side
  // pillarbox for 16:9 — never width-fill + clip (that stretched Soft Texture
  // via BoxFit.fill into a window-AR box). Near-overflow (chrome eating a few
  // dozen px on an otherwise ~16:9 window) still width-fills so the picture
  // stays edge-flush without postage-stamp letterboxing.
  if (fillWindow) {
    if (heightAtFullWidth <= ch + 0.5) {
      final vPad = ((ch - heightAtFullWidth) / 2).clamp(0.0, ch);
      return VideoFrameLayout(
        insets: EdgeInsets.fromLTRB(0, vPad, 0, vPad),
        fit: BoxFit.fitWidth,
        alignment: Alignment.center,
      );
    }
    const smallOverflowFrac = 0.08;
    final overflowFrac = (heightAtFullWidth - ch) / heightAtFullWidth;
    if (overflowFrac <= smallOverflowFrac) {
      return const VideoFrameLayout(
        insets: EdgeInsets.zero,
        fit: BoxFit.fitWidth,
        alignment: Alignment.center,
      );
    }
    final padH = ((cw - widthAtFullHeight) / 2).clamp(0.0, cw);
    return VideoFrameLayout(
      insets: EdgeInsets.fromLTRB(padH, 0, padH, 0),
      fit: BoxFit.fitHeight,
      alignment: Alignment.center,
    );
  }

  if (heightAtFullWidth <= ch + 0.5) {
    final topPad = (ch - heightAtFullWidth).clamp(0.0, ch);
    return VideoFrameLayout(
      insets: EdgeInsets.fromLTRB(0, topPad, 0, 0),
      fit: BoxFit.fitWidth,
      alignment: Alignment.bottomCenter,
    );
  }

  final padH = ((cw - widthAtFullHeight) / 2).clamp(0.0, cw);
  return VideoFrameLayout(
    insets: EdgeInsets.fromLTRB(padH, 0, padH, 0),
    fit: BoxFit.fitHeight,
    alignment: Alignment.center,
  );
}
