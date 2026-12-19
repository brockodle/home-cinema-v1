import assert from "node:assert/strict";
import { test } from "node:test";

test("isSmbMetadataUserLocked: manualPick keeps lock for TVDB TV at old schema", async () => {
  const { isSmbMetadataUserLocked } = await import("./library-metadata-resolve.js");
  assert.equal(
    isSmbMetadataUserLocked({
      manualPick: true,
      source: "tvdb",
      kind: "tv",
      metaSchemaVersion: 1,
    }),
    true
  );
});

test("metadata schema schedules the TMDB credits background migration", async () => {
  const { LIBRARY_META_SCHEMA_VERSION } = await import(
    "./library-metadata-resolve.js"
  );
  assert.equal(LIBRARY_META_SCHEMA_VERSION, 17);
});

test("locked TMDB movies get additive credit metadata exactly once", async () => {
  const {
    lockedTmdbCreditMetadataNeedsRefresh,
    tmdbCreditMetadataNeedsRefresh,
  } = await import(
    "./library-metadata-resolve.js"
  );
  const locked = {
    manualPick: true,
    source: "tmdb",
    kind: "movie",
    tmdbId: 816,
    metaSchemaVersion: 17,
  };
  assert.equal(tmdbCreditMetadataNeedsRefresh(locked), true);
  assert.equal(
    tmdbCreditMetadataNeedsRefresh({
      ...locked,
      manualPick: false,
    }),
    true
  );
  assert.equal(lockedTmdbCreditMetadataNeedsRefresh(locked), true);
  assert.equal(
    lockedTmdbCreditMetadataNeedsRefresh({
      ...locked,
      tmdbCreditMetadataVersion: 1,
    }),
    false
  );
  assert.equal(
    lockedTmdbCreditMetadataNeedsRefresh({
      ...locked,
      kind: "tv",
    }),
    false
  );
});
