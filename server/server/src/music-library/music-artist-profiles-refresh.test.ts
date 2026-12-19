import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { describe, it } from "node:test";
import {
  musicArtistMbidFromCatalogItems,
  musicArtistRowNeedsProfileStamp,
  stampMusicArtistRowProfile,
} from "./music-artist-profiles-refresh.js";
import type { CatalogItem } from "../library-catalog.js";

const __dirname = path.dirname(fileURLToPath(import.meta.url));

function musicItem(
  path: string,
  mbid?: string,
  pathArtist?: string
): CatalogItem {
  return {
    root: 0,
    path,
    category: "music",
    fileName: path.split("/").pop() ?? path,
    title: "Track",
    posterUrl: null,
    overview: null,
    kind: "music",
    pathArtist: pathArtist ?? "Artist A",
    musicArtistMbid: mbid ?? null,
  };
}

describe("musicArtistMbidFromCatalogItems", () => {
  it("returns majority MBID from catalog rows", () => {
    const mbid = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee";
    const other = "11111111-2222-3333-4444-555555555555";
    const items = [
      musicItem("Music/Artist A/Album/t1.mp3", mbid),
      musicItem("Music/Artist A/Album/t2.mp3", mbid),
      musicItem("Music/Artist A/Album/t3.mp3", other),
    ];
    assert.equal(musicArtistMbidFromCatalogItems(items), mbid);
  });

  it("returns null when no MBIDs", () => {
    assert.equal(
      musicArtistMbidFromCatalogItems([
        musicItem("Music/Artist A/Album/t1.mp3"),
      ]),
      null
    );
  });
});

describe("musicArtistRowNeedsProfileStamp", () => {
  const mbid = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee";
  const portrait = "abc123.jpg";

  it("returns true when portrait key changes but MBID matches", () => {
    const row = musicItem("Music/Artist A/Album/t1.mp3", mbid);
    assert.equal(musicArtistRowNeedsProfileStamp(row, mbid, portrait), true);
  });

  it("returns false when MBID and portrait already match", () => {
    const row: CatalogItem = {
      ...musicItem("Music/Artist A/Album/t1.mp3", mbid),
      artistPortraitLocalKey: portrait,
    };
    assert.equal(musicArtistRowNeedsProfileStamp(row, mbid, portrait), false);
  });

  it("stampMusicArtistRowProfile sets portrait key", () => {
    const row = musicItem("Music/Artist A/Album/t1.mp3");
    const next = stampMusicArtistRowProfile(row, mbid, portrait);
    assert.equal(next.musicArtistMbid, mbid);
    assert.equal(next.artistPortraitLocalKey, portrait);
  });
});

describe("runMusicArtistProfilesRefresh implementation", () => {
  it("does not stamp per-track Library metadata cache (profiles use catalog + Fanart only)", async () => {
    const src = await readFile(
      path.join(__dirname, "music-artist-profiles-refresh.ts"),
      "utf8"
    );
    assert.ok(!src.includes("stampArtistMbidOnTrack"));
    assert.ok(!src.includes("music-pass-remote"));
    assert.ok(src.includes("resolveArtistMeta"));
    assert.ok(src.includes("applyCatalogItemPatches"));
    assert.ok(src.includes("buildWipedPortraitRepairPatches"));
    assert.ok(src.includes('refresh: false'));
  });
});
