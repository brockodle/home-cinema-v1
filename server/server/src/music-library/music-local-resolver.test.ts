import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { extractEmbeddedTagsFromFfprobeRoot } from "../audio-tags-ffprobe.js";
import { groupMusicTracksByArtist } from "./music-library-walker.js";

describe("music local resolver helpers", () => {
  it("extracts embedded tags from ffprobe JSON", () => {
    const tags = extractEmbeddedTagsFromFfprobeRoot({
      format: {
        tags: {
          TITLE: "Test Song",
          ARTIST: "Test Artist",
          ALBUM: "Test Album",
        },
      },
    });
    assert.equal(tags.title, "Test Song");
    assert.equal(tags.artist, "Test Artist");
    assert.equal(tags.album, "Test Album");
  });

  it("groups tracks by path artist across roots", () => {
    const roots = new Map([
      [1, { id: 1, label: "Music(FLAC)" } as never],
      [2, { id: 2, label: "Music(C)" } as never],
    ]);
    const artists = groupMusicTracksByArtist(
      [
        {
          root: 1,
          path: "Music(FLAC)/Beatles/Abbey Road/01.mp3",
          fileName: "01.mp3",
          category: "music",
        },
        {
          root: 2,
          path: "Music(C)/Beatles/Past Masters/track.flac",
          fileName: "track.flac",
          category: "music",
        },
      ],
      roots
    );
    assert.equal(artists.length, 1);
    assert.equal(artists[0]!.pathArtist, "Beatles");
    assert.equal(artists[0]!.albums.length, 2);
  });
});
