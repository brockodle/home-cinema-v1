/**
 * Shared viewport breakpoints for RN web + native.
 * Prefer these over one-off width checks so library / hub / detail stay aligned.
 */

export const LayoutBreakpoints = {
  /** Phone portrait / narrow web */
  compact: 600,
  /** Tablet / small laptop */
  medium: 900,
  /** Wide desktop */
  expanded: 1200,
} as const;

export type LayoutTier = {
  width: number;
  isCompact: boolean;
  isMedium: boolean;
  isExpanded: boolean;
  /** Horizontal page inset (Flutter AppSpacing.gridOuter–ish). */
  pagePad: number;
  /** Hero / meta strip inset. */
  detailPad: number;
};

export function layoutTierForWidth(width: number): LayoutTier {
  const w = Math.max(0, width);
  const isCompact = w < LayoutBreakpoints.compact;
  const isMedium = w >= LayoutBreakpoints.compact && w < LayoutBreakpoints.medium;
  const isExpanded = w >= LayoutBreakpoints.expanded;
  return {
    width: w,
    isCompact,
    isMedium,
    isExpanded,
    pagePad: isCompact ? 12 : w < LayoutBreakpoints.medium ? 16 : 22,
    detailPad: isCompact ? 12 : 20,
  };
}

/**
 * TV episode grid — Flutter desktop ideal 304; compact densifies to 2+ cols.
 */
export const TvEpisodeGridMetrics = {
  /** Ideal still width (Flutter kTvEpisodePosterGridCrossExtent). */
  idealCrossExtent: 304,
  /** Compact phone ideal so ~390px yields 2 columns. */
  compactIdealCrossExtent: 160,
  minCrossExtent: 140,
  gutter: 16,
  compactGutter: 10,

  columnCount(viewportWidth: number, horizontalPad: number): number {
    const compact = viewportWidth < LayoutBreakpoints.compact;
    const ideal = compact ? this.compactIdealCrossExtent : this.idealCrossExtent;
    const gut = compact ? this.compactGutter : this.gutter;
    const inner = Math.max(0, viewportWidth - horizontalPad * 2);
    if (inner <= 0) return 1;
    const cols = Math.max(1, Math.floor((inner + gut) / (ideal + gut)));
    return compact ? Math.max(2, cols) : cols;
  },

  /** Card width that tiles the full inner width (no side dead space). */
  cardWidth(viewportWidth: number, horizontalPad: number): number {
    const compact = viewportWidth < LayoutBreakpoints.compact;
    const gut = compact ? this.compactGutter : this.gutter;
    const cols = this.columnCount(viewportWidth, horizontalPad);
    const inner = Math.max(0, viewportWidth - horizontalPad * 2);
    return Math.max(this.minCrossExtent, (inner - gut * (cols - 1)) / cols);
  },

  gapForWidth(viewportWidth: number): number {
    return viewportWidth < LayoutBreakpoints.compact
      ? this.compactGutter
      : this.gutter;
  },
} as const;
