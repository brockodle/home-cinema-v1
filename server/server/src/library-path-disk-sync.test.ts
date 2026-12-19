import { mkdtemp, rm, writeFile } from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import { afterEach, describe, it, mock } from "node:test";
import assert from "node:assert/strict";
import { syncCatalogPathsFromDisk, findParentFolderRenameCandidates, expandSyncPathsToParentFolderScope, expandSyncPathScope } from "./library-path-disk-sync.js";
import { emptyCatalogPayload } from "./library-catalog.js";
import type { LibraryStoragePool } from "./library-storage-pool.js";
import type { LibraryRootEntry } from "./library-config.js";

describe("syncCatalogPathsFromDisk", () => {
  let tmpDir: string;
  const prevCatalogFile = process.env.SMB_CATALOG_FILE;

  afterEach(async () => {
    mock.restoreAll();
    if (prevCatalogFile === undefined) delete process.env.SMB_CATALOG_FILE;
    else process.env.SMB_CATALOG_FILE = prevCatalogFile;
    if (tmpDir) await rm(tmpDir, { recursive: true, force: true });
  });

  it("returns not_on_disk when parent folder is missing (no HTTP 400)", async () => {
    tmpDir = await mkdtemp(path.join(os.tmpdir(), "hc-sync-"));
    process.env.SMB_CATALOG_FILE = path.join(tmpDir, "library-catalog.json");
    const rel =
      "TV Shows/Doctor Who (2023)/Season 1/Doctor Who - Season 1 - Disc 5_t01.mkv";
    const payload = {
      ...emptyCatalogPayload(),
      items: [
        {
          root: 1,
          path: rel,
          fileName: "Doctor Who - Season 1 - Disc 5_t01.mkv",
          category: "tv" as const,
          title: "Doctor Who",
          posterUrl: null,
          overview: null,
          kind: "tv",
          contentStamp: "s12345",
        },
      ],
      itemCount: 1,
    };
    await writeFile(
      process.env.SMB_CATALOG_FILE,
      JSON.stringify(payload),
      "utf8"
    );

    const entry: LibraryRootEntry = {
      id: 1,
      label: "TV",
      url: "ssh://nas/TV",
      backend: "ssh",
      remoteBasePath: "/mnt/media/movies-extra/TV Shows",
    };
    const storage = {
      listDirectory: mock.fn(async () => {
        throw new Error("No such file");
      }),
      stat: mock.fn(async () => {
        throw new Error("No such file");
      }),
      getReadStream: mock.fn(),
      mkdirDirectory: mock.fn(),
      renameEntry: mock.fn(),
      removeFile: mock.fn(),
    } satisfies LibraryStoragePool;

    const { results } = await syncCatalogPathsFromDisk(storage, entry, [rel]);
    assert.equal(results.length, 1);
    assert.equal(results[0]?.action, "not_on_disk");
    assert.equal(results[0]?.path, rel);
  });

  it("finds SxxExx filename upgrade when size stamp is unknown", async () => {
    const oldRel =
      "TV Shows/Show (2023)/Season 1/Show - Season 1 - Disc 5_t01.mkv";
    const newRel = "TV Shows/Show (2023)/Season 1/S01E05.mkv";
    const entry: LibraryRootEntry = {
      id: 1,
      label: "TV",
      url: "ssh://nas/TV",
      backend: "ssh",
      remoteBasePath: "/mnt/media/movies-extra/TV Shows",
    };
    const storage = {
      listDirectory: mock.fn(async () => [
        { name: "S01E05.mkv", isDirectory: false, size: 999 },
      ]),
      stat: mock.fn(async (target: { relPath: string }) => {
        if (target.relPath.endsWith("S01E05.mkv")) {
          return { size: 999 };
        }
        throw new Error("No such file");
      }),
      getReadStream: mock.fn(),
      mkdirDirectory: mock.fn(),
      renameEntry: mock.fn(),
      removeFile: mock.fn(),
    } satisfies LibraryStoragePool;

    const oldItem = {
      root: 1,
      path: oldRel,
      fileName: "Show - Season 1 - Disc 5_t01.mkv",
      category: "tv" as const,
      title: "Show",
      posterUrl: null,
      overview: null,
      kind: "tv",
      contentStamp: "na",
    };
    const candidates = await findParentFolderRenameCandidates(
      storage,
      entry,
      oldRel,
      oldItem
    );
    assert.equal(candidates.length, 1);
    assert.equal(candidates[0]?.rel, newRel);
  });

  it("expandSyncPathsToParentFolderScope includes all catalog rows in the season folder", () => {
    const payload = {
      ...emptyCatalogPayload(),
      items: [
        {
          root: 1,
          path: "Show (2023)/Season 1/S01E01.mkv",
          fileName: "S01E01.mkv",
          category: "tv" as const,
          title: "S01E01",
          posterUrl: null,
          overview: null,
          kind: "tv",
          contentStamp: "s1",
        },
        {
          root: 1,
          path: "Show (2023)/Season 1/S01E02.mkv",
          fileName: "S01E02.mkv",
          category: "tv" as const,
          title: "S01E02",
          posterUrl: null,
          overview: null,
          kind: "tv",
          contentStamp: "s2",
        },
        {
          root: 1,
          path: "Show (2023)/Specials/S00E01.mkv",
          fileName: "S00E01.mkv",
          category: "tv" as const,
          title: "S00E01",
          posterUrl: null,
          overview: null,
          kind: "tv",
          contentStamp: "s3",
        },
      ],
      itemCount: 3,
    };
    const expanded = expandSyncPathsToParentFolderScope(1, payload, [
      "Show (2023)/Season 1/S01E01.mkv",
    ]);
    assert.deepEqual(expanded, [
      "Show (2023)/Season 1/S01E01.mkv",
      "Show (2023)/Season 1/S01E02.mkv",
    ]);
  });

  it("discovers new on-disk files in the parent folder", async () => {
    tmpDir = await mkdtemp(path.join(os.tmpdir(), "hc-sync-add-"));
    process.env.SMB_CATALOG_FILE = path.join(tmpDir, "library-catalog.json");
    const seasonDir = "Show (2023)/Season 1";
    const existingRel = `${seasonDir}/S01E01.mkv`;
    const newRel = `${seasonDir}/S01E09.mkv`;
    const payload = {
      ...emptyCatalogPayload(),
      items: [
        {
          root: 1,
          path: existingRel,
          fileName: "S01E01.mkv",
          category: "tv" as const,
          title: "S01E01",
          posterUrl: null,
          overview: null,
          kind: "tv",
          contentStamp: "s100",
        },
      ],
      itemCount: 1,
    };
    await writeFile(
      process.env.SMB_CATALOG_FILE,
      JSON.stringify(payload),
      "utf8"
    );

    const entry: LibraryRootEntry = {
      id: 1,
      label: "TV",
      url: "ssh://nas/TV",
      backend: "ssh",
      remoteBasePath: "/mnt/tv",
    };

    const diskFiles = new Set([existingRel, newRel]);
    const storage = {
      listDirectory: mock.fn(async (target: { remotePath?: string }) => {
        const rel = (target.remotePath ?? "")
          .replace(entry.remoteBasePath, "")
          .replace(/^\/+/, "");
        if (rel === "Show (2023)") {
          return [{ name: "Season 1", isDirectory: true, size: 0 }];
        }
        return [
          { name: "S01E01.mkv", isDirectory: false, size: 100 },
          { name: "S01E09.mkv", isDirectory: false, size: 200 },
        ];
      }),
      stat: mock.fn(async (target: { remotePath?: string }) => {
        const rel = (target.remotePath ?? "")
          .replace(entry.remoteBasePath, "")
          .replace(/^\/+/, "");
        if (diskFiles.has(rel)) {
          return { size: rel.endsWith("S01E09.mkv") ? 200 : 100 };
        }
        throw new Error("No such file");
      }),
      getReadStream: mock.fn(),
      mkdirDirectory: mock.fn(),
      renameEntry: mock.fn(),
      removeFile: mock.fn(),
    } satisfies LibraryStoragePool;

    const { results } = await syncCatalogPathsFromDisk(
      storage,
      entry,
      [existingRel],
      { refreshMetadata: false }
    );
    const added = results.filter((r) => r.action === "added");
    assert.equal(added.length, 1);
    assert.equal(added[0]?.path, newRel);
  });

  it("expandSyncPathScope includes all season/specials folders under the TV show", () => {
    const payload = {
      ...emptyCatalogPayload(),
      items: [
        {
          root: 9,
          path: "Harmonquest/Season 1/S01E01.mp4",
          fileName: "S01E01.mp4",
          category: "tv" as const,
          title: "Harmonquest",
          posterUrl: null,
          overview: null,
          kind: "tv",
          contentStamp: "s1",
        },
      ],
      itemCount: 1,
    };
    const scope = expandSyncPathScope(9, payload, [
      "Harmonquest/Season 1/S01E01.mp4",
    ]);
    assert.ok(scope.showFolders.includes("Harmonquest"));
  });

  it("discovers Harmonquest Specials when syncing from a season-one path", async () => {
    tmpDir = await mkdtemp(path.join(os.tmpdir(), "hc-sync-hq-"));
    process.env.SMB_CATALOG_FILE = path.join(tmpDir, "library-catalog.json");
    const seasonOne = "Harmonquest/Season 1/S01E01.mp4";
    const special =
      "Harmonquest/Specials/HarmonQuest Expanded Universe (2016) - S00E47 - Rory's Pathfinder Crash Course.mkv";
    const payload = {
      ...emptyCatalogPayload(),
      items: [
        {
          root: 9,
          path: seasonOne,
          fileName: "S01E01.mp4",
          category: "tv" as const,
          title: "Harmonquest",
          tvShowTitle: "Harmonquest",
          seasonNumber: 1,
          episodeNumber: 1,
          posterUrl: null,
          overview: null,
          kind: "tv",
          contentStamp: "s100",
          unmatched: false,
        },
      ],
      itemCount: 1,
    };
    await writeFile(
      process.env.SMB_CATALOG_FILE,
      JSON.stringify(payload),
      "utf8"
    );

    const entry: LibraryRootEntry = {
      id: 9,
      label: "TV",
      url: "ssh://nas/TV",
      backend: "ssh",
      remoteBasePath: "/mnt/media/music-videos/TV Shows",
    };

    const diskFiles = new Map<string, number>([
      [seasonOne, 100],
      [special, 200],
    ]);

    const storage = {
      listDirectory: mock.fn(async (target: { remotePath?: string }) => {
        const rel = (target.remotePath ?? "")
          .replace(entry.remoteBasePath, "")
          .replace(/^\/+/, "");
        if (rel === "Harmonquest") {
          return [
            { name: "Season 1", isDirectory: true, size: 0 },
            { name: "Specials", isDirectory: true, size: 0 },
          ];
        }
        if (rel === "Harmonquest/Season 1") {
          return [{ name: "S01E01.mp4", isDirectory: false, size: 100 }];
        }
        if (rel === "Harmonquest/Specials") {
          return [
            {
              name: "HarmonQuest Expanded Universe (2016) - S00E47 - Rory's Pathfinder Crash Course.mkv",
              isDirectory: false,
              size: 200,
            },
          ];
        }
        return [];
      }),
      stat: mock.fn(async (target: { remotePath?: string }) => {
        const rel = (target.remotePath ?? "")
          .replace(entry.remoteBasePath, "")
          .replace(/^\/+/, "");
        const size = diskFiles.get(rel);
        if (size != null) return { size };
        throw new Error("No such file");
      }),
      getReadStream: mock.fn(),
      mkdirDirectory: mock.fn(),
      renameEntry: mock.fn(),
      removeFile: mock.fn(),
    } satisfies LibraryStoragePool;

    const { results, payload: out } = await syncCatalogPathsFromDisk(
      storage,
      entry,
      [seasonOne],
      { refreshMetadata: false }
    );
    const added = results.filter((r) => r.action === "added");
    assert.equal(added.length, 1);
    assert.equal(added[0]?.path, special);
    const row = out?.items.find((it) => it.path === special);
    assert.ok(row);
    assert.equal(row?.category, "tv");
    assert.equal(row?.seasonNumber, 0);
    assert.equal(row?.episodeNumber, 47);
    assert.equal(row?.tvShowTitle, "Harmonquest");
    assert.equal(row?.unmatched, true);
  });
});
