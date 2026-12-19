import type { CatalogItem } from "./library-catalog.js";
import {
  catalogItemKey,
  catalogItemRichnessScore,
} from "./library-catalog.js";
import { catalogTvShowGroupingKey } from "./library-path-hints.js";

export type LibraryBrowseCategory = "movie" | "tv";

export type LibraryBrowseRow = Record<string, unknown>;

export type LibraryBrowseResult = {
  category: LibraryBrowseCategory;
  letter: string | null;
  offset: number;
  limit: number;
  totalRows: number;
  hasMore: boolean;
  rows: LibraryBrowseRow[];
};

const ALPHA_RE = /[A-Za-z]/;

export function librarySortTitleKey(raw: string): string {
  const t = raw.trim();
  if (!t) return "";
  if (t.length > 4) {
    const lower = t.toLowerCase();
    if (lower.startsWith("the ")) {
      const rest = t.slice(4).trimStart();
      if (!rest) return t.toLowerCase();
      return rest.toLowerCase();
    }
  }
  return t.toLowerCase();
}

/** A–Z / `#` bucket after stripping a leading English "The " (e.g. The Matrix → M). */
export function libraryAlphabetBucket(title: string): string {
  const key = librarySortTitleKey(title);
  if (!key) return "#";
  const first = key[0]!;
  if (ALPHA_RE.test(first)) return first.toUpperCase();
  return "#";
}

/**
 * Punctuation-insensitive browse search key.
 * "Star Trek: The Next Generation" ≡ "Star Trek The Next Generation".
 */
export function libraryBrowseSearchKey(raw: string): string {
  return raw
    .toLowerCase()
    .normalize("NFKD")
    .replace(/[\u0300-\u036f]/g, "")
    .replace(/[^a-z0-9]+/g, " ")
    .trim()
    .replace(/\s+/g, " ");
}

export function librarySortTitleKeyForItem(item: CatalogItem): string {
  const t = item.title?.trim();
  if (t) return librarySortTitleKey(t);
  const et = item.episodeTitle?.trim();
  if (et) return librarySortTitleKey(et);
  const f = item.fileName?.trim();
  if (f) return librarySortTitleKey(f);
  return "";
}

function isImvdbMusicVideoRow(item: CatalogItem): boolean {
  if (item.pinnedMusicVideo === true) return true;
  const src = (item.source ?? "").toLowerCase();
  const kind = (item.kind ?? "").toLowerCase();
  return src === "imvdb" || kind === "music_video";
}

function movieGroupKey(item: CatalogItem): string {
  const mp = item.multipart as { groupId?: string } | undefined;
  if (mp?.groupId?.trim()) {
    return `multipart:${mp.groupId.trim()}`;
  }
  const r = item.root;
  if (item.pinnedMusicVideo === true) {
    return `r${r}:path:${normPath(item.path)}`;
  }
  const kind = (item.kind ?? "").toLowerCase();
  if (kind === "music" || kind === "music_video") {
    return `r${r}:path:${item.path}`;
  }
  const tid = item.tmdbId;
  if (typeof tid === "number" && tid > 0) {
    return `r${r}:m:tmdb:${tid}`;
  }
  let title = (item.title ?? item.fileName ?? "?").trim().toLowerCase();
  title = title.replace(/\s+/g, " ");
  const y = item.year;
  if (typeof y === "number" && y >= 1870 && y <= 2100) {
    return `r${r}:m:title:${title}:y${y}`;
  }
  return `r${r}:m:title:${title}`;
}

function normPath(p: string): string {
  return p.replace(/\\/g, "/").replace(/^\/+/, "").trim();
}

function tvShowGroupingKey(item: CatalogItem): string {
  return catalogTvShowGroupingKey(item);
}

function variantRichnessScore(item: CatalogItem): number {
  let s = 0;
  if (item.posterUrl?.trim()) s += 4;
  if (item.posterLocalKey?.trim()) s += 3;
  if (item.overview?.trim()) s += 2;
  if (item.backdropUrl?.trim() || item.backdropLocalKey?.trim()) s += 1;
  return s;
}

function variantsRankedRichestFirst(items: CatalogItem[]): CatalogItem[] {
  return [...items].sort(
    (a, b) => variantRichnessScore(b) - variantRichnessScore(a)
  );
}

function firstStr(items: CatalogItem[], key: keyof CatalogItem): string | null {
  for (const e of items) {
    const v = e[key];
    if (typeof v === "string" && v.trim()) return v.trim();
  }
  return null;
}

