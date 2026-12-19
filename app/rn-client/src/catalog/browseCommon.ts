/** Parse / validate Movies+TV `GET /api/library/browse` responses (Flutter browse_common). */

export type CatalogRow = Record<string, unknown>;

export function libraryBrowseResponseLooksValid(
  raw: Record<string, unknown>
): boolean {
  return raw.ok === true && Array.isArray(raw.rows);
}

export function libraryBrowseApiMismatchMessage(
  raw: Record<string, unknown>
): string {
  if (
    raw.entries != null &&
    raw.root != null &&
    raw.ok !== true
  ) {
    return (
      'The NAS is still running the old server: GET /api/library/browse returns ' +
      'a folder listing, not paged catalog rows. Redeploy home_cinema_server.'
    );
  }
  const err = typeof raw.error === 'string' ? raw.error.trim() : '';
  const msg = typeof raw.message === 'string' ? raw.message.trim() : '';
  if (err) return msg ? `${err}: ${msg}` : err;
  if (raw.ok === false) return 'Browse API returned ok:false.';
  return 'Browse API returned unexpected JSON (expected ok:true and rows).';
}

export function parseLibraryBrowseRows(
  raw: Record<string, unknown>
): CatalogRow[] {
  const rawRows = raw.rows;
  if (!Array.isArray(rawRows)) return [];
  const rows: CatalogRow[] = [];
  for (const e of rawRows) {
    if (!e || typeof e !== 'object' || Array.isArray(e)) continue;
    rows.push(e as CatalogRow);
  }
  return rows;
}

export function rowTitle(row: CatalogRow): string {
  const t = row.title ?? row.fileName ?? row.path;
  return typeof t === 'string' && t.trim() ? t.trim() : '?';
}

/**
 * Punctuation-insensitive title key for browse search / hub matching.
 * "Star Trek: The Next Generation" ≡ "Star Trek The Next Generation".
 */
export function libraryBrowseSearchKey(raw: string): string {
  return raw
    .toLowerCase()
    .normalize('NFKD')
    .replace(/[\u0300-\u036f]/g, '')
    .replace(/[^a-z0-9]+/g, ' ')
    .trim()
    .replace(/\s+/g, ' ');
}

/** Pick the browse hub whose title best matches any of the candidate labels. */
export function pickTvBrowseHub(
  hubs: CatalogRow[],
  ...candidates: Array<string | null | undefined>
): CatalogRow | null {
  if (!hubs.length) return null;
  const needles = candidates
    .map((c) => (c ? libraryBrowseSearchKey(c) : ''))
    .filter((k) => k.length >= 2);
  if (!needles.length) return hubs[0] ?? null;

  for (const needle of needles) {
    const exact = hubs.find(
      (h) => libraryBrowseSearchKey(rowTitle(h)) === needle
    );
    if (exact) return exact;
  }
  for (const needle of needles) {
    const partial = hubs.find((h) => {
      const t = libraryBrowseSearchKey(rowTitle(h));
      return t.includes(needle) || needle.includes(t);
    });
    if (partial) return partial;
  }
  return hubs[0] ?? null;
}

export function rowSubtitle(row: CatalogRow): string | null {
  const s = row.gridSubtitle ?? row.subtitle;
  return typeof s === 'string' && s.trim() ? s.trim() : null;
}

export function rowPosterLocalKey(row: CatalogRow): string | null {
  const k = row.posterLocalKey;
  return typeof k === 'string' && k.trim() ? k.trim() : null;
}

export function rowPosterUrl(row: CatalogRow): string | null {
  const u = row.posterUrl;
  return typeof u === 'string' && u.trim() ? u.trim() : null;
}

export function rowPath(row: CatalogRow): string {
  return typeof row.path === 'string' ? row.path : '';
}

export function rowRoot(row: CatalogRow): number {
  if (typeof row.root === 'number') return row.root;
  if (typeof row.root === 'string') return Number(row.root) || 0;
  return 0;
}

/** First playable path for a movie browse row (handles `_movieVariants`). */
export function moviePrimaryPath(row: CatalogRow): {
  path: string;
  root: number;
} {
  const variants = row._movieVariants;
  if (Array.isArray(variants) && variants.length > 0) {
    const first = variants[0];
    if (first && typeof first === 'object' && !Array.isArray(first)) {
      const v = first as CatalogRow;
      const p = rowPath(v);
      if (p) return { path: p, root: rowRoot(v) };
    }
  }
  return { path: rowPath(row), root: rowRoot(row) };
}

export function tvHubEpisodes(row: CatalogRow): CatalogRow[] {
  const eps = row._tvHubEpisodes;
  if (!Array.isArray(eps)) return [];
  return eps.filter(
    (e): e is CatalogRow => !!e && typeof e === 'object' && !Array.isArray(e)
  );
}

export function tvHubPaths(row: CatalogRow): string[] {
  const paths = row._tvHubPaths;
  if (Array.isArray(paths)) {
    return paths.filter((p): p is string => typeof p === 'string' && !!p.trim());
  }
  return tvHubEpisodes(row)
    .map(rowPath)
    .filter(Boolean);
}
