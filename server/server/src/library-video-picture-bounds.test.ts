import { describe, it } from "node:test";
import assert from "node:assert/strict";
import {
  detectCropInsetsFromGray8,
  insetsWithinTolerance,
  isCropInsetsSignificant,
  parseCropdetectFromFfmpegStderr,
  pictureBoundsFromInsets,
  scaleCropInsetsToCoded,
} from "./library-video-picture-bounds.js";

function makeGray8Frame(
  width: number,
  height: number,
  fill: number,
  bars?: { left?: number; right?: number; top?: number; bottom?: number }
): Uint8Array {
  const data = new Uint8Array(width * height);
  data.fill(fill);
  const left = bars?.left ?? 0;
  const right = bars?.right ?? 0;
  const top = bars?.top ?? 0;
  const bottom = bars?.bottom ?? 0;
  for (let y = 0; y < height; y++) {
    for (let x = 0; x < width; x++) {
      const isBar =
        x < left ||
        x >= width - right ||
        y < top ||
        y >= height - bottom;
      data[y * width + x] = isBar ? 0 : fill;
    }
  }
  return data;
}

describe("library-video-picture-bounds", () => {
  it("detects side pillar bars on synthetic 16:9 frame", () => {
    const w = 640;
    const h = 360;
    const data = makeGray8Frame(w, h, 200, { left: 80, right: 80 });
    const insets = detectCropInsetsFromGray8(data, w, h);
    assert.equal(insets.left, 80);
    assert.equal(insets.right, 80);
    assert.equal(insets.top, 0);
    assert.equal(insets.bottom, 0);
  });

  it("returns zero insets for full-frame content", () => {
    const w = 640;
    const h = 360;
    const data = makeGray8Frame(w, h, 180);
    const insets = detectCropInsetsFromGray8(data, w, h);
    assert.equal(insets.left, 0);
    assert.equal(insets.right, 0);
  });

  it("scales insets to coded resolution", () => {
    const scaled = scaleCropInsetsToCoded(
      { left: 80, right: 80, top: 0, bottom: 0 },
      640,
      360,
      1920,
      1080
    );
    assert.equal(scaled.left, 240);
    assert.equal(scaled.right, 240);
  });

  it("requires consensus across samples", () => {
    const ok = insetsWithinTolerance(
      [
        { left: 240, right: 240, top: 0, bottom: 0 },
        { left: 242, right: 238, top: 0, bottom: 0 },
        { left: 241, right: 241, top: 0, bottom: 0 },
      ],
      1920,
      1080
    );
    assert.ok(ok);
    assert.equal(ok!.consensus.left, 241);

    const bad = insetsWithinTolerance(
      [
        { left: 240, right: 240, top: 0, bottom: 0 },
        { left: 400, right: 240, top: 0, bottom: 0 },
      ],
      1920,
      1080
    );
    assert.equal(bad, null);
  });

  it("derives active picture dimensions and aspect", () => {
    const bounds = pictureBoundsFromInsets(
      { left: 240, right: 240, top: 0, bottom: 0 },
      1920,
      1080,
      0.95
    );
    assert.equal(bounds.activePictureWidth, 1440);
    assert.equal(bounds.activePictureHeight, 1080);
    assert.ok(Math.abs(bounds.displayAspectRatio - 4 / 3) < 0.01);
    assert.equal(bounds.pictureBoundsConfidence, 0.95);
  });

  it("parses ffmpeg cropdetect stderr to coded insets", () => {
    const stderr = `
[Parsed_cropdetect_0 @ 0x55a] x1:240 x2:1679 y1:0 y2:1079 w:1440 h:1080 x:240 y:0 pts:1234 t:41.133333
[Parsed_cropdetect_0 @ 0x55a] crop=1440:1080:240:0
`;
    const insets = parseCropdetectFromFfmpegStderr(stderr, 1920, 1080);
    assert.ok(insets);
    assert.equal(insets!.left, 240);
    assert.equal(insets!.right, 240);
    assert.equal(insets!.top, 0);
    assert.equal(insets!.bottom, 0);
  });

  it("uses last crop= line when stderr has multiple samples", () => {
    const stderr = `
crop=1920:1080:0:0
crop=1440:1080:240:0
`;
    const insets = parseCropdetectFromFfmpegStderr(stderr, 1920, 1080);
    assert.equal(insets?.left, 240);
    assert.equal(insets?.right, 240);
  });

  it("isCropInsetsSignificant matches trivial edge threshold", () => {
    assert.equal(
      isCropInsetsSignificant(1920, 1080, { left: 240, right: 240, top: 0, bottom: 0 }),
      true
    );
    assert.equal(
      isCropInsetsSignificant(1920, 1080, { left: 0, right: 0, top: 0, bottom: 0 }),
      false
    );
    assert.equal(
      isCropInsetsSignificant(720, 480, { left: 8, right: 8, top: 0, bottom: 0 }),
      false
    );
  });
});
