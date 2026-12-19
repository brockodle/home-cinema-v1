import {
  extractLooseYearFromTitle,
  refineFilmTitleForTmdbSearch,
  stripLooseYearFromTitle,
  tvShowSearchQueryFromTitle,
  type ParsedVideoHint,
} from "./parse-media-name.js";
import {
  isMetadataExternalFetchBlocked,
  MetadataExternalFetchPausedError,
} from "./metadata-external-fetch-gate.js";

const BASE = "https://api.themoviedb.org/3";

/** v4 read token or legacy "access token" — TMDB v3 accepts Bearer for authenticated requests. */
function tmdbBearer(): string {
  return (
    process.env.TMDB_READ_ACCESS_TOKEN ??
    process.env.TMDB_ACCESS_TOKEN ??
    ""
  ).trim();
}

function tmdbApiKey(): string {
  return (process.env.TMDB_API_KEY ?? "").trim();
}

function assertTmdbAuth(): void {
  if (!tmdbBearer() && !tmdbApiKey()) {
    throw new Error(
      "Set TMDB_API_KEY or TMDB_ACCESS_TOKEN / TMDB_READ_ACCESS_TOKEN in .env"
    );
  }
}

/**
 * TMDB `language` query for **detail and search** responses (titles, overviews, episode names).
 * Defaults to **`en-US`** so anime and other non‑English originals return English when TMDB has
 * a translation (fixes Japanese-only UI like Dragon Ball Z metadata).
 *
 * Set `TMDB_METADATA_LANGUAGE=none` (or `off` / `0`) to omit `language` and use TMDB’s default
 * (often the work’s original locale only).
 */
function tmdbMetadataLanguageParams(): Record<string, string> {
  const raw = process.env.TMDB_METADATA_LANGUAGE;
  const v =
    raw === undefined || raw === null ? "en-US" : String(raw).trim();
  if (!v || /^none$/i.test(v) || /^off$/i.test(v) || v === "0") {
    return {};
  }
  return { language: v };
}

function tmdbSeasonCacheLangSegment(): string {
  const p = tmdbMetadataLanguageParams();
  const lang = p.language ?? "orig";
  return lang.replace(/[^\w-]/g, "_");
}

