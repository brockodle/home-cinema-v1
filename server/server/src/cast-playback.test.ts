import assert from "node:assert/strict";
import { beforeEach, describe, it } from "node:test";

import {
  buildCastFilePlaybackUrl,
  castFileNeedsRemux,
  castPlaybackConfigured,
  castReceiverPublicUrl,
} from "./cast-playback.js";

describe("cast playback", () => {
  beforeEach(() => {
    process.env.PUBLIC_APP_URL = "http://nas.example:8787";
    delete process.env.CAST_PLAYBACK_BASE_URL;
  });

  it("detects mkv remux need", () => {
    assert.equal(castFileNeedsRemux("movie.mkv"), true);
    assert.equal(castFileNeedsRemux("movie.mp4"), false);
  });

  it("builds cast file url on lan base", () => {
    const u = buildCastFilePlaybackUrl(0, "Movies/Film.mkv", { remux: true });
    assert.match(u, /^http:\/\/192\.168\.68\.63:8787\/api\/library\/file/);
    assert.match(u, /remux=1/);
    assert.match(u, /cast=1/);
  });

  it("configured when public url is lan", () => {
    assert.equal(castPlaybackConfigured(), true);
    process.env.PUBLIC_APP_URL = "http://127.0.0.1:8787";
    assert.equal(castPlaybackConfigured(), false);
  });

  it("receiver public url prefers https PUBLIC_APP_URL", () => {
    process.env.PUBLIC_APP_URL = "https://cinema.example.com";
    process.env.CAST_PLAYBACK_BASE_URL = "http://nas.example:8787";
    delete process.env.CAST_RECEIVER_PUBLIC_URL;
    assert.equal(
      castReceiverPublicUrl(),
      "https://cinema.example.com"
    );
    assert.match(
      buildCastFilePlaybackUrl(0, "TV/x.mkv", { remux: true }),
      /^http:\/\/192\.168\.68\.63:8787\//
    );
  });
});