function firstNum(items: CatalogItem[], key: keyof CatalogItem): number | null {
  for (const e of items) {
    const v = e[key];
    if (typeof v === "number" && Number.isFinite(v)) return v;
  }
  return null;
}

function maxNum(items: CatalogItem[], key: keyof CatalogItem): number | null {
  let best: number | null = null;
  for (const e of items) {
    const v = e[key];
    if (typeof v === "number" && Number.isFinite(v) && v > 0) {
      if (best == null || v > best) best = v;
    }
  }
  return best;
}

function buildMergedMovieGridRow(variants: CatalogItem[]): LibraryBrowseRow {
  const primary = variants[0]!;
  const ranked = variantsRankedRichestFirst(variants);
  let posterUrl: string | null = null;
  let posterLocalKey: string | null = null;
  for (const e of ranked) {
    const u = e.posterUrl?.trim();
    if (u && (u.startsWith("http://") || u.startsWith("https://"))) {
      posterUrl = u;
      posterLocalKey = e.posterLocalKey?.trim() || null;
      break;
    }
  }
  if (!posterUrl) {
    for (const e of ranked) {
      const pk = e.posterLocalKey?.trim();
      if (pk) {
        posterLocalKey = pk;
        break;
      }
    }
  }
  const title = ranked[0]!.title ?? ranked[0]!.fileName ?? "?";
  const n = variants.length;
  let collId: number | null = null;
  let collName: string | null = null;
  for (const e of ranked) {
    const c = e.tmdbCollectionId;
    if (typeof c === "number" && c > 0) {
      collId = c;
      collName = e.tmdbCollectionName?.trim() || null;
      break;
    }
  }
  const gridSubtitle =
    n > 1 ? `${n} versions` : primary.multipart ? "1 part" : undefined;

  return {
    title,
    ...(posterUrl ? { posterUrl } : {}),
    ...(posterLocalKey ? { posterLocalKey } : {}),
    ...(gridSubtitle ? { gridSubtitle } : {}),
    _movieVariants: variants,
    root: primary.root,
    path: primary.path,
    fileName: primary.fileName,
    category: "movie",
    ...(maxNum(variants, "videoHeight") != null
      ? { videoHeight: maxNum(variants, "videoHeight") }
      : {}),
    ...(firstNum(ranked, "videoWidth") != null
      ? { videoWidth: firstNum(ranked, "videoWidth") }
      : {}),
    ...(collId != null ? { tmdbCollectionId: collId } : {}),
    ...(collName ? { tmdbCollectionName: collName } : {}),
    ...(firstStr(ranked, "overview") ? { overview: firstStr(ranked, "overview") } : {}),
    ...(firstNum(ranked, "year") != null ? { year: firstNum(ranked, "year") } : {}),
    ...(firstNum(ranked, "tmdbId") != null ? { tmdbId: firstNum(ranked, "tmdbId") } : {}),
    ...(firstNum(ranked, "voteAverage") != null
      ? { voteAverage: firstNum(ranked, "voteAverage") }
      : {}),
  };
}

export function movieBrowseGroupKey(item: CatalogItem): string {
  return movieGroupKey(item);
}

export function groupMovieCatalogRows(items: CatalogItem[]): LibraryBrowseRow[] {
  const buckets = new Map<string, CatalogItem[]>();
  for (const raw of items) {
    const k = movieGroupKey(raw);
    const g = buckets.get(k) ?? [];
    g.push(raw);
    buckets.set(k, g);
  }
  const out: LibraryBrowseRow[] = [];
  for (const group of buckets.values()) {
    group.sort((a, b) => a.path.localeCompare(b.path));
    if (group.length === 1) {
      out.push({ ...group[0]! });
    } else {
      out.push(buildMergedMovieGridRow(group));
    }
  }
  out.sort((a, b) => {
    const ka = librarySortTitleKeyForItem(a as CatalogItem);
    const kb = librarySortTitleKeyForItem(b as CatalogItem);
    return ka.localeCompare(kb);
  });
  return out;
}

function dedupeTvEpisodesByCatalogKey(eps: CatalogItem[]): CatalogItem[] {
  const byKey = new Map<string, CatalogItem>();
  for (const e of eps) {
    const k = catalogItemKey(e.root, e.path);
    const prev = byKey.get(k);
    if (!prev) {
      byKey.set(k, e);
      continue;
    }
    if (catalogItemRichnessScore(e) > catalogItemRichnessScore(prev)) {
      byKey.set(k, e);
    }
  }
  return [...byKey.values()];
}

