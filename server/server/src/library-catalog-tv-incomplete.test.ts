import assert from "node:assert/strict";
import { describe, it } from "node:test";
import {
  catalogItemFieldsIncomplete,
  catalogItemFromMetadataCache,
  tvCatalogMissingSeasonPosters,
} from "./library-catalog.js";

describe("catalogItemFieldsIncomplete", () => {
  it("flags TV rows with TVDB episode data but stale unmatched flag", () => {
    const incomplete = catalogItemFieldsIncomplete({
      root: 5,
      path: "Doctor Who (2005)/Series 11/S11E01.mkv",
      category: "tv",
      fileName: "S11E01.mkv",
      title: "S11E01",
      posterUrl: null,
      overview: null,
      kind: "tv",
      unmatched: true,
      source: "tvdb",
      tvShowTitle: "Doctor Who (2005)",
      seasonNumber: 11,
      episodeNumber: 1,
      episodeTitle: "The Woman Who Fell to Earth",
      posterLocalKey: "abc.jpg",
    });
    assert.equal(incomplete, true);
  });

  it("flags TMDB-sourced TV rows for TVDB migration and season art", () => {
    process.env.TVDB_API_KEY = "test-key";
    const row = {
      root: 1,
      path: "Futurama/Season 1/S01E01.mkv",
      category: "tv" as const,
      fileName: "S01E01.mkv",
      title: "Space Pilot 3000",
      posterUrl: "https://image.tmdb.org/poster.jpg",
      overview: null,
      kind: "tv",
      unmatched: false,
      source: "tmdb",
      tvShowTitle: "Futurama",
      seasonNumber: 1,
      episodeNumber: 1,
      episodeTitle: "Space Pilot 3000",
    };
    assert.equal(tvCatalogMissingSeasonPosters(row), true);
    assert.equal(catalogItemFieldsIncomplete(row), true);
    delete process.env.TVDB_API_KEY;
  });

  it("flags TVDB rows missing seasonPosters", () => {
    process.env.TVDB_API_KEY = "test-key";
    const row = {
      root: 1,
      path: "Avatar/Book 1/S01E01.mkv",
      category: "tv" as const,
      fileName: "S01E01.mkv",
      title: "The Boy in the Iceberg",
      posterUrl: "https://artworks.thetvdb.com/posters/1.jpg",
      overview: null,
      kind: "tv",
      unmatched: false,
      source: "tvdb",
      tvShowTitle: "Avatar: The Last Airbender",
      seasonNumber: 1,
      episodeNumber: 1,
      episodeTitle: "The Boy in the Iceberg",
      seasonPosters: null,
    };
    assert.equal(tvCatalogMissingSeasonPosters(row), true);
    assert.equal(catalogItemFieldsIncomplete(row), true);
    delete process.env.TVDB_API_KEY;
  });

  it("accepts complete TV rows from metadata cache", () => {
    process.env.TVDB_API_KEY = "test-key";
    const meta = {
      source: "tvdb",
      kind: "tv",
      tvdbId: "76386",
      title: "The Angry Beavers",
      tvShowTitle: "The Angry Beavers",
      overview: "Show overview",
      posterUrl: "https://example.com/poster.jpg",
      posterLocalKey: "local.jpg",
      unmatched: false,
      season: 1,
      episode: 3,
      episodeTitle: "A Dam Too Far",
      episodeStillUrl: "https://example.com/still.jpg",
      seasonPosters: [{ season: 1, posterUrl: "https://example.com/s1.jpg" }],
    };
    const item = catalogItemFromMetadataCache(
      8,
      "Angry Beavers/Season 1/S01_E03.mkv",
      meta
    );
    assert.equal(item.unmatched, false);
    assert.equal(item.posterUrl, meta.posterUrl);
    assert.equal(catalogItemFieldsIncomplete(item), false);
    delete process.env.TVDB_API_KEY;
  });
});
