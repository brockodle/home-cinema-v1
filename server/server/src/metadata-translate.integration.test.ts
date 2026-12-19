import assert from "node:assert/strict";
import { mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import { afterEach, describe, it } from "node:test";
import type { LibraryRootEntry } from "./library-root.js";
import { emptyCatalogPayload, type CatalogItem } from "./library-catalog.js";
import {
  __setTranslationDepsForTests,
  findCatalogRowByPath,
  translateTvScopeToEnglish,
} from "./metadata-translate.js";
import { resetMetadataCacheForTests } from "./metadata-cache.js";

const testRoot: LibraryRootEntry = {
  id: 0,
  label: "test",
  url: "file:///tmp/test-library",
  backend: "local",
  localBasePath: "/tmp/test-library",
};

function tvEpisode(
  rel: string,
  extra?: Partial<CatalogItem>
): CatalogItem {
  return {
    root: 0,
    path: rel,
    fileName: rel.split("/").pop() ?? rel,
    category: "tv",
    kind: "tv",
    title: "ドラゴンボール",
    tvShowTitle: "ドラゴンボール",
    episodeTitle: "ブルマと出会う",
    episodeOverview: "日本語のあらすじ",
    overview: "日本語のシリーズ概要",
    posterUrl: null,
    tmdbId: 1399,
    seasonNumber: 1,
    episodeNumber: 1,
    ...extra,
  };
}

describe("metadata-translate integration", () => {
  let tmpDir: string;
  const prevCatalogFile = process.env.SMB_CATALOG_FILE;
  const prevCacheFile = process.env.METADATA_CACHE_FILE;

  afterEach(async () => {
    __setTranslationDepsForTests(null);
    resetMetadataCacheForTests();
    if (prevCatalogFile === undefined) delete process.env.SMB_CATALOG_FILE;
    else process.env.SMB_CATALOG_FILE = prevCatalogFile;
    if (prevCacheFile === undefined) delete process.env.METADATA_CACHE_FILE;
    else process.env.METADATA_CACHE_FILE = prevCacheFile;
    if (tmpDir) {
      try {
        await rm(tmpDir, {
          recursive: true,
          force: true,
          maxRetries: 5,
          retryDelay: 20,
        });
      } catch {
        /* best-effort temp cleanup */
      }
    }
  });

  function stubTmdbTranslation() {
    __setTranslationDepsForTests({
      fetchTmdbEnglishTranslations: async () => ({
        tvShowTitle: "Dragon Ball",
        title: "Dragon Ball",
        overview: "English series overview",
        episodeTitle: "Bulma and the Dragon Balls",
        episodeOverview: "English episode synopsis",
      }),
      fetchTmdbEnglishPrimaryMetadata: async () => ({}),
      machineTranslateConfigured: () => false,
      machineTranslateTextsToEnglish: async (texts) => ({
        texts,
        provider: "deepl" as const,
      }),
    });
  }

  async function seedCatalog(items: CatalogItem[]) {
    tmpDir = await mkdtemp(path.join(os.tmpdir(), "hc-translate-"));
    process.env.SMB_CATALOG_FILE = path.join(tmpDir, "smb-catalog.json");
    process.env.METADATA_CACHE_FILE = path.join(tmpDir, "metadata-cache.json");
    const seed = {
      ...emptyCatalogPayload(),
      items,
      itemCount: items.length,
      catalogRevision: 3,
    };
    await writeFile(process.env.SMB_CATALOG_FILE, JSON.stringify(seed), "utf8");
  }

  it("season scope translates only episodes in that season", async () => {
    stubTmdbTranslation();
    resetMetadataCacheForTests();
    const ep1 = tvEpisode("TV/Dragon Ball/S01E01.mkv");
    const ep2 = tvEpisode("TV/Dragon Ball/S02E01.mkv", {
      seasonNumber: 2,
      episodeNumber: 1,
      episodeTitle: "第二シーズン",
      path: "TV/Dragon Ball/S02E01.mkv",
      fileName: "S02E01.mkv",
    });
    await seedCatalog([ep1, ep2]);

    const result = await translateTvScopeToEnglish(testRoot, "season", {
      tmdbTvId: 1399,
      seasonNumber: 1,
    });

    assert.equal(result.translated, true);
    assert.equal(result.episodesUpdated, 1);
    assert.equal(result.pathsUpdated?.length, 1);

    const raw = await readFile(process.env.SMB_CATALOG_FILE!, "utf8");
    const disk = JSON.parse(raw) as { items: CatalogItem[] };
    const s1 = disk.items.find((r) => r.path.includes("S01E01"))!;
    const s2 = disk.items.find((r) => r.path.includes("S02E01"))!;
    assert.equal(s1.episodeTitle, "Bulma and the Dragon Balls");
    assert.equal(s2.episodeTitle, "第二シーズン");
  });

  it("show scope translates every episode row on disk", async () => {
    stubTmdbTranslation();
    resetMetadataCacheForTests();
    const ep1 = tvEpisode("TV/TestShow/S01E01.mkv");
    const ep2 = tvEpisode("TV/TestShow/S01E02.mkv", {
      episodeNumber: 2,
      episodeTitle: "第二話",
      path: "TV/TestShow/S01E02.mkv",
      fileName: "S01E02.mkv",
    });
    await seedCatalog([ep1, ep2]);

    const result = await translateTvScopeToEnglish(testRoot, "show", {
      tmdbTvId: 1399,
      showTitle: "ドラゴンボール",
    });

    assert.equal(result.ok, true);
    assert.equal(result.translated, true);
    assert.equal(result.episodesUpdated, 2);
    assert.equal(result.updates?.length, 2);

    const raw = await readFile(process.env.SMB_CATALOG_FILE!, "utf8");
    const disk = JSON.parse(raw) as { items: CatalogItem[]; catalogRevision: number };
    assert.ok(disk.catalogRevision > 3);
    for (const row of disk.items) {
      assert.equal(row.tvShowTitle, "Dragon Ball");
      assert.equal(row.episodeTitle, "Bulma and the Dragon Balls");
    }

    const crossRoot = findCatalogRowByPath(disk.items, "tv/testshow/s01e01.mkv", 99);
    assert.equal(crossRoot?.path, "TV/TestShow/S01E01.mkv");
  });

  it("episode scope resolves path on any root and translates", async () => {
    stubTmdbTranslation();
    const ep = tvEpisode("TV/Dragon Ball/S01E01.mkv", { root: 2 });
    await seedCatalog([ep]);

    const wrongRootEntry: LibraryRootEntry = { ...testRoot, id: 0 };
    const result = await translateTvScopeToEnglish(wrongRootEntry, "episode", {
      path: "TV/Dragon Ball/S01E01.mkv",
    });

    assert.equal(result.ok, true);
    assert.equal(result.translated, true);
    assert.equal(result.fields.tvShowTitle, "Dragon Ball");
    assert.equal(result.episodesUpdated, 1);
  });
});
