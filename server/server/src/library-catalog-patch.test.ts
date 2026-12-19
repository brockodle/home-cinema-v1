import assert from "node:assert/strict";
import { mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import { afterEach, describe, it } from "node:test";
import {
  applyCatalogItemPatches,
  emptyCatalogPayload,
  patchCatalogItemsByPath,
  readCatalogPayloadFromDisk,
} from "./library-catalog.js";

describe("patchCatalogItemsByPath", () => {
  let tmpDir: string;
  const prevCatalogFile = process.env.SMB_CATALOG_FILE;

  afterEach(async () => {
    if (prevCatalogFile === undefined) delete process.env.SMB_CATALOG_FILE;
    else process.env.SMB_CATALOG_FILE = prevCatalogFile;
    if (tmpDir) await rm(tmpDir, { recursive: true, force: true });
  });

  it("upserts a row when the on-disk catalog is empty", async () => {
    tmpDir = await mkdtemp(path.join(os.tmpdir(), "hc-catalog-"));
    process.env.SMB_CATALOG_FILE = path.join(tmpDir, "smb-catalog.json");

    const item = {
      root: 11,
      path: "Rubber Johnny.divx",
      fileName: "Rubber Johnny.divx",
      category: "music_video" as const,
      title: "Rubber Johnny",
      posterUrl: null,
      overview: null,
      kind: "music_video",
      unmatched: false,
      contentStamp: "0",
    };

    const out = await patchCatalogItemsByPath([
      { root: 11, path: "Rubber Johnny.divx", item },
    ]);
    assert.ok(out);
    assert.equal(out!.itemCount, 1);
    assert.equal(out!.items[0]!.path, "Rubber Johnny.divx");

    const snap = await readCatalogPayloadFromDisk();
    assert.equal(snap?.items.length, 1);
    const raw = await readFile(process.env.SMB_CATALOG_FILE!, "utf8");
    assert.ok(raw.includes("Rubber Johnny"));
  });

  it("emptyCatalogPayload is a valid v3 baseline", () => {
    const p = emptyCatalogPayload();
    assert.equal(p.version, 3);
    assert.deepEqual(p.items, []);
    assert.equal(p.catalogRevision, 0);
  });

  it("applyCatalogItemPatches merges rows without enqueueing a nested mutation", async () => {
    tmpDir = await mkdtemp(path.join(os.tmpdir(), "hc-catalog-"));
    const catalogPath = path.join(tmpDir, "smb-catalog.json");
    process.env.SMB_CATALOG_FILE = catalogPath;

    const base = {
      root: 0,
      path: "Music/Artist A/Album/t1.mp3",
      fileName: "t1.mp3",
      category: "music" as const,
      title: "Track",
      posterUrl: null,
      overview: null,
      kind: "music",
      pathArtist: "Artist A",
      musicArtistMbid: null,
    };
    const seed = {
      ...emptyCatalogPayload(),
      items: [base],
      itemCount: 1,
      catalogRevision: 1,
    };
    await writeFile(catalogPath, JSON.stringify(seed), "utf8");

    const mbid = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee";
    const applied = await applyCatalogItemPatches([
      {
        root: 0,
        path: base.path,
        item: { ...base, musicArtistMbid: mbid },
      },
    ]);
    assert.ok(applied);
    assert.equal(applied!.payload.catalogRevision, 2);
    assert.equal(applied!.payload.items[0]!.musicArtistMbid, mbid);
  });

  it("applyCatalogItemPatches retains artistPortraitLocalKey when patch omits it", async () => {
    tmpDir = await mkdtemp(path.join(os.tmpdir(), "hc-catalog-"));
    const catalogPath = path.join(tmpDir, "smb-catalog.json");
    process.env.SMB_CATALOG_FILE = catalogPath;

    const portrait = "b".repeat(64) + ".jpg";
    const base = {
      root: 0,
      path: "Music/Artist A/Album/t1.mp3",
      fileName: "t1.mp3",
      category: "music" as const,
      title: "Track",
      posterUrl: null,
      overview: null,
      kind: "music",
      pathArtist: "Artist A",
      musicArtistMbid: "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee",
      artistPortraitLocalKey: portrait,
    };
    const seed = {
      ...emptyCatalogPayload(),
      items: [base],
      itemCount: 1,
      catalogRevision: 1,
    };
    await writeFile(catalogPath, JSON.stringify(seed), "utf8");

    const applied = await applyCatalogItemPatches([
      {
        root: 0,
        path: base.path,
        item: {
          ...base,
          artistPortraitLocalKey: undefined,
          title: "Track (enriched)",
        },
      },
    ]);
    assert.ok(applied);
    assert.equal(applied!.payload.items[0]!.artistPortraitLocalKey, portrait);
    assert.equal(applied!.payload.items[0]!.title, "Track (enriched)");
  });
});
