import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { computeMusicVideoSiloDestination } from "./library-music-video-silo-move.js";
import type { LibraryRootEntry } from "./library-config.js";

function entry(
  basePath: string,
  libraryCategory?: LibraryRootEntry["libraryCategory"]
): LibraryRootEntry {
  return {
    id: 1,
    label: "t",
    url: "smb://h/s",
    backend: "smb",
    root: { host: "h", share: "s", basePath },
    ...(libraryCategory != null ? { libraryCategory } : {}),
  };
}

describe("computeMusicVideoSiloDestination", () => {
  it("puts Music Videos inside a container root (no silo hint)", () => {
    const { destAbsolutePath, newCatalogRel } = computeMusicVideoSiloDestination(
      entry("/Video"),
      "Queen/x.mkv",
      "x.mkv"
    );
    assert.equal(destAbsolutePath, "/Video/Music Videos/x.mkv");
    assert.equal(newCatalogRel, "Music Videos/x.mkv");
  });

  it("siblings Music Videos beside a Movies-named root", () => {
    const { destAbsolutePath, newCatalogRel } = computeMusicVideoSiloDestination(
      entry("/Video/Movies"),
      "x.mkv",
      "x.mkv"
    );
    assert.equal(destAbsolutePath, "/Video/Music Videos/x.mkv");
    assert.equal(newCatalogRel, "../Music Videos/x.mkv");
  });

  it("siblings at share root for /Movies-only library", () => {
    const { destAbsolutePath, newCatalogRel } = computeMusicVideoSiloDestination(
      entry("/Movies"),
      "x.mkv",
      "x.mkv"
    );
    assert.equal(destAbsolutePath, "/Music Videos/x.mkv");
    assert.equal(newCatalogRel, "../Music Videos/x.mkv");
  });

  it("siblings beside root when libraryCategory is movie on a generic path", () => {
    const { destAbsolutePath } = computeMusicVideoSiloDestination(
      entry("/QueenHits", "movie"),
      "sub/x.mkv",
      "x.mkv"
    );
    assert.equal(destAbsolutePath, "/Music Videos/x.mkv");
  });
});
