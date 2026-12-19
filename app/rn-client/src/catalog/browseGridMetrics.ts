/** Flutter LibraryBrowseGridMetrics + compact phone densify for RN. */

import { LayoutBreakpoints } from '../layout/breakpoints';

export const BrowseGridMetrics = {
  posterCrossExtent: 175 * 1.15, // 201.25
  mainAxisExtent: 300 * 1.15, // 345
  minPosterCrossExtent: 140,
  maxPosterCrossExtent: 240,
  tileRadius: 0,
  captionScale: (175 * 1.15) / 240,
  compactBreakpoint: LayoutBreakpoints.compact,

  gutter(scale?: number): number {
    return 17 * (scale ?? this.captionScale);
  },
  gridPad(scale?: number): number {
    return 22 * (scale ?? this.captionScale);
  },
  captionPad(scale?: number): number {
    return 14 * (scale ?? this.captionScale);
  },
  titleSize(scale?: number): number {
    const s = scale ?? this.captionScale;
    return Math.max(9, 19.8 * s - 5);
  },
  subtitleSize(scale?: number): number {
    const s = scale ?? this.captionScale;
    return Math.max(8, 15.4 * s - 5);
  },

  /** Cap scale on phones so pad/gutter do not inflate from the 240 clamp. */
  layoutScale(crossExtent: number, viewportWidth: number): number {
    const raw = crossExtent / this.posterCrossExtent;
    if (viewportWidth < this.compactBreakpoint) return Math.min(1, raw);
    return raw;
  },

  responsiveCrossExtent(viewportWidth: number): number {
    const ideal =
      viewportWidth < this.compactBreakpoint
        ? this.minPosterCrossExtent
        : this.posterCrossExtent;
    const pad =
      viewportWidth < this.compactBreakpoint
        ? 12
        : this.gridPad();
    const gut =
      viewportWidth < this.compactBreakpoint
        ? 10
        : this.gutter();
    const inner = Math.max(0, viewportWidth - pad * 2);
    if (inner <= 0) return ideal;
    const cols = Math.max(1, Math.floor((inner + gut) / (ideal + gut)));
    const fitted = (inner - (cols - 1) * gut) / cols;
    const maxCross =
      viewportWidth < this.compactBreakpoint
        ? Math.min(this.maxPosterCrossExtent, Math.max(ideal, fitted))
        : this.maxPosterCrossExtent;
    return Math.min(maxCross, Math.max(this.minPosterCrossExtent, fitted));
  },

  mainAxisForCrossExtent(crossExtent: number): number {
    return this.mainAxisExtent * (crossExtent / this.posterCrossExtent);
  },

  /** Columns that fit [viewportWidth] for FlatList numColumns. */
  columnCount(viewportWidth: number): number {
    const cross = this.responsiveCrossExtent(viewportWidth);
    const scale = this.layoutScale(cross, viewportWidth);
    const pad =
      viewportWidth < this.compactBreakpoint
        ? 12
        : this.gridPad(scale);
    const gut =
      viewportWidth < this.compactBreakpoint
        ? 10
        : this.gutter(scale);
    const inner = Math.max(0, viewportWidth - pad * 2);
    return Math.max(1, Math.floor((inner + gut) / (cross + gut)));
  },
} as const;

export const HomeHubMetrics = {
  pagePaddingH: 48,
  sectionTitleSize: 28,
  sectionHeaderGap: 24,
  collectionTileWidth: 560,
  collectionTileHeight: 240,
  collectionGap: 24,
  minCollectionTileWidth: 220,
  cwThumbnailWidth: 440,
  cwThumbnailHeight: 248,
  cwTileGap: 32,
  cwCaptionGap: 16,
  bodyTitleSize: 22,
  bodySubtitleSize: 16,
  minCwTileWidth: 140,
  tileRadius: 0,
  progressBarHeight: 4,
  compactCollectionTitleSize: 20,

  fitItemWidth(ideal: number, maxRow: number, min = 140): number {
    if (ideal <= maxRow) return ideal;
    return Math.min(ideal, Math.max(min, maxRow));
  },
} as const;