function buildTvHubRow(
  showName: string,
  eps: CatalogItem[]
): LibraryBrowseRow {
  eps = dedupeTvEpisodesByCatalogKey(eps);
  eps.sort((a, b) => {
    const sa = a.seasonNumber ?? -1;
    const sb = b.seasonNumber ?? -1;
    if (sa !== sb) return sa - sb;
    const ea = a.episodeNumber ?? 9999;
    const eb = b.episodeNumber ?? 9999;
    if (ea !== eb) return ea - eb;
    return librarySortTitleKeyForItem(a).localeCompare(
      librarySortTitleKeyForItem(b)
    );
  });
  const seasonKeys = new Set(
    eps.map((e) => e.seasonNumber).filter((s) => s != null)
  );
  const epWord = eps.length === 1 ? "episode" : "episodes";
  const seaWord = seasonKeys.size === 1 ? "season" : "seasons";
  const gridSubtitle = `${eps.length} ${epWord} · ${seasonKeys.size} ${seaWord}`;
  let tvHubRoot = 0;
  const tvPaths: string[] = [];
  for (const e of eps) {
    if (e.path?.trim()) tvPaths.push(e.path.trim());
    if (tvHubRoot === 0 && typeof e.root === "number") tvHubRoot = e.root;
  }
  const ranked = variantsRankedRichestFirst(eps);
  let hubPosterUrl: string | null = null;
  let hubPosterLocalKey: string | null = null;
  for (const e of ranked) {
    const u = e.posterUrl?.trim();
    if (u && (u.startsWith("http://") || u.startsWith("https://"))) {
      hubPosterUrl = u;
      hubPosterLocalKey = e.posterLocalKey?.trim() || null;
      break;
    }
  }
  if (!hubPosterUrl) {
    for (const e of ranked) {
      const pk = e.posterLocalKey?.trim();
      if (pk) {
        hubPosterLocalKey = pk;
        break;
      }
    }
  }
  if (!hubPosterUrl && !hubPosterLocalKey) {
    for (const e of ranked) {
      for (const sp of e.seasonPosters ?? []) {
        const pk = sp.posterLocalKey?.trim();
        if (pk) {
          hubPosterLocalKey = pk;
          break;
        }
        const su = sp.posterUrl?.trim();
        if (su && (su.startsWith("http://") || su.startsWith("https://"))) {
          hubPosterUrl = su;
          break;
        }
      }
      if (hubPosterUrl || hubPosterLocalKey) break;
    }
  }
  return {
    title: showName,
    ...(hubPosterUrl ? { posterUrl: hubPosterUrl } : {}),
    ...(hubPosterLocalKey ? { posterLocalKey: hubPosterLocalKey } : {}),
    gridSubtitle,
    ...(maxNum(eps, "videoHeight") != null
      ? { videoHeight: maxNum(eps, "videoHeight") }
      : {}),
    _tvHubEpisodes: eps,
    _tvHubRoot: tvHubRoot,
    _tvHubPaths: tvPaths,
  };
}

export function groupTvShowRows(items: CatalogItem[]): LibraryBrowseRow[] {
  const byShow = new Map<string, CatalogItem[]>();
  for (const r of items) {
    const key = tvShowGroupingKey(r);
    const g = byShow.get(key) ?? [];
    g.push(r);
    byShow.set(key, g);
  }
  const showNames = [...byShow.keys()].sort((a, b) =>
    librarySortTitleKey(a).localeCompare(librarySortTitleKey(b))
  );
  return showNames.map((name) => buildTvHubRow(name, byShow.get(name)!));
}

function browseDisplayTitle(row: LibraryBrowseRow): string {
  const t = row.title;
  if (typeof t === "string" && t.trim()) return t.trim();
  return "?";
}

export function browseHubKeyForMovieRow(row: LibraryBrowseRow): string {
  const variants = row._movieVariants;
  if (Array.isArray(variants) && variants.length > 0) {
    return `movie:${movieGroupKey(variants[0] as CatalogItem)}`;
  }
  return `movie:${movieGroupKey(row as CatalogItem)}`;
}

export function browseHubKeyForTvRow(row: LibraryBrowseRow): string {
  const title = typeof row.title === "string" ? row.title.trim() : "?";
  return `tv:${title}`;
}

function letterMatchesTitle(title: string, letter: string | null): boolean {
  if (letter == null || letter === "") return true;
  return libraryAlphabetBucket(title) === letter.toUpperCase();
}

