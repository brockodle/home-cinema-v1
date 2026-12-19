import { describe, it, beforeEach, afterEach } from "node:test";
import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import path from "node:path";
import {
  syncInstalledGames,
  recordGameLaunch,
  setGameFavorite,
  listGameLibraryEntries,
} from "./games-library-store.js";

describe("games-library-store", () => {
  let dir = "";

  beforeEach(async () => {
    dir = await mkdtemp(path.join(tmpdir(), "hc-games-"));
    process.env.GAMES_LIBRARY_FILE = path.join(dir, "games-library.json");
  });

  afterEach(async () => {
    delete process.env.GAMES_LIBRARY_FILE;
    await rm(dir, { recursive: true, force: true });
  });

  it("sync upserts and marks removed as uninstalled", async () => {
    const r1 = await syncInstalledGames([
      {
        steamAppId: "730",
        name: "CS2",
        installDir: "csgo",
        installPath: "/x/common/csgo",
        libraryFolder: "/x",
      },
    ]);
    assert.equal(r1.upserted, 1);
    assert.equal(r1.removed, 0);

    const r2 = await syncInstalledGames([]);
    assert.equal(r2.removed, 1);
    const entries = await listGameLibraryEntries();
    assert.equal(entries.length, 0);
  });

  it("recordGameLaunch increments play count", async () => {
    await syncInstalledGames([
      {
        steamAppId: "440",
        name: "TF2",
        installDir: "tf2",
        installPath: "/x/common/tf2",
        libraryFolder: "/x",
      },
    ]);
    await recordGameLaunch("440");
    await recordGameLaunch("440");
    const fav = await setGameFavorite("440", true);
    assert.equal(fav?.playCount, 2);
    assert.equal(fav?.favorite, true);
  });
});
