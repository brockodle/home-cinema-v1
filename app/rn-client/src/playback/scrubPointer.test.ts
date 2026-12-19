import { describe, expect, it } from 'vitest';
import { scrubFractionFromCoords } from './scrubPointer';

describe('scrubFractionFromCoords', () => {
  it('uses offsetX when present', () => {
    expect(
      scrubFractionFromCoords(
        { offsetX: 50, locationX: 0, clientX: 999 },
        100,
        0,
        { preferClientX: true }
      )
    ).toBe(0.5);
  });

  it('falls back to clientX - origin when preferred', () => {
    expect(
      scrubFractionFromCoords(
        { clientX: 250, locationX: 0 },
        200,
        50,
        { preferClientX: true }
      )
    ).toBe(1);
  });

  it('uses locationX when clientX path is off', () => {
    expect(
      scrubFractionFromCoords(
        { locationX: 25, clientX: 999 },
        100,
        0,
        { preferClientX: false }
      )
    ).toBe(0.25);
  });

  it('clamps to 0..1', () => {
    expect(scrubFractionFromCoords({ offsetX: -10 }, 100, 0)).toBe(0);
    expect(scrubFractionFromCoords({ offsetX: 500 }, 100, 0)).toBe(1);
  });
});
