import { describe, expect, it } from 'vitest';
import {
  LayoutBreakpoints,
  TvEpisodeGridMetrics,
  layoutTierForWidth,
} from './breakpoints';

describe('layoutTierForWidth', () => {
  it('classifies compact / medium / expanded', () => {
    expect(layoutTierForWidth(390).isCompact).toBe(true);
    expect(layoutTierForWidth(720).isMedium).toBe(true);
    expect(layoutTierForWidth(1400).isExpanded).toBe(true);
    expect(layoutTierForWidth(390).pagePad).toBeLessThan(
      layoutTierForWidth(1400).pagePad
    );
  });
});

describe('TvEpisodeGridMetrics', () => {
  it('fills the viewport with columns near ideal cross extent', () => {
    const pad = 20;
    const width = 1400;
    const cols = TvEpisodeGridMetrics.columnCount(width, pad);
    const card = TvEpisodeGridMetrics.cardWidth(width, pad);
    expect(cols).toBeGreaterThanOrEqual(3);
    const inner = width - pad * 2;
    const used = card * cols + TvEpisodeGridMetrics.gutter * (cols - 1);
    expect(used).toBeCloseTo(inner, 0);
  });

  it('densifies to 2+ columns on compact phones', () => {
    expect(
      TvEpisodeGridMetrics.columnCount(LayoutBreakpoints.compact - 40, 12)
    ).toBeGreaterThanOrEqual(2);
    expect(TvEpisodeGridMetrics.columnCount(390, 12)).toBeGreaterThanOrEqual(2);
  });
});
