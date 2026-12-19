#!/usr/bin/env tsx
/** One-off: discover Doctor Who (2023) on movietime TV root. */
import "../src/env-bootstrap.js";
import { loadLibraryRoots } from "../src/library-config.js";
import { loadMediaPathMapsFromEnv } from "../src/media-paths.js";
import { createLibraryStoragePool } from "../src/library-storage-pool.js";
import {
  libraryDiscoveryPreview,
  reconcileLibraryCatalog,
  readCatalogPayloadFromDisk,
} from "../src/library-catalog.js";
import { catalogTvShowGroupingKey } from "../src/library-path-hints.js";
import { buildLibraryBrowsePage } from "../src/library-browse.js";

const maps = loadMediaPathMapsFromEnv();
const roots = loadLibraryRoots(maps);
const storage = createLibraryStoragePool(roots);
const tvRoots = roots.filter((r) => r.id === 7);
if (tvRoots.length === 0) {
  console.error("root 7 not found");
  process.exit(1);
}

console.log("=== discover preview root 7 ===");
const preview = await libraryDiscoveryPreview(storage, tvRoots, {
  maxDepth: 12,
  maxFiles: 5000,
  clearPathCache: true,
});
const dw = preview.discovered.filter((d) =>
  d.path.includes("Doctor Who (2023)")
);
console.log("discovered:", dw.length);
for (const d of dw.sort((a, b) => a.path.localeCompare(b.path))) {
  console.log(" ", d.path);
}

console.log("\n=== catalog before reconcile ===");
const before = await readCatalogPayloadFromDisk();
const beforeDw =
  before?.items.filter(
    (it) =>
      it.category === "tv" && it.path.includes("Doctor Who (2023)")
  ) ?? [];
console.log("catalog rows:", beforeDw.length);
for (const it of beforeDw.sort((a, b) => a.path.localeCompare(b.path))) {
  console.log(
    " ",
    it.path,
    "S",
    it.seasonNumber,
    "E",
    it.episodeNumber,
    "show=",
    it.tvShowTitle
  );
}

console.log("\n=== TV reconcile (libraryCategory=tv) ===");
let result;
try {
  result = await reconcileLibraryCatalog(storage, roots, {
    libraryCategory: "tv",
    refreshMetadata: false,
    mutationPriority: "interactive",
  });
} catch (e) {
  console.error("reconcile failed:", e);
  process.exit(1);
}
console.log("noop:", result.noop, "stats:", result.stats);

const afterDw =
  result.payload.items.filter(
    (it) =>
      it.category === "tv" && it.path.includes("Doctor Who (2023)")
  ) ?? [];
console.log("\n=== catalog after reconcile ===");
console.log("catalog rows:", afterDw.length);
for (const it of afterDw.sort((a, b) => a.path.localeCompare(b.path))) {
  console.log(
    " ",
    it.path,
    "S",
    it.seasonNumber,
    "E",
    it.episodeNumber,
    "show=",
    it.tvShowTitle,
    catalogTvShowGroupingKey(it)
  );
}

const browse = buildLibraryBrowsePage({
  items: result.payload.items,
  category: "tv",
  offset: 0,
  limit: 200,
});
const hub = browse.rows.find((r) =>
  `${r.title}`.includes("Doctor Who (2023)")
);
if (hub) {
  const eps = hub._tvHubEpisodes as typeof afterDw;
  console.log("\n=== browse hub ===");
  console.log(hub.title, hub.gridSubtitle);
  console.log("episodes:", eps?.length ?? 0);
  for (const e of eps ?? []) console.log(" ", e.path);
}
