import { readFileSync } from "node:fs";
import { mkdir, readFile, stat } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";
import type Database from "better-sqlite3";
import type { CatalogItem, CatalogPayload } from "../library-catalog.js";
import { catalogItemKey } from "../library-catalog.js";
import { normalizeLibraryCatalogRelPath } from "../library-catalog-path.js";
import {
  libraryAlphabetBucket,
  librarySortTitleKeyForItem,
} from "../library-browse.js";
import { rebuildAllBrowseHubs } from "./browse-hubs.js";
import { recordSqlChangelog } from "./changelog-store.js";
import { catalogDbFilePath } from "./catalog-store-env.js";

const __dirname = path.dirname(fileURLToPath(import.meta.url));

function defaultCatalogJsonPath(): string {
  return path.join(__dirname, "..", "..", "data", "library-catalog.json");
}

function defaultCatalogMetaPath(): string {
  return path.join(__dirname, "..", "..", "data", "library-catalog-meta.json");
}

export async function importJsonCatalogIfNeeded(
  db: Database.Database,
  jsonPath = defaultCatalogJsonPath()
): Promise<boolean> {
  const count = (
    db.prepare(`SELECT COUNT(*) AS n FROM catalog_items`).get() as { n: number }
  ).n;
  if (count > 0) return false;

  let raw: string;
  try {
    raw = await readFile(jsonPath, "utf8");
  } catch {
    return false;
  }
  let payload: CatalogPayload;
  try {
    payload = JSON.parse(raw) as CatalogPayload;
  } catch {
    return false;
  }
  if (!Array.isArray(payload.items)) return false;

  let metaMusicLocal: boolean | undefined;
  let metaMusicScanVer: number | undefined;
  try {
    const metaRaw = await readFile(defaultCatalogMetaPath(), "utf8");
    const meta = JSON.parse(metaRaw) as {
      musicLocalPassComplete?: boolean;
      musicLibraryScanVersion?: number;
    };
    metaMusicLocal = meta.musicLocalPassComplete;
    metaMusicScanVer = meta.musicLibraryScanVersion;
  } catch {
    /* optional */
  }

  importPayloadIntoDb(db, payload, {
    musicLocalPassComplete: metaMusicLocal,
    musicLibraryScanVersion: metaMusicScanVer,
  });
  console.log(
    `[Home Cinema] Imported ${payload.items.length} catalog item(s) from JSON into SQLite.`
  );
  return true;
}

export function importPayloadIntoDb(
  db: Database.Database,
  payload: CatalogPayload,
  metaExtras?: {
    musicLocalPassComplete?: boolean;
    musicLibraryScanVersion?: number;
  }
): void {
  const rev =
    typeof payload.catalogRevision === "number"
      ? Math.max(0, Math.floor(payload.catalogRevision))
      : 0;
  const run = db.transaction(() => {
    db.exec(`DELETE FROM catalog_items`);
    db.exec(`DELETE FROM browse_hubs`);
    db.exec(`DELETE FROM catalog_changelog`);
    const insertItem = db.prepare(`
      INSERT INTO catalog_items
        (root, norm_path, category, sort_title, letter, year, content_stamp, item_json)
      VALUES
        (@root, @norm_path, @category, @sort_title, @letter, @year, @content_stamp, @item_json)
    `);
    for (const it of payload.items) {
      insertItem.run(itemRowParams(it));
    }
    upsertMeta(db, {
      catalogRevision: rev,
      generatedAt: payload.generatedAt,
      scanWarnings: payload.scanWarnings,
      ...metaExtras,
    });
    rebuildAllBrowseHubs(db, payload.items);
    if (payload.items.length > 0) {
      recordSqlChangelog(db, [], payload.items, rev);
    }
  });
  run();
}

export function itemRowParams(it: CatalogItem) {
  const title =
    it.title?.trim() ||
    it.episodeTitle?.trim() ||
    it.fileName?.trim() ||
    "";
  return {
    root: it.root,
    norm_path: normalizeLibraryCatalogRelPath(it.path),
    category: (it.category ?? "movie").toLowerCase(),
    sort_title: librarySortTitleKeyForItem(it),
    letter: libraryAlphabetBucket(title),
    year:
      typeof it.year === "number" && Number.isFinite(it.year)
        ? Math.floor(it.year)
        : null,
    content_stamp: it.contentStamp ?? null,
    item_json: JSON.stringify(it),
  };
}

export function upsertMeta(
  db: Database.Database,
  meta: {
    catalogRevision: number;
    generatedAt: string;
    scanWarnings?: string[];
    musicLocalPassComplete?: boolean;
    musicLibraryScanVersion?: number;
  }
): void {
  db.prepare(
    `INSERT INTO catalog_meta (
      id, catalog_revision, generated_at, scan_warnings_json, schema_version,
      music_local_pass_complete, music_library_scan_version
    ) VALUES (
      1, @catalog_revision, @generated_at, @scan_warnings_json, 1,
      @music_local_pass_complete, @music_library_scan_version
    )
    ON CONFLICT(id) DO UPDATE SET
      catalog_revision = excluded.catalog_revision,
      generated_at = excluded.generated_at,
      scan_warnings_json = excluded.scan_warnings_json,
      music_local_pass_complete = excluded.music_local_pass_complete,
      music_library_scan_version = excluded.music_library_scan_version`
  ).run({
    catalog_revision: meta.catalogRevision,
    generated_at: meta.generatedAt,
    scan_warnings_json: meta.scanWarnings?.length
      ? JSON.stringify(meta.scanWarnings)
      : null,
    music_local_pass_complete:
      meta.musicLocalPassComplete === true ? 1 : meta.musicLocalPassComplete === false ? 0 : null,
    music_library_scan_version:
      meta.musicLibraryScanVersion ?? null,
  });
}

export async function catalogDbExists(): Promise<boolean> {
  try {
    await stat(catalogDbFilePath());
    return true;
  } catch {
    return false;
  }
}

export async function ensureCatalogDbDirectory(): Promise<void> {
  await mkdir(path.dirname(catalogDbFilePath()), { recursive: true });
}

export function readAllItemsFromDb(db: Database.Database): CatalogItem[] {
  const rows = db
    .prepare(`SELECT item_json FROM catalog_items`)
    .all() as { item_json: string }[];
  return rows.map((r) => JSON.parse(r.item_json) as CatalogItem);
}

export function itemKey(root: number, path: string): string {
  return catalogItemKey(root, path);
}