/** Upper bound for client-requested browse page sizes (`limit=0` means all rows). */
export const CATALOG_BROWSE_PAGE_SIZE_HARD_MAX = 100_000;

export function catalogBrowsePageSize(category: LibraryBrowseCategory): number {
  const key =
    category === "movie"
      ? "CATALOG_BROWSE_PAGE_SIZE_MOVIES"
      : "CATALOG_BROWSE_PAGE_SIZE_TV";
  const n = Math.floor(Number(process.env[key] ?? "48"));
  if (!Number.isFinite(n) || n < 1) return 48;
  return Math.min(CATALOG_BROWSE_PAGE_SIZE_HARD_MAX, n);
}

/** Resolve browse `limit` from query (0 = all rows, omit = server default). */
export function resolveCatalogBrowseLimit(
  category: LibraryBrowseCategory,
  requested?: number | null
): number {
  if (requested == null || !Number.isFinite(requested)) {
    return catalogBrowsePageSize(category);
  }
  const r = Math.floor(requested);
  if (r <= 0) return CATALOG_BROWSE_PAGE_SIZE_HARD_MAX;
  return Math.min(CATALOG_BROWSE_PAGE_SIZE_HARD_MAX, Math.max(1, r));
}

export function catalogBrowseDefaultLetter(): string {
  const v = (process.env.CATALOG_BROWSE_DEFAULT_LETTER ?? "#").trim();
  return v || "#";
}

/** Strip heavy fields from browse list rows (detail/drill-in loads full data). */
export function slimBrowseRow(row: LibraryBrowseRow): LibraryBrowseRow {
  const out: LibraryBrowseRow = { ...row };
  delete out.overview;
  delete out.topCast;
  delete out.directors;
  delete out.writers;
  delete out.studios;
  delete out.keywords;
  delete out.imdbId;
  delete out.backdropUrl;
  delete out.backdropLocalKey;
  const variants = out._movieVariants;
  if (Array.isArray(variants)) {
    out._movieVariants = variants.map((v) => {
      if (!v || typeof v !== "object") return v;
      const item = v as CatalogItem;
      const {
        overview: _o,
        topCast: _c,
        directors: _d,
        writers: _w,
        studios: _s,
        keywords: _k,
        imdbId: _i,
        backdropUrl: _bu,
        backdropLocalKey: _bk,
        ...rest
      } = item;
      return rest as CatalogItem;
    });
  }
  const eps = out._tvHubEpisodes;
  if (Array.isArray(eps)) {
    out._tvHubEpisodeCount = eps.length;
    out._tvHubEpisodes = eps.map((v) => {
      if (!v || typeof v !== "object") return v;
      const item = v as CatalogItem;
      const {
        root,
        path,
        posterUrl,
        posterLocalKey,
        seasonPosters,
      } = item;
      return {
        root,
        path,
        ...(posterUrl ? { posterUrl } : {}),
        ...(posterLocalKey ? { posterLocalKey } : {}),
        ...(seasonPosters?.length ? { seasonPosters } : {}),
      } as CatalogItem;
    });
  }
  return out;
}

export function buildLibraryBrowsePage(opts: {
  items: CatalogItem[];
  category: LibraryBrowseCategory;
  letter?: string | null;
  offset: number;
  limit?: number;
  slim?: boolean;
}): LibraryBrowseResult {
  const limit = resolveCatalogBrowseLimit(opts.category, opts.limit);
  const offset = Math.max(0, Math.floor(opts.offset));
  const letterRaw = opts.letter?.trim();
  const letter =
    letterRaw != null && letterRaw !== "" && letterRaw.toLowerCase() !== "all"
      ? letterRaw.toUpperCase()
      : null;

  let filtered = opts.items.filter((it) => {
    const cat = (it.category ?? "").toLowerCase();
    if (opts.category === "movie") {
      if (isImvdbMusicVideoRow(it)) return false;
      return cat === "movie";
    }
    return cat === "tv";
  });

  const rows =
    opts.category === "movie"
      ? groupMovieCatalogRows(filtered)
      : groupTvShowRows(filtered);

  const letterFiltered = letter
    ? rows.filter((r) => letterMatchesTitle(browseDisplayTitle(r), letter))
    : rows;

  const totalRows = letterFiltered.length;
  const slice = letterFiltered.slice(offset, offset + limit);
  const pageRows = opts.slim ? slice.map(slimBrowseRow) : slice;

  return {
    category: opts.category,
    letter,
    offset,
    limit,
    totalRows,
    hasMore: offset + slice.length < totalRows,
    rows: pageRows,
  };
}
