/**
 * Run: `npm run test -w server -- src/library-browse.test.ts`
 */
import assert from "node:assert/strict";
import { test } from "node:test";
import type { CatalogItem } from "./library-catalog.js";
import {
  buildLibraryBrowsePage,
  catalogBrowsePageSize,
  resolveCatalogBrowseLimit,
  libraryAlphabetBucket,
  libraryBrowseSearchKey,
  librarySortTitleKey,
  slimBrowseRow,
} from "./library-browse.js";

function movie(partial: Partial<CatalogItem> & Pick<CatalogItem, "path">): CatalogItem {
  return {
    root: 1,
    path: partial.path,
    category: "movie",
    fileName: partial.fileName ?? partial.path.split("/").pop() ?? partial.path,
    title: partial.title ?? partial.fileName ?? partial.path,
    posterUrl: partial.posterUrl ?? null,
    overview: partial.overview ?? null,
    kind: "movie",
    ...partial,
  };
}

test("libraryAlphabetBucket strips leading The for organization", () => {
  assert.equal(libraryAlphabetBucket("Star Wars"), "S");
  assert.equal(libraryAlphabetBucket("007"), "#");
  assert.equal(librarySortTitleKey("The Matrix"), "matrix");
  assert.equal(libraryAlphabetBucket("The Matrix"), "M");
  assert.equal(libraryAlphabetBucket("the lord of the rings"), "L");
  assert.equal(libraryAlphabetBucket("THE Office"), "O");
  assert.equal(
    libraryBrowseSearchKey("Star Trek: The Next Generation"),
    libraryBrowseSearchKey("Star Trek The Next Generation")
  );
  assert.equal(
    libraryBrowseSearchKey("Star Trek: The Next Generation"),
    "star trek the next generation"
  );
});

test("resolveCatalogBrowseLimit honors client sizes and all", () => {
  const prev = process.env.CATALOG_BROWSE_PAGE_SIZE_MOVIES;
  process.env.CATALOG_BROWSE_PAGE_SIZE_MOVIES = "48";
  try {
    assert.equal(resolveCatalogBrowseLimit("movie", undefined), 48);
    assert.equal(resolveCatalogBrowseLimit("movie", null), 48);
    assert.equal(resolveCatalogBrowseLimit("movie", 75), 75);
    assert.equal(resolveCatalogBrowseLimit("movie", 0), 100_000);
  } finally {
    if (prev === undefined) delete process.env.CATALOG_BROWSE_PAGE_SIZE_MOVIES;
    else process.env.CATALOG_BROWSE_PAGE_SIZE_MOVIES = prev;
  }
});

test("buildLibraryBrowsePage accepts limit above server default", () => {
  const prev = process.env.CATALOG_BROWSE_PAGE_SIZE_MOVIES;
  process.env.CATALOG_BROWSE_PAGE_SIZE_MOVIES = "48";
  try {
    const items = [
      movie({ path: "a.mkv", tmdbId: 10, title: "Alpha" }),
      movie({ path: "b.mkv", tmdbId: 20, title: "Beta" }),
      movie({ path: "c.mkv", tmdbId: 30, title: "Gamma" }),
    ];
    const page = buildLibraryBrowsePage({
      items,
      category: "movie",
      offset: 0,
      limit: 75,
    });
    assert.equal(page.rows.length, 3);
    assert.equal(page.limit, 75);
  } finally {
    if (prev === undefined) delete process.env.CATALOG_BROWSE_PAGE_SIZE_MOVIES;
    else process.env.CATALOG_BROWSE_PAGE_SIZE_MOVIES = prev;
  }
});

test("buildLibraryBrowsePage groups movies by tmdbId and paginates", () => {
  const items = [
    movie({ path: "a.mkv", tmdbId: 10, title: "Alpha" }),
    movie({ path: "b.mkv", tmdbId: 10, title: "Alpha" }),
    movie({ path: "c.mkv", tmdbId: 20, title: "Beta" }),
  ];
  const page = buildLibraryBrowsePage({
    items,
    category: "movie",
    offset: 0,
    limit: 1,
  });
  assert.equal(page.totalRows, 2);
  assert.equal(page.rows.length, 1);
  assert.equal(page.hasMore, true);
  assert.equal((page.rows[0]!._movieVariants as unknown[]).length, 2);
});

test("buildLibraryBrowsePage filters TV shows by letter", () => {
  const items: CatalogItem[] = [
    {
      root: 1,
      path: "TV Shows/Alpha Show/Season 1/S01E01.mkv",
      category: "tv",
      fileName: "S01E01.mkv",
      title: "Pilot",
      posterUrl: null,
      overview: null,
      kind: "tv",
      tvShowTitle: "Alpha Show",
      seasonNumber: 1,
      episodeNumber: 1,
    },
    {
      root: 1,
      path: "TV Shows/Beta Show/Season 1/S01E01.mkv",
      category: "tv",
      fileName: "S01E01.mkv",
      title: "Pilot",
      posterUrl: null,
      overview: null,
      kind: "tv",
      tvShowTitle: "Beta Show",
      seasonNumber: 1,
      episodeNumber: 1,
    },
  ];
  const page = buildLibraryBrowsePage({
    items,
    category: "tv",
    letter: "A",
    offset: 0,
    limit: 48,
  });
  assert.equal(page.totalRows, 1);
  assert.equal(page.rows[0]!.title, "Alpha Show");
});

