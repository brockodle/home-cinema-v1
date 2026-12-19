import assert from "node:assert/strict";
import { existsSync, mkdirSync, rmSync, writeFileSync } from "node:fs";
import path from "node:path";
import { afterEach, describe, it } from "node:test";

import {
  _resetCastHlsForTest,
  buildCastHlsPlaybackUrl,
  castHlsReady,
  castHlsCacheDir,
  readCastHlsAssetRanged,
  resolveCastHlsInput,
  sanitizeCastHlsPlaylist,
} from "./cast-hls.js";
import { guessNextEpisodeRelativePath } from "./cast-binge.js";
import type { LibraryStoragePool } from "./library-storage-pool.js";

const mockStorage = {
  getReadStream: async () => {
    throw new Error("not used in resolveCastHlsInput tests");
  },
} as unknown as LibraryStoragePool;

describe("resolveCastHlsInput", () => {
  const base = {
    sessionId: "cast_resume_test",
    storage: mockStorage,
    requestUrl:
      "http://192.168.1.10:8787/api/library/file?root=1&path=TV%2FShow%2FS01E01.mkv",
    logicalFileName: "S01E01.mkv",
    root: 1,
    rel: "TV/Show/S01E01.mkv",
  };

  it("resumeSec=0 uses storage pipe for ssh files", () => {
    const r = resolveCastHlsInput({
      ...base,
      fileRef: { backend: "ssh", remotePath: "/media/TV/Show/S01E01.mkv" },
    });
    assert.equal(r.input.kind, "storage");
  });

  it("resumeSec>0 + local uses path input with startSec preserved", () => {
    const r = resolveCastHlsInput({
      ...base,
      fileRef: { backend: "local", absolutePath: "/mnt/TV/Show/S01E01.mkv" },
      streamOpts: { startSec: 600 },
    });
    assert.equal(r.input.kind, "path");
    if (r.input.kind === "path") {
      assert.equal(r.input.path, "/mnt/TV/Show/S01E01.mkv");
    }
    assert.equal(r.streamOpts?.startSec, 600);
  });

  it("resumeSec>0 + ssh uses raw HTTP not remux", () => {
    const r = resolveCastHlsInput({
      ...base,
      fileRef: { backend: "ssh", remotePath: "/media/TV/Show/S01E01.mkv" },
      streamOpts: { startSec: 600 },
    });
    assert.equal(r.input.kind, "http");
    if (r.input.kind === "http") {
      assert.doesNotMatch(r.input.url, /remux=1/);
      assert.doesNotMatch(r.input.url, /cast=1/);
      assert.match(r.input.url, /path=/);
    }
    assert.equal(r.streamOpts?.startSec, 600);
  });
});

import { guessNextEpisodeRelativePath } from "./cast-binge.js";

describe("cast-hls", () => {
  const sessionId = "cast_test_ready";

  afterEach(() => {
    _resetCastHlsForTest();
    const dir = path.join(castHlsCacheDir(), sessionId);
    if (existsSync(dir)) rmSync(dir, { recursive: true, force: true });
  });

  it("buildCastHlsPlaybackUrl encodes session id", () => {
    const u = buildCastHlsPlaybackUrl("cast_abc", "http://192.168.1.10:8787");
    assert.match(u, /\/api\/library\/cast\/hls\/cast_abc\/master\.m3u8$/);
  });

  it("castHlsReady requires master.m3u8 and a media segment", () => {
    const dir = path.join(castHlsCacheDir(), sessionId);
    mkdirSync(dir, { recursive: true });
    writeFileSync(path.join(dir, "master.m3u8"), "#EXTM3U\n");
    assert.equal(castHlsReady(sessionId), false);
    writeFileSync(path.join(dir, "seg_00000.ts"), "segment");
    assert.equal(castHlsReady(sessionId), true);
  });

  it("readCastHlsAssetRanged honors Range on segments", () => {
    const dir = path.join(castHlsCacheDir(), sessionId);
    mkdirSync(dir, { recursive: true });
    writeFileSync(path.join(dir, "seg_00000.ts"), "0123456789");
    const resp = readCastHlsAssetRanged(
      sessionId,
      "seg_00000.ts",
      "bytes=0-3"
    );
    assert.ok(resp);
    assert.equal(resp!.status, 206);
    assert.equal(resp!.body.toString(), "0123");
    assert.equal(resp!.contentRange, "bytes 0-3/10");
  });

  it("sanitizeCastHlsPlaylist drops segments not on disk during transcode", () => {
    const dir = path.join(castHlsCacheDir(), sessionId);
    mkdirSync(dir, { recursive: true });
    writeFileSync(path.join(dir, "seg_00000.ts"), "ok");
    const raw = [
      "#EXTM3U",
      "#EXT-X-TARGETDURATION:4",
      "#EXTINF:4.0,",
      "seg_00000.ts",
      "#EXTINF:4.0,",
      "seg_00001.ts",
    ].join("\n");
    const out = sanitizeCastHlsPlaylist(raw, dir, true);
    assert.match(out, /seg_00000\.ts/);
    assert.doesNotMatch(out, /seg_00001\.ts/);
    assert.match(out, /#EXT-X-PLAYLIST-TYPE:EVENT/);
  });
});

describe("cast-binge", () => {
  it("guessNextEpisodeRelativePath advances S01E01", () => {
    const next = guessNextEpisodeRelativePath(
      "TV/Show/Season 1/S01E01.mkv"
    );
    assert.equal(next, "TV/Show/Season 1/S01E02.mkv");
  });
});
