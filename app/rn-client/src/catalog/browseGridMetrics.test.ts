import { describe, expect, it } from 'vitest';
import { BrowseGridMetrics } from './browseGridMetrics';

describe('BrowseGridMetrics', () => {
  it('densifies phone widths to 2+ columns', () => {
    expect(BrowseGridMetrics.columnCount(360)).toBeGreaterThanOrEqual(2);
    expect(BrowseGridMetrics.columnCount(390)).toBeGreaterThanOrEqual(2);
    expect(BrowseGridMetrics.columnCount(430)).toBeGreaterThanOrEqual(2);
  });

  it('clamps cross extent and remount-safe column counts', () => {
    const narrow = BrowseGridMetrics.columnCount(360);
    const wide = BrowseGridMetrics.columnCount(1400);
    expect(narrow).toBeGreaterThanOrEqual(1);
    expect(wide).toBeGreaterThan(narrow);
    const cross = BrowseGridMetrics.responsiveCrossExtent(1400);
    expect(cross).toBeGreaterThanOrEqual(BrowseGridMetrics.minPosterCrossExtent);
    expect(cross).toBeLessThanOrEqual(BrowseGridMetrics.maxPosterCrossExtent);
    expect(BrowseGridMetrics.tileRadius).toBe(0);
  });

  it('caps layout scale on compact viewports', () => {
    const cross = BrowseGridMetrics.responsiveCrossExtent(390);
    expect(BrowseGridMetrics.layoutScale(cross, 390)).toBeLessThanOrEqual(1);
  });
});
