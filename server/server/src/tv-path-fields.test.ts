import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { parseTvEpisodeFileName } from "./parse-media-name.js";
import {
  catalogItemFromVideoMeta,
  applyTvRenameRowPatch,
  repairTvCatalogPathFields,
} from "./library-catalog.js";
import {
  catalogTvShowGroupingKey,
  parseStandardTvShowLayout,
} from "./library-path-hints.js";

describe("TV folder path fields", () => {
  it("parses Episode N from Plex-style filenames", () => {
    const ep = parseTvEpisodeFileName("Episode 14.mkv");
    assert.equal(ep.episode, 14);
  });

  it("parses Episode N with title suffix", () => {
    const ep = parseTvEpisodeFileName("Episode 01 Pilot - Northwest Passage.mkv");
    assert.equal(ep.episode, 1);
    assert.ok(ep.episodeTitle.length >= 2);
  });

  it("repairs stale seasonNumber from folder layout", () => {
    const item = catalogItemFromVideoMeta(
      1,
      "TV Shows/Twin Peaks/Season 2/Episode 14.mkv",
      "Episode 14.mkv",
      "tv",
      {
        kind: "tv",
        title: "Double Play",
        tvShowTitle: "Twin Peaks",
        season: 1,
        episode: 14,
        unmatched: false,
        source: "tvdb",
      }
    );
    item.seasonNumber = 1;
    const repaired = repairTvCatalogPathFields(item);
    assert.ok(repaired);
    assert.equal(repaired!.seasonNumber, 2);
    assert.equal(repaired!.episodeNumber, 14);
  });

  it("clears episode still when path episode number changes", () => {
    const item = catalogItemFromVideoMeta(
      0,
      "TV/Show/Season 1/S01E05.mkv",
      "S01E05.mkv",
      "tv",
      {
        kind: "tv",
        title: "Wrong",
        tvShowTitle: "Show",
        season: 1,
        episode: 5,
        episodeTitle: "Episode Five",
        episodeStillUrl: "https://example.com/still5.jpg",
        episodeStillLocalKey: "abc123.jpg",
        unmatched: false,
        source: "tmdb",
      }
    );
    const repaired = repairTvCatalogPathFields({
      ...item,
      path: "TV/Show/Season 1/S01E03.mkv",
      fileName: "S01E03.mkv",
      episodeNumber: 5,
    });
    assert.ok(repaired);
    assert.equal(repaired!.episodeNumber, 3);
    assert.equal(repaired!.episodeStillUrl, null);
    assert.equal(repaired!.episodeStillLocalKey, null);
    assert.equal(repaired!.episodeTitle, null);
  });

  it("applyTvRenameRowPatch clears stale still on SxxExx correction", () => {
    const item = catalogItemFromVideoMeta(
      0,
      "TV/Show/S01E05.mkv",
      "S01E05.mkv",
      "tv",
      {
        kind: "tv",
        title: "Show",
        season: 1,
        episode: 5,
        episodeStillLocalKey: "deadbeef.jpg",
        unmatched: false,
        source: "tmdb",
      }
    );
    const next = applyTvRenameRowPatch(
      item,
      "TV/Show/S01E05.mkv",
      "TV/Show/S01E03.mkv",
      "S01E03.mkv"
    );
    assert.equal(next.path, "TV/Show/S01E03.mkv");
    assert.equal(next.episodeNumber, 3);
    assert.equal(next.episodeStillLocalKey, null);
  });

  it("parses Specials folder as season 0", () => {
    const layout = parseStandardTvShowLayout(
      "TV Shows/Doctor Who (2023)/Specials/The Giggle.mkv"
    );
    assert.equal(layout.showTitle, "Doctor Who (2023)");
    assert.equal(layout.seasonNumber, 0);
  });

  it("parses Season 1 from disc-rip filename without SxxExx", () => {
    const layout = parseStandardTvShowLayout(
      "TV Shows/Doctor Who (2023)/Season 1/Doctor Who - Season 1 - Disc 5_t01.mkv"
    );
    assert.equal(layout.showTitle, "Doctor Who (2023)");
    assert.equal(layout.seasonNumber, 1);
    const ep = parseTvEpisodeFileName(
      "Doctor Who - Season 1 - Disc 5_t01.mkv"
    );
    assert.equal(ep.episode, undefined);
  });

  it("parses S01E05 from filename under Season 1", () => {
    const layout = parseStandardTvShowLayout(
      "TV Shows/Doctor Who (2023)/Season 1/S01E05.mkv"
    );
    assert.equal(layout.seasonNumber, 1);
    const ep = parseTvEpisodeFileName("S01E05.mkv");
    assert.equal(ep.episode, 5);
  });

  it("groups by Plex folder when TVDB title differs", () => {
    const key = catalogTvShowGroupingKey({
      path: "TV Shows/Doctor Who (2023)/Specials/S00E04.mkv",
      tvShowTitle: "The Church on Ruby Road",
      title: "The Church on Ruby Road",
      fileName: "S00E04.mkv",
    });
    assert.equal(key, "Doctor Who (2023)");
  });

  it("catalogItemFromVideoMeta prefers folder show over API tvShowTitle", () => {
    const item = catalogItemFromVideoMeta(
      1,
      "TV Shows/Doctor Who (2023)/Season 1/S01E07.mkv",
      "S01E07.mkv",
      "tv",
      {
        kind: "tv",
        title: "Doctor Who",
        tvShowTitle: "Doctor Who",
        season: 1,
        episode: 7,
        unmatched: false,
        source: "tvdb",
      }
    );
    assert.equal(item.tvShowTitle, "Doctor Who (2023)");
  });
});
