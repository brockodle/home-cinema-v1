import { mkdir } from "node:fs/promises";
import { readFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import Database from "better-sqlite3";
import type { CatalogItem, CatalogMeta, CatalogPayload } from "../library-catalog.js";
import { catalogItemKey } from "../library-catalog.js";
import { normalizeLibraryCatalogRelPath } from "../library-catalog-path.js";
import {
  buildLibraryBrowsePage,
  catalogBrowsePageSize,
  resolveCatalogBrowseLimit,
  type LibraryBrowseCategory,
} from "../library-browse.js";
import { primeCatalogChangeBaseline } from "../catalog-changelog.js";
import { emitCatalogMeta } from "../catalog-events.js";
import {
  buildBrowsePageFromItems,
  queryBrowseHubs,
  rebuildAllBrowseHubs,
  refreshBrowseHubsForItems,
} from "./browse-hubs.js";
import { recordSqlChangelog } from "./changelog-store.js";
import {
  ensureCatalogDbDirectory,
  importJsonCatalogIfNeeded,
  itemRowParams,
  readAllItemsFromDb,
  upsertMeta,
} from "./migrate.js";
import { catalogDbFilePath } from "./catalog-store-env.js";
import type { CatalogStore, PersistCatalogOptions } from "./catalog-store-types.js";

const __dirname = path.dirname(fileURLToPath(import.meta.url));

export class SqliteCatalogStore implements CatalogStore {
  readonly mode = "sqlite" as const;
  private db: Database.Database | null = null;

  init(): Promise<void> {
    return this.initAsync();
  }

  private async initAsync(): Promise<void> {
    await ensureCatalogDbDirectory();
    const dbPath = catalogDbFilePath();
    this.db = new Database(dbPath);
    this.db.pragma("journal_mode = WAL");
    this.db.pragma("synchronous = NORMAL");
    const schema = readFileSync(path.join(__dirname, "schema.sql"), "utf8");
    this.db.exec(schema);
    await importJsonCatalogIfNeeded(this.db);
    const items = readAllItemsFromDb(this.db);
    if (items.length > 0) {
      primeCatalogChangeBaseline(items);
    }
  }

  private conn(): Database.Database {
    if (!this.db) throw new Error("CatalogStore not initialized");
    return this.db;
  }

  readMeta(): CatalogMeta | null {
    const row = this.conn()
      .prepare(
        `SELECT catalog_revision, generated_at, music_local_pass_complete, music_library_scan_version
         FROM catalog_meta WHERE id = 1`
      )
      .get() as
      | {
          catalog_revision: number;
          generated_at: string;
          music_local_pass_complete: number | null;
          music_library_scan_version: number | null;
        }
      | undefined;
    if (!row) return null;
    const count = (
      this.conn()
        .prepare(`SELECT COUNT(*) AS n FROM catalog_items`)
        .get() as { n: number }
    ).n;
    return {
      catalogRevision: row.catalog_revision,
      generatedAt: row.generated_at,
      itemCount: count,
      ...(row.music_local_pass_complete === 1
        ? { musicLocalPassComplete: true }
        : {}),
      ...(row.music_library_scan_version != null
        ? { musicLibraryScanVersion: row.music_library_scan_version }
        : {}),
    };
  }

  readPayload(): CatalogPayload | null {
    const meta = this.readMeta();
    if (!meta) return null;
    const items = readAllItemsFromDb(this.conn());
    const swRow = this.conn()
      .prepare(`SELECT scan_warnings_json FROM catalog_meta WHERE id = 1`)
      .get() as { scan_warnings_json: string | null } | undefined;
    let scanWarnings: string[] | undefined;
    if (swRow?.scan_warnings_json) {
      try {
        scanWarnings = JSON.parse(swRow.scan_warnings_json) as string[];
      } catch {
        scanWarnings = undefined;
      }
    }
    return {
      version: 3,
      generatedAt: meta.generatedAt,
      itemCount: items.length,
      items,
      catalogRevision: meta.catalogRevision,
      ...(scanWarnings?.length ? { scanWarnings } : {}),
    };
  }

  persistPayload(payload: CatalogPayload, opts?: PersistCatalogOptions): void {
    const db = this.conn();
    const rev =
      typeof payload.catalogRevision === "number"
        ? Math.max(0, Math.floor(payload.catalogRevision))
        : 0;
    const prevItems = opts?.prevItems ?? readAllItemsFromDb(db);
    const nextItems = payload.items;

    const run = db.transaction(() => {
      db.exec(`DELETE FROM catalog_items`);
      const insert = db.prepare(`
        INSERT INTO catalog_items
          (root, norm_path, category, sort_title, letter, year, content_stamp, item_json)
        VALUES
          (@root, @norm_path, @category, @sort_title, @letter, @year, @content_stamp, @item_json)
      `);
      for (const it of nextItems) {
        insert.run(itemRowParams(it));
      }
      upsertMeta(db, {
        catalogRevision: rev,
        generatedAt: payload.generatedAt,
        scanWarnings: payload.scanWarnings,
        musicLocalPassComplete: opts?.metaPatch?.musicLocalPassComplete,
        musicLibraryScanVersion: opts?.metaPatch?.musicLibraryScanVersion,
      });
      rebuildAllBrowseHubs(db, nextItems);
      recordSqlChangelog(db, prevItems, nextItems, rev);
    });
    run();
    primeCatalogChangeBaseline(nextItems);

    const meta = this.readMeta();
    if (meta) emitCatalogMeta(meta);
  }

  getItem(root: number, normPath: string): CatalogItem | null {
    const row = this.conn()
      .prepare(
        `SELECT item_json FROM catalog_items WHERE root = ? AND norm_path = ?`
      )
      .get(root, normalizeLibraryCatalogRelPath(normPath)) as
      | { item_json: string }
      | undefined;
    if (!row) return null;
    return JSON.parse(row.item_json) as CatalogItem;
  }

  queryBrowse(opts: {
    category: LibraryBrowseCategory;
    letter?: string | null;
    offset: number;
    limit?: number;
    q?: string | null;
    slim?: boolean;
  }) {
    const limit = resolveCatalogBrowseLimit(opts.category, opts.limit);
    const offset = Math.max(0, Math.floor(opts.offset));
    const hubCount = (
      this.conn()
        .prepare(`SELECT COUNT(*) AS n FROM browse_hubs WHERE category = ?`)
        .get(opts.category) as { n: number }
    ).n;

    if (hubCount > 0) {
      const { totalRows, rows } = queryBrowseHubs(this.conn(), {
        ...opts,
        offset,
        limit,
      });
      return {
        category: opts.category,
        letter: opts.letter ?? null,
        offset,
        limit,
        totalRows,
        hasMore: offset + rows.length < totalRows,
        rows,
      };
    }

    const items = readAllItemsFromDb(this.conn());
    return buildBrowsePageFromItems(items, { ...opts, offset, limit });
  }

  getMetadata(cacheKey: string): unknown | null {
    const row = this.conn()
      .prepare(`SELECT payload_json FROM catalog_metadata WHERE cache_key = ?`)
      .get(cacheKey) as { payload_json: string } | undefined;
    if (!row) return null;
    try {
      return JSON.parse(row.payload_json) as unknown;
    } catch {
      return null;
    }
  }

  setMetadata(cacheKey: string, value: unknown): void {
    this.conn()
      .prepare(
        `INSERT INTO catalog_metadata (cache_key, payload_json, updated_at)
         VALUES (?, ?, ?)
         ON CONFLICT(cache_key) DO UPDATE SET
           payload_json = excluded.payload_json,
           updated_at = excluded.updated_at`
      )
      .run(cacheKey, JSON.stringify(value), new Date().toISOString());
  }

  deleteMetadata(cacheKey: string): void {
    this.conn()
      .prepare(`DELETE FROM catalog_metadata WHERE cache_key = ?`)
      .run(cacheKey);
  }

  /** Patch items without full catalog replace (metadata apply paths). */
  upsertItems(
    items: CatalogItem[],
    meta: { catalogRevision: number; generatedAt: string }
  ): void {
    if (items.length === 0) return;
    const db = this.conn();
    const prevItems = readAllItemsFromDb(db);
    const prevByKey = new Map(
      prevItems.map((it) => [catalogItemKey(it.root, it.path), it])
    );
    for (const it of items) {
      prevByKey.set(catalogItemKey(it.root, it.path), it);
    }
    const nextItems = [...prevByKey.values()];
    this.persistPayload(
      {
        version: 3,
        generatedAt: meta.generatedAt,
        itemCount: nextItems.length,
        items: nextItems,
        catalogRevision: meta.catalogRevision,
      },
      { prevItems }
    );
  }

  getDb(): Database.Database {
    return this.conn();
  }
}

let storeSingleton: SqliteCatalogStore | null = null;
let initPromise: Promise<SqliteCatalogStore> | null = null;

export async function getSqliteCatalogStore(): Promise<SqliteCatalogStore> {
  if (storeSingleton) return storeSingleton;
  if (!initPromise) {
    initPromise = (async () => {
      const s = new SqliteCatalogStore();
      await s.init();
      storeSingleton = s;
      return s;
    })();
  }
  return initPromise;
}

export function getSqliteCatalogStoreSync(): SqliteCatalogStore | null {
  return storeSingleton;
}