function sleepMs(ms: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

const TMDB_RETRYABLE = new Set([429, 502, 503, 504]);

const tmdbInflight = new Map<string, Promise<any>>();

function tmdbInflightKey(path: string, params: Record<string, string>): string {
  const keys = Object.keys(params).sort();
  const q = keys.map((k) => `${k}=${params[k] ?? ""}`).join("&");
  return `${path}?${q}`;
}

async function tmdbGetOnce(url: string, headers: Record<string, string>): Promise<any> {
  const maxAttempts = 4;
  let lastErr: Error | null = null;
  for (let attempt = 0; attempt < maxAttempts; attempt++) {
    if (isMetadataExternalFetchBlocked()) {
      throw new MetadataExternalFetchPausedError();
    }
    let r: Response;
    try {
      r = await fetch(url, { headers });
    } catch (e) {
      lastErr =
        e instanceof Error ? e : new Error(String(e));
      const backoff = Math.min(20_000, 600 * 2 ** attempt);
      await sleepMs(backoff);
      continue;
    }
    if (r.ok) {
      return r.json();
    }
    const t = await r.text();
    if (TMDB_RETRYABLE.has(r.status) && attempt < maxAttempts - 1) {
      let waitMs = Math.min(25_000, 700 * 2 ** attempt);
      const ra = r.headers.get("retry-after");
      if (ra) {
        const sec = Number(ra.trim());
        if (Number.isFinite(sec) && sec > 0) {
          waitMs = Math.min(60_000, sec * 1000);
        }
      }
      await sleepMs(waitMs);
      lastErr = new Error(`TMDB ${r.status}: ${t.slice(0, 200)}`);
      continue;
    }
    throw new Error(`TMDB ${r.status}: ${t.slice(0, 200)}`);
  }
  throw lastErr ?? new Error("TMDB request failed");
}

export async function tmdbGet(
  path: string,
  params: Record<string, string> = {}
): Promise<any> {
  if (isMetadataExternalFetchBlocked()) {
    throw new MetadataExternalFetchPausedError();
  }
  assertTmdbAuth();
  const u = new URL(BASE + path);
  for (const [a, b] of Object.entries(params)) u.searchParams.set(a, b);
  const tok = tmdbBearer();
  const headers: Record<string, string> = {};
  if (tok) {
    headers.Authorization = `Bearer ${tok}`;
  } else {
    u.searchParams.set("api_key", tmdbApiKey());
  }
  const url = u.toString();
  const key = tmdbInflightKey(path, params);
  let shared = tmdbInflight.get(key);
  if (!shared) {
    shared = tmdbGetOnce(url, headers).finally(() => {
      tmdbInflight.delete(key);
    });
    tmdbInflight.set(key, shared);
  }
  return shared;
}

export type TmdbMovieSummary = {
  id: number;
  title: string;
  release_date?: string;
  overview?: string;
  poster_path?: string | null;
  backdrop_path?: string | null;
};

export type TmdbTvSummary = {
  id: number;
  name: string;
  first_air_date?: string;
  overview?: string;
  poster_path?: string | null;
  backdrop_path?: string | null;
};

export async function tmdbSearchMovie(
  query: string,
  year?: number
): Promise<TmdbMovieSummary[]> {
  const params: Record<string, string> = {
    query,
    ...tmdbMetadataLanguageParams(),
  };
  if (year != null) params.year = String(year);
  const j = await tmdbGet("/search/movie", params);
  return Array.isArray(j?.results) ? j.results : [];
}

/**
 * When the filename supplies a release year (e.g. `It (1990)` → title `It`, year 1990),
 * query TMDB **with** that year first so remakes / same-title films do not crowd out the
 * intended match (search summaries often omit `release_date`, which broke year-only ranking).
 */
export async function tmdbSearchMoviePreferYear(
  query: string,
  year?: number
): Promise<TmdbMovieSummary[]> {
  const q = query.replace(/\s+/g, " ").trim();
  if (!q) return [];
  if (year != null && Number.isFinite(year)) {
    const y = Math.floor(Number(year));
    if (y >= 1870 && y <= 2100) {
      const narrowed = await tmdbSearchMovie(q, y);
      if (narrowed.length > 0) return narrowed;
    }
  }
  return tmdbSearchMovie(q);
}

export async function tmdbSearchTv(query: string): Promise<TmdbTvSummary[]> {
  const j = await tmdbGet("/search/tv", {
    query,
    ...tmdbMetadataLanguageParams(),
  });
  return Array.isArray(j?.results) ? j.results : [];
}

/** Prefer TMDB’s `first_air_date_year` when the filename or path hints a year. */
export async function tmdbSearchTvPreferYear(
  query: string,
  year?: number
): Promise<TmdbTvSummary[]> {
  const q = query.replace(/\s+/g, " ").trim();
  if (!q) return [];
  if (year != null && Number.isFinite(year)) {
    const y = Math.floor(Number(year));
    if (y >= 1870 && y <= 2100) {
      const j = await tmdbGet("/search/tv", {
        query: q,
        first_air_date_year: String(y),
        ...tmdbMetadataLanguageParams(),
      });
      const narrowed = Array.isArray(j?.results) ? j.results : [];
      if (narrowed.length > 0) return narrowed;
    }
  }
  return tmdbSearchTv(q);
}

function firstAirYearTv(r: TmdbTvSummary): number | undefined {
  const d = r.first_air_date;
  if (!d || d.length < 4) return undefined;
  const y = Number(d.slice(0, 4));
  return Number.isFinite(y) ? y : undefined;
}

/**
 * Prefer air-year + title token overlap over blind `results[0]`
 * (fixes same-title shows like “It (1990)” vs remakes, and “Venture Bros” vs wrong first hit).
 */
function pickBestTvMatch(
  results: TmdbTvSummary[],
  searchQuery: string,
  yearHint?: number
): TmdbTvSummary | undefined {
  if (results.length === 0) return undefined;
  if (results.length === 1) return results[0];

  const q = searchQuery.toLowerCase().replace(/\s+/g, " ").trim();
  const hasYearHint = yearHint != null && Number.isFinite(yearHint);
  const yHint = hasYearHint ? Math.floor(yearHint!) : null;

  let pool = results;
  if (hasYearHint && yHint != null) {
    const near = results.filter((r) => {
      const y = firstAirYearTv(r);
      return y != null && Math.abs(y - yHint) <= 1;
    });
    if (near.length > 0) pool = near;
    else {
      const relaxed = results.filter((r) => {
        const y = firstAirYearTv(r);
        return y != null && Math.abs(y - yHint) <= 3;
      });
      if (relaxed.length > 0) pool = relaxed;
    }
  }

  const shortQuery = q.length > 0 && q.length <= 4;
  const scored = pool.map((r) => {
    let score = 0;
    const n = `${r.name}`.toLowerCase();
    const y = firstAirYearTv(r);
    if (hasYearHint && y != null && yHint != null) {
      if (y === yHint) score += 400;
      else if (Math.abs(y - yHint) <= 1) score += 200;
      else if (Math.abs(y - yHint) <= 3) score += 80;
    }
    if (q.length >= 4 && n.includes(q)) score += 120;
    let overlap = 0;
    for (const w of q.split(/\s+/)) {
      if (w.length > 2 && n.includes(w)) overlap++;
    }
    score += overlap * 10;
    if (shortQuery && hasYearHint && y != null && yHint != null && y === yHint) {
      score += 250;
    }
    return { r, score };
  });
  scored.sort((a, b) => b.score - a.score);
  return scored[0]!.r;
}

export async function tmdbMovieDetail(id: number): Promise<any> {
  return tmdbGet(`/movie/${id}`, {
    append_to_response: "credits,release_dates,keywords,external_ids",
    ...tmdbMetadataLanguageParams(),
  });
}

/** TMDB “Because you watched …” lists for the movie detail UI. */
export async function tmdbMovieRelatedLists(tmdbId: number): Promise<{
  recommendations: TmdbMovieSummary[];
  similar: TmdbMovieSummary[];
}> {
  const id = Math.floor(tmdbId);
  const lang = tmdbMetadataLanguageParams();
  const [recJ, simJ] = await Promise.all([
    tmdbGet(`/movie/${id}/recommendations`, { ...lang }),
    tmdbGet(`/movie/${id}/similar`, { ...lang }),
  ]);
  const pick = (j: any): TmdbMovieSummary[] =>
    Array.isArray(j?.results)
      ? j.results.filter(
          (x: any) => typeof x?.id === "number" && Number.isFinite(Number(x.id))
        )
      : [];
  return {
    recommendations: pick(recJ).slice(0, 14),
    similar: pick(simJ).slice(0, 14),
  };
}

export function tmdbTvSeasonOverviewFromJson(seasonJson: any): string | null {
  const o = seasonJson?.overview;
  return typeof o === "string" && o.trim().length >= 8 ? o.trim() : null;
}

export async function tmdbTvSeasonOverview(
  tvId: number,
  seasonNumber: number
): Promise<string | null> {
  try {
    const j = await tmdbTvSeasonDetailCached(tvId, Math.floor(seasonNumber));
    return tmdbTvSeasonOverviewFromJson(j);
  } catch {
    return null;
  }
}

/** TMDB `belongs_to_collection` for catalog grouping (null when not part of a set). */
export function tmdbMovieCollectionFromDetail(detail: any): {
  tmdbCollectionId: number;
  tmdbCollectionName: string;
} | null {
  const c = detail?.belongs_to_collection;
  if (!c || typeof c !== "object") return null;
  const id = Number(c.id);
  if (!Number.isFinite(id) || id <= 0) return null;
  const rawName = typeof c.name === "string" ? c.name.trim() : "";
  const tmdbCollectionName =
    rawName.length > 0 ? rawName : `Collection ${Math.floor(id)}`;
  return { tmdbCollectionId: Math.floor(id), tmdbCollectionName };
}

export async function tmdbTvDetail(id: number): Promise<any> {
  return tmdbGet(`/tv/${id}`, {
    append_to_response: "credits,content_ratings,keywords,external_ids",
    ...tmdbMetadataLanguageParams(),
  });
}

/** Dedupe season fetches during large catalog enrich passes. */
const tmdbSeasonJsonCache = new Map<string, any>();
const TMDB_SEASON_CACHE_MAX = 500;

export async function tmdbTvSeasonDetailCached(
  tvId: number,
  seasonNumber: number
): Promise<any> {
  const k = `${Math.floor(tvId)}_${Math.floor(seasonNumber)}_${tmdbSeasonCacheLangSegment()}`;
  const hit = tmdbSeasonJsonCache.get(k);
  if (hit !== undefined) return hit;
  const j = await tmdbGet(
    `/tv/${Math.floor(tvId)}/season/${Math.floor(seasonNumber)}`,
    { ...tmdbMetadataLanguageParams() }
  );
  if (tmdbSeasonJsonCache.size >= TMDB_SEASON_CACHE_MAX) {
    const fk = tmdbSeasonJsonCache.keys().next().value;
    if (fk !== undefined) tmdbSeasonJsonCache.delete(fk);
  }
  tmdbSeasonJsonCache.set(k, j);
  return j;
}

/** One season’s poster (TMDB); uses [tmdbTvSeasonDetailCached]. */
export async function tmdbTvSeasonPoster(
  tvId: number,
  seasonNumber: number
): Promise<string | null> {
  if (!Number.isFinite(seasonNumber) || seasonNumber < 0) return null;
  try {
    const j = await tmdbTvSeasonDetailCached(tvId, Math.floor(seasonNumber));
    return tmdbImageUrl(j?.poster_path, "w500");
  } catch {
    return null;
  }
}

export function tmdbGenresLabel(detail: any): string | null {
  const g = detail?.genres;
  if (!Array.isArray(g)) return null;
  const names = g
    .map((x: any) => String(x?.name ?? "").trim())
    .filter((s: string) => s.length > 0);
  return names.length > 0 ? names.join(", ") : null;
}

export function tmdbVoteAverage(detail: any): number | null {
  const v = detail?.vote_average;
  if (typeof v !== "number" || !Number.isFinite(v) || v <= 0) return null;
  return Math.round(v * 10) / 10;
}

export function tmdbVoteCount(detail: any): number | null {
  const v = detail?.vote_count;
  if (typeof v !== "number" || !Number.isFinite(v) || v <= 0) return null;
  return Math.floor(v);
}

/** US theatrical/digital certification (e.g. PG-13) from TMDB release_dates. */
export function tmdbMovieUsCertification(detail: any): string | null {
  const results = detail?.release_dates?.results;
  if (!Array.isArray(results)) return null;
  const us = results.find((r: any) => r?.iso_3166_1 === "US");
  const dates = us?.release_dates;
  if (!Array.isArray(dates)) return null;
  for (const d of dates) {
    const c = String(d?.certification ?? "").trim();
    if (c) return c;
  }
  return null;
}

/** US TV parental rating (e.g. TV-14) from TMDB content_ratings. */
export function tmdbTvUsContentRating(detail: any): string | null {
  const results = detail?.content_ratings?.results;
  if (!Array.isArray(results)) return null;
  const us = results.find((r: any) => r?.iso_3166_1 === "US");
  const r = String(us?.rating ?? "").trim();
  return r.length > 0 ? r : null;
}

export function tmdbGenreNames(detail: any): string[] {
  const g = detail?.genres;
  if (!Array.isArray(g)) return [];
  return g
    .map((x: any) => String(x?.name ?? "").trim())
    .filter((s: string) => s.length > 0);
}

export type TmdbCastEntry = {
  name: string;
  role: string;
  profileUrl: string | null;
};

export function tmdbTopCast(detail: any, limit = 15): TmdbCastEntry[] {
  const cast = detail?.credits?.cast;
  if (!Array.isArray(cast)) return [];
  const out: TmdbCastEntry[] = [];
  for (const c of cast) {
    if (out.length >= limit) break;
    const name = String(c?.name ?? "").trim();
    if (!name) continue;
    const role = String(c?.character ?? "").trim();
    out.push({
      name,
      role,
      profileUrl: tmdbImageUrl(c?.profile_path, "w185"),
    });
  }
  return out;
}

function uniqueTrimmedNames(names: string[], limit: number): string[] {
  const seen = new Set<string>();
  const out: string[] = [];
  for (const raw of names) {
    const name = raw.trim();
    if (!name) continue;
    const key = name.toLowerCase();
    if (seen.has(key)) continue;
    seen.add(key);
    out.push(name);
    if (out.length >= limit) break;
  }
  return out;
}

/** Directors from `credits.crew` (job === Director). */
export function tmdbDirectors(detail: any, limit = 6): string[] {
  const crew = detail?.credits?.crew;
  if (!Array.isArray(crew)) return [];
  const names: string[] = [];
  for (const c of crew) {
    if (String(c?.job ?? "").trim() !== "Director") continue;
    names.push(String(c?.name ?? ""));
  }
  return uniqueTrimmedNames(names, limit);
}

/** Writers / screenplay credits from `credits.crew`. */
export function tmdbWriters(detail: any, limit = 8): string[] {
  const crew = detail?.credits?.crew;
  if (!Array.isArray(crew)) return [];
  const writerJobs = new Set([
    "writer",
    "screenplay",
    "story",
    "teleplay",
    "author",
  ]);
  const names: string[] = [];
  for (const c of crew) {
    const job = String(c?.job ?? "")
      .trim()
      .toLowerCase();
    const dept = String(c?.department ?? "")
      .trim()
      .toLowerCase();
    if (!writerJobs.has(job) && dept !== "writing") continue;
    names.push(String(c?.name ?? ""));
  }
  return uniqueTrimmedNames(names, limit);
}

/** Production company names. */
export function tmdbStudios(detail: any, limit = 8): string[] {
  const companies = detail?.production_companies;
  if (!Array.isArray(companies)) return [];
  return uniqueTrimmedNames(
    companies.map((c: any) => String(c?.name ?? "")),
    limit
  );
}

/**
 * Keywords / tags. Movies use `keywords.keywords`; TV uses `keywords.results`.
 */
export function tmdbKeywords(detail: any, limit = 24): string[] {
  const kw = detail?.keywords;
  const list = Array.isArray(kw?.keywords)
    ? kw.keywords
    : Array.isArray(kw?.results)
      ? kw.results
      : [];
  return uniqueTrimmedNames(
    list.map((k: any) => String(k?.name ?? "")),
    limit
  );
}

/** IMDb title id from `external_ids` (e.g. `tt0091369`). */
export function tmdbImdbId(detail: any): string | null {
  const id = detail?.external_ids?.imdb_id ?? detail?.imdb_id;
  if (typeof id !== "string") return null;
  const t = id.trim();
  return /^tt\d+$/i.test(t) ? t : null;
}

/** Shared movie/TV credit + keyword fields for catalog / detail metadata. */
export function tmdbCreditMetaFields(detail: any): {
  directors: string[] | null;
  writers: string[] | null;
  studios: string[] | null;
  keywords: string[] | null;
  imdbId: string | null;
  tmdbCreditMetadataVersion: number;
} {
  const directors = tmdbDirectors(detail);
  const writers = tmdbWriters(detail);
  const studios = tmdbStudios(detail);
  const keywords = tmdbKeywords(detail);
  return {
    directors: directors.length > 0 ? directors : null,
    writers: writers.length > 0 ? writers : null,
    studios: studios.length > 0 ? studios : null,
    keywords: keywords.length > 0 ? keywords : null,
    imdbId: tmdbImdbId(detail),
    tmdbCreditMetadataVersion: 1,
  };
}

/** 3-digit franchise numbers in the query (101 vs 102 Dalmatians). */
function prominentTitleNumbers(query: string): number[] {
  const out: number[] = [];
  for (const m of query.matchAll(/\b(\d{3})\b/g)) {
    const n = Number(m[1]);
    if (n >= 100 && n <= 999) out.push(n);
  }
  return out;
}

function releaseYear(r: TmdbMovieSummary): number | undefined {
  const d = r.release_date;
  if (!d || d.length < 4) return undefined;
  const y = Number(d.slice(0, 4));
  return Number.isFinite(y) ? y : undefined;
}

/** Raw relevance score for rematch UI ranking (higher = better). */
export function movieMatchScore(
  r: TmdbMovieSummary,
  searchQuery: string,
  yearHint?: number
): number {
  const q = searchQuery.toLowerCase().replace(/\s+/g, " ").trim();
  const qNums = prominentTitleNumbers(searchQuery);
  const hasYearHint = yearHint != null && Number.isFinite(yearHint);
  let score = 0;
  const t = `${r.title}`.toLowerCase();
  const y = releaseYear(r);
  if (hasYearHint && y != null) {
    if (y === yearHint) score += 300;
    else if (Math.abs(y - yearHint!) <= 1) score += 120;
    else if (Math.abs(y - yearHint!) <= 3) score += 40;
  }
  for (const n of qNums) {
    const ns = String(n);
    if (t.includes(ns)) score += 150;
    else {
      const alt = n + 1;
      const alt2 = n - 1;
      if (t.includes(String(alt)) || t.includes(String(alt2))) score -= 120;
    }
  }
  if (q.length >= 2 && t === q) score += 200;
  else if (q.length >= 4 && t.includes(q)) score += 80;
  let overlap = 0;
  for (const w of q.split(/\s+/)) {
    if (w.length > 2 && t.includes(w)) overlap++;
  }
  score += overlap * 5;
  return score;
}

/** Score and sort TMDB movie hits for rematch candidate lists. */
export function scoreMovieCandidates(
  results: TmdbMovieSummary[],
  searchQuery: string,
  yearHint?: number
): Array<{ result: TmdbMovieSummary; score: number }> {
  const scored = results.map((r) => ({
    result: r,
    score: movieMatchScore(r, searchQuery, yearHint),
  }));
  scored.sort((a, b) => b.score - a.score);
  return scored;
}

/**
 * Prefer TMDB rows that match hinted year and numeric tokens in the search string
 * (avoids picking `102 Dalmatians` when the file clearly says `101`).
 */
function pickBestMovieMatch(
  results: TmdbMovieSummary[],
  searchQuery: string,
  yearHint?: number
): TmdbMovieSummary | undefined {
  if (results.length === 0) return undefined;
  if (results.length === 1) return results[0];

  const hasYearHint = yearHint != null && Number.isFinite(yearHint);

  let pool = results;
  if (hasYearHint) {
    const yHint = Math.floor(yearHint!);
    const near = results.filter((r) => {
      const y = releaseYear(r);
      return y != null && Math.abs(y - yHint) <= 1;
    });
    if (near.length > 0) {
      pool = near;
    } else {
      const exact = results.filter((r) => releaseYear(r) === yHint);
      if (exact.length > 0) {
        pool = exact;
      } else {
        const relaxed = results.filter((r) => {
          const y = releaseYear(r);
          return y != null && Math.abs(y - yHint) <= 2;
        });
        if (relaxed.length > 0) pool = relaxed;
      }
    }
  }

  const scored = scoreMovieCandidates(pool, searchQuery, yearHint);
  return scored[0]?.result;
}

export function tmdbImageUrl(
  path: string | null | undefined,
  size:
    | "w185"
    | "w342"
    | "w500"
    | "w780"
    | "w1280"
    | "original" = "w342"
): string | null {
  if (!path) return null;
  return `https://image.tmdb.org/t/p/${size}${path}`;
}

/**
 * Best logo from `GET /movie/{id}/images` or `GET /tv/{id}/images`.
 * Skips `.svg` paths (Flutter `Image.network` is raster-only).
 */
export function tmdbPickPreferredLogoUrlFromImagesJson(j: any): string | null {
  const logos = j?.logos;
  if (!Array.isArray(logos) || logos.length === 0) return null;
  type Row = { path: string; langKey: string; vote: number };
  const rows: Row[] = [];
  for (const x of logos) {
    const fp = typeof x?.file_path === "string" ? x.file_path.trim() : "";
    if (!fp) continue;
    const lower = fp.toLowerCase();
    if (lower.endsWith(".svg")) continue;
    const raw = x?.iso_639_1;
    const langKey =
      raw == null || raw === false ? "" : String(raw).trim().toLowerCase();
    const vote = Number(x?.vote_average ?? 0);
    rows.push({ path: fp, langKey, vote: Number.isFinite(vote) ? vote : 0 });
  }
  if (rows.length === 0) return null;
  const score = (r: Row) => {
    let s = r.vote * 20;
    if (r.langKey === "en") s += 2000;
    else if (r.langKey === "") s += 1000;
    else s += 100;
    return s;
  };
  rows.sort((a, b) => score(b) - score(a));
  return tmdbImageUrl(rows[0]!.path, "w500");
}

export async function tmdbMovieImagesJson(id: number): Promise<any> {
  return tmdbGet(`/movie/${Math.floor(id)}/images`);
}

export async function tmdbTvImagesJson(id: number): Promise<any> {
  return tmdbGet(`/tv/${Math.floor(id)}/images`);
}

export async function tmdbPreferredLogoUrlForMovie(id: number): Promise<string | null> {
  try {
    const j = await tmdbMovieImagesJson(id);
    return tmdbPickPreferredLogoUrlFromImagesJson(j);
  } catch {
    return null;
  }
}

export async function tmdbPreferredLogoUrlForTv(id: number): Promise<string | null> {
  try {
    const j = await tmdbTvImagesJson(id);
    return tmdbPickPreferredLogoUrlFromImagesJson(j);
  } catch {
    return null;
  }
}

/** Season poster rows from `GET /tv/{id}` detail JSON (no extra API calls). */
export function tmdbTvSeasonPostersFromDetail(detail: any): {
  season: number;
  posterUrl: string;
}[] {
  const seasonPosters: { season: number; posterUrl: string }[] = [];
  const seasonsArr = detail?.seasons;
  if (Array.isArray(seasonsArr)) {
    for (const s of seasonsArr) {
      const sn = s?.season_number;
      const seasonNum = typeof sn === "number" ? sn : Number(sn);
      if (!Number.isFinite(seasonNum) || seasonNum < 0) continue;
      const pu = tmdbImageUrl(s?.poster_path, "w500");
      if (pu) {
        seasonPosters.push({
          season: Math.floor(seasonNum),
          posterUrl: pu,
        });
      }
    }
    seasonPosters.sort((a, b) => a.season - b.season);
  }
  return seasonPosters;
}

/**
 * Episode-level fields from a season JSON object (already fetched), for batched TV apply.
 */
export function tmdbTvEpisodeFieldsFromSeasonJson(
  seasonJson: any,
  tvHint: ParsedVideoHint & { kind: "tv" }
): {
  episodeTitle: string | null;
  episodeOverview?: string;
  episodeStillUrl?: string;
  episodeAirDate?: string;
} {
  let episodeTitle: string | null = tvHint.episodeTitle ?? null;
  let episodeOverview: string | null = null;
  let episodeStillUrl: string | null = null;
  let episodeAirDate: string | null = null;

  const snRaw = tvHint.season;
  const enRaw = tvHint.episode;
  const sn = snRaw != null ? Number(snRaw) : NaN;
  const en = enRaw != null ? Number(enRaw) : NaN;
  if (Number.isFinite(sn) && sn >= 0 && Number.isFinite(en) && en >= 0 && seasonJson) {
    const eps = seasonJson?.episodes;
    if (Array.isArray(eps)) {
      const want = Math.floor(en);
      const match = eps.find(
        (e: any) => Math.floor(Number(e?.episode_number)) === want
      );
      if (match && typeof match === "object") {
        const nm = String(match.name ?? "").trim();
        if (nm) episodeTitle = nm;
        const ov = String(match.overview ?? "").trim();
        if (ov) episodeOverview = ov;
        episodeStillUrl = tmdbImageUrl(match.still_path, "w500");
        const ad = match.air_date;
        if (typeof ad === "string" && ad.trim()) {
          episodeAirDate = ad.trim();
        }
      }
    }
  }

  const out: {
    episodeTitle: string | null;
    episodeOverview?: string;
    episodeStillUrl?: string;
    episodeAirDate?: string;
  } = { episodeTitle };
  if (episodeOverview) out.episodeOverview = episodeOverview;
  if (episodeStillUrl) out.episodeStillUrl = episodeStillUrl;
  if (episodeAirDate) out.episodeAirDate = episodeAirDate;
  return out;
}

/**
 * Season posters (from show detail) + per-episode fields (from season/{n} JSON).
 * Shared by automatic resolve and manual TMDB TV picks.
 */
export async function tmdbTvSeasonAndEpisodeFields(
  tmdbTvId: number,
  detail: any,
  tvHint: ParsedVideoHint & { kind: "tv" }
): Promise<{
  seasonPosters?: { season: number; posterUrl: string }[];
  episodeTitle?: string | null;
  episodeOverview?: string | null;
  episodeStillUrl?: string | null;
  episodeAirDate?: string | null;
}> {
  const seasonPosters = tmdbTvSeasonPostersFromDetail(detail);
  const out: {
    seasonPosters?: { season: number; posterUrl: string }[];
    episodeTitle?: string | null;
    episodeOverview?: string | null;
    episodeStillUrl?: string | null;
    episodeAirDate?: string | null;
  } = {};
  if (seasonPosters.length > 0) out.seasonPosters = seasonPosters;

  const snRaw = tvHint.season;
  const enRaw = tvHint.episode;
  const sn = snRaw != null ? Number(snRaw) : NaN;
  const en = enRaw != null ? Number(enRaw) : NaN;
  let episodeTitle: string | null = tvHint.episodeTitle ?? null;
  let episodeOverview: string | null = null;
  let episodeStillUrl: string | null = null;
  let episodeAirDate: string | null = null;

  if (Number.isFinite(sn) && sn >= 0 && Number.isFinite(en) && en >= 0) {
    try {
      const sj = await tmdbTvSeasonDetailCached(tmdbTvId, Math.floor(sn));
      const ep = tmdbTvEpisodeFieldsFromSeasonJson(sj, tvHint);
      episodeTitle = ep.episodeTitle;
      episodeOverview = ep.episodeOverview ?? null;
      episodeStillUrl = ep.episodeStillUrl ?? null;
      episodeAirDate = ep.episodeAirDate ?? null;
    } catch (e) {
      if (e instanceof MetadataExternalFetchPausedError) throw e;
      /* optional */
    }
  }

  out.episodeTitle = episodeTitle;
  if (episodeOverview) out.episodeOverview = episodeOverview;
  if (episodeStillUrl) out.episodeStillUrl = episodeStillUrl;
  if (episodeAirDate) out.episodeAirDate = episodeAirDate;
  return out;
}

/** Pick best match from hint and return a normalized metadata blob for cache + clients. */
export async function resolveMetadataFromHint(
  hint: ParsedVideoHint,
  relPath: string
): Promise<Record<string, unknown>> {
  if (hint.kind === "movie" || hint.kind === "unknown") {
    const rawQ = hint.title.replace(/\s+/g, " ").trim();
    const year =
      hint.kind === "movie"
        ? hint.year
        : extractLooseYearFromTitle(rawQ);
    const q = refineFilmTitleForTmdbSearch(rawQ, hint);
    const qYearStripped =
      hint.kind === "unknown" && year != null
        ? stripLooseYearFromTitle(q)
        : q;
    const primaryTerm =
      qYearStripped.length >= 2 ? qYearStripped : q;

    async function movieSearch(term: string): Promise<TmdbMovieSummary[]> {
      return tmdbSearchMoviePreferYear(term, year);
    }

    let results = await movieSearch(primaryTerm);
    if (results.length === 0 && primaryTerm !== q)
      results = await movieSearch(q);
    if (results.length === 0 && q !== rawQ) results = await movieSearch(rawQ);
    async function tryVariants(base: string): Promise<void> {
      if (results.length > 0) return;
      const spaced = base.replace(/\s*-\s+/g, " ").replace(/\s+/g, " ").trim();
      if (spaced !== base) results = await movieSearch(spaced);
      if (results.length > 0) return;
      const col = base.replace(/\s*-\s+/g, ": ").replace(/\s+/g, " ").trim();
      if (col !== base) results = await movieSearch(col);
      if (results.length > 0) return;
      const noThe = base.replace(/^(the\s+)/i, "").trim();
      if (noThe !== base) results = await movieSearch(noThe);
      if (results.length > 0) return;
      const words = base.split(/\s+/).filter((w) => w.length > 1);
      if (words.length > 5) {
        const short = words.slice(0, 5).join(" ");
        if (short !== base) results = await movieSearch(short);
      }
      if (results.length > 0) return;
      if (base.length > 4) {
        const stripped = base
          .replace(/\s*\([^)]*\)\s*/g, " ")
          .replace(/\s+/g, " ")
          .trim();
        if (stripped !== base) results = await movieSearch(stripped);
      }
      if (results.length > 0) return;
      const alnum = base
        .replace(/[^a-zA-Z0-9\s\u00C0-\u024F]/g, " ")
        .replace(/\s+/g, " ")
        .trim();
      if (alnum.length >= 3 && alnum !== base) results = await movieSearch(alnum);
    }

    await tryVariants(q);
    if (results.length === 0) await tryVariants(rawQ);
    if (results.length === 0) await tryVariants(primaryTerm);

    const pick = pickBestMovieMatch(
      results,
      `${primaryTerm} ${q} ${rawQ}`,
      year
    );
    if (!pick) {
      return {
        source: "tmdb",
        kind: "movie",
        relPath,
        title: rawQ,
        overview: null,
        posterUrl: null,
        backdropUrl: null,
        unmatched: true,
      };
    }
    const [detail, logoUrl] = await Promise.all([
      tmdbMovieDetail(pick.id),
      tmdbPreferredLogoUrlForMovie(pick.id),
    ]);
    const genreNames = tmdbGenreNames(detail);
    const genres = genreNames.length > 0 ? genreNames.join(", ") : null;
    const collection = tmdbMovieCollectionFromDetail(detail);
    return {
      source: "tmdb",
      kind: "movie",
      relPath,
      tmdbId: pick.id,
      ...(collection ?? {}),
      title: detail.title ?? pick.title,
      year: detail.release_date
        ? Number(String(detail.release_date).slice(0, 4))
        : year ?? null,
      releaseDate: detail.release_date ?? null,
      overview: detail.overview ?? pick.overview ?? null,
      posterUrl: tmdbImageUrl(detail.poster_path ?? pick.poster_path, "w500"),
      backdropUrl: tmdbImageUrl(detail.backdrop_path ?? pick.backdrop_path, "w780"),
      runtime: detail.runtime ?? null,
      genres,
      genre: genres,
      genreNames,
      voteAverage: tmdbVoteAverage(detail),
      voteCount: tmdbVoteCount(detail),
      contentRating: tmdbMovieUsCertification(detail),
      tagline:
        typeof detail.tagline === "string" && detail.tagline.trim()
          ? detail.tagline.trim()
          : null,
      topCast: tmdbTopCast(detail, 16),
      ...tmdbCreditMetaFields(detail),
      ...(logoUrl ? { logoUrl } : {}),
    };
  }

  const tvHint = hint as Extract<ParsedVideoHint, { kind: "tv" }>;
  const relNorm = relPath.replace(/\\/g, "/");
  const yearFromPath = extractLooseYearFromTitle(relNorm);
  const yearFromTitle = extractLooseYearFromTitle(hint.title);
  const preferYear = yearFromTitle ?? yearFromPath;
  const rawTvTitle = hint.title.replace(/\s+/g, " ").trim();
  const tvSearchQuery = tvShowSearchQueryFromTitle(rawTvTitle);
  const tvMatchQuery =
    stripLooseYearFromTitle(rawTvTitle).trim() || rawTvTitle;
  let results = await tmdbSearchTvPreferYear(tvSearchQuery, preferYear);
  if (results.length === 0) {
    const noThe = tvSearchQuery.replace(/^(the\s+)/i, "").trim();
    if (noThe !== tvSearchQuery && noThe.length >= 2) {
      results = await tmdbSearchTvPreferYear(noThe, preferYear);
    }
  }
  const pick = pickBestTvMatch(results, tvMatchQuery, preferYear);
  if (!pick) {
    return {
      source: "tmdb",
      kind: "tv",
      relPath,
      title: hint.title,
      tvShowTitle: hint.title,
      overview: null,
      posterUrl: null,
      backdropUrl: null,
      season: hint.season ?? null,
      episode: hint.episode ?? null,
      episodeTitle: tvHint.episodeTitle ?? null,
      unmatched: true,
    };
  }
  const [detail, logoUrl] = await Promise.all([
    tmdbTvDetail(pick.id),
    tmdbPreferredLogoUrlForTv(pick.id),
  ]);
  const showName = detail.name ?? pick.name;
  const genreNames = tmdbGenreNames(detail);
  const genres = genreNames.length > 0 ? genreNames.join(", ") : null;

  const tvExtras = await tmdbTvSeasonAndEpisodeFields(pick.id, detail, tvHint);
  const {
    seasonPosters,
    episodeTitle,
    episodeOverview,
    episodeStillUrl,
    episodeAirDate,
  } = tvExtras;

  return {
    source: "tmdb",
    kind: "tv",
    relPath,
    tmdbId: pick.id,
    title: showName,
    tvShowTitle: showName,
    overview: detail.overview ?? pick.overview ?? null,
    posterUrl: tmdbImageUrl(detail.poster_path ?? pick.poster_path, "w500"),
    backdropUrl: tmdbImageUrl(detail.backdrop_path ?? pick.backdrop_path, "w780"),
    season: hint.season ?? null,
    episode: hint.episode ?? null,
    episodeTitle: episodeTitle ?? null,
    ...(episodeOverview ? { episodeOverview } : {}),
    ...(episodeStillUrl ? { episodeStillUrl } : {}),
    ...(episodeAirDate ? { episodeAirDate } : {}),
    genres,
    genre: genres,
    genreNames,
    voteAverage: tmdbVoteAverage(detail),
    voteCount: tmdbVoteCount(detail),
    contentRating: tmdbTvUsContentRating(detail),
    tagline:
      typeof detail.tagline === "string" && detail.tagline.trim()
        ? detail.tagline.trim()
        : null,
    topCast: tmdbTopCast(detail, 16),
    ...tmdbCreditMetaFields(detail),
    firstAirDate: detail.first_air_date ?? null,
    ...(seasonPosters != null && seasonPosters.length > 0 ? { seasonPosters } : {}),
    ...(logoUrl ? { logoUrl } : {}),
  };
}
