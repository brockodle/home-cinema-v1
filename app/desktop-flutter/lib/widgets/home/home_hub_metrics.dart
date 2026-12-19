import 'package:flutter/material.dart';

/// Shared layout tokens for the Home hub (~2× prior scale, square corners).
abstract final class HomeHubMetrics {
  static const pagePaddingH = 48.0;
  static const sectionTitleSize = 44.0;
  static const sectionPaddingTop = 48.0;
  static const sectionHeaderGap = 24.0;

  static const collectionTileWidth = 560.0;
  static const collectionTileHeight = 240.0;
  static const collectionGap = 24.0;
  static const collectionLabelSize = 36.0;
  static const collectionCountSize = 24.0;
  static const collectionInnerPad = 28.0;

  static const cwThumbnailWidth = 440.0;
  static const cwThumbnailHeight = 248.0;

  static const cwMoviePosterWidth = cwThumbnailWidth;
  static const cwMoviePosterHeight = cwThumbnailHeight;
  static const cwTvPosterWidth = cwThumbnailWidth;
  static const cwTvPosterHeight = cwThumbnailHeight;
  static const cwTileGap = 32.0;
  static const cwCaptionGap = 16.0;
  static const bodyTitleSize = 26.0;
  static const bodySubtitleSize = 22.0;

  /// Poster + caption block for shelf height budgeting.
  static const cwCaptionBlockHeight = 90.0;
  static double continueWatchingShelfHeight({required bool hasTv}) =>
      cwThumbnailHeight + cwCaptionGap + cwCaptionBlockHeight;

  static const emptyShelfHeight = 120.0;
  static const tileRadius = 0.0;

  static const minCollectionTileWidth = 220.0;
  static const minCwTileWidth = 140.0;

  /// How many equal-width columns fit in a row without shrinking below [minItemWidth].
  static int uniformColumnCount({
    required double innerWidth,
    required int itemCount,
    required double idealItemWidth,
    required double minItemWidth,
    required double gap,
  }) {
    if (itemCount <= 0) return 1;
    var cols = ((innerWidth + gap) / (idealItemWidth + gap)).floor();
    cols = cols.clamp(1, itemCount);
    while (cols > 1) {
      final width = (innerWidth - (cols - 1) * gap) / cols;
      if (width >= minItemWidth) break;
      cols--;
    }
    return cols;
  }

  /// Width for each cell when laying out [columns] across [innerWidth].
  static double uniformItemWidth({
    required double innerWidth,
    required int columns,
    required double idealItemWidth,
    required double minItemWidth,
    required double gap,
  }) {
    final columnsClamped = columns.clamp(1, 999);
    final raw =
        (innerWidth - (columnsClamped - 1) * gap) / columnsClamped;
    return raw.clamp(minItemWidth, idealItemWidth);
  }

  /// Shrinks a tile to the row when the viewport is narrower than its ideal width.
  static double fitItemWidth({
    required double idealWidth,
    required double maxRowWidth,
    double minWidth = minCwTileWidth,
  }) {
    if (idealWidth <= maxRowWidth) return idealWidth;
    return maxRowWidth.clamp(minWidth, idealWidth);
  }

  static EdgeInsets get shelfContentPadding => const EdgeInsets.fromLTRB(
        pagePaddingH,
        0,
        pagePaddingH,
        8,
      );
}
