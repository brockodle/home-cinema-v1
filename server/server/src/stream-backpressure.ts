import { PassThrough, Readable } from "node:stream";

/** Limit in-flight bytes between SMB reads and the HTTP stack (helps Node RSS if the client is slow). */
const BRIDGE_HIGH_WATER_MARK = 4 * 1024 * 1024;

/**
 * Pipe a Node readable through a small highWaterMark PassThrough so `pause()`/`drain`
 * backpressure applies to the upstream SMB stream instead of buffering unbounded data in RAM.
 */
export function withReadableBackpressure(source: Readable): Readable {
  const bridge = new PassThrough({ highWaterMark: BRIDGE_HIGH_WATER_MARK });
  source.pipe(bridge);
  source.on("error", (err) => bridge.destroy(err));
  return bridge;
}

/** Max bytes per single 206 response for `/api/file` (open-ended ranges otherwise span to EOF). */
export function smbMaxRangeChunkBytes(): number {
  const raw = process.env.SMB_MAX_RANGE_CHUNK_BYTES;
  if (raw != null && raw.trim() !== "") {
    const n = Number(raw);
    if (Number.isFinite(n) && n >= 256 * 1024) return Math.floor(n);
  }
  return 8 * 1024 * 1024;
}

/** Shrink `end` so at most `maxSpan` bytes are returned (inclusive byte range). */
export function clampRangeEndToMaxSpan(
  start: number,
  end: number,
  size: number,
  maxSpan: number
): number {
  if (size <= 0 || start >= size) return end;
  const maxEnd = size - 1;
  const e = Math.min(end, maxEnd);
  const span = e - start + 1;
  if (span <= maxSpan) return e;
  return start + maxSpan - 1;
}
