import assert from "node:assert/strict";
import { describe, it } from "node:test";
import type { CatalogItem } from "./library-catalog.js";
import {
  findCatalogRowByPath,
  findCatalogRowByEpisodeIdentity,
  findTvSeasonEpisodesInCatalog,
  findTvShowEpisodesInCatalog,
  metadataTranslateCapabilities,
  textLooksNonEnglish,
  translatableFieldsForMeta,
} from "./metadata-translate.js";

function tvRow(path: string, extra?: Partial<CatalogItem>): CatalogItem {
  return {
    root: 0,
    path,
    fileName: path.split("/").pop() ?? path,
    category: "tv",
    kind: "tv",
    title: "Show",
    posterUrl: null,
    overview: null,
    tmdbId: 42,
    tvShowTitle: "Show",
    seasonNumber: 1,
    episodeNumber: 1,
    ...extra,
  };
}

describe("metadata-translate", () => {
  it("translatableFieldsForMeta excludes music", () => {
    assert.deepEqual(
      translatableFieldsForMeta({ kind: "music", category: "music" }),
      []
    );
    assert.deepEqual(
      translatableFieldsForMeta({ kind: "music_video", category: "music_video" }),
      []
    );
  });

  it("translatableFieldsForMeta includes movie fields", () => {
    const fields = translatableFieldsForMeta({ kind: "movie" });
    assert.ok(fields.includes("title"));
    assert.ok(fields.includes("overview"));
    assert.ok(fields.includes("tagline"));
  });

  it("translatableFieldsForMeta includes tv episode fields", () => {
    const fields = translatableFieldsForMeta({
      kind: "tv",
      episodeOverview: "日本語のあらすじ",
    });
    assert.ok(fields.includes("episodeTitle"));
    assert.ok(fields.includes("episodeOverview"));
    assert.ok(!fields.includes("overview"));
  });

  it("translatableFieldsForMeta includes distinct foreign show overview", () => {
    const fields = translatableFieldsForMeta({
      kind: "tv",
      episodeOverview: "日本語のあらすじ",
      overview: "シリーズ概要",
    });
    assert.ok(fields.includes("episodeOverview"));
    assert.ok(fields.includes("overview"));
  });

  it("translatableFieldsForMeta treats TVDB episode rows as tv", () => {
    const fields = translatableFieldsForMeta({
      source: "tvdb",
      tvShowTitle: "Show",
      seasonNumber: 1,
      episodeNumber: 3,
      episodeTitle: "Pilot",
      overview: "シリーズ概要",
    });
    assert.ok(fields.includes("episodeTitle"));
    assert.ok(fields.includes("tvShowTitle"));
  });

  it("textLooksNonEnglish detects CJK and non-en original_language", () => {
    assert.equal(textLooksNonEnglish("ドラゴンボール", "ja"), true);
    assert.equal(textLooksNonEnglish("Dragon Ball", "en"), false);
    assert.equal(textLooksNonEnglish("普通の英語テキスト", null), true);
  });

  it("findCatalogRowByPath matches across roots and case", () => {
    const items = [
      tvRow("TV/Show/S01E01.mkv", { root: 3 }),
      tvRow("TV/Other/S01E01.mkv", { root: 0, tmdbId: 99 }),
    ];
    const hit = findCatalogRowByPath(items, "tv/show/s01e01.mkv", 0);
    assert.equal(hit?.root, 3);
    assert.equal(hit?.path, "TV/Show/S01E01.mkv");
  });

  it("findTvShowEpisodesInCatalog matches tmdb id or show title", () => {
    const items = [
      tvRow("TV/Show/S01E01.mkv", { tmdbId: 100, tvShowTitle: "Alpha" }),
      tvRow("TV/Show/S01E02.mkv", {
        tmdbId: 100,
        tvShowTitle: "Alpha",
        episodeNumber: 2,
        path: "TV/Show/S01E02.mkv",
      }),
      tvRow("TV/Other/S01E01.mkv", { tmdbId: 200, tvShowTitle: "Beta" }),
    ];
    const byId = findTvShowEpisodesInCatalog(items, { tmdbTvId: 100 });
    assert.equal(byId.length, 2);
    const byTitle = findTvShowEpisodesInCatalog(items, {
      tmdbTvId: 999,
      showTitle: "Alpha",
    });
    assert.equal(byTitle.length, 2);

    const tngItems = [
      tvRow("Star Trek The Next Generation/Season 3/S03E01.mkv", {
        title: "Star Trek: The Next Generation",
        tvShowTitle: "Star Trek The Next Generation",
        seasonNumber: 3,
        episodeNumber: 1,
      }),
      tvRow("Star Trek The Next Generation/Season 3/S03E02.mkv", {
        title: "Star Trek: The Next Generation",
        tvShowTitle: "Star Trek The Next Generation",
        seasonNumber: 3,
        episodeNumber: 2,
        path: "Star Trek The Next Generation/Season 3/S03E02.mkv",
      }),
    ];
    assert.equal(
      findTvShowEpisodesInCatalog(tngItems, {
        showTitle: "Star Trek: The Next Generation",
      }).length,
      2
    );
    assert.equal(
      findTvShowEpisodesInCatalog(tngItems, {
        pathPrefix: "Star Trek The Next Generation/Season 3/S03E15.mkv",
      }).length,
      2
    );
  });

  it("findTvSeasonEpisodesInCatalog filters by season number", () => {
    const items = [
      tvRow("TV/Show/S01E01.mkv", { seasonNumber: 1, tmdbId: 100 }),
      tvRow("TV/Show/S02E01.mkv", {
        seasonNumber: 2,
        episodeNumber: 1,
        path: "TV/Show/S02E01.mkv",
        tmdbId: 100,
      }),
    ];
    const s1 = findTvSeasonEpisodesInCatalog(items, {
      tmdbTvId: 100,
      seasonNumber: 1,
    });
    assert.equal(s1.length, 1);
    assert.equal(s1[0]!.path, "TV/Show/S01E01.mkv");
  });

  it("findCatalogRowByEpisodeIdentity matches tmdb season episode", () => {
    const items = [
      tvRow("TV/Show/S01E01.mkv", { tmdbId: 100, seasonNumber: 1, episodeNumber: 1 }),
      tvRow("TV/Show/S01E02.mkv", {
        tmdbId: 100,
        seasonNumber: 1,
        episodeNumber: 2,
        path: "TV/Show/S01E02.mkv",
      }),
    ];
    const hit = findCatalogRowByEpisodeIdentity(items, {
      preferredRoot: 0,
      path: "missing/path.mkv",
      tmdbId: 100,
      seasonNumber: 1,
      episodeNumber: 2,
    });
    assert.equal(hit?.path, "TV/Show/S01E02.mkv");
  });

  it("metadataTranslateCapabilities exposes machine translate fields", () => {
    const caps = metadataTranslateCapabilities();
    assert.equal(caps.ok, true);
    assert.ok(caps.scopes.includes("episode"));
    assert.ok(caps.scopes.includes("season"));
    assert.ok(caps.scopes.includes("show"));
    assert.equal(caps.asyncSupported, true);
    assert.equal(typeof caps.googleConfigured, "boolean");
    assert.equal(typeof caps.machineTranslateConfigured, "boolean");
    assert.ok(["google", "deepl", "none"].includes(caps.machineTranslateProvider));
  });
});
