import 'dart:math' as math;

/// Shared poster grid sizing for TV/Movies browse (Home-style square tiles).
abstract final class LibraryBrowseGridMetrics {
  /// Legacy reference width before +15% bump.
  static const legacyPosterCrossExtent = 175.0;

  static const posterCrossExtent = legacyPosterCrossExtent * 1.15;
  static const mainAxisExtent = 300.0 * 1.15;

  static const captionScale = posterCrossExtent / 240.0;

  static const tileRadius = 0.0;
  static const minPosterCrossExtent = 140.0;
  static const maxPosterCrossExtent = 240.0;

  static const _titleSizeBase = 19.8;
  static const _subtitleSizeBase = 15.4;
  static const _captionFontTrim = 5.0;

  static double gutter([double? scale]) => 17.0 * (scale ?? captionScale);
  static double gridPad([double? scale]) => 22.0 * (scale ?? captionScale);
  static double captionPad([double? scale]) => 14.0 * (scale ?? captionScale);
  static double titleSize([double? scale]) {
    final s = scale ?? captionScale;
    return math.max(9.0, _titleSizeBase * s - _captionFontTrim);
  }

  static double subtitleSize([double? scale]) {
    final s = scale ?? captionScale;
    return math.max(8.0, _subtitleSizeBase * s - _captionFontTrim);
  }

  /// Grow tiles modestly on wide viewports; shrink toward [minPosterCrossExtent].
  static double responsiveCrossExtent(double viewportWidth) {
    final inner = math.max(0.0, viewportWidth - gridPad() * 2);
    if (inner <= 0) return posterCrossExtent;
    final cols = math.max(
      1,
      ((inner + gutter()) / (posterCrossExtent + gutter())).floor(),
    );
    final fitted = (inner - (cols - 1) * gutter()) / cols;
    return fitted.clamp(minPosterCrossExtent, maxPosterCrossExtent);
  }

  static double mainAxisForCrossExtent(double crossExtent) {
    return mainAxisExtent * (crossExtent / posterCrossExtent);
  }
}

/// Back-compat aliases — music grids keep legacy sizing.
const double kLibraryPosterGridTileCrossExtentLegacy = 175.0;
const double kLibraryPosterGridCaptionScaleLegacy =
    kLibraryPosterGridTileCrossExtentLegacy / 240.0;

/// TV/Movies Home-style browse grids.
const double kLibraryPosterGridTileCrossExtent =
    LibraryBrowseGridMetrics.posterCrossExtent;
const double kLibraryPosterGridCaptionScale =
    LibraryBrowseGridMetrics.captionScale;
