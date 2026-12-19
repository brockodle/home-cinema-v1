import { describe, it } from "node:test";
import assert from "node:assert/strict";
import {
  catalogRowHasSyncedTvMetadata,
  catalogRowLooksFlushed,
  isNewTvPathEligibleForBackgroundMetadata,
  isRowEligibleForBackgroundFilenameMetadata,
  isShowFolderMetadataSynced,
  tvPathHasClearSeasonEpisode,
} from "./catalog-automation-eligibility.js";
import type { CatalogItem, CatalogPayload } from "./library-catalog.js";

function tvItem(
  partial: Partial<CatalogItem> & { path: string; root?: number }
): CatalogItem {
  const fileName = partial.path.split("/").pop() ?? "file.mkv";
  return {
    root: partial.root ?? 1,
    path: partial.path,
    fileName,
    category: "tv",
    title: fileName,
    posterUrl: null,
    overview: null,
    kind: "tv",
    unmatched: true,
    source: "local",
    ...partial,
  };
}

function payload(items: CatalogItem[]): CatalogPayload {
  return {
    version: 3,
    generatedAt: new Date().toISOString(),
    itemCount: items.length,
    items,
    catalogRevision: 1,
  };
}

describe("catalog-automation-eligibility", () => {
  it("tvPathHasClearSeasonEpisode requires season and episode", () => {
    assert.equal(
      tvPathHasClearSeasonEpisode(
        "TV Shows/Harmonquest/Season 1/S01E01.mkv",
        "S01E01.mkv"
      ),
      true
    );
    assert.equal(
      tvPathHasClearSeasonEpisode(
        "TV Shows/Harmonquest/Season 1/episode.mkv",
        "episode.mkv"
      ),
      false
    );
  });

  it("catalogRowLooksFlushed detects flush-cache stubs", () => {
    const flushed = tvItem({
      path: "TV Shows/Unknown/Season 1/episode.mkv",
      unmatched: true,
      source: "local",
      seasonNumber: null,
      episodeNumber: null,
    });
    assert.equal(catalogRowLooksFlushed(flushed), true);
    assert.equal(
      catalogRowLooksFlushed(
        tvItem({
          path: "TV Shows/Harmonquest/Season 1/S01E01.mkv",
          seasonNumber: 1,
          episodeNumber: 1,
        })
      ),
      false
    );
  });

  it("catalogRowHasSyncedTvMetadata recognizes TVDB-backed rows", () => {
    assert.equal(
      catalogRowHasSyncedTvMetadata(
        tvItem({
          path: "TV Shows/Harmonquest/Season 1/S01E01.mkv",
          unmatched: false,
          source: "tvdb",
          tvShowTitle: "Harmonquest",
          seasonNumber: 1,
          episodeNumber: 1,
        })
      ),
      true
    );
    assert.equal(
      catalogRowHasSyncedTvMetadata(
        tvItem({ path: "TV Shows/Harmonquest/Season 1/S01E01.mkv" }),
        { source: "tvdb", tvdbId: "12345" }
      ),
      true
    );
  });

  it("isShowFolderMetadataSynced is false when all episodes are flushed", () => {
    const pl = payload([
      tvItem({
        path: "TV Shows/Cleared/Season 1/episode one.mkv",
        unmatched: true,
        source: "local",
      }),
    ]);
    assert.equal(
      isShowFolderMetadataSynced(pl, 1, "TV Shows/Cleared"),
      false
    );
  });

  it("isNewTvPathEligibleForBackgroundMetadata requires synced show", () => {
    const syncedShow = payload([
      tvItem({
        path: "TV Shows/Harmonquest/Season 1/S01E01.mkv",
        unmatched: false,
        source: "tvdb",
        tvShowTitle: "Harmonquest",
        seasonNumber: 1,
        episodeNumber: 1,
      }),
    ]);
    assert.equal(
      isNewTvPathEligibleForBackgroundMetadata(
        1,
        "TV Shows/Harmonquest/Season 1/S01E02.mkv",
        "S01E02.mkv",
        syncedShow
      ),
      true
    );

    const clearedShow = payload([
      tvItem({
        path: "TV Shows/Cleared/Season 1/S01E01.mkv",
        unmatched: true,
        source: "local",
      }),
    ]);
    assert.equal(
      isNewTvPathEligibleForBackgroundMetadata(
        1,
        "TV Shows/Cleared/Season 1/S01E02.mkv",
        "S01E02.mkv",
        clearedShow
      ),
      false
    );
  });

  it("isRowEligibleForBackgroundFilenameMetadata honors carryForwardFrom rename", () => {
    const pl = payload([
      tvItem({
        path: "TV Shows/Harmonquest/Season 1/S01E01.mkv",
        unmatched: false,
        source: "tvdb",
        tvShowTitle: "Harmonquest",
        seasonNumber: 1,
        episodeNumber: 1,
      }),
    ]);
    const old = tvItem({
      path: "TV Shows/Harmonquest/Season 1/S01E01-old.mkv",
      unmatched: false,
      source: "tvdb",
      tvShowTitle: "Harmonquest",
      seasonNumber: 1,
      episodeNumber: 1,
    });
    const renamed = tvItem({
      path: "TV Shows/Harmonquest/Season 1/S01E01.mkv",
      unmatched: false,
      source: "tvdb",
      tvShowTitle: "Harmonquest",
      seasonNumber: 1,
      episodeNumber: 1,
    });
    assert.equal(
      isRowEligibleForBackgroundFilenameMetadata(renamed, pl, null, {
        carryForwardFrom: old,
      }),
      true
    );
  });
});
