import assert from "node:assert/strict";
import { describe, it } from "node:test";
import {
  isSiblingSubtitleForVideo,
  languageHintFromSiblingName,
  pickPreferredSibling,
} from "./subtitle-siblings.js";
import { mkvextractTrackIdForFfprobeIndex } from "./subtitle-extract.js";

describe("sibling subtitle helpers", () => {
  it("matches basename and language-tagged sidecars", () => {
    assert.equal(
      isSiblingSubtitleForVideo("Show.S01E01.mkv", "Show.S01E01.srt"),
      true
    );
    assert.equal(
      isSiblingSubtitleForVideo("Show.S01E01.mkv", "Show.S01E01.en.srt"),
      true
    );
    assert.equal(
      isSiblingSubtitleForVideo("Show.S01E01.mkv", "Other.srt"),
      false
    );
  });

  it("parses language from sibling name", () => {
    assert.equal(languageHintFromSiblingName("Show.S01E01.en.srt"), "en");
    assert.equal(languageHintFromSiblingName("Show.S01E01.srt"), undefined);
  });

  it("prefers exact basename.srt", () => {
    const pick = pickPreferredSibling(
      [
        { path: "a.en.srt", name: "Show.S01E01.en.srt", language: "en" },
        { path: "a.srt", name: "Show.S01E01.srt" },
      ],
      "Show.S01E01.mkv"
    );
    assert.equal(pick?.name, "Show.S01E01.srt");
  });
});

describe("mkvextractTrackIdForFfprobeIndex", () => {
  it("maps by properties.number", () => {
    const id = mkvextractTrackIdForFfprobeIndex(
      {
        tracks: [
          { id: 0, type: "video", properties: { number: 1 } },
          { id: 1, type: "audio", properties: { number: 2 } },
          { id: 2, type: "subtitles", properties: { number: 3 } },
        ],
      },
      2
    );
    assert.equal(id, 2);
  });

  it("falls back to subtitle track id", () => {
    const id = mkvextractTrackIdForFfprobeIndex(
      {
        tracks: [
          { id: 0, type: "video" },
          { id: 3, type: "subtitles" },
        ],
      },
      3
    );
    assert.equal(id, 3);
  });
});
