import assert from "node:assert/strict";
import { describe, it } from "node:test";

import { buildCastFilePlaybackUrl } from "./cast-playback.js";
import { castRemuxCacheDir } from "./cast-remux-spool.js";

describe("cast remux spool", () => {
  it("buildCastFilePlaybackUrl includes cast=1", () => {
    process.env.PUBLIC_APP_URL = "http://nas.example:8787";
    const u = buildCastFilePlaybackUrl(0, "TV/Show/S01E01.mkv", { remux: true });
    assert.match(u, /cast=1/);
    assert.match(u, /remux=1/);
  });

  it("castRemuxCacheDir resolves under server data", () => {
    const dir = castRemuxCacheDir();
    assert.match(dir, /cast-remux-cache$/);
  });
});
