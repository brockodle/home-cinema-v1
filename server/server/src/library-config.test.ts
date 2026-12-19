/**
 * Run: `npm run test:library-roots -w server`
 */
import assert from "node:assert/strict";
import { test } from "node:test";

test("MEDIA_PATH_MAP_JSON includes all distinct localPath rows", async () => {
  try {
    delete process.env.LIBRARY_ROOTS;
    delete process.env.SMB_LIBRARY_ROOTS;
    delete process.env.LIBRARY_URL;
    const { loadLibraryRoots } = await import("./library-config.js");
    const maps = [
      {
        localPath: "/mnt/nas/TVShowsA",
        libraryCategory: "tv" as const,
        libraryLabel: "Main TV",
      },
      {
        localPath: "/mnt/nas/TVShowsB",
        libraryCategory: "tv" as const,
        libraryLabel: "Archive TV",
      },
    ];
    const roots = loadLibraryRoots(maps);
    assert.equal(roots.length, 2);
    const paths = new Set(roots.map((r) => r.remoteBasePath ?? r.localBasePath));
    assert.ok(paths.has("/mnt/nas/TVShowsA"), "first TV root");
    assert.ok(paths.has("/mnt/nas/TVShowsB"), "second TV root");
    const a = roots.find((r) => (r.remoteBasePath ?? r.localBasePath)?.endsWith("TVShowsA"));
    assert.equal(a?.libraryCategory, "tv");
  } finally {
    delete process.env.LIBRARY_ROOTS;
    delete process.env.SMB_LIBRARY_ROOTS;
  }
});

test("MEDIA_PATH_MAP_JSON only: duplicate localPath merges hints", async () => {
  const prevRoots = process.env.LIBRARY_ROOTS;
  try {
    delete process.env.LIBRARY_ROOTS;
    delete process.env.LIBRARY_URL;
    const { loadLibraryRoots } = await import("./library-config.js");
    const maps = [
      { localPath: "/mnt/nas/Video" },
      {
        localPath: "/mnt/nas/Video",
        libraryCategory: "tv" as const,
        libraryLabel: "TV",
      },
    ];
    const roots = loadLibraryRoots(maps);
    assert.equal(roots.length, 1);
    assert.equal(roots[0]!.libraryCategory, "tv");
  } finally {
    if (prevRoots !== undefined) process.env.LIBRARY_ROOTS = prevRoots;
    else delete process.env.LIBRARY_ROOTS;
  }
});

test("legacy smb:// map rows are ignored", async () => {
  const prevRoots = process.env.SMB_LIBRARY_ROOTS;
  try {
    delete process.env.SMB_LIBRARY_ROOTS;
    delete process.env.SMB_LIBRARY_URL;
    const { loadLibraryRoots } = await import("./library-config.js");
    const roots = loadLibraryRoots([
      { smb: "smb://nas.example/Share/TVShowsA" },
      {
        localPath: "/mnt/nas/Movies",
        libraryCategory: "movie" as const,
      },
    ]);
    assert.equal(roots.length, 1);
    assert.equal(roots[0]!.libraryCategory, "movie");
  } finally {
    if (prevRoots !== undefined) process.env.SMB_LIBRARY_ROOTS = prevRoots;
    else delete process.env.SMB_LIBRARY_ROOTS;
  }
});
