#!/usr/bin/env tsx
/**
 * Compare top-level TV show folders on disk vs catalog vs browse hubs per TV root.
 * Exit 0 when all match; exit 1 when any folder is missing from catalog or browse.
 */
import "../src/env-bootstrap.js";
import { buildLibraryBrowsePage } from "../src/library-browse.js";
import { readCatalogPayloadFromDisk } from "../src/library-catalog.js";
import { loadLibraryRoots } from "../src/library-config.js";
import { libraryPathToListRef } from "../src/library-file-ref.js";
import { effectiveLibraryCategory } from "../src/library-root-category.js";
import { createLibraryStoragePool } from "../src/library-storage-pool.js";
import { loadMediaPathMapsFromEnv } from "../src/media-paths.js";
import { catalogTvShowGroupingKey } from "../src/library-path-hints.js";
import { normalizeLibraryEntryDisplayName } from "../src/library-storage-types.js";
import type { LibraryRootEntry } from "../src/library-root.js";
import { isVideoFile } from "../src/parse-media-name.js";

import type { CatalogItem } from "../src/library-catalog.js";

const maps = loadMediaPathMapsFromEnv();
const roots = loadLibraryRoots(maps);
const storage = createLibraryStoragePool();
const tvRoots = roots.filter((r) => effectiveLibraryCategory(r) === "tv");

async function showFolderHasCatalogMedia(
  entry: LibraryRootEntry,
  showFolder: string
): Promise<boolean> {
  async function walk(rel: string, depth: number): Promise<boolean> {
    if (depth > 12) return false;
    const listRef = libraryPathToListRef(entry, rel);
    const entries = await storage.listDirectory(listRef);
    for (const e of entries) {
      const name = normalizeLibraryEntryDisplayName(e.name);
      if (!name || name.startsWith(".")) continue;
      if (e.isDirectory) {
        const childRel = rel ? `${rel}/${name}` : name;
        if (await walk(childRel, depth + 1)) return true;
      } else if (isVideoFile(name)) {
        return true;
      }
    }
    return false;
  }
  return walk(showFolder, 0);
}

async function diskShowFoldersWithMedia(rootId: number): Promise<{
  withMedia: Set<string>;
  metadataOnly: string[];
}> {
  const entry = tvRoots.find((r) => r.id === rootId);
  if (!entry) return { withMedia: new Set(), metadataOnly: [] };
  const listRef = libraryPathToListRef(entry, "");
  const entries = await storage.listDirectory(listRef);
  const withMedia = new Set<string>();
  const metadataOnly: string[] = [];
  for (const e of entries) {
    if (!e.isDirectory) continue;
    const name = normalizeLibraryEntryDisplayName(e.name);
    if (!name || name.startsWith(".")) continue;
    if (await showFolderHasCatalogMedia(entry, name)) {
      withMedia.add(name);
    } else {
      metadataOnly.push(name);
    }
  }
  return { withMedia, metadataOnly };
}

function catalogShowFolders(items: CatalogItem[], rootId: number): Set<string> {
  const out = new Set<string>();
  for (const it of items) {
    if (it.category !== "tv" || it.root !== rootId) continue;
    const show = it.path.split("/")[0]?.trim();
    if (show) out.add(show);
  }
  return out;
}

function browseHubTitles(items: CatalogItem[]): Set<string> {
  const page = buildLibraryBrowsePage({
    items,
    category: "tv",
    offset: 0,
    limit: 100_000,
  });
  return new Set(
    page.rows
      .map((r) => (typeof r.title === "string" ? r.title.trim() : ""))
      .filter(Boolean)
  );
}

/** Map catalog folder name → browse hub title (grouping key). */
function catalogFolderToBrowseTitle(
  items: CatalogItem[],
  rootId: number,
  folder: string
): string | null {
  const row = items.find(
    (it) =>
      it.category === "tv" &&
      it.root === rootId &&
      it.path.split("/")[0]?.trim() === folder
  );
  if (!row) return null;
  return catalogTvShowGroupingKey(row);
}

async function loadCatalogItems(): Promise<CatalogItem[]> {
  const base = process.env.TV_AUDIT_SERVER_URL?.trim();
  if (base) {
    const url = `${base.replace(/\/+$/, "")}/api/library/catalog?diskOnly=1`;
    const res = await fetch(url);
    if (!res.ok) {
      throw new Error(`catalog fetch failed: ${res.status} ${url}`);
    }
    const body = (await res.json()) as { items?: CatalogItem[] };
    return body.items ?? [];
  }
  const payload = await readCatalogPayloadFromDisk();
  return payload?.items ?? [];
}

let failed = false;

const items = await loadCatalogItems();
console.log(`Loaded ${items.length} catalog item(s) for audit.\n`);
const browseTitles = browseHubTitles(items);

console.log("=== TV collection 1:1 audit ===\n");

for (const root of tvRoots) {
  const { withMedia: disk, metadataOnly } = await diskShowFoldersWithMedia(root.id);
  const catalog = catalogShowFolders(items, root.id);
  const missingFromCatalog = [...disk].filter((f) => !catalog.has(f)).sort();
  const extraInCatalog = [...catalog].filter((f) => !disk.has(f)).sort();
  const missingFromBrowse = [...catalog]
    .filter((f) => {
      const hub = catalogFolderToBrowseTitle(items, root.id, f);
      return hub != null && !browseTitles.has(hub);
    })
    .sort();

  console.log(`--- root ${root.id}: ${root.label} ---`);
  console.log(`  disk (with media): ${disk.size}  catalog: ${catalog.size}  browse hubs (global): ${browseTitles.size}`);
  if (metadataOnly.length > 0) {
    console.log(`  metadata-only / empty folders (skipped): ${metadataOnly.join(", ")}`);
  }
  if (missingFromCatalog.length === 0 && extraInCatalog.length === 0 && missingFromBrowse.length === 0) {
    console.log("  OK\n");
    continue;
  }
  failed = true;
  if (missingFromCatalog.length > 0) {
    console.log(`  MISSING from catalog (${missingFromCatalog.length}):`);
    for (const f of missingFromCatalog) console.log(`    - ${f}`);
  }
  if (extraInCatalog.length > 0) {
    console.log(`  EXTRA in catalog not on disk (${extraInCatalog.length}):`);
    for (const f of extraInCatalog) console.log(`    - ${f}`);
  }
  if (missingFromBrowse.length > 0) {
    console.log(`  IN catalog but MISSING browse hub (${missingFromBrowse.length}):`);
    for (const f of missingFromBrowse) console.log(`    - ${f}`);
  }
  console.log();
}

if (failed) {
  console.error("TV collection 1:1 audit FAILED.");
  process.exit(1);
}
console.log("TV collection 1:1 audit passed.");
process.exit(0);
