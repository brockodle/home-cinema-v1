import assert from "node:assert/strict";
import { describe, it } from "node:test";
import {
  extractEmbeddedTagsFromFfprobeRoot,
  mergeMusicBrainzWithEmbeddedTags,
} from "./audio-tags-ffprobe.js";
import type { MusicBrainzTrackResolve } from "./musicbrainz-client.js";

describe("extractEmbeddedTagsFromFfprobeRoot", () => {
  it("reads format + first audio stream tags", () => {
    const j = {
      format: {
        tags: {
          album: "From Format",
          ALBUMARTIST: "Band",
        },
      },
      streams: [
        { codec_type: "video", tags: { title: "Cover" } },
        {
          codec_type: "audio",
          tags: { title: "Track One", ARTIST: "Singer", GENRE: "Pop" },
        },
      ],
    };
    const t = extractEmbeddedTagsFromFfprobeRoot(j);
    assert.equal(t.title, "Track One");
    assert.equal(t.artist, "Singer");
    assert.equal(t.album, "From Format");
    assert.equal(t.genre, "Pop");
    assert.equal(t.albumArtist, "Band");
  });

  it("parses track numbers from common tag shapes", () => {
    const j = {
      format: { tags: { TRACKNUMBER: "03/12" } },
      streams: [{ codec_type: "audio", tags: {} }],
    };
    const t = extractEmbeddedTagsFromFfprobeRoot(j);
    assert.equal(t.trackNumber, 3);
  });
});

describe("mergeMusicBrainzWithEmbeddedTags", () => {
  it("prefers embedded title/artist over MB when both exist", () => {
    const mb: MusicBrainzTrackResolve = {
      title: "MB Title",
      artist: "MB Artist",
      album: "MB Album",
      posterUrl: "https://example.com/cover.jpg",
      recordingMbid: "550e8400-e29b-41d4-a716-446655440000",
      unmatched: false,
    };
    const r = mergeMusicBrainzWithEmbeddedTags(
      mb,
      { title: "Tag Title", artist: "Tag Artist", album: "Tag Album" },
      "fallback"
    );
    assert.equal(r.merged.title, "Tag Title");
    assert.equal(r.merged.artist, "Tag Artist");
    assert.equal(r.merged.album, "Tag Album");
    assert.equal(r.merged.posterUrl, mb.posterUrl);
    assert.equal(r.source, "tags+musicbrainz");
    assert.equal(r.merged.unmatched, false);
  });

  it("uses tags when MB unmatched", () => {
    const mb: MusicBrainzTrackResolve = {
      title: "stem",
      unmatched: true,
    };
    const r = mergeMusicBrainzWithEmbeddedTags(
      mb,
      { artist: "Local", album: "LP" },
      "stem"
    );
    assert.equal(r.merged.artist, "Local");
    assert.equal(r.merged.album, "LP");
    assert.equal(r.source, "tags");
    assert.equal(r.merged.unmatched, false);
  });
});
