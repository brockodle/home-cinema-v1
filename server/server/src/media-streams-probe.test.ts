import assert from "node:assert/strict";
import { describe, it } from "node:test";
import {
  parseMediaStreamsFromFfprobeRoot,
  parseOptionalFfprobeStreamIndex,
  parseOptionalFfprobeSubtitleIndex,
} from "./media-streams-probe.js";

describe("parseMediaStreamsFromFfprobeRoot", () => {
  it("parses video, audio, and subtitle streams", () => {
    const j = {
      streams: [
        {
          index: 0,
          codec_type: "video",
          codec_name: "h264",
          tags: { language: "eng", title: "Main" },
        },
        {
          index: 1,
          codec_type: "audio",
          codec_name: "ac3",
          channels: 6,
          tags: { language: "jpn", title: "Japanese" },
          disposition: { default: 1 },
        },
        {
          index: 2,
          codec_type: "audio",
          codec_name: "aac",
          channels: 2,
          tags: { language: "eng" },
        },
        {
          index: 3,
          codec_type: "subtitle",
          codec_name: "subrip",
          tags: { language: "eng" },
          disposition: { forced: 1 },
        },
      ],
    };
    const s = parseMediaStreamsFromFfprobeRoot(j);
    assert.equal(s.video.length, 1);
    assert.equal(s.video[0]?.index, 0);
    assert.equal(s.video[0]?.codec, "h264");
    assert.equal(s.audio.length, 2);
    assert.equal(s.audio[0]?.default, true);
    assert.equal(s.audio[0]?.channels, 6);
    assert.equal(s.subtitles.length, 1);
    assert.equal(s.subtitles[0]?.forced, true);
    assert.equal(s.subtitles[0]?.codec, "subrip");
  });

  it("returns empty lists for invalid input", () => {
    const s = parseMediaStreamsFromFfprobeRoot(null);
    assert.deepEqual(s, { video: [], audio: [], subtitles: [] });
  });
});

describe("parseOptionalFfprobeStreamIndex", () => {
  it("parses non-negative integers", () => {
    assert.equal(parseOptionalFfprobeStreamIndex("3"), 3);
    assert.equal(parseOptionalFfprobeStreamIndex(undefined), undefined);
    assert.equal(parseOptionalFfprobeStreamIndex("-1"), undefined);
    assert.equal(parseOptionalFfprobeStreamIndex("x"), undefined);
  });
});

describe("parseOptionalFfprobeSubtitleIndex", () => {
  it("treats negative as off", () => {
    assert.equal(parseOptionalFfprobeSubtitleIndex("-1"), null);
    assert.equal(parseOptionalFfprobeSubtitleIndex("5"), 5);
    assert.equal(parseOptionalFfprobeSubtitleIndex(undefined), undefined);
  });
});
