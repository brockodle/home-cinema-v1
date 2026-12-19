import assert from "node:assert/strict";
import { describe, it } from "node:test";

import { computeCategoryCounts } from "./library-catalog.js";
import type { CatalogItem } from "./library-catalog.js";

describe("computeCategoryCounts", () => {
  it("counts rows per silo", () => {
    const items = [
      { root: 0, path: "m/a.mkv", category: "movie" },
      { root: 0, path: "t/a.mkv", category: "tv" },
      { root: 0, path: "t/b.mkv", category: "tv" },
      { root: 0, path: "mu/a.flac", category: "music" },
    ] as CatalogItem[];
    assert.deepEqual(computeCategoryCounts(items), {
      movie: 1,
      tv: 2,
      music: 1,
      music_video: 0,
    });
  });
});
