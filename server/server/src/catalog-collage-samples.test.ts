import assert from "node:assert/strict";
import { describe, it } from "node:test";
import type { CatalogItem } from "./library-catalog.js";
import {
  pickCollageSamples,
  recentMusicAlbumCollageItems,
  recentPosterItemsForCategory,
  recentTvShowCollageItems,
} from "./catalog-collage-samples.js";

function row(partial: Partial<CatalogItem> & { path: string; category: string }): CatalogItem {
  return {
    root: 0,
    path: partial.path,
    category: partial.category,
    title: partial.title ?? null,
    tvShowTitle: partial.tvShowTitle ?? null,
    posterLocalKey: partial.posterLocalKey ?? null,
    posterUrl: partial.posterUrl ?? null,
    ingestedAt: partial.ingestedAt ?? null,
    pathArtist: partial.pathArtist ?? null,
    pathAlbum: partial.pathAlbum ?? null,
    album: partial.album ?? null,
    artist: partial.artist ?? null,
  } as CatalogItem;
}

describe("catalog-collage-samples", () => {
  it("recentPosterItemsForCategory sorts by ingestedAt desc", () => {
    const items = [
      row({
        category: "movie",
        path: "Movies/A.mkv",
        posterLocalKey: "a.jpg",
        ingestedAt: "2026-01-01T00:00:00.000Z",
      }),
      row({
        category: "movie",
        path: "Movies/B.mkv",
        posterUrl: "https://example.com/p.jpg",
        ingestedAt: "2026-06-01T00:00:00.000Z",
      }),
      row({
        category: "movie",
        path: "Movies/C.mkv",
        posterLocalKey: "c.jpg",
      }),
    ];
    const recent = recentPosterItemsForCategory(items, "movie");
    assert.equal(recent[0]!.path, "Movies/B.mkv");
    assert.equal(recent[1]!.path, "Movies/A.mkv");
  });

  it("recentTvShowCollageItems returns one poster per show", () => {
    const items = [
      row({
        category: "tv",
        path: "TV Shows/Alpha/Season 1/S01E01.mkv",
        tvShowTitle: "Alpha",
        posterLocalKey: "a1.jpg",
        ingestedAt: "2026-01-01T00:00:00.000Z",
      }),
      row({
        category: "tv",
        path: "TV Shows/Alpha/Season 1/S01E02.mkv",
        tvShowTitle: "Alpha",
        posterLocalKey: "a2.jpg",
        ingestedAt: "2026-06-01T00:00:00.000Z",
      }),
      row({
        category: "tv",
        path: "TV Shows/Beta/Season 1/S01E01.mkv",
        tvShowTitle: "Beta",
        posterLocalKey: "b1.jpg",
        ingestedAt: "2026-03-01T00:00:00.000Z",
      }),
    ];
    const recent = recentTvShowCollageItems(items, 4);
    assert.equal(recent.length, 2);
    assert.equal(recent[0]!.tvShowTitle, "Alpha");
    assert.equal(recent[1]!.tvShowTitle, "Beta");
  });

  it("recentMusicAlbumCollageItems returns one cover per album", () => {
    const items = [
      row({
        category: "music",
        path: "Music/Artist A/Album One/01.flac",
        pathArtist: "Artist A",
        pathAlbum: "Album One",
        posterLocalKey: "a1.jpg",
        ingestedAt: "2026-01-01T00:00:00.000Z",
      }),
      row({
        category: "music",
        path: "Music/Artist A/Album One/02.flac",
        pathArtist: "Artist A",
        pathAlbum: "Album One",
        posterLocalKey: "a1.jpg",
        ingestedAt: "2026-02-01T00:00:00.000Z",
      }),
      row({
        category: "music",
        path: "Music/Artist B/Album Two/01.flac",
        pathArtist: "Artist B",
        pathAlbum: "Album Two",
        posterLocalKey: "b2.jpg",
        ingestedAt: "2026-06-01T00:00:00.000Z",
      }),
    ];
    const recent = recentMusicAlbumCollageItems(items, 4);
    assert.equal(recent.length, 2);
    assert.equal(recent[0]!.pathAlbum, "Album Two");
    assert.equal(recent[1]!.pathAlbum, "Album One");
  });

  it("pickCollageSamples routes categories", () => {
    const all = [
      row({
        category: "music",
        path: "Music/X/Y/01.flac",
        pathArtist: "X",
        pathAlbum: "Y",
        posterLocalKey: "y.jpg",
        ingestedAt: "2026-05-01T00:00:00.000Z",
      }),
      row({
        category: "music",
        path: "Music/X/Y/02.flac",
        pathArtist: "X",
        pathAlbum: "Y",
        posterLocalKey: "y.jpg",
        ingestedAt: "2026-05-02T00:00:00.000Z",
      }),
    ];
    const { items, matchingCount } = pickCollageSamples(all, "music", 4);
    assert.equal(matchingCount, 2);
    assert.equal(items.length, 1);
    assert.equal(items[0]!.album, "Y");
  });
});