test("buildLibraryBrowsePage groups Specials with folder show despite episode tvShowTitle", () => {
  const items: CatalogItem[] = [
    {
      root: 1,
      path: "TV Shows/Doctor Who (2023)/Season 1/S01E01.mkv",
      category: "tv",
      fileName: "S01E01.mkv",
      title: "Doctor Who",
      posterUrl: null,
      overview: null,
      kind: "tv",
      tvShowTitle: "Doctor Who",
      seasonNumber: 1,
      episodeNumber: 1,
    },
    {
      root: 1,
      path: "TV Shows/Doctor Who (2023)/Season 1/S01E08.mkv",
      category: "tv",
      fileName: "S01E08.mkv",
      title: "Doctor Who",
      posterUrl: null,
      overview: null,
      kind: "tv",
      tvShowTitle: "Doctor Who",
      seasonNumber: 1,
      episodeNumber: 8,
    },
    {
      root: 1,
      path: "TV Shows/Doctor Who (2023)/Specials/S00E04.mkv",
      category: "tv",
      fileName: "S00E04.mkv",
      title: "The Church on Ruby Road",
      posterUrl: null,
      overview: null,
      kind: "tv",
      tvShowTitle: "The Church on Ruby Road",
      seasonNumber: 0,
      episodeNumber: 4,
    },
  ];
  const page = buildLibraryBrowsePage({
    items,
    category: "tv",
    offset: 0,
    limit: 48,
  });
  assert.equal(page.totalRows, 1);
  assert.equal(page.rows[0]!.title, "Doctor Who (2023)");
  const eps = page.rows[0]!._tvHubEpisodes as CatalogItem[];
  assert.equal(eps.length, 3);
});

test("buildLibraryBrowsePage dedupes duplicate catalog rows in TV hub counts", () => {
  const base: CatalogItem = {
    root: 7,
    path: "Kevin can F Himself/Season 1/S01E01.mkv",
    category: "tv",
    fileName: "S01E01.mkv",
    title: "Kevin Can F**k Himself",
    posterUrl: null,
    overview: null,
    kind: "tv",
    tvShowTitle: "Kevin can F Himself",
    seasonNumber: 1,
    episodeNumber: 1,
  };
  const items: CatalogItem[] = [
    base,
    { ...base },
    {
      ...base,
      path: "Kevin can F Himself/Season 1/S01E02.mkv",
      fileName: "S01E02.mkv",
      episodeNumber: 2,
    },
    {
      ...base,
      path: "Kevin can F Himself/Season 1/S01E02.mkv",
      fileName: "S01E02.mkv",
      episodeNumber: 2,
    },
  ];
  const page = buildLibraryBrowsePage({
    items,
    category: "tv",
    offset: 0,
    limit: 48,
  });
  assert.equal(page.totalRows, 1);
  assert.equal(page.rows[0]!.gridSubtitle, "2 episodes · 1 season");
  const eps = page.rows[0]!._tvHubEpisodes as CatalogItem[];
  assert.equal(eps.length, 2);
});

test("buildLibraryBrowsePage All returns all movie rows; # filters non-alpha", () => {
  const items = [
    movie({ path: "a.mkv", tmdbId: 10, title: "Alpha" }),
    movie({ path: "b.mkv", tmdbId: 20, title: "007" }),
    movie({ path: "c.mkv", tmdbId: 30, title: "Beta" }),
  ];
  const allPage = buildLibraryBrowsePage({
    items,
    category: "movie",
    letter: null,
    offset: 0,
    limit: 48,
  });
  assert.equal(allPage.totalRows, 3);

  const allStringPage = buildLibraryBrowsePage({
    items,
    category: "movie",
    letter: "all",
    offset: 0,
    limit: 48,
  });
  assert.equal(allStringPage.totalRows, 3);

  const hashPage = buildLibraryBrowsePage({
    items,
    category: "movie",
    letter: "#",
    offset: 0,
    limit: 48,
  });
  assert.equal(hashPage.totalRows, 1);
  assert.equal(hashPage.rows[0]!.title, "007");
});

test("slimBrowseRow strips heavy fields from list rows", () => {
  const row = slimBrowseRow({
    title: "Show",
    overview: "Long overview",
    _tvHubEpisodes: [{ path: "ep1.mkv" }, { path: "ep2.mkv" }],
  });
  assert.equal(row.overview, undefined);
  assert.equal(row._tvHubEpisodeCount, 2);
  assert.equal(row._tvHubEpisodes, undefined);
});
