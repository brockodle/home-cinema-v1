import { describe, it } from "node:test";
import assert from "node:assert/strict";
import {
  catalogItemNeedsVideoReprobe,
  contentStampFromFileSize,
  mergeProbedVideoFieldsFromPrior,
  resolutionLabelFromHeight,
} from "./library-video-resolution.js";
import type { CatalogItem } from "./library-catalog.js";

function stubCatalogItem(overrides: Partial<CatalogItem> = {}): CatalogItem {
  return {
    root: 1,
    path: "Movies/Foo.mkv",
    category: "movie",
    fileName: "Foo.mkv",
    title: "Foo",
    posterUrl: null,
    overview: null,
    kind: "movie",
    unmatched: false,
    contentStamp: "s1000",
    ...overrides,
  };
}

describe("resolutionLabelFromHeight", () => {
  it("maps common tiers", () => {
    assert.equal(resolutionLabelFromHeight(480), "480p");
    assert.equal(resolutionLabelFromHeight(576), "480p");
    assert.equal(resolutionLabelFromHeight(720), "720p");
    assert.equal(resolutionLabelFromHeight(1080), "1080p");
    assert.equal(resolutionLabelFromHeight(2160), "4K");
  });

  it("returns null for invalid height", () => {
    assert.equal(resolutionLabelFromHeight(0), null);
    assert.equal(resolutionLabelFromHeight(-1), null);
  });
});

describe("contentStampFromFileSize", () => {
  it("formats size stamps", () => {
    assert.equal(contentStampFromFileSize(1_234_567), "s1234567");
    assert.equal(contentStampFromFileSize(undefined), "na");
  });
});

describe("catalogItemNeedsVideoReprobe", () => {
  it("returns true when videoHeight is missing", () => {
    const it0 = stubCatalogItem({ videoHeight: undefined });
    assert.equal(catalogItemNeedsVideoReprobe(it0), true);
    assert.equal(catalogItemNeedsVideoReprobe(it0, 1000), true);
  });

  it("returns true when on-disk size differs from contentStamp", () => {
    const it0 = stubCatalogItem({
      videoHeight: 1080,
      contentStamp: "s1000",
    });
    assert.equal(catalogItemNeedsVideoReprobe(it0, 2000), true);
  });

  it("returns false when height is set and stamp matches", () => {
    const it0 = stubCatalogItem({
      videoHeight: 1080,
      contentStamp: contentStampFromFileSize(1000),
    });
    assert.equal(catalogItemNeedsVideoReprobe(it0, 1000), false);
    assert.equal(catalogItemNeedsVideoReprobe(it0), false);
  });
});

describe("mergeProbedVideoFieldsFromPrior", () => {
  it("copies probed video fields from prior row", () => {
    const prior = stubCatalogItem({
      videoHeight: 1080,
      videoWidth: 1920,
      pictureBoundsConfidence: 0.9,
    });
    const fresh = stubCatalogItem({
      videoHeight: undefined,
      videoWidth: undefined,
      title: "Fresh TMDB title",
    });
    const merged = mergeProbedVideoFieldsFromPrior(fresh, prior);
    assert.equal(merged.videoHeight, 1080);
    assert.equal(merged.videoWidth, 1920);
    assert.equal(merged.pictureBoundsConfidence, 0.9);
    assert.equal(merged.title, "Fresh TMDB title");
  });

  it("returns same object when nothing to merge", () => {
    const prior = stubCatalogItem();
    const fresh = stubCatalogItem({ videoHeight: 720 });
    assert.equal(mergeProbedVideoFieldsFromPrior(fresh, prior), fresh);
  });
});
