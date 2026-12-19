import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { strToU8, zipSync } from "fflate";
import type { CatalogItem } from "./library-catalog.js";
import { planSubdlZipCacheWrites, seasonEpisodeFromCatalogItem } from "./subdl-subtitle-persist.js";

function zipBuf(files: Record<string, string>): Buffer {
  const entries: Record<string, Uint8Array> = {};
  for (const [name, text] of Object.entries(files)) {
    entries[name] = strToU8(text);
  }
  return Buffer.from(zipSync(entries));
}

function episodeRow(
  path: string,
  season: number,
  episode: number
): CatalogItem {
  return {
    path,
    root: 0,
    kind: "tv",
    category: "tv",
    title: "Demo Show",
    tvShowTitle: "Demo Show",
    seasonNumber: season,
    episodeNumber: episode,
  } as CatalogItem;
}

describe("planSubdlZipCacheWrites", () => {
  it("fans out season zip entries to matching catalog paths", () => {
    const buf = zipBuf({
      "Demo.S01E01.en.srt": "1\n00:00:01,000 --> 00:00:02,000\nep1",
      "Demo.S01E02.en.srt": "1\n00:00:01,000 --> 00:00:02,000\nep2",
      "Demo.S01E03.en.srt": "1\n00:00:01,000 --> 00:00:02,000\nep3",
    });
    const showEpisodes = [
      episodeRow("TV/Demo/S01E01.mkv", 1, 1),
      episodeRow("TV/Demo/S01E02.mkv", 1, 2),
      episodeRow("TV/Demo/S01E03.mkv", 1, 3),
    ];
    const plan = planSubdlZipCacheWrites({
      zipBuffer: buf,
      triggerNormPath: "TV/Demo/S01E01.mkv",
      seasonNumber: 1,
      episodeNumber: 1,
      showEpisodes,
    });
    assert.equal(plan.writes.length, 3);
    assert.match(plan.triggerText, /ep1/);
    const byPath = new Map(plan.writes.map((w) => [w.normPath, w.text]));
    assert.match(byPath.get("TV/Demo/S01E02.mkv") ?? "", /ep2/);
    assert.match(byPath.get("TV/Demo/S01E03.mkv") ?? "", /ep3/);
  });

  it("writes only the trigger path when no show episodes are provided", () => {
    const buf = zipBuf({
      "Movie.en.srt": "1\n00:00:01,000 --> 00:00:02,000\nmovie",
    });
    const plan = planSubdlZipCacheWrites({
      zipBuffer: buf,
      triggerNormPath: "Movies/Demo.mkv",
      showEpisodes: [],
    });
    assert.equal(plan.writes.length, 1);
    assert.equal(plan.writes[0]!.normPath, "Movies/Demo.mkv");
    assert.match(plan.triggerText, /movie/);
  });

  it("fans out using SxxExx parsed from video paths when catalog metadata is stale", () => {
    const buf = zipBuf({
      "Show.S01E01.en.srt": "1\n00:00:01,000 --> 00:00:02,000\nep1",
      "Show.S01E03.en.srt": "1\n00:00:01,000 --> 00:00:02,000\nep3",
    });
    const showEpisodes = [
      episodeRow("TV/Show/S01E01.mkv", 1, 99),
      episodeRow("TV/Show/S01E03.mkv", 1, 99),
    ];
    const plan = planSubdlZipCacheWrites({
      zipBuffer: buf,
      triggerNormPath: "TV/Show/S01E01.mkv",
      seasonNumber: 1,
      episodeNumber: 1,
      showEpisodes,
    });
    const byPath = new Map(plan.writes.map((w) => [w.normPath, w.text]));
    assert.match(byPath.get("TV/Show/S01E03.mkv") ?? "", /ep3/);
  });
});

describe("seasonEpisodeFromCatalogItem", () => {
  it("prefers season/episode parsed from the file path", () => {
    const row = episodeRow("TV/Show/S01E03.mkv", 1, 1);
    assert.deepEqual(seasonEpisodeFromCatalogItem(row), {
      season: 1,
      episode: 3,
    });
  });
});
