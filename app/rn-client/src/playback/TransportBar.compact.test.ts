import { describe, expect, it } from 'vitest';

/** Compact transport must stay under stage budget (~90px content). */
export function compactTransportHeightBudget(opts: {
  hasMeta: boolean;
  buttonRow: number;
  scrubRow: number;
  padding: number;
  metaLine: number;
}): number {
  return (
    opts.padding +
    (opts.hasMeta ? opts.metaLine : 0) +
    opts.scrubRow +
    opts.buttonRow
  );
}

describe('compact TransportBar height budget', () => {
  it('fits under 90px for dense phone chrome', () => {
    const h = compactTransportHeightBudget({
      hasMeta: true,
      metaLine: 14,
      scrubRow: 22,
      buttonRow: 40,
      padding: 10,
    });
    expect(h).toBeLessThanOrEqual(90);
  });
});
