import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { catalogTvShowGroupingKey } from "./library-path-hints.js";
import { repairTvCatalogPathFields } from "./library-catalog.js";

describe("TV discover / grouping fixes", () => {
  it("groups Doctor Who (2023) specials with season rows by folder", () => {
    const key = catalogTvShowGroupingKey({
      path: "Doctor Who (2023)/Specials/S00E04.mkv",
      tvShowTitle: "The Church on Ruby Road",
      title: "The Church on Ruby Road",
      fileName: "S00E04.mkv",
    });
    assert.equal(key, "Doctor Who (2023)");
  });

  it("repairs season/episode from Doctor Who (2023) paths without TV Shows prefix", () => {
    const repaired = repairTvCatalogPathFields({
      root: 7,
      path: "Doctor Who (2023)/Season 1/S01E06.mkv",
      category: "tv",
      fileName: "S01E06.mkv",
      title: "S01E06",
      posterUrl: null,
      overview: null,
      kind: "tv",
      unmatched: true,
    });
    assert.ok(repaired);
    assert.equal(repaired!.tvShowTitle, "Doctor Who (2023)");
    assert.equal(repaired!.seasonNumber, 1);
    assert.equal(repaired!.episodeNumber, 6);
  });
});
