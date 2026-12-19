/**
 * Run: `npm run test:jellyfin-watch-sync -w server`
 */
import assert from "node:assert/strict";
import { test } from "node:test";
import type { LibraryRootEntry } from "./library-config.js";
import {
  catalogRelFromJellyfinPath,
  jellyfinPathAncestorSearchTerms,
  jellyfinPathForNasFile,
  jellyfinProgressPushConfigured,
  isJellyfinSeasonFolderName,
  nasFilePathForCatalogItem,
  secToTicks,
  ticksToSec,
} from "./jellyfin-watch-sync.js";

const ROOTS: LibraryRootEntry[] = [
  {
    id: 0,
    label: "syno1 › Movies",
    url: "file:///media/syno1/Movies",
    backend: "local",
    localBasePath: "/media/syno1/Movies",
  },
  {
    id: 1,
    label: "syno1 › TV",
    url: "file:///media/syno1/TV",
    backend: "local",
    localBasePath: "/media/syno1/TV",
  },
];

const SYNC_MAPS = [
  { localPath: "/media/syno1/Movies", pathPrefix: "/media/syno1/Movies" },
  { localPath: "/media/syno1/TV", pathPrefix: "/media/syno1/TV" },
];

test("secToTicks / ticksToSec round-trip (100ns units)", () => {
  assert.equal(secToTicks(1), 10_000_000);
  assert.equal(secToTicks(90.5), 905_000_000);
  assert.equal(secToTicks(0), 0);
  assert.equal(secToTicks(-5), 0, "clamps negative seconds to 0");
  assert.equal(ticksToSec(10_000_000), 1);
  assert.equal(ticksToSec(0), 0);
  assert.equal(Math.round(ticksToSec(905_000_000) * 10) / 10, 90.5);
});

test("nasFilePathForCatalogItem builds absolute path from root base + rel", () => {
  const p = nasFilePathForCatalogItem(0, "Inception (2010)/Inception.mkv", ROOTS, []);
  assert.equal(p, "/media/syno1/Movies/Inception (2010)/Inception.mkv");
});

test("nasFilePathForCatalogItem returns null for unknown root id", () => {
  const p = nasFilePathForCatalogItem(99, "foo.mkv", ROOTS, []);
  assert.equal(p, null);
});

test("jellyfinPathForNasFile maps NAS path through longest matching pathPrefix row", () => {
  const jf = jellyfinPathForNasFile(
    "/media/syno1/Movies/Inception (2010)/Inception.mkv",
    SYNC_MAPS
  );
  assert.equal(jf, "/media/syno1/Movies/Inception (2010)/Inception.mkv");
});

test("jellyfinPathForNasFile returns null when no map row matches", () => {
  const jf = jellyfinPathForNasFile("/mnt/other/Movies/x.mkv", SYNC_MAPS);
  assert.equal(jf, null);
});

test("jellyfinPathForNasFile prefers the longer/more specific localPath row", () => {
  const maps = [
    { localPath: "/media/syno1", pathPrefix: "/nas/generic" },
    { localPath: "/media/syno1/Movies", pathPrefix: "/nas/movies" },
  ];
  const jf = jellyfinPathForNasFile("/media/syno1/Movies/Foo.mkv", maps);
  assert.equal(jf, "/nas/movies/Foo.mkv");
});

test("catalogRelFromJellyfinPath resolves a Jellyfin Item.Path back to (root, rel)", () => {
  const hit = catalogRelFromJellyfinPath(
    "/media/syno1/TV/Kevin/Season 01/S01E02.mkv",
    ROOTS,
    SYNC_MAPS
  );
  assert.deepEqual(hit, { rootId: 1, rel: "Kevin/Season 01/S01E02.mkv" });
});

test("catalogRelFromJellyfinPath returns null when the path is outside all sync map rows", () => {
  const hit = catalogRelFromJellyfinPath("/unmapped/x.mkv", ROOTS, SYNC_MAPS);
  assert.equal(hit, null);
});

test("jellyfinPathAncestorSearchTerms skips season folders and silo labels", () => {
  assert.deepEqual(
    jellyfinPathAncestorSearchTerms(
      "/media/showtime2/TV Shows/Star Trek The Next Generation/Season 2/S02E04.mkv"
    ),
    ["Star Trek The Next Generation", "showtime2"]
  );
  assert.equal(isJellyfinSeasonFolderName("Season 2"), true);
  assert.equal(isJellyfinSeasonFolderName("Star Trek"), false);
});

test("jellyfinProgressPushConfigured is false without env; JELLYFIN_SYNC_PROGRESS=0 opts out even when configured", () => {
  const prevUrl = process.env.JELLYFIN_SERVER_URL;
  const prevKey = process.env.JELLYFIN_API_KEY;
  const prevUser = process.env.JELLYFIN_USER_ID;
  const prevSync = process.env.JELLYFIN_SYNC_PROGRESS;
  try {
    delete process.env.JELLYFIN_SERVER_URL;
    delete process.env.JELLYFIN_API_KEY;
    delete process.env.JELLYFIN_USER_ID;
    delete process.env.JELLYFIN_SYNC_PROGRESS;
    assert.equal(jellyfinProgressPushConfigured(), false);

    process.env.JELLYFIN_SERVER_URL = "http://nas.example:8096/jellyfin";
    process.env.JELLYFIN_API_KEY = "test-key";
    process.env.JELLYFIN_USER_ID = "test-user";
    assert.equal(jellyfinProgressPushConfigured(), true);

    process.env.JELLYFIN_SYNC_PROGRESS = "0";
    assert.equal(jellyfinProgressPushConfigured(), false);
  } finally {
    if (prevUrl !== undefined) process.env.JELLYFIN_SERVER_URL = prevUrl;
    else delete process.env.JELLYFIN_SERVER_URL;
    if (prevKey !== undefined) process.env.JELLYFIN_API_KEY = prevKey;
    else delete process.env.JELLYFIN_API_KEY;
    if (prevUser !== undefined) process.env.JELLYFIN_USER_ID = prevUser;
    else delete process.env.JELLYFIN_USER_ID;
    if (prevSync !== undefined) process.env.JELLYFIN_SYNC_PROGRESS = prevSync;
    else delete process.env.JELLYFIN_SYNC_PROGRESS;
  }
});
