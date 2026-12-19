import { mkdtemp, rm, writeFile } from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import { afterEach, describe, it, mock } from "node:test";
import assert from "node:assert/strict";
import { deleteLibraryMediaFile } from "./library-delete-file.js";
import { emptyCatalogPayload } from "./library-catalog.js";
import type { LibraryStoragePool } from "./library-storage-pool.js";
import type { LibraryRootEntry } from "./library-config.js";

describe("deleteLibraryMediaFile", () => {
  let tmpDir: string;
  const prevCatalogFile = process.env.SMB_CATALOG_FILE;

  afterEach(async () => {
    mock.restoreAll();
    if (prevCatalogFile === undefined) delete process.env.SMB_CATALOG_FILE;
    else process.env.SMB_CATALOG_FILE = prevCatalogFile;
    if (tmpDir) await rm(tmpDir, { recursive: true, force: true });
  });

  it("removes catalog row when file is missing on storage", async () => {
    tmpDir = await mkdtemp(path.join(os.tmpdir(), "hc-del-"));
    process.env.SMB_CATALOG_FILE = path.join(tmpDir, "library-catalog.json");
    const payload = {
      ...emptyCatalogPayload(),
      items: [
        {
          root: 1,
          path: "Star Trek (2009).mkv",
          fileName: "Star Trek (2009).mkv",
          category: "movie" as const,
          title: "Star Trek",
          posterUrl: null,
          overview: null,
          kind: "movie",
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
      label: "Movies",
      url: "ssh://nas/Movies",
      backend: "ssh",
      remoteBasePath: "/mnt/media/movies/vol1/Movies",
    };
    const removeFile = mock.fn(async () => {
      throw new Error("No such file");
    });
    const stat = mock.fn(async () => {
      throw new Error("No such file");
    });
    const storage = {
      listDirectory: mock.fn(async () => []),
      stat,
      getReadStream: mock.fn(),
      mkdirDirectory: mock.fn(),
      renameEntry: mock.fn(),
      removeFile,
    } satisfies LibraryStoragePool;

    const out = await deleteLibraryMediaFile(
      storage,
      entry,
      "Star Trek (2009).mkv"
    );
    assert.deepEqual(out?.items, []);
    assert.equal(removeFile.mock.callCount(), 0);
  });
});
