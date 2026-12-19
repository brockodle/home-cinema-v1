import assert from "node:assert/strict";
import { mkdtemp, rm, writeFile } from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import { afterEach, describe, it } from "node:test";
import {
  aggregateCatalogChangeRecords,
  buildCatalogChangesResponse,
  patchCatalogChangelogForTests,
  resetCatalogChangelogForTests,
} from "./catalog-changelog.js";
import {
  applyCatalogItemPatches,
  carryForwardStickyMusicArtistFields,
  emptyCatalogPayload,
  type CatalogItem,
} from "./library-catalog.js";

describe("portrait sync integration", () => {
  let tmpDir: string;
  const prevCatalogFile = process.env.SMB_CATALOG_FILE;
  const prevChangelogFile = process.env.SMB_CATALOG_CHANGELOG_FILE;

  afterEach(async () => {
    if (prevCatalogFile === undefined) delete process.env.SMB_CATALOG_FILE;
    else process.env.SMB_CATALOG_FILE = prevCatalogFile;
    if (prevChangelogFile === undefined) delete process.env.SMB_CATALOG_CHANGELOG_FILE;
    else process.env.SMB_CATALOG_CHANGELOG_FILE = prevChangelogFile;
    resetCatalogChangelogForTests();
    if (tmpDir) await rm(tmpDir, { recursive: true, force: true });
  });

  function musicRow(
    rel: string,
    extra?: Partial<CatalogItem>
  ): CatalogItem {
    return {
      root: 0,
      path: rel,
      category: "music",
      fileName: rel.split("/").pop() ?? rel,
      title: "Track",
      posterUrl: null,
      overview: null,
      kind: "music",
      pathArtist: "Artist A",
      musicArtistMbid: "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee",
      ...extra,
    };
  }

  it("stamp then enrichment-shaped patch keeps portrait on disk and in aggregated changes", async () => {
    tmpDir = await mkdtemp(path.join(os.tmpdir(), "hc-portrait-sync-"));
    process.env.SMB_CATALOG_FILE = path.join(tmpDir, "smb-catalog.json");
    process.env.SMB_CATALOG_CHANGELOG_FILE = path.join(
      tmpDir,
      "catalog-changelog.json"
    );

    const portrait = "c".repeat(64) + ".jpg";
    const rel = "Music/Artist A/Album/t1.mp3";
    const seed = {
      ...emptyCatalogPayload(),
      items: [musicRow(rel)],
      itemCount: 1,
      catalogRevision: 1,
    };
    await writeFile(process.env.SMB_CATALOG_FILE, JSON.stringify(seed), "utf8");

    const stamped = await applyCatalogItemPatches([
      {
        root: 0,
        path: rel,
        item: musicRow(rel, { artistPortraitLocalKey: portrait }),
      },
    ]);
    assert.ok(stamped);
    assert.equal(stamped!.payload.items[0]!.artistPortraitLocalKey, portrait);

    const enriched = await applyCatalogItemPatches([
      {
        root: 0,
        path: rel,
        item: musicRow(rel, { title: "Track (enriched)" }),
      },
    ]);
    assert.ok(enriched);
    assert.equal(enriched!.payload.items[0]!.artistPortraitLocalKey, portrait);

    const net = aggregateCatalogChangeRecords([
      {
        revision: 2,
        added: [],
        updated: [musicRow(rel, { artistPortraitLocalKey: portrait })],
        removed: [],
      },
      {
        revision: 3,
        added: [],
        updated: [musicRow(rel, { title: "Track (enriched)" })],
        removed: [],
      },
    ]);
    assert.equal(net.updated[0]!.artistPortraitLocalKey, portrait);

    patchCatalogChangelogForTests([
      {
        revision: 2,
        added: [],
        updated: [musicRow(rel, { artistPortraitLocalKey: portrait })],
        removed: [],
      },
      {
        revision: 3,
        added: [],
        updated: [musicRow(rel, { title: "Track (enriched)" })],
        removed: [],
      },
    ]);
    const response = await buildCatalogChangesResponse(1, 3, "t", 1);
    assert.equal("updated" in response && response.updated.length, 1);
    if ("updated" in response) {
      assert.equal(response.updated[0]!.artistPortraitLocalKey, portrait);
    }
  });

  it("carryForwardStickyMusicArtistFields keeps portrait when enrichment omits it", () => {
    const portrait = "d".repeat(64) + ".jpg";
    const prev = musicRow("Music/A/t.mp3", { artistPortraitLocalKey: portrait });
    const next = musicRow("Music/A/t.mp3", { title: "Enriched" });
    const merged = carryForwardStickyMusicArtistFields(prev, next);
    assert.equal(merged.artistPortraitLocalKey, portrait);
    assert.equal(merged.title, "Enriched");
  });
});
