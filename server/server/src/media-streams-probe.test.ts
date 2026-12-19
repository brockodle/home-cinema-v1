import assert from "node:assert/strict";
import { describe, it } from "node:test";
import {
  parseMediaFormatFromFfprobeRoot,
  parseMediaStreamsFromFfprobeRoot,
  parseOptionalFfprobeStreamIndex,
  parseOptionalFfprobeSubtitleIndex,
  videoStreamLooksHdr,
} from "./media-streams-probe.js";

describe("parseMediaStreamsFromFfprobeRoot", () => {
  it("parses video, audio, and subtitle streams", () => {
    const j = {
      streams: [
        {
          index: 0,
          codec_type: "video",
          codec_name: "h264",
          width: 1920,
          height: 1080,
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
    assert.equal(s.video[0]?.width, 1920);
    assert.equal(s.video[0]?.height, 1080);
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

  it("marks PQ / BT.2020 10-bit video as hdr", () => {
    const s = parseMediaStreamsFromFfprobeRoot({
      streams: [
        {
          index: 0,
          codec_type: "video",
          codec_name: "hevc",
          width: 3840,
          height: 2160,
          color_transfer: "smpte2084",
          color_primaries: "bt2020",
          pix_fmt: "yuv420p10le",
        },
      ],
    });
    assert.equal(s.video[0]?.hdr, true);
    assert.equal(s.video[0]?.colorTransfer, "smpte2084");
    assert.equal(s.video[0]?.colorPrimaries, "bt2020");
    assert.equal(s.video[0]?.pixFmt, "yuv420p10le");
  });

  it("leaves plain SDR h264 unmarked", () => {
    const s = parseMediaStreamsFromFfprobeRoot({
      streams: [
        {
          index: 0,
          codec_type: "video",
          codec_name: "h264",
          width: 1920,
          height: 1080,
          color_transfer: "bt709",
          color_primaries: "bt709",
          pix_fmt: "yuv420p",
        },
      ],
    });
    assert.equal(s.video[0]?.hdr, undefined);
  });
});

describe("videoStreamLooksHdr", () => {
  it("detects HLG and Dolby Vision side data", () => {
    assert.equal(
      videoStreamLooksHdr({ colorTransfer: "arib-std-b67" }),
      true
    );
    assert.equal(
      videoStreamLooksHdr({
        sideDataList: [{ side_data_type: "DOVI configuration record" }],
      }),
      true
    );
    assert.equal(
      videoStreamLooksHdr({
        sideDataList: [{ side_data_type: "Dolby Vision configuration" }],
      }),
      true
    );
  });
});

describe("parseMediaFormatFromFfprobeRoot", () => {
  it("parses bit_rate, duration, size, format_name", () => {
    const f = parseMediaFormatFromFfprobeRoot({
      format: {
        bit_rate: "8500000",
        duration: "1234.5",
        size: "1048576",
        format_name: "matroska,webm",
      },
    });
    assert.equal(f?.bitRate, 8500000);
    assert.equal(f?.durationSec, 1234.5);
    assert.equal(f?.size, 1048576);
    assert.equal(f?.formatName, "matroska,webm");
  });

  it("returns undefined for missing format", () => {
    assert.equal(parseMediaFormatFromFfprobeRoot({}), undefined);
    assert.equal(parseMediaFormatFromFfprobeRoot(null), undefined);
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
