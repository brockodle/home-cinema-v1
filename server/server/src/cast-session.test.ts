import assert from "node:assert/strict";
import { beforeEach, describe, it } from "node:test";

import {
  _resetCastSessionForTest,
  getCastSession,
  patchCastSession,
  replaceCastSession,
  upsertCastSession,
} from "./cast-session.js";

describe("cast session", () => {
  beforeEach(() => {
    _resetCastSessionForTest();
    process.env.PUBLIC_APP_URL = "http://nas.example:8787";
    process.env.CAST_STREAM_MODE = "progressive";
  });

  it("upsert builds HTTP playback URL with remux for mkv", () => {
    const s = upsertCastSession({
      root: 0,
      path: "TV Shows/Show/Season 1/S01E01.mkv",
      title: "Show",
      resumeSec: 42,
    });
    assert.equal(s.remux, true);
    assert.equal(s.streamMode, "hls");
    assert.match(s.playbackUrl, /master\.m3u8/);
    assert.equal(s.hlsUrl, s.playbackUrl);
    assert.equal(s.apiBase, "http://nas.example:8787");
  });

  it("remux forces HLS even when CAST_STREAM_MODE is progressive", () => {
    process.env.CAST_STREAM_MODE = "progressive";
    const s = upsertCastSession({
      root: 0,
      path: "Movies/Film.mkv",
      title: "Film",
    });
    assert.equal(s.streamMode, "hls");
    assert.match(s.playbackUrl, /master\.m3u8/);
  });

  it("upsert builds HLS url when stream mode is hls", () => {
    process.env.CAST_STREAM_MODE = "hls";
    const s = upsertCastSession({
      root: 0,
      path: "TV Shows/Show/Season 1/S01E01.mkv",
      title: "Show",
    });
    assert.match(s.playbackUrl, /master\.m3u8/);
    assert.equal(s.streamMode, "hls");
    assert.equal(s.hlsUrl, s.playbackUrl);
  });

  it("advanceQueue loads next binge item", () => {
    upsertCastSession({
      root: 0,
      path: "TV Shows/Show/Season 1/S01E01.mkv",
      queue: [
        { root: 0, path: "TV Shows/Show/Season 1/S01E02.mkv", title: "Ep 2" },
        { root: 0, path: "TV Shows/Show/Season 1/S01E03.mkv", title: "Ep 3" },
      ],
    });
    const next = patchCastSession({ advanceQueue: true });
    assert.ok(next);
    assert.equal(next.path, "TV Shows/Show/Season 1/S01E02.mkv");
    assert.equal(next.queue.length, 1);
    assert.equal(getCastSession()?.path, "TV Shows/Show/Season 1/S01E02.mkv");
  });

  it("replaceCastSession always uses a new session id", () => {
    const a = replaceCastSession({
      root: 0,
      path: "Movies/A.mkv",
      title: "A",
    });
    const b = replaceCastSession({
      root: 0,
      path: "Movies/B.mkv",
      title: "B",
    });
    assert.notEqual(a.sessionId, b.sessionId);
  });

  it("upsert uses new session id when path changes", () => {
    const a = upsertCastSession({ root: 0, path: "Movies/A.mkv", title: "A" });
    const b = upsertCastSession({ root: 0, path: "Movies/B.mkv", title: "B" });
    assert.notEqual(a.sessionId, b.sessionId);
  });
});
