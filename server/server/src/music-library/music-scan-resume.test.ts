import assert from "node:assert/strict";
import { describe, it } from "node:test";
import type { CatalogItem } from "../library-catalog.js";
import type { MusicArtistGroup } from "./music-library-types.js";
import {
  countMusicArtistsRemotePassComplete,
  isMusicArtistLocalPassComplete,
  isMusicArtistRemotePassComplete,
} from "./music-scan-resume.js";

const artistA: MusicArtistGroup = {
  pathArtist: "Artist A",
  artistKey: "artist a",
  albums: [
    {
      pathAlbum: "Album",
      tracks: [
        {
          root: 1,
          path: "Music/Artist A/Album/01.flac",
          fileName: "01.flac",
        },
        {
          root: 1,
          path: "Music/Artist A/Album/02.flac",
          fileName: "02.flac",
        },
      ],
    },
  ],
};

function musicItem(
  path: string,
  extra: Partial<CatalogItem> = {}
): CatalogItem {
  return {
    root: 1,
    path,
    fileName: path.split("/").pop()!,
    category: "music",
    title: "Track",
    pathArtist: "Artist A",
    pathAlbum: "Album",
    posterUrl: null,
    overview: null,
    kind: "music",
    unmatched: false,
    ...extra,
  };
}

describe("music scan resume", () => {
  it("local pass incomplete when tracks are missing from catalog", () => {
    const items = [musicItem("Music/Artist A/Album/01.flac")];
    assert.equal(isMusicArtistLocalPassComplete(items, artistA), false);
  });

  it("local pass complete when all tracks are present", () => {
    const items = [
      musicItem("Music/Artist A/Album/01.flac"),
      musicItem("Music/Artist A/Album/02.flac"),
    ];
    assert.equal(isMusicArtistLocalPassComplete(items, artistA), true);
  });

  it("remote pass complete only when every track was MB-consulted", () => {
    const items = [
      musicItem("Music/Artist A/Album/01.flac", {
        musicEnrichment: {
          blend: "musicbrainz",
          hasDisplayTitle: true,
          hasArtist: true,
          hasAlbum: true,
          hasTrackNumber: false,
          hasGenre: false,
          hasPoster: false,
          hasDuration: false,
          embeddedTagsUsable: false,
          musicBrainzConsulted: true,
          musicBrainzMatched: true,
          folderArtwork: false,
        },
      }),
      musicItem("Music/Artist A/Album/02.flac"),
    ];
    assert.equal(isMusicArtistRemotePassComplete(items, artistA), false);
  });

  it("counts artists with completed remote pass", () => {
    const enr = {
      blend: "musicbrainz",
      hasDisplayTitle: true,
      hasArtist: true,
      hasAlbum: true,
      hasTrackNumber: false,
      hasGenre: false,
      hasPoster: false,
      hasDuration: false,
      embeddedTagsUsable: false,
      musicBrainzConsulted: true,
      musicBrainzMatched: true,
      folderArtwork: false,
    };
    const items = [
      musicItem("Music/Artist A/Album/01.flac", { musicEnrichment: enr }),
      musicItem("Music/Artist A/Album/02.flac", { musicEnrichment: enr }),
    ];
    assert.equal(countMusicArtistsRemotePassComplete(items, [artistA]), 1);
  });
});
