import { afterEach, describe, expect, it } from "vitest";
import {
  clampRangeEndToMaxSpan,
  smbMaxRangeChunkBytes,
} from "./stream-backpressure.js";

describe("stream-backpressure", () => {
  const prev = process.env.SMB_MAX_RANGE_CHUNK_BYTES;

  afterEach(() => {
    if (prev === undefined) delete process.env.SMB_MAX_RANGE_CHUNK_BYTES;
    else process.env.SMB_MAX_RANGE_CHUNK_BYTES = prev;
  });

  it("defaults range chunk to 8 MiB", () => {
    delete process.env.SMB_MAX_RANGE_CHUNK_BYTES;
    expect(smbMaxRangeChunkBytes()).toBe(8 * 1024 * 1024);
  });

  it("clamps inclusive end to max span", () => {
    const start = 0;
    const end = 99_999_999;
    const size = 100_000_000;
    const maxSpan = 8 * 1024 * 1024;
    expect(clampRangeEndToMaxSpan(start, end, size, maxSpan)).toBe(
      start + maxSpan - 1
    );
  });
});
