/**
 * Run: `npm run test:media-paths -w server` or `npx tsx --test src/media-paths-load.test.ts`
 */
import assert from "node:assert/strict";
import { test } from "node:test";

test("loadMediaPathMapsFromEnv merges MOVIES + TV with default categories", async () => {
  const prevJ = process.env.MEDIA_PATH_MAP_JSON;
  const prevM = process.env.MEDIA_PATH_MAP_MOVIES;
  const prevT = process.env.MEDIA_PATH_MAP_TV;
  const prevMu = process.env.MEDIA_PATH_MAP_MUSIC;
  try {
    delete process.env.MEDIA_PATH_MAP_JSON;
    process.env.MEDIA_PATH_MAP_MOVIES = JSON.stringify([
      { smb: "smb://nas/a/Movies/", libraryLabel: "A movies" },
    ]);
    process.env.MEDIA_PATH_MAP_TV = JSON.stringify([
      { smb: "smb://nas/b/TV%20Shows/", libraryLabel: "B tv" },
    ]);
    delete process.env.MEDIA_PATH_MAP_MUSIC;
    const { loadMediaPathMapsFromEnv } = await import("./media-paths.js");
    const rows = loadMediaPathMapsFromEnv();
    assert.equal(rows.length, 2);
    assert.equal(rows[0]!.libraryCategory, "movie");
    assert.equal(rows[1]!.libraryCategory, "tv");
  } finally {
    if (prevJ !== undefined) process.env.MEDIA_PATH_MAP_JSON = prevJ;
    else delete process.env.MEDIA_PATH_MAP_JSON;
    if (prevM !== undefined) process.env.MEDIA_PATH_MAP_MOVIES = prevM;
    else delete process.env.MEDIA_PATH_MAP_MOVIES;
    if (prevT !== undefined) process.env.MEDIA_PATH_MAP_TV = prevT;
    else delete process.env.MEDIA_PATH_MAP_TV;
    if (prevMu !== undefined) process.env.MEDIA_PATH_MAP_MUSIC = prevMu;
    else delete process.env.MEDIA_PATH_MAP_MUSIC;
  }
});
