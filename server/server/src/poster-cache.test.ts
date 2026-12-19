import assert from "node:assert/strict";
import { mkdtempSync, writeFileSync, readFileSync, existsSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { describe, it, before, after } from "node:test";
import {
  cachePosterBytes,
  encodeImageBufferToWebp,
  findCachedPosterFileName,
  isSafePosterCacheName,
  migrateCachedPosterToWebp,
  readPosterBytes,
  webpLocalKeyFromAny,
} from "./poster-cache.js";
import { isFfmpegAvailable } from "./remux.js";

/** Minimal valid 1×1 JPEG. */
const TINY_JPEG = Buffer.from(
  "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRofHh0aHBwgJC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/2wBDAQkJCQwLDBgNDRgyIRwhMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjL/wAARCAABAAEDASIAAhEBAxEB/8QAFQABAQAAAAAAAAAAAAAAAAAAAAn/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/8QAFQEBAQAAAAAAAAAAAAAAAAAAAAX/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIQAxAAAAGcP//EABQQAQAAAAAAAAAAAAAAAAAAAAD/2gAIAQEAAQUCf//EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAIAQMBAT8Bf//EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAIAQIBAT8Bf//Z",
  "base64"
);

describe("poster-cache webp", () => {
  let prevDir: string | undefined;
  let tmp: string;

  before(() => {
    prevDir = process.env.POSTER_CACHE_DIR;
    tmp = mkdtempSync(path.join(tmpdir(), "hc-poster-webp-"));
    process.env.POSTER_CACHE_DIR = tmp;
    delete process.env.POSTER_WEBP_DISABLE;
  });

  after(() => {
    if (prevDir === undefined) delete process.env.POSTER_CACHE_DIR;
    else process.env.POSTER_CACHE_DIR = prevDir;
  });

  it("isSafePosterCacheName and webpLocalKeyFromAny", () => {
    const hex = "a".repeat(64);
    assert.equal(isSafePosterCacheName(`${hex}.jpg`), true);
    assert.equal(webpLocalKeyFromAny(`${hex}.jpg`), `${hex}.webp`);
    assert.equal(webpLocalKeyFromAny(`${hex}.PNG`), `${hex}.webp`);
    assert.equal(webpLocalKeyFromAny(`${hex}.webp`), `${hex}.webp`);
  });

  it(
    "encodes jpeg to webp when ffmpeg is available",
    { skip: !isFfmpegAvailable() },
    () => {
      const out = encodeImageBufferToWebp(TINY_JPEG, {
        maxEdge: 64,
        quality: 80,
      });
      assert.ok(out);
      assert.ok(out!.length > 32);
      assert.equal(out!.subarray(0, 4).toString("ascii"), "RIFF");
      assert.equal(out!.subarray(8, 12).toString("ascii"), "WEBP");
    }
  );

  it(
    "cachePosterBytes writes .webp and purges legacy jpg",
    { skip: !isFfmpegAvailable() },
    async () => {
      const hex = "b".repeat(64);
      const jpgPath = path.join(tmp, `${hex}.jpg`);
      writeFileSync(jpgPath, TINY_JPEG);
      const name = await cachePosterBytes(hex, TINY_JPEG, { sourceExt: "jpg" });
      assert.equal(name, `${hex}.webp`);
      assert.equal(existsSync(path.join(tmp, `${hex}.webp`)), true);
      assert.equal(existsSync(jpgPath), false);
      assert.equal(await findCachedPosterFileName(hex), `${hex}.webp`);
    }
  );

  it(
    "migrateCachedPosterToWebp converts leftover jpg",
    { skip: !isFfmpegAvailable() },
    async () => {
      const hex = "c".repeat(64);
      writeFileSync(path.join(tmp, `${hex}.jpg`), TINY_JPEG);
      const name = await migrateCachedPosterToWebp(hex);
      assert.equal(name, `${hex}.webp`);
      assert.equal(existsSync(path.join(tmp, `${hex}.jpg`)), false);
      const hit = await readPosterBytes(`${hex}.jpg`);
      assert.ok(hit);
      assert.equal(hit!.contentType, "image/webp");
    }
  );

  it(
    "readPosterBytes converts leftover jpg on direct hit",
    { skip: !isFfmpegAvailable() },
    async () => {
      const hex = "e".repeat(64);
      writeFileSync(path.join(tmp, `${hex}.jpg`), TINY_JPEG);
      const hit = await readPosterBytes(`${hex}.jpg`);
      assert.ok(hit);
      assert.equal(hit!.contentType, "image/webp");
      assert.equal(existsSync(path.join(tmp, `${hex}.webp`)), true);
      assert.equal(existsSync(path.join(tmp, `${hex}.jpg`)), false);
    }
  );

  it(
    "readPosterBytes serves webp for legacy localKey",
    { skip: !isFfmpegAvailable() },
    async () => {
      const hex = "d".repeat(64);
      const name = await cachePosterBytes(hex, TINY_JPEG, { sourceExt: "jpg" });
      assert.equal(name, `${hex}.webp`);
      const viaLegacy = await readPosterBytes(`${hex}.jpg`);
      assert.ok(viaLegacy);
      assert.equal(viaLegacy!.contentType, "image/webp");
      const viaWebp = await readPosterBytes(`${hex}.webp`);
      assert.ok(viaWebp);
      assert.equal(viaWebp!.body.length, viaLegacy!.body.length);
    }
  );
});
