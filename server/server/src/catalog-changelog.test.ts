import assert from "node:assert/strict";
import { describe, it } from "node:test";
import {
  aggregateCatalogChangeRecords,
  buildCatalogChangesResponse,
  diffCatalogItems,
  patchCatalogChangelogForTests,
  resetCatalogChangelogForTests,
} from "./catalog-changelog.js";
import type { CatalogItem } from "./library-catalog.js";

function item(
  root: number,
  rel: string,
  extra?: Partial<CatalogItem>
): CatalogItem {
  return {
    root,
    path: rel,
    category: "movie",
    fileName: rel.split("/").pop() ?? rel,
    title: rel,
    posterUrl: null,
    overview: null,
    kind: "movie",
    ...extra,
  };
}

describe("catalog changelog", () => {
  it("diffCatalogItems detects tmdbId-only movie update", () => {
    const prev = [
      item(0, "Movies/A.mkv", { contentStamp: "s100", tmdbId: null }),
    ];
    const next = [
      item(0, "Movies/A.mkv", {
        contentStamp: "s100",
        tmdbId: 550,
        posterUrl: "https://example.com/poster.jpg",
      }),
    ];
    const d = diffCatalogItems(prev, next, 2);
    assert.equal(d.updated.length, 1);
    assert.equal(d.updated[0]!.tmdbId, 550);
    assert.equal(d.added.length, 0);
    assert.equal(d.removed.length, 0);
  });

  it("diffCatalogItems detects artistPortraitLocalKey-only music update", () => {
    const portrait = "a".repeat(64) + ".jpg";
    const prev = [
      item(0, "Music/Artist/Album/t1.mp3", {
        category: "music",
        kind: "music",
        musicArtistMbid: "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee",
      }),
    ];
    const next = [
      item(0, "Music/Artist/Album/t1.mp3", {
        category: "music",
        kind: "music",
        musicArtistMbid: "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee",
        artistPortraitLocalKey: portrait,
      }),
    ];
    const d = diffCatalogItems(prev, next, 2);
    assert.equal(d.updated.length, 1);
    assert.equal(d.updated[0]!.artistPortraitLocalKey, portrait);
    assert.equal(d.added.length, 0);
    assert.equal(d.removed.length, 0);
  });

  it("diffCatalogItems detects add, update, remove", () => {
    const prev = [
      item(0, "Movies/A.mkv", { contentStamp: "s100" }),
      item(0, "Movies/B.mkv", { contentStamp: "s200" }),
    ];
    const next = [
      item(0, "Movies/A.mkv", { contentStamp: "s100" }),
      item(0, "Movies/B.mkv", { contentStamp: "s201", title: "B updated" }),
      item(0, "Movies/C.mkv"),
    ];
    const d = diffCatalogItems(prev, next, 2);
    assert.equal(d.revision, 2);
    assert.equal(d.added.length, 1);
    assert.equal(d.added[0]!.path, "Movies/C.mkv");
    assert.equal(d.updated.length, 1);
    assert.equal(d.updated[0]!.path, "Movies/B.mkv");
    assert.equal(d.removed.length, 0);
  });

  it("aggregateCatalogChangeRecords preserves artistPortraitLocalKey across revisions", () => {
    const portrait = "a".repeat(64) + ".jpg";
    const base = item(0, "Music/Artist/Album/t1.mp3", {
      category: "music",
      kind: "music",
      musicArtistMbid: "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee",
    });
    const withPortrait = item(0, "Music/Artist/Album/t1.mp3", {
      category: "music",
      kind: "music",
      musicArtistMbid: "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee",
      artistPortraitLocalKey: portrait,
    });
    const enrichmentOnly = item(0, "Music/Artist/Album/t1.mp3", {
      category: "music",
      kind: "music",
      musicArtistMbid: "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee",
      title: "Track (enriched)",
    });
    const net = aggregateCatalogChangeRecords([
      {
        revision: 1,
        added: [],
        updated: [withPortrait],
        removed: [],
      },
      {
        revision: 2,
        added: [],
        updated: [enrichmentOnly],
        removed: [],
      },
    ]);
    assert.equal(net.updated.length, 1);
    assert.equal(net.updated[0]!.artistPortraitLocalKey, portrait);
    assert.equal(net.updated[0]!.title, "Track (enriched)");
  });

  it("aggregateCatalogChangeRecords merges multi-revision net delta", () => {
    const net = aggregateCatalogChangeRecords([
      {
        revision: 2,
        added: [item(0, "Movies/New.mkv")],
        updated: [],
        removed: [],
      },
      {
        revision: 3,
        added: [],
        updated: [item(0, "Movies/New.mkv", { title: "Renamed" })],
        removed: [{ root: 0, path: "Movies/Old.mkv" }],
      },
    ]);
    assert.equal(net.added.length, 1);
    assert.equal(net.updated.length, 0);
    assert.equal(net.removed.length, 1);
    assert.equal(net.added[0]!.title, "Renamed");
  });

  it("buildCatalogChangesResponse delivers artistPortraitLocalKey in updated rows", async () => {
    resetCatalogChangelogForTests();
    const portrait = "b".repeat(64) + ".jpg";
    patchCatalogChangelogForTests([
      {
        revision: 2,
        added: [],
        updated: [
          item(0, "Music/Artist/Album/t1.mp3", {
            category: "music",
            kind: "music",
            musicArtistMbid: "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee",
            artistPortraitLocalKey: portrait,
          }),
        ],
        removed: [],
      },
    ]);
    const r = await buildCatalogChangesResponse(1, 2, "t", 1);
    assert.equal("updated" in r && r.updated.length, 1);
    if ("updated" in r) {
      assert.equal(r.updated[0]!.artistPortraitLocalKey, portrait);
    }
  });

  it("buildCatalogChangesResponse returns unchanged when revisions match", async () => {
    resetCatalogChangelogForTests();
    const r = await buildCatalogChangesResponse(5, 5, "t", 10);
    assert.equal("unchanged" in r && r.unchanged, true);
  });

  it("buildCatalogChangesResponse returns reset when journal is empty", async () => {
    resetCatalogChangelogForTests();
    const r = await buildCatalogChangesResponse(1, 5, "t", 10);
    assert.equal("reset" in r && r.reset, true);
  });

  it("buildCatalogChangesResponse returns reset when since is before journal window", async () => {
    resetCatalogChangelogForTests();
    patchCatalogChangelogForTests([
      {
        revision: 10,
        added: [item(0, "Movies/X.mkv")],
        updated: [],
        removed: [],
      },
    ]);
    const r = await buildCatalogChangesResponse(5, 10, "t", 1);
    assert.equal("reset" in r && r.reset, true);
  });

  it("buildCatalogChangesResponse aggregates item delta in window", async () => {
    resetCatalogChangelogForTests();
    patchCatalogChangelogForTests([
      {
        revision: 8,
        added: [item(0, "Movies/X.mkv")],
        updated: [],
        removed: [],
      },
      {
        revision: 9,
        added: [],
        updated: [],
        removed: [{ root: 0, path: "Movies/Y.mkv" }],
      },
    ]);
    const r = await buildCatalogChangesResponse(7, 9, "t", 2);
    assert.equal("added" in r && r.added.length, 1);
    assert.equal("removed" in r && r.removed.length, 1);
    assert.equal("fromRevision" in r && r.fromRevision, 7);
  });
});
