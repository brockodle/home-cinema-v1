import assert from "node:assert/strict";
import { describe, it } from "node:test";

import { resolveCastRemuxInput } from "./cast-remux-input.js";
import type { LibraryStoragePool } from "./library-storage-pool.js";

const mockStorage = {
  getReadStream: async () => {
    throw new Error("storage pipe should not open for resume");
  },
} as unknown as LibraryStoragePool;

describe("resolveCastRemuxInput resume", () => {
  const requestUrl =
    "http://nas.example:8787/api/library/file?root=6&path=Show%2FS01E01.mkv";

  it("ssh + startSec=0 uses storage pipe", () => {
    const input = resolveCastRemuxInput(
      mockStorage,
      { backend: "ssh", remotePath: "/mnt/tv/Show/S01E01.mkv" },
      requestUrl,
      6,
      "Show/S01E01.mkv"
    );
    assert.equal(input.kind, "storage");
  });

  it("ssh + startSec>0 uses raw HTTP (seekable) not pipe", () => {
    const input = resolveCastRemuxInput(
      mockStorage,
      { backend: "ssh", remotePath: "/mnt/tv/Show/S01E01.mkv" },
      requestUrl,
      6,
      "Show/S01E01.mkv",
      { startSec: 612 }
    );
    assert.equal(input.kind, "http");
    if (input.kind !== "http") return;
    assert.match(input.url, /\/api\/library\/file/);
    assert.match(input.url, /root=6/);
    assert.doesNotMatch(input.url, /remux=1/);
  });

  it("local + startSec still uses path", () => {
    const input = resolveCastRemuxInput(
      mockStorage,
      { backend: "local", absolutePath: "/data/Show/S01E01.mkv" },
      requestUrl,
      1,
      "Show/S01E01.mkv",
      { startSec: 120 }
    );
    assert.equal(input.kind, "path");
    if (input.kind === "path") {
      assert.equal(input.path, "/data/Show/S01E01.mkv");
    }
  });
});
