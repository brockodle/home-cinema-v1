import type Database from "better-sqlite3";
import type { CatalogItem } from "../library-catalog.js";
import {
  browseHubKeyForMovieRow,
  browseHubKeyForTvRow,
  buildLibraryBrowsePage,
  groupMovieCatalogRows,
  groupTvShowRows,
  libraryAlphabetBucket,
  libraryBrowseSearchKey,
  librarySortTitleKey,
  slimBrowseRow,
  type LibraryBrowseCategory,
  type LibraryBrowseRow,
} from "../library-browse.js";

function insertHubStmt(db: Database.Database) {
  return db.prepare(`
    INSERT INTO browse_hubs (category, hub_key, sort_title, letter, row_json)
    VALUES (@category, @hub_key, @sort_title, @letter, @row_json)
    ON CONFLICT(category, hub_key) DO UPDATE SET
      sort_title = excluded.sort_title,
      letter = excluded.letter,
      row_json = excluded.row_json
  `);
}

function hubSortTitle(row: LibraryBrowseRow): string {
  const t = row.title;
  if (typeof t === "string" && t.trim()) return librarySortTitleKey(t);
  return "";
}

function writeHubRow(
  db: Database.Database,
  category: LibraryBrowseCategory,
  row: LibraryBrowseRow,
  slim: boolean
): void {
  const hubKey =
    category === "movie"
      ? browseHubKeyForMovieRow(row)
      : browseHubKeyForTvRow(row);
  const title =
    typeof row.title === "string" && row.title.trim() ? row.title.trim() : "?";
  const stored = slim ? slimBrowseRow(row) : row;
  insertHubStmt(db).run({
    category,
    hub_key: hubKey,
    sort_title: hubSortTitle(row),
    letter: libraryAlphabetBucket(title),
    row_json: JSON.stringify(stored),
  });
}

/** Rebuild all browse hub rows from a full item list (transaction caller). */
export function rebuildAllBrowseHubs(
  db: Database.Database,
  items: CatalogItem[]
): void {
  db.exec("DELETE FROM browse_hubs");
  const movieRows = groupMovieCatalogRows(
    items.filter((it) => (it.category ?? "").toLowerCase() === "movie")
  );
  for (const row of movieRows) {
    writeHubRow(db, "movie", row, false);
  }
  const tvRows = groupTvShowRows(
    items.filter((it) => (it.category ?? "").toLowerCase() === "tv")
  );
  for (const row of tvRows) {
    writeHubRow(db, "tv", row, false);
  }
}

/** Incremental hub refresh for categories touched by changed items. */
export function refreshBrowseHubsForItems(
  db: Database.Database,
  allItems: CatalogItem[],
  touched: CatalogItem[]
): void {
  const categories = new Set<LibraryBrowseCategory>();
  for (const it of touched) {
    const cat = (it.category ?? "").toLowerCase();
    if (cat === "movie" || cat === "tv") categories.add(cat);
  }
  if (categories.size === 0) return;

  for (const category of categories) {
    const filtered = allItems.filter(
      (it) => (it.category ?? "").toLowerCase() === category
    );
    const rows =
      category === "movie"
        ? groupMovieCatalogRows(filtered)
        : groupTvShowRows(filtered);
    const keys = new Set(
      rows.map((r) =>
        category === "movie"
          ? browseHubKeyForMovieRow(r)
          : browseHubKeyForTvRow(r)
      )
    );
    const existing = db
      .prepare(
        `SELECT hub_key FROM browse_hubs WHERE category = ?`
      )
      .all(category) as { hub_key: string }[];
    const deleteStmt = db.prepare(
      `DELETE FROM browse_hubs WHERE category = ? AND hub_key = ?`
    );
    for (const row of existing) {
      if (!keys.has(row.hub_key)) {
        deleteStmt.run(category, row.hub_key);
      }
    }
    for (const row of rows) {
      writeHubRow(db, category, row, false);
    }
  }
}

export function queryBrowseHubs(
  db: Database.Database,
  opts: {
    category: LibraryBrowseCategory;
    letter?: string | null;
    offset: number;
    limit: number;
    q?: string | null;
    slim?: boolean;
  }
): { totalRows: number; rows: LibraryBrowseRow[] } {
  const letterRaw = opts.letter?.trim();
  const letter =
    letterRaw != null && letterRaw !== "" && letterRaw.toLowerCase() !== "all"
      ? letterRaw.toUpperCase()
      : null;
  const q = libraryBrowseSearchKey(opts.q ?? "");

  let sql = `SELECT row_json FROM browse_hubs WHERE category = @category`;
  const params: Record<string, unknown> = { category: opts.category };
  if (letter) {
    sql += ` AND letter = @letter`;
    params.letter = letter;
  }
  sql += ` ORDER BY sort_title COLLATE NOCASE`;
  const all = db.prepare(sql).all(params) as { row_json: string }[];
  let rows = all.map((r) => JSON.parse(r.row_json) as LibraryBrowseRow);
  if (q.length >= 2) {
    rows = rows.filter((r) => {
      const t =
        typeof r.title === "string" ? libraryBrowseSearchKey(r.title) : "";
      return t.includes(q);
    });
  }
  const totalRows = rows.length;
  const slice = rows.slice(opts.offset, opts.offset + opts.limit);
  const pageRows = opts.slim ? slice.map(slimBrowseRow) : slice;
  return { totalRows, rows: pageRows };
}

/** Fallback when hubs table is empty — build page in memory. */
export function buildBrowsePageFromItems(
  items: CatalogItem[],
  opts: {
    category: LibraryBrowseCategory;
    letter?: string | null;
    offset: number;
    limit?: number;
    q?: string | null;
    slim?: boolean;
  }
) {
  let result = buildLibraryBrowsePage({
    items,
    category: opts.category,
    letter: opts.letter,
    offset: opts.offset,
    limit: opts.limit,
    slim: opts.slim,
  });
  const q = libraryBrowseSearchKey(opts.q ?? "");
  if (q.length >= 2) {
    const filtered = result.rows.filter((r) => {
      const t =
        typeof r.title === "string" ? libraryBrowseSearchKey(r.title) : "";
      return t.includes(q);
    });
    result = {
      ...result,
      totalRows: filtered.length,
      rows: filtered.slice(opts.offset, opts.offset + (opts.limit ?? 48)),
      hasMore: opts.offset + (opts.limit ?? 48) < filtered.length,
    };
  }
  return result;
}
