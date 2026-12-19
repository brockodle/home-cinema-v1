import type Database from "better-sqlite3";
import type { CatalogItem } from "../library-catalog.js";
import type { CatalogChangeRecord, CatalogChangesResponse } from "../catalog-changelog.js";
import {
  aggregateCatalogChangeRecords,
  diffCatalogItems,
} from "../catalog-changelog.js";
import { normalizeLibraryCatalogRelPath } from "../library-catalog-path.js";

const CHANGELOG_MAX_REVISIONS = 64;

export function recordSqlChangelog(
  db: Database.Database,
  prevItems: CatalogItem[],
  nextItems: CatalogItem[],
  revision: number
): CatalogChangeRecord {
  const record = diffCatalogItems(prevItems, nextItems, revision);
  const insert = db.prepare(`
    INSERT INTO catalog_changelog (revision, op, root, norm_path, item_json)
    VALUES (@revision, @op, @root, @norm_path, @item_json)
  `);
  const run = db.transaction(() => {
    db.prepare(`DELETE FROM catalog_changelog WHERE revision = ?`).run(revision);
    for (const it of record.added) {
      insert.run({
        revision,
        op: "add",
        root: it.root,
        norm_path: normalizeLibraryCatalogRelPath(it.path),
        item_json: JSON.stringify(it),
      });
    }
    for (const it of record.updated) {
      insert.run({
        revision,
        op: "update",
        root: it.root,
        norm_path: normalizeLibraryCatalogRelPath(it.path),
        item_json: JSON.stringify(it),
      });
    }
    for (const r of record.removed) {
      insert.run({
        revision,
        op: "remove",
        root: r.root,
        norm_path: normalizeLibraryCatalogRelPath(r.path),
        item_json: null,
      });
    }
    pruneChangelog(db);
  });
  run();
  return record;
}

function pruneChangelog(db: Database.Database): void {
  const rows = db
    .prepare(
      `SELECT DISTINCT revision FROM catalog_changelog ORDER BY revision ASC`
    )
    .all() as { revision: number }[];
  if (rows.length <= CHANGELOG_MAX_REVISIONS) return;
  const drop = rows.slice(0, rows.length - CHANGELOG_MAX_REVISIONS);
  const del = db.prepare(`DELETE FROM catalog_changelog WHERE revision = ?`);
  for (const r of drop) del.run(r.revision);
}

export function loadChangelogRecordsSince(
  db: Database.Database,
  sinceRevision: number
): CatalogChangeRecord[] {
  const rows = db
    .prepare(
      `SELECT revision, op, root, norm_path, item_json
       FROM catalog_changelog
       WHERE revision > ?
       ORDER BY revision ASC, id ASC`
    )
    .all(sinceRevision) as {
    revision: number;
    op: string;
    root: number;
    norm_path: string;
    item_json: string | null;
  }[];
  const byRev = new Map<number, CatalogChangeRecord>();
  for (const row of rows) {
    let rec = byRev.get(row.revision);
    if (!rec) {
      rec = { revision: row.revision, added: [], updated: [], removed: [] };
      byRev.set(row.revision, rec);
    }
    if (row.op === "add" && row.item_json) {
      rec.added.push(JSON.parse(row.item_json) as CatalogItem);
    } else if (row.op === "update" && row.item_json) {
      rec.updated.push(JSON.parse(row.item_json) as CatalogItem);
    } else if (row.op === "remove") {
      rec.removed.push({ root: row.root, path: row.norm_path });
    }
  }
  return [...byRev.values()].sort((a, b) => a.revision - b.revision);
}

export function aggregateSqlChangesSince(
  db: Database.Database,
  sinceRevision: number
): ReturnType<typeof aggregateCatalogChangeRecords> {
  const records = loadChangelogRecordsSince(db, sinceRevision);
  return aggregateCatalogChangeRecords(records);
}

export function earliestSqlChangelogRevision(db: Database.Database): number | null {
  const row = db
    .prepare(`SELECT MIN(revision) AS rev FROM catalog_changelog`)
    .get() as { rev: number | null } | undefined;
  return row?.rev ?? null;
}

export function buildSqlCatalogChangesResponse(
  db: Database.Database,
  sinceRevision: number,
  catalogRevision: number,
  generatedAt: string,
  itemCount: number,
  scanWarnings?: string[]
): CatalogChangesResponse {
  if (sinceRevision === catalogRevision) {
    return {
      ok: true,
      unchanged: true,
      catalogRevision,
      generatedAt,
      itemCount,
    };
  }
  if (sinceRevision > catalogRevision) {
    return {
      ok: true,
      reset: true,
      catalogRevision,
      generatedAt,
      itemCount,
    };
  }
  const records = loadChangelogRecordsSince(db, sinceRevision).filter(
    (r) => r.revision <= catalogRevision
  );
  if (records.length === 0) {
    return {
      ok: true,
      reset: true,
      catalogRevision,
      generatedAt,
      itemCount,
    };
  }
  const minRev = Math.min(...records.map((r) => r.revision));
  if (sinceRevision < minRev - 1) {
    return {
      ok: true,
      reset: true,
      catalogRevision,
      generatedAt,
      itemCount,
    };
  }
  const net = aggregateCatalogChangeRecords(records);
  return {
    ok: true,
    fromRevision: sinceRevision,
    catalogRevision,
    generatedAt,
    itemCount,
    added: net.added,
    updated: net.updated,
    removed: net.removed,
    ...(scanWarnings?.length ? { scanWarnings } : {}),
  };
}
