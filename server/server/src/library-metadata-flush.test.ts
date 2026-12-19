import assert from "node:assert/strict";
import { describe, it } from "node:test";
import type { CatalogItem } from "./library-catalog.js";
import { buildMetadataFlushPatch } from "./library-metadata-flush.js";

describe("buildMetadataFlushPatch", () => {
  it("clears TMDB fields and marks unmatched while keeping path stamp", () => {
    const existing: CatalogItem = {
      root: 1,
      path: "Movies/Star Trek (2009).mkv",
      category: "movie",
      fileName: "Star Trek (2009).mkv",
      title: "Star Trek",
      posterUrl: "https://example/poster.jpg",
      overview: "Space adventure",
      kind: "movie",
      unmatched: false,
      source: "tmdb",
      tmdbId: 13475,
      contentStamp: "s12345",
      posterLocalKey: "abc123",
    };
    const flushed = buildMetadataFlushPatch(existing);
    assert.equal(flushed.path, existing.path);
    assert.equal(flushed.fileName, existing.fileName);
    assert.equal(flushed.contentStamp, "s12345");
    assert.equal(flushed.unmatched, true);
    assert.equal(flushed.source, "local");
    assert.equal(flushed.tmdbId, null);
    assert.equal(flushed.posterUrl, null);
    assert.equal(flushed.posterLocalKey, null);
    assert.equal(flushed.title, "Star Trek (2009)");
  });
});
