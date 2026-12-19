/**
 * Resolve horizontal scrub fraction on web + native.
 * RN-web often reports locationX=0; prefer offsetX / clientX against a measured track origin.
 */

export type ScrubPointerCoords = {
  locationX?: number;
  offsetX?: number;
  clientX?: number;
  pageX?: number;
};

export function scrubFractionFromCoords(
  ne: ScrubPointerCoords,
  trackWidth: number,
  trackOriginX: number,
  opts?: { preferClientX?: boolean }
): number {
  const preferClientX = opts?.preferClientX === true;
  let x = Number.NaN;
  if (typeof ne.offsetX === 'number' && Number.isFinite(ne.offsetX)) {
    x = ne.offsetX;
  } else if (
    preferClientX &&
    typeof ne.clientX === 'number' &&
    Number.isFinite(ne.clientX)
  ) {
    x = ne.clientX - trackOriginX;
  } else if (typeof ne.pageX === 'number' && Number.isFinite(ne.pageX)) {
    x = ne.pageX - trackOriginX;
  } else if (typeof ne.locationX === 'number' && Number.isFinite(ne.locationX)) {
    x = ne.locationX;
  }
  if (!Number.isFinite(x)) x = 0;
  const w = Math.max(1, trackWidth);
  return Math.max(0, Math.min(1, x / w));
}

export function scrubFractionFromEvent(
  e: { nativeEvent: ScrubPointerCoords },
  trackWidth: number,
  trackOriginX: number
): number {
  // Web / RN-web: locationX is often 0 — prefer clientX against measured origin.
  const preferClientX = typeof document !== 'undefined';
  return scrubFractionFromCoords(e.nativeEvent ?? {}, trackWidth, trackOriginX, {
    preferClientX,
  });
}

export function measureTrackOriginX(
  node: {
    getBoundingClientRect?: () => DOMRect;
    measureInWindow?: (
      cb: (x: number, y: number, w: number, h: number) => void
    ) => void;
  } | null,
  fallback = 0
): Promise<number> {
  if (!node) return Promise.resolve(fallback);
  if (typeof node.getBoundingClientRect === 'function') {
    try {
      return Promise.resolve(node.getBoundingClientRect().left);
    } catch {
      /* fall through */
    }
  }
  if (typeof node.measureInWindow === 'function') {
    return new Promise((resolve) => {
      try {
        node.measureInWindow!((x) => resolve(x));
      } catch {
        resolve(fallback);
      }
    });
  }
  return Promise.resolve(fallback);
}
