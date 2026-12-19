import assert from "node:assert/strict";
import { describe, it } from "node:test";
import {
  musicFolderFieldsFromPath,
  parseStandardMusicLayout,
} from "../library-path-hints.js";
import {
  catalogItemFromVideoMeta,
  repairMusicCatalogPathFields,
} from "../library-catalog.js";
import { groupMusicTracksByArtist } from "./music-library-walker.js";

describe("music folder path fields", () => {
  it("parses standard Music/Artist/Album/track layout", () => {
    const layout = parseStandardMusicLayout(
      "Music(FLAC)/Artist A/Some Album/01 - Track.flac"
    );
    assert.equal(layout.pathArtist, "Artist A");
    assert.equal(layout.pathAlbum, "Some Album");
  });

  it("folder artist is authoritative over filename collaboration hints", () => {
    const fields = musicFolderFieldsFromPath(
      "Music/Artist A/Collab Album/01 - Artist A feat. Guest B - Song.flac",
      "01 - Artist A feat. Guest B - Song.flac",
      "Music"
    );
    assert.equal(fields.pathArtist, "Artist A");
    assert.equal(fields.pathAlbum, "Collab Album");
  });

  it("groups multiple tracks under one folder artist regardless of per-track credits", () => {
    const roots = new Map([[1, { id: 1, label: "Music" } as never]]);
    const artists = groupMusicTracksByArtist(
      [
        {
          root: 1,
          path: "Music/Artist A/Album/01.flac",
          fileName: "01.flac",
          category: "music",
        },
        {
          root: 1,
          path: "Music/Artist A/Album/02.flac",
          fileName: "02.flac",
          category: "music",
        },
      ],
      roots
    );
    assert.equal(artists.length, 1);
    assert.equal(artists[0]!.pathArtist, "Artist A");
    assert.equal(artists[0]!.albums[0]!.tracks.length, 2);
  });

  it("overwrites wrong pathArtist (feat. credits) with folder name", () => {
    const item = catalogItemFromVideoMeta(
      1,
      "Music/Eminem/The Slim Shady LP/I'm Shady.mp3",
      "I'm Shady.mp3",
      "music",
      {
        kind: "music",
        title: "I'm Shady",
        artist: "Eminem feat. Dr. Dre",
        album: "The Slim Shady LP",
        unmatched: false,
      }
    );
    item.pathArtist = "Eminem feat. Dr. Dre";
    const repaired = repairMusicCatalogPathFields(item);
    assert.ok(repaired);
    assert.equal(repaired!.pathArtist, "Eminem");
    assert.equal(repaired!.artist, "Eminem");
  });

  it("repairs pathArtist on catalog rows without provider HTTP", () => {
    const item = catalogItemFromVideoMeta(
      1,
      "Music/Artist A/Album/track.flac",
      "track.flac",
      "music",
      {
        kind: "music",
        title: "Song",
        artist: "Artist A feat. Guest B",
        album: "Album",
        unmatched: false,
      }
    );
    delete (item as { pathArtist?: string }).pathArtist;
    const repaired = repairMusicCatalogPathFields(item);
    assert.ok(repaired);
    assert.equal(repaired!.pathArtist, "Artist A");
  });

  it("backfills pathArtist on catalog rows when metadata omits it", () => {
    const item = catalogItemFromVideoMeta(
      1,
      "Music/Artist A/Album/track.flac",
      "track.flac",
      "music",
      {
        kind: "music",
        title: "Song",
        artist: "Artist A feat. Guest B",
        album: "Album",
        unmatched: false,
      }
    );
    assert.equal(item.pathArtist, "Artist A");
    assert.equal(item.pathAlbum, "Album");
  });

  it("does not treat filename credits as pathArtist when standard layout exists", () => {
    const fields = musicFolderFieldsFromPath(
      "Music/Adam Skorupa/Witcher 3 OST/01 - Adam Skorupa (lyrics by Andrzej Sapkowski) - Song.flac",
      "01 - Adam Skorupa (lyrics by Andrzej Sapkowski) - Song.flac",
      "Music"
    );
    assert.equal(fields.pathArtist, "Adam Skorupa");
    assert.equal(fields.pathAlbum, "Witcher 3 OST");
  });

  it("keeps first music-folder segment as artist when path is deeper than Artist/Album/track", () => {
    const layout = parseStandardMusicLayout(
      "Music/Bong-Ra/Compilations/Bong-Ra feat Crispin/01 - Track.mp3"
    );
    assert.equal(layout.pathArtist, "Bong-Ra");
    assert.equal(layout.pathAlbum, "Compilations");
  });

  it("does not treat nested collaboration folder names as top-level artists", () => {
    const roots = new Map([[1, { id: 1, label: "Music" } as never]]);
    const artists = groupMusicTracksByArtist(
      [
        {
          root: 1,
          path: "Music/Bong-Ra/Album A/track1.mp3",
          fileName: "track1.mp3",
          category: "music",
        },
        {
          root: 1,
          path: "Music/Bong-Ra/Compilations/Bong-Ra feat Crispin/track2.mp3",
          fileName: "track2.mp3",
          category: "music",
        },
      ],
      roots
    );
    assert.equal(artists.length, 1);
    assert.equal(artists[0]!.pathArtist, "Bong-Ra");
    assert.equal(artists[0]!.albums.length, 2);
  });

  it("merges separate top-level feat artist folders into one primary artist", () => {
    const roots = new Map([[1, { id: 1, label: "Music" } as never]]);
    const artists = groupMusicTracksByArtist(
      [
        {
          root: 1,
          path: "Music/Flying Lotus/Cosmogramma/01.flac",
          fileName: "01.flac",
          category: "music",
        },
        {
          root: 1,
          path:
            "Music/Flying Lotus feat Captain Murphy/Until the Quiet Comes/02.flac",
          fileName: "02.flac",
          category: "music",
        },
      ],
      roots
    );
    assert.equal(artists.length, 1);
    assert.equal(artists[0]!.pathArtist, "Flying Lotus");
    assert.equal(artists[0]!.albums.length, 2);
    assert.equal(
      artists[0]!.albums.reduce((n, a) => n + a.tracks.length, 0),
      2
    );
  });

  it("repairs tag-derived pathArtist back to folder artist", () => {
    const item = catalogItemFromVideoMeta(
      1,
      "Music/Adam Skorupa/Witcher 3 OST/track.flac",
      "track.flac",
      "music",
      {
        kind: "music",
        title: "Song",
        artist: "Adam Skorupa (lyrics by Andrzej Sapkowski)",
        album: "Witcher 3 OST",
        unmatched: false,
      }
    );
    item.pathArtist = "Adam Skorupa (lyrics by Andrzej Sapkowski)";
    const repaired = repairMusicCatalogPathFields(item);
    assert.ok(repaired);
    assert.equal(repaired!.pathArtist, "Adam Skorupa");
    assert.equal(repaired!.artist, "Adam Skorupa");
  });
});
