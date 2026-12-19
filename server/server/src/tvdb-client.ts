/**
 * TheTVDB API v4 — optional enrichment (series search + basic record).
 * Requires TVDB_API_KEY from https://thetvdb.com/api-information
 */

import {
  isMetadataExternalFetchBlocked,
  MetadataExternalFetchPausedError,
} from "./metadata-external-fetch-gate.js";
import {
  extractLooseYearFromTitle,
  stripLooseYearFromTitle,
  tvShowSearchQueryFromTitle,
} from "./parse-media-name.js";

function rethrowIfMetadataPaused(e: unknown): void {
  if (e instanceof MetadataExternalFetchPausedError) throw e;
}

let cachedToken: { token: string; exp: number } | null = null;

/** One in-flight POST /v4/login — parallel episode fetches must not login concurrently. */
let loginFlight: Promise<string> | null = null;

function apiKey(): string {
  const k = (process.env.TVDB_API_KEY ?? "").trim();
  if (!k) throw new Error("TVDB_API_KEY is not set in .env");
  return k;
}

function tvdbFetchAbortSignal(): AbortSignal | undefined {
  const raw = (process.env.TVDB_FETCH_TIMEOUT_MS ?? "").trim();
  if (raw === "0") return undefined;
  const ms =
    raw === "" ? 120_000 : Math.floor(Number(raw));
  if (!Number.isFinite(ms) || ms < 1) return AbortSignal.timeout(120_000);
  return AbortSignal.timeout(Math.min(ms, 600_000));
}

/** Same ceiling as [tvdbFetchAbortSignal] in milliseconds (for Promise.race safety nets). */
function tvdbFetchTimeoutEffectiveMs(): number {
  const raw = (process.env.TVDB_FETCH_TIMEOUT_MS ?? "").trim();
  if (raw === "0") return 180_000;
  const ms = raw === "" ? 120_000 : Math.floor(Number(raw));
  if (!Number.isFinite(ms) || ms < 1) return 120_000;
  return Math.min(600_000, ms);
}

async function login(): Promise<string> {
  if (isMetadataExternalFetchBlocked()) {
    throw new MetadataExternalFetchPausedError();
  }
  const now = Date.now() / 1000;
  if (cachedToken && cachedToken.exp > now + 60) return cachedToken.token;

  if (!loginFlight) {
    loginFlight = (async () => {
      if (isMetadataExternalFetchBlocked()) {
        throw new MetadataExternalFetchPausedError();
      }
      const t0 = Date.now() / 1000;
      const pin = (process.env.TVDB_PIN ?? "").trim();
      const r = await fetch("https://api4.thetvdb.com/v4/login", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(
          pin ? { apikey: apiKey(), pin } : { apikey: apiKey() }
        ),
        signal: tvdbFetchAbortSignal(),
      });
      if (!r.ok) {
        const t = await r.text();
        throw new Error(`TVDB login ${r.status}: ${t.slice(0, 200)}`);
      }
      const j = (await r.json()) as any;
      const token = j?.data?.token ?? j?.token;
      if (!token || typeof token !== "string") {
        throw new Error("TVDB login: unexpected response (no token)");
      }
      cachedToken = { token, exp: t0 + 28 * 24 * 3600 };
      return token;
    })().finally(() => {
      loginFlight = null;
    });
  }
  return loginFlight;
}

/** Merge caller abort (e.g. per-episode hard cap) with global TVDB fetch timeout. */
function tvdbFetchCombinedSignal(extra?: AbortSignal): AbortSignal | undefined {
  const base = tvdbFetchAbortSignal();
  if (!extra) return base;
  if (!base) return extra;
  return AbortSignal.any([extra, base]);
}

async function tvdbFetch(
  path: string,
  params: Record<string, string> = {},
  opts?: { signal?: AbortSignal }
): Promise<any> {
  if (isMetadataExternalFetchBlocked()) {
    throw new MetadataExternalFetchPausedError();
  }
  const token = await login();
  const u = new URL("https://api4.thetvdb.com/v4" + path);
  for (const [a, b] of Object.entries(params)) u.searchParams.set(a, b);
  const signal = tvdbFetchCombinedSignal(opts?.signal);
  const r = await fetch(u.toString(), {
    headers: { Authorization: `Bearer ${token}` },
    ...(signal ? { signal } : {}),
  });
  if (!r.ok) {
    const t = await r.text();
    throw new Error(`TVDB ${r.status}: ${t.slice(0, 200)}`);
  }
  return r.json();
}

export type TvdbSeriesHit = {
  tvdbId: string;
  name: string;
  slug?: string;
  /** Parsed from TVDB search `first_air_time` when present (disambiguates remakes / miniseries). */
  firstAirYear?: number;
};

/** Best-effort search; returns empty if TVDB disabled or errors. */
/** Live check for /api/diag (does not swallow errors). */
export async function tvdbProbeSeriesSearch(query: string): Promise<{
  ok: boolean;
  error?: string;
  firstName?: string;
  resultCount?: number;
  pinConfigured?: boolean;
}> {
  try {
    if (!(process.env.TVDB_API_KEY ?? "").trim()) {
      return { ok: false, error: "TVDB_API_KEY is not set" };
    }
    const pinConfigured = Boolean((process.env.TVDB_PIN ?? "").trim());
    await login();
    const j = await tvdbFetch("/search", { query, type: "series" });
    const data = j?.data;
    const n = Array.isArray(data) ? data.length : 0;
    const first = Array.isArray(data) && data[0] ? String(data[0].name ?? data[0].seriesName ?? "") : "";
    return {
      ok: n > 0,
      firstName: first || undefined,
      resultCount: n,
      pinConfigured,
      ...(n === 0 ? { error: "TVDB search returned no series hits" } : {}),
    };
  } catch (e) {
    const msg = e instanceof Error ? e.message : String(e);
    return {
      ok: false,
      error: msg,
      pinConfigured: Boolean((process.env.TVDB_PIN ?? "").trim()),
    };
  }
}

function firstAirYearFromTvdbSearchRow(row: any): number | undefined {
  const raw =
    row?.first_air_time ??
    row?.firstAirTime ??
    row?.first_aired ??
    row?.firstAired;
  if (typeof raw !== "string" || raw.length < 4) return undefined;
  const y = Number(raw.slice(0, 4));
  return Number.isFinite(y) && y >= 1870 && y <= 2100 ? y : undefined;
}

/** Raw relevance score for rematch UI ranking (higher = better). */
export function tvdbSeriesMatchScore(
  h: TvdbSeriesHit,
  searchQuery: string,
  preferYear?: number
): number {
  const q = searchQuery.toLowerCase().replace(/\s+/g, " ").trim();
  const hasY = preferYear != null && Number.isFinite(preferYear);
  const yh = hasY ? Math.floor(preferYear!) : null;
  let score = 0;
  const n = h.name.toLowerCase();
  if (hasY && yh != null && h.firstAirYear != null) {
    if (h.firstAirYear === yh) score += 400;
    else if (Math.abs(h.firstAirYear - yh) <= 1) score += 250;
    else if (Math.abs(h.firstAirYear - yh) <= 3) score += 80;
  }
  if (q.length >= 2 && n === q) score += 200;
  else if (q.length >= 4 && n.includes(q)) score += 120;
  for (const w of q.split(/\s+/)) {
    if (w.length > 2 && n.includes(w)) score += 12;
  }
  return score;
}

/** Score and sort TVDB series hits for rematch candidate lists. */
export function scoreTvdbCandidates(
  hits: TvdbSeriesHit[],
  searchQuery: string,
  preferYear?: number
): Array<{ hit: TvdbSeriesHit; score: number }> {
  const scored = hits.map((h) => ({
    hit: h,
    score: tvdbSeriesMatchScore(h, searchQuery, preferYear),
  }));
  scored.sort((a, b) => b.score - a.score);
  return scored;
}

function pickBestTvdbSeriesHit(
  hits: TvdbSeriesHit[],
  searchQuery: string,
  preferYear?: number
): TvdbSeriesHit {
  if (hits.length <= 1) return hits[0]!;

  const hasY = preferYear != null && Number.isFinite(preferYear);
  const yh = hasY ? Math.floor(preferYear!) : null;

  let pool = hits;
  if (hasY && yh != null) {
    const near = hits.filter(
      (h) =>
        h.firstAirYear != null && Math.abs(h.firstAirYear - yh) <= 1
    );
    if (near.length > 0) pool = near;
    else {
      const relaxed = hits.filter(
        (h) =>
          h.firstAirYear != null && Math.abs(h.firstAirYear - yh) <= 3
      );
      if (relaxed.length > 0) pool = relaxed;
    }
  }

  const scored = scoreTvdbCandidates(pool, searchQuery, preferYear);
  return scored[0]!.hit;
}

/**
 * TheTVDB series search with optional `(YYYY)` / tail-year disambiguation from [rawTitle].
 * Searches the bare show name; ranks hits with [pickBestTvdbSeriesHit] when a year is present.
 */
export async function tvdbSearchSeriesPreferYear(
  rawTitle: string
): Promise<TvdbSeriesHit[]> {
  const trimmed = rawTitle.replace(/\s+/g, " ").trim();
  if (trimmed.length < 2) return [];
  const preferYear = extractLooseYearFromTitle(trimmed);
  const baseTitle = tvShowSearchQueryFromTitle(trimmed);
  let hits = await tvdbSearchSeriesSafe(baseTitle);
  if (hits.length === 0 && baseTitle !== trimmed) {
    hits = await tvdbSearchSeriesSafe(trimmed);
  }
  if (hits.length <= 1) return hits;
  const ranked = pickBestTvdbSeriesHit(
    hits,
    stripLooseYearFromTitle(trimmed).trim() || baseTitle,
    preferYear
  );
  const rest = hits.filter((h) => h.tvdbId !== ranked.tvdbId);
  return [ranked, ...rest];
}

export async function tvdbSearchSeriesSafe(query: string): Promise<TvdbSeriesHit[]> {
  try {
    if (!(process.env.TVDB_API_KEY ?? "").trim()) return [];
    const j = await tvdbFetch("/search", { query, type: "series" });
    const data = j?.data;
    if (!Array.isArray(data)) return [];
    return data
      .map((row: any) => {
        const firstAirYear = firstAirYearFromTvdbSearchRow(row);
        const hit: TvdbSeriesHit = {
          tvdbId: String(row.tvdb_id ?? row.id ?? ""),
          name: String(row.name ?? row.seriesName ?? ""),
          slug: row.slug ? String(row.slug) : undefined,
        };
        if (firstAirYear != null) hit.firstAirYear = firstAirYear;
        return hit;
      })
      .filter((x: TvdbSeriesHit) => x.tvdbId && x.name);
  } catch (e) {
    rethrowIfMetadataPaused(e);
    return [];
  }
}

/** TVDB v4 artwork `image` paths → full `artworks.thetvdb.com` URL. */
export function absolutizeTvdbArtworkUrl(raw: unknown): string | null {
  if (typeof raw !== "string" || !raw.trim()) return null;
  const s = raw.trim();
  if (s.startsWith("http://") || s.startsWith("https://")) return s;
  const base = "https://artworks.thetvdb.com";
  if (s.startsWith("/")) return `${base}${s}`;
  // v4 relative paths: graphical/…, banners/seasons/…, etc.
  if (/^[a-z0-9_-]+\//i.test(s)) return `${base}/${s}`;
  return null;
}

/** TVDB v4 series artwork type: Background (1920×1080). See GET /artwork/types. */
export const TVDB_SERIES_BACKGROUND_ARTWORK_TYPE = 3;

/** TVDB v4 artwork rows use `type` as object `{ id: 3 }` or legacy number. */
export function tvdbArtworkTypeId(artworkRow: unknown): number | null {
  if (artworkRow == null || typeof artworkRow !== "object") return null;
  const t = (artworkRow as { type?: unknown }).type;
  if (t != null && typeof t === "object") {
    const id = (t as { id?: unknown }).id;
    if (id != null && Number.isFinite(Number(id))) return Math.floor(Number(id));
  }
  if (t != null && Number.isFinite(Number(t))) return Math.floor(Number(t));
  return null;
}

function pickArtworkUrl(
  arts: any[],
  preferTypes: number[],
  allowAnyFallback = true
): string | null {
  const list = [...arts].sort(
    (a, b) => Number(b?.score ?? 0) - Number(a?.score ?? 0)
  );
  for (const t of preferTypes) {
    const hit = list.find(
      (a) => tvdbArtworkTypeId(a) === t && typeof a?.image === "string"
    );
    if (hit?.image) return absolutizeTvdbArtworkUrl(String(hit.image));
  }
  if (!allowAnyFallback) return null;
  const any = list.find((a) => typeof a?.image === "string");
  return any?.image ? absolutizeTvdbArtworkUrl(String(any.image)) : null;
}

/** Clearlogo only — never fall back to fanart/poster when a series has no logo. */
function pickSeriesLogoUrl(arts: unknown[]): string | null {
  if (!Array.isArray(arts)) return null;
  return pickArtworkUrl(arts, [25, 24, 23, 5], false);
}

function seriesBackgroundImageUrl(row: unknown): string | null {
  if (!row || typeof row !== "object") return null;
  const img = (row as { image?: unknown }).image;
  if (typeof img !== "string" || !img.trim()) return null;
  return absolutizeTvdbArtworkUrl(img);
}

/** Legacy + v4 type-3 paths: `/banners/fanart/original/…`, `/backgrounds/…`. */
export function isTvdbSeriesFanartBackgroundUrl(url: unknown): boolean {
  if (typeof url !== "string" || !url.trim()) return false;
  return /\/banners\/fanart\/original\//i.test(url.trim());
}

/** TVDB v4 type-3 Background at `/banners/v4/series/{id}/backgrounds/…`. */
export function isTvdbSeriesV4BackgroundUrl(url: unknown): boolean {
  if (typeof url !== "string" || !url.trim()) return false;
  return /\/banners\/v4\/series\/\d+\/backgrounds\//i.test(url.trim());
}

/** TVDB v4 type-1 Banner at `/banners/v4/series/{id}/banners/…` (758×140-ish). */
export function isTvdbSeriesV4BannerUrl(url: unknown): boolean {
  if (typeof url !== "string" || !url.trim()) return false;
  return /\/banners\/v4\/series\/\d+\/banners\//i.test(url.trim());
}

/**
 * Series hero backdrop from a type-3 Background row.
 * Prefer fanart/original; fall back to v4 `/backgrounds/` when no fanart exists.
 */
export function pickFirstSeriesBackgroundUrl(arts: unknown[]): string | null {
  if (!Array.isArray(arts)) return null;
  let fallback: string | null = null;
  for (const a of arts) {
    if (tvdbArtworkTypeId(a) !== TVDB_SERIES_BACKGROUND_ARTWORK_TYPE) continue;
    const url = seriesBackgroundImageUrl(a);
    if (!url || !isTvdbSeriesHeroBackdropUrl(url)) continue;
    if (isTvdbSeriesFanartBackgroundUrl(url)) return url;
    fallback ??= url;
  }
  return fallback;
}

/** TVDB type-1 graphical banners (758×140) must not be stored as hero backdrops. */
export function isTvdbSeriesBannerBackdropUrl(url: unknown): boolean {
  if (typeof url !== "string" || !url.trim()) return false;
  const u = url.trim();
  if (/artworks\.thetvdb\.com\/banners\/graphical\//i.test(u)) return true;
  return isTvdbSeriesV4BannerUrl(u);
}

/**
 * TVDB type-3 Background hero URLs: fanart/original first, v4 `/backgrounds/` as fallback.
 */
export function isTvdbSeriesHeroBackdropUrl(url: unknown): boolean {
  if (typeof url !== "string" || !url.trim()) return false;
  const u = url.trim();
  if (isTvdbSeriesBannerBackdropUrl(u)) return false;
  if (!/artworks\.thetvdb\.com/i.test(u)) return false;
  if (isTvdbSeriesFanartBackgroundUrl(u)) return true;
  if (isTvdbSeriesV4BackgroundUrl(u)) return true;
  if (/\/backgrounds\/series\//i.test(u)) return true;
  return false;
}

/** Drop mis-labeled banner URLs from series backdrop fields. */
export function sanitizeTvdbSeriesBackdropUrl(url: unknown): string | null {
  if (typeof url !== "string" || !url.trim()) return null;
  const u = url.trim();
  if (isTvdbSeriesBannerBackdropUrl(u)) return null;
  if (/artworks\.thetvdb\.com/i.test(u) && !isTvdbSeriesHeroBackdropUrl(u)) return null;
  return u;
}

/** TVDB clearlogo/clearart only — not fanart, posters, or banners. */
export function isTvdbSeriesTitleLogoUrl(url: unknown): boolean {
  if (typeof url !== "string" || !url.trim()) return false;
  const u = url.trim();
  if (!/artworks\.thetvdb\.com/i.test(u)) return false;
  return /\/clearlogo\//i.test(u) || /\/clearart\//i.test(u);
}

/** Drop mis-labeled fanart/poster URLs from series logo fields. */
export function sanitizeTvdbSeriesLogoUrl(url: unknown): string | null {
  if (typeof url !== "string" || !url.trim()) return null;
  const u = url.trim();
  if (/artworks\.thetvdb\.com/i.test(u)) {
    return isTvdbSeriesTitleLogoUrl(u) ? u : null;
  }
  if (/^https?:\/\//i.test(u)) return u;
  return null;
}

/** Parse TVDB series id from artwork URLs when catalog rows omit [tvdbId]. */
export function extractTvdbSeriesIdFromArtworkUrl(raw: unknown): string | null {
  if (typeof raw !== "string" || !raw.trim()) return null;
  const m =
    /\/banners\/fanart\/original\/(\d{3,8})(?:[-.]|$)/i.exec(raw.trim()) ??
    /\/banners\/v4\/series\/(\d{3,8})\//i.exec(raw.trim()) ??
    /\/(?:banners\/(?:graphical|posters|fanart|seasons)|backgrounds\/series)\/(\d{3,8})(?:[-/_.]|$)/i.exec(
      raw.trim()
    ) ??
    /\/banners\/episodes\/(\d{3,7})\//i.exec(raw.trim());
  if (!m?.[1]) return null;
  return m[1]!;
}

/** Parse artwork rows from `GET /series/{id}/artworks`. */
export function artworksFromSeriesArtworksPayload(j: unknown): unknown[] {
  if (j == null || typeof j !== "object") return [];
  const data = (j as { data?: unknown }).data;
  if (Array.isArray(data)) return data;
  if (data != null && typeof data === "object") {
    const arts = (data as { artworks?: unknown }).artworks;
    if (Array.isArray(arts)) return arts;
    return seasonArtworksFromExtended(data);
  }
  return [];
}

async function fetchTvdbSeriesBackgroundFromArtworksEndpoint(
  seriesId: string
): Promise<string | null> {
  const id = String(seriesId).trim();
  if (!id) return null;
  try {
    const j = await tvdbFetch(`/series/${encodeURIComponent(id)}/artworks`, {});
    return pickFirstSeriesBackgroundUrl(artworksFromSeriesArtworksPayload(j));
  } catch (e) {
    rethrowIfMetadataPaused(e);
    return null;
  }
}

/**
 * Series hero backdrop: first type-3 Background in array order.
 * `/series/{id}/extended` often omits backgrounds — fall back to `/artworks`.
 */
export async function resolveTvdbSeriesBackgroundUrl(
  seriesId: string,
  extendedData: unknown
): Promise<string | null> {
  const fromExtended = sanitizeTvdbSeriesBackdropUrl(
    pickFirstSeriesBackgroundUrl(seasonArtworksFromExtended(extendedData))
  );
  if (fromExtended) return fromExtended;
  return sanitizeTvdbSeriesBackdropUrl(
    await fetchTvdbSeriesBackgroundFromArtworksEndpoint(seriesId)
  );
}

export type TvdbResolvedSeries = {
  tvdbId: string;
  name: string;
  posterUrl: string | null;
  backdropUrl: string | null;
  overview: string | null;
  logoUrl: string | null;
};

function parseTvdbSeriesExtendedJson(
  seriesId: string,
  j: any
): TvdbResolvedSeries | null {
  const data = j?.data;
  const name = String(data?.name ?? "").trim();
  if (!name) return null;
  const overview =
    data?.overview != null && String(data.overview).trim()
      ? String(data.overview)
      : null;
  const arts = seasonArtworksFromExtended(data);
  const posterUrl = pickArtworkUrl(arts, [14, 2, 22]);
  const backdropUrl = sanitizeTvdbSeriesBackdropUrl(
    pickFirstSeriesBackgroundUrl(arts)
  );
  const logoUrl = sanitizeTvdbSeriesLogoUrl(pickSeriesLogoUrl(arts));
  const fallbackPoster =
    typeof data?.image === "string"
      ? absolutizeTvdbArtworkUrl(data.image)
      : null;
  return {
    tvdbId: seriesId,
    name,
    posterUrl: posterUrl ?? fallbackPoster,
    backdropUrl,
    overview,
    logoUrl,
  };
}

/**
 * One `GET /series/{id}/extended` — pair with [tvdbSeasonPosterUrls] using `extendedJson`
 * to avoid fetching extended twice during apply.
 */
export async function tvdbLoadSeriesExtended(
  seriesId: string
): Promise<{ resolved: TvdbResolvedSeries; raw: any } | null> {
  const id = String(seriesId).trim();
  if (!id || !(process.env.TVDB_API_KEY ?? "").trim()) return null;
  try {
    const j = await tvdbFetch(
      `/series/${encodeURIComponent(id)}/extended`,
      {}
    );
    const parsed = parseTvdbSeriesExtendedJson(id, j);
    if (!parsed) return null;
    const backdropUrl = await resolveTvdbSeriesBackgroundUrl(id, j?.data);
    const resolved =
      backdropUrl !== parsed.backdropUrl ? { ...parsed, backdropUrl } : parsed;
    return { resolved, raw: j };
  } catch (e) {
    rethrowIfMetadataPaused(e);
    return null;
  }
}

/** Extended series record by numeric/string TVDB id (for manual metadata picks). */
export async function tvdbResolveSeriesById(
  seriesId: string
): Promise<TvdbResolvedSeries | null> {
  const bundle = await tvdbLoadSeriesExtended(seriesId);
  return bundle?.resolved ?? null;
}

export async function tvdbResolveSeriesBest(
  query: string,
  preferYear?: number
): Promise<{
  tvdbId: string;
  name: string;
  posterUrl: string | null;
  backdropUrl: string | null;
  overview: string | null;
  logoUrl: string | null;
} | null> {
  const trimmed = query.replace(/\s+/g, " ").trim();
  const preferFromQuery = extractLooseYearFromTitle(trimmed);
  const effectivePreferYear = preferYear ?? preferFromQuery;
  const searchQ = tvShowSearchQueryFromTitle(trimmed);
  const hits = await tvdbSearchSeriesSafe(searchQ);
  if (!hits.length) return null;
  const pick = pickBestTvdbSeriesHit(
    hits,
    stripLooseYearFromTitle(trimmed).trim() || searchQ,
    effectivePreferYear
  );
  const id = pick.tvdbId;
  try {
    const j = await tvdbFetch(`/series/${id}/extended`, {});
    const parsed = parseTvdbSeriesExtendedJson(id, j);
    if (!parsed) {
      return {
        tvdbId: id,
        name: pick.name,
        posterUrl: null,
        backdropUrl: null,
        overview: null,
        logoUrl: null,
      };
    }
    const backdropUrl = await resolveTvdbSeriesBackgroundUrl(id, j?.data);
    return {
      ...parsed,
      name: parsed.name || pick.name,
      backdropUrl,
    };
  } catch (e) {
    rethrowIfMetadataPaused(e);
    return {
      tvdbId: id,
      name: pick.name,
      posterUrl: null,
      backdropUrl: null,
      overview: null,
      logoUrl: null,
    };
  }
}

function absolutizeTvdbEpisodeImage(raw: unknown): string | null {
  return absolutizeTvdbArtworkUrl(raw);
}

export type TvdbEpisodeDetails = {
  name: string | null;
  overview: string | null;
  image: string | null;
  /** `YYYY-MM-DD` when TheTVDB provides `aired` / `firstAired` / `first_aired`. */
  aired: string | null;
};

/** Stable key for `(season, episode)` lookups (TheTVDB default season type lists). */
export function tvdbEpisodeLookupKey(season: number, episode: number): string {
  return `${Math.floor(season)}_${Math.floor(episode)}`;
}

function tvdbEpisodeDetailsFromBaseRecord(row: any): TvdbEpisodeDetails | null {
  const nameRaw = typeof row?.name === "string" ? row.name.trim() : "";
  const name = nameRaw.length >= 1 ? nameRaw : null;
  const overviewRaw =
    typeof row?.overview === "string" ? row.overview.trim() : "";
  const overview = overviewRaw.length >= 1 ? overviewRaw : null;
  const image =
    absolutizeTvdbEpisodeImage(row?.image) ??
    absolutizeTvdbEpisodeImage(row?.filename) ??
    absolutizeTvdbEpisodeImage(row?.thumbnail);
  const airRaw =
    (typeof row?.aired === "string" && row.aired.trim()) ||
    (typeof row?.firstAired === "string" && row.firstAired.trim()) ||
    (typeof row?.first_aired === "string" && row.first_aired.trim()) ||
    "";
  let aired: string | null = null;
  if (airRaw.length >= 10) {
    const head = airRaw.slice(0, 10);
    if (/^\d{4}-\d{2}-\d{2}$/.test(head)) aired = head;
  }
  const det: TvdbEpisodeDetails = { name, overview, image, aired };
  if (!det.name && !det.overview && !det.image) return null;
  return det;
}

const TVDB_SEASON_POSTER_CONCURRENCY = (() => {
  const raw = (process.env.TVDB_SEASON_POSTER_CONCURRENCY ?? "").trim();
  const n = raw === "" ? 4 : Number(raw);
  if (!Number.isFinite(n) || n < 1) return 4;
  return Math.min(12, Math.floor(n));
})();

const TVDB_EPISODE_APPLY_CONCURRENCY = (() => {
  const raw = (process.env.TVDB_EPISODE_APPLY_CONCURRENCY ?? "").trim();
  /** Default 4: episode list + TVDB throttling; raise with TVDB_EPISODE_INFLIGHT_CAP. */
  const n = raw === "" ? 4 : Number(raw);
  if (!Number.isFinite(n) || n < 1) return 4;
  return Math.min(16, Math.floor(n));
})();

/** Caps parallel episode-detail fetches (in addition to [TVDB_EPISODE_APPLY_CONCURRENCY]). */
const TVDB_EPISODE_INFLIGHT_CAP = (() => {
  const raw = (process.env.TVDB_EPISODE_INFLIGHT_CAP ?? "").trim();
  const n = raw === "" ? 4 : Math.floor(Number(raw));
  if (!Number.isFinite(n) || n < 1) return 4;
  return Math.min(16, n);
})();

/** Sub-batch size inside each progress chunk (smaller = less blast radius if the pool stalls). */
const TVDB_EPISODE_SUB_BATCH = (() => {
  const raw = (process.env.TVDB_EPISODE_SUB_BATCH ?? "").trim();
  const n = raw === "" ? 10 : Math.floor(Number(raw));
  if (!Number.isFinite(n) || n < 2) return 10;
  return Math.min(24, n);
})();

/** Hard cap per episode HTTP (Promise.race); AbortSignal alone can still hang on bad sockets. */
const TVDB_EPISODE_FETCH_HARD_TIMEOUT_MS = (() => {
  const raw = (process.env.TVDB_EPISODE_FETCH_HARD_TIMEOUT_MS ?? "").trim();
  const n = raw === "" ? 28_000 : Math.floor(Number(raw));
  if (!Number.isFinite(n) || n < 5_000) return 28_000;
  return Math.min(120_000, n);
})();

/** Pause between episode-fetch chunks to reduce 429 / throttling (0 = off). */
const TVDB_EPISODE_CHUNK_GAP_MS = (() => {
  const raw = (process.env.TVDB_EPISODE_CHUNK_GAP_MS ?? "").trim();
  if (raw === "0") return 0;
  const n = raw === "" ? 150 : Math.floor(Number(raw));
  if (!Number.isFinite(n) || n < 0) return 150;
  return Math.min(3000, n);
})();

/** When missing episode pairs ≥ this count, paginate `/episodes/default` first (few HTTP calls) instead of only per-pair filters (many calls, TVDB-throttle prone). Set very high (e.g. 99999) to disable. */
const TVDB_EPISODE_LIST_PREFETCH_MIN = (() => {
  const raw = (process.env.TVDB_EPISODE_LIST_PREFETCH_MIN ?? "").trim();
  const n = raw === "" ? 28 : Math.floor(Number(raw));
  if (!Number.isFinite(n) || n < 0) return 28;
  return Math.min(99_999, n);
})();

const TVDB_EPISODE_LIST_PAGE_GAP_MS = (() => {
  const raw = (process.env.TVDB_EPISODE_LIST_PAGE_GAP_MS ?? "").trim();
  if (raw === "0") return 0;
  const n = raw === "" ? 80 : Math.floor(Number(raw));
  if (!Number.isFinite(n) || n < 0) return 80;
  return Math.min(3000, n);
})();

/** After list prefetch, when ≤ this many pairs remain, paginate `/episodes/default?season=` before filtered pair calls (cheap fix for stubborn tail keys). Set 0 to skip. */
const TVDB_EPISODE_PAIR_TAIL_SEASON_PASS_MAX = (() => {
  const raw = (process.env.TVDB_EPISODE_PAIR_TAIL_SEASON_PASS_MAX ?? "").trim();
  if (raw === "0") return 0;
  const n = raw === "" ? 48 : Math.floor(Number(raw));
  if (!Number.isFinite(n) || n < 0) return 48;
  return Math.min(200, n);
})();

/** When ≤ this many pairs still need filtered fetches, run them one-at-a-time (avoids parallel tail stalls). Set 0 to always use the pool. */
const TVDB_EPISODE_PAIR_TAIL_SEQUENTIAL_MAX = (() => {
  const raw = (process.env.TVDB_EPISODE_PAIR_TAIL_SEQUENTIAL_MAX ?? "").trim();
  if (raw === "0") return 0;
  const n = raw === "" ? 32 : Math.floor(Number(raw));
  if (!Number.isFinite(n) || n < 0) return 32;
  return Math.min(200, n);
})();

function delay(ms: number): Promise<void> {
  return ms <= 0 ? Promise.resolve() : new Promise((r) => setTimeout(r, ms));
}

function tvdbEpisodeApplyDiagEnabled(): boolean {
  return (process.env.TVDB_EPISODE_APPLY_LOG ?? "").trim() === "1";
}

async function tvdbEpisodeDetailsSafeWithHardTimeout(
  seriesId: string,
  sn: number,
  en: number
): Promise<TvdbEpisodeDetails | null> {
  const hard = TVDB_EPISODE_FETCH_HARD_TIMEOUT_MS;
  /** Outer await must exceed per-request abort + JSON work, but still bound zombie sockets. */
  const outerMs = Math.min(
    180_000,
    Math.max(hard + 5_000, tvdbFetchTimeoutEffectiveMs() + 3_000)
  );
  const ac = new AbortController();
  const t = setTimeout(() => ac.abort(), hard);
  try {
    const inner = tvdbEpisodeDetailsSafe(seriesId, sn, en, {
      signal: ac.signal,
    });
    return await Promise.race([
      inner,
      delay(outerMs).then(() => null as TvdbEpisodeDetails | null),
    ]);
  } finally {
    clearTimeout(t);
    try {
      ac.abort();
    } catch {
      /* ignore */
    }
  }
}

async function runTvdbPool<T, R>(
  items: readonly T[],
  concurrency: number,
  worker: (item: T, index: number) => Promise<R>
): Promise<R[]> {
  const results: R[] = new Array(items.length);
  let next = 0;
  async function oneWorker() {
    for (;;) {
      const i = next++;
      if (i >= items.length) break;
      results[i] = await worker(items[i]!, i);
    }
  }
  const workers = Math.min(
    Math.max(1, concurrency),
    Math.max(1, items.length)
  );
  await Promise.all(Array.from({ length: workers }, () => oneWorker()));
  return results;
}

/**
 * Paginates `GET /series/{id}/episodes/default` (TVDB v4) and builds a lookup of
 * episode fields keyed by [tvdbEpisodeLookupKey](season, episode). Prefer
 * [tvdbBuildEpisodesLookupForPairs] for bulk apply when paths already identify
 * specific episodes — full pagination can be very slow on long-running series.
 */
export async function tvdbBuildDefaultEpisodesLookup(
  seriesId: string
): Promise<Map<string, TvdbEpisodeDetails>> {
  const out = new Map<string, TvdbEpisodeDetails>();
  const id = String(seriesId).trim();
  if (!id || !(process.env.TVDB_API_KEY ?? "").trim()) return out;

  const maxPagesRaw = (process.env.TVDB_EPISODES_LIST_MAX_PAGES ?? "").trim();
  const parsedMax = Math.floor(Number(maxPagesRaw) || 0);
  const maxPages =
    maxPagesRaw === "" || !Number.isFinite(parsedMax) || parsedMax < 1
      ? 250
      : Math.min(500, parsedMax);

  for (let page = 0; page < maxPages; page++) {
    try {
      const j = await tvdbFetch(
        `/series/${encodeURIComponent(id)}/episodes/default`,
        { page: String(page) }
      );
      const eps = j?.data?.episodes;
      if (!Array.isArray(eps) || eps.length === 0) {
        break;
      }
      for (const row of eps) {
        const snRaw = row?.seasonNumber;
        const enRaw = row?.number;
        const sn = typeof snRaw === "number" ? snRaw : Number(snRaw);
        const en = typeof enRaw === "number" ? enRaw : Number(enRaw);
        if (!Number.isFinite(sn) || !Number.isFinite(en)) continue;
        const snI = Math.floor(sn);
        const enI = Math.floor(en);
        if (snI < 0 || enI < 0) continue;
        const det = tvdbEpisodeDetailsFromBaseRecord(row);
        if (!det) continue;
        const k = tvdbEpisodeLookupKey(snI, enI);
        if (!out.has(k)) {
          out.set(k, det);
        }
      }
    } catch {
      break;
    }
  }

  return out;
}

/**
 * Episode row from TheTVDB v4 `/series/{id}/episodes/default` (title, synopsis, still).
 */
export async function tvdbEpisodeDetailsSafe(
  seriesId: string,
  season: number,
  episode: number,
  opts?: { signal?: AbortSignal }
): Promise<TvdbEpisodeDetails | null> {
  const id = String(seriesId).trim();
  if (!id || !(process.env.TVDB_API_KEY ?? "").trim()) return null;
  if (!Number.isFinite(season) || !Number.isFinite(episode)) return null;
  const sn = Math.floor(season);
  const en = Math.floor(episode);
  if (sn < 0 || en < 0) return null;
  try {
    const j = await tvdbFetch(
      `/series/${encodeURIComponent(id)}/episodes/default`,
      {
        page: "0",
        season: String(sn),
        episodeNumber: String(en),
      },
      opts?.signal ? { signal: opts.signal } : undefined
    );
    const eps = j?.data?.episodes;
    if (!Array.isArray(eps) || eps.length === 0) return null;
    const row = eps[0];
    return tvdbEpisodeDetailsFromBaseRecord(row);
  } catch {
    return null;
  }
}

function tvdbEpisodeDetailsIsUseful(d: TvdbEpisodeDetails | null): boolean {
  return Boolean(
    d &&
      ((d.name && d.name.trim()) ||
        (d.overview && d.overview.trim()) ||
        (d.image && d.image.trim()))
  );
}

/**
 * Paginates unfiltered `/series/{id}/episodes/default` until every key in
 * `requiredKeys` has a useful row in `out`, or pages are exhausted.
 * Only writes keys present in `requiredKeys` to avoid a full-series map.
 */
async function tvdbPaginateDefaultEpisodesForRequiredKeys(
  seriesId: string,
  requiredKeys: ReadonlySet<string>,
  out: Map<string, TvdbEpisodeDetails>,
  opts?: {
    onProgress?: (satisfied: number, totalKeys: number, detail?: string) => void;
  }
): Promise<void> {
  const id = String(seriesId).trim();
  if (!id || !(process.env.TVDB_API_KEY ?? "").trim()) return;
  const totalKeys = requiredKeys.size;
  if (totalKeys === 0) return;

  const maxPagesRaw = (process.env.TVDB_EPISODES_LIST_MAX_PAGES ?? "").trim();
  const parsedMax = Math.floor(Number(maxPagesRaw) || 0);
  const maxPages =
    maxPagesRaw === "" || !Number.isFinite(parsedMax) || parsedMax < 1
      ? 250
      : Math.min(500, parsedMax);

  const satisfiedCount = (): number => {
    let c = 0;
    for (const k of requiredKeys) {
      if (tvdbEpisodeDetailsIsUseful(out.get(k) ?? null)) c++;
    }
    return c;
  };

  for (let page = 0; page < maxPages; page++) {
    if (satisfiedCount() >= totalKeys) break;
    try {
      const j = await tvdbFetch(
        `/series/${encodeURIComponent(id)}/episodes/default`,
        { page: String(page) }
      );
      const eps = j?.data?.episodes;
      if (!Array.isArray(eps) || eps.length === 0) break;

      for (const row of eps) {
        const snRaw = row?.seasonNumber;
        const enRaw = row?.number;
        const sn = typeof snRaw === "number" ? snRaw : Number(snRaw);
        const en = typeof enRaw === "number" ? enRaw : Number(enRaw);
        if (!Number.isFinite(sn) || !Number.isFinite(en)) continue;
        const snI = Math.floor(sn);
        const enI = Math.floor(en);
        if (snI < 0 || enI < 0) continue;
        const k = tvdbEpisodeLookupKey(snI, enI);
        if (!requiredKeys.has(k)) continue;
        const det = tvdbEpisodeDetailsFromBaseRecord(row);
        if (!det) continue;
        if (!out.has(k)) out.set(k, det);
      }
      opts?.onProgress?.(
        satisfiedCount(),
        totalKeys,
        `list page ${page + 1}`
      );
    } catch {
      break;
    }
    if (
      page + 1 < maxPages &&
      satisfiedCount() < totalKeys &&
      TVDB_EPISODE_LIST_PAGE_GAP_MS > 0
    ) {
      await delay(TVDB_EPISODE_LIST_PAGE_GAP_MS);
    }
  }
}

/**
 * For a small tail of missing keys, walk `/episodes/default?season=&page=` (fewer
 * heavy filtered calls than season+episodeNumber for each row).
 */
async function tvdbAugmentTailFromSeasonEpisodePages(
  seriesId: string,
  remaining: readonly { season: number; episode: number }[],
  requiredKeys: ReadonlySet<string>,
  out: Map<string, TvdbEpisodeDetails>,
  opts?: { onProgress?: (detail: string) => void }
): Promise<void> {
  const id = String(seriesId).trim();
  if (!id || !(process.env.TVDB_API_KEY ?? "").trim()) return;

  const keysBySeason = new Map<number, string[]>();
  for (const p of remaining) {
    const sn = Math.floor(p.season);
    const k = tvdbEpisodeLookupKey(p.season, p.episode);
    const arr = keysBySeason.get(sn) ?? [];
    if (!arr.includes(k)) arr.push(k);
    keysBySeason.set(sn, arr);
  }

  const seasons = [...keysBySeason.keys()].sort((a, b) => a - b);

  const seasonSatisfied = (sn: number): boolean => {
    for (const k of keysBySeason.get(sn) ?? []) {
      if (!tvdbEpisodeDetailsIsUseful(out.get(k) ?? null)) return false;
    }
    return true;
  };

  for (const sn of seasons) {
    if (seasonSatisfied(sn)) continue;
    opts?.onProgress?.(`tail list season ${sn}…`);
    let emptyPages = 0;
    for (let page = 0; page < 50; page++) {
      if (seasonSatisfied(sn)) break;
      try {
        const j = await tvdbFetch(
          `/series/${encodeURIComponent(id)}/episodes/default`,
          { page: String(page), season: String(sn) }
        );
        const eps = j?.data?.episodes;
        if (!Array.isArray(eps) || eps.length === 0) {
          emptyPages++;
          if (emptyPages >= 2) break;
          continue;
        }
        emptyPages = 0;
        for (const row of eps) {
          const snRaw = row?.seasonNumber;
          const enRaw = row?.number;
          const sN = typeof snRaw === "number" ? snRaw : Number(snRaw);
          const eN = typeof enRaw === "number" ? enRaw : Number(enRaw);
          if (!Number.isFinite(sN) || !Number.isFinite(eN)) continue;
          const snI = Math.floor(sN);
          const enI = Math.floor(eN);
          if (snI < 0 || enI < 0) continue;
          const k = tvdbEpisodeLookupKey(snI, enI);
          if (!requiredKeys.has(k)) continue;
          const det = tvdbEpisodeDetailsFromBaseRecord(row);
          if (!det) continue;
          if (!out.has(k)) out.set(k, det);
        }
        opts?.onProgress?.(`tail list season ${sn} page ${page + 1}`);
      } catch {
        break;
      }
      if (TVDB_EPISODE_LIST_PAGE_GAP_MS > 0) {
        await delay(TVDB_EPISODE_LIST_PAGE_GAP_MS);
      }
    }
  }
}

export type TvdbEpisodesLookupProgress = (
  completed: number,
  total: number,
  /** e.g. `batch 241–288` while a chunk is in flight */
  detail?: string
) => void;

/**
 * Fetches TVDB episode rows for the given (season, episode) pairs.
 * When there are many missing keys, paginates unfiltered `/episodes/default` first
 * (few requests, fills most episodes), then uses filtered per-pair calls only for
 * gaps (sparse rows, wrong season types, etc.).
 */
export async function tvdbBuildEpisodesLookupForPairs(
  seriesId: string,
  pairs: ReadonlyArray<{ season: number; episode: number }>,
  opts?: { onChunkProgress?: TvdbEpisodesLookupProgress }
): Promise<Map<string, TvdbEpisodeDetails>> {
  const out = new Map<string, TvdbEpisodeDetails>();
  const id = String(seriesId).trim();
  if (!id || !(process.env.TVDB_API_KEY ?? "").trim()) return out;

  const uniq = new Map<string, { season: number; episode: number }>();
  for (const p of pairs) {
    const sn = Math.floor(Number(p.season));
    const en = Math.floor(Number(p.episode));
    if (!Number.isFinite(sn) || !Number.isFinite(en) || sn < 0 || en < 0) {
      continue;
    }
    const k = tvdbEpisodeLookupKey(sn, en);
    if (!uniq.has(k)) uniq.set(k, { season: sn, episode: en });
  }
  const list = [...uniq.values()];
  if (list.length === 0) return out;

  const requiredKeys = new Set(
    list.map((p) => tvdbEpisodeLookupKey(p.season, p.episode))
  );
  const total = list.length;

  const satisfiedCount = (): number => {
    let c = 0;
    for (const k of requiredKeys) {
      if (tvdbEpisodeDetailsIsUseful(out.get(k) ?? null)) c++;
    }
    return c;
  };

  if (list.length >= TVDB_EPISODE_LIST_PREFETCH_MIN) {
    await tvdbPaginateDefaultEpisodesForRequiredKeys(id, requiredKeys, out, {
      onProgress: (sat, keys, detail) =>
        opts?.onChunkProgress?.(sat, total, detail),
    });
  }

  let remaining = list.filter((p) => {
    const k = tvdbEpisodeLookupKey(p.season, p.episode);
    return !tvdbEpisodeDetailsIsUseful(out.get(k) ?? null);
  });

  if (
    remaining.length > 0 &&
    TVDB_EPISODE_PAIR_TAIL_SEASON_PASS_MAX > 0 &&
    remaining.length <= TVDB_EPISODE_PAIR_TAIL_SEASON_PASS_MAX
  ) {
    await tvdbAugmentTailFromSeasonEpisodePages(
      id,
      remaining,
      requiredKeys,
      out,
      {
        onProgress: (detail) =>
          opts?.onChunkProgress?.(satisfiedCount(), total, detail),
      }
    );
    remaining = list.filter((p) => {
      const k = tvdbEpisodeLookupKey(p.season, p.episode);
      return !tvdbEpisodeDetailsIsUseful(out.get(k) ?? null);
    });
  }

  if (remaining.length === 0) {
    opts?.onChunkProgress?.(total, total);
    return out;
  }

  const chunkRaw = (process.env.TVDB_EPISODE_APPLY_CHUNK ?? "").trim();
  const chunkParsed = Math.floor(Number(chunkRaw) || 0);
  const chunkSize =
    chunkRaw === "" || !Number.isFinite(chunkParsed) || chunkParsed < 1
      ? 24
      : Math.min(120, Math.max(8, chunkParsed));

  const episodicConcurrency = Math.min(
    TVDB_EPISODE_APPLY_CONCURRENCY,
    TVDB_EPISODE_INFLIGHT_CAP
  );
  const diag = tvdbEpisodeApplyDiagEnabled();

  if (
    TVDB_EPISODE_PAIR_TAIL_SEQUENTIAL_MAX > 0 &&
    remaining.length <= TVDB_EPISODE_PAIR_TAIL_SEQUENTIAL_MAX
  ) {
    for (let idx = 0; idx < remaining.length; idx++) {
      const { season: sn, episode: en } = remaining[idx]!;
      opts?.onChunkProgress?.(
        satisfiedCount(),
        total,
        `pair ${idx + 1}/${remaining.length} serial S${sn}E${en}`
      );
      const subT0 = Date.now();
      const det = await tvdbEpisodeDetailsSafeWithHardTimeout(id, sn, en);
      const subMs = Date.now() - subT0;
      if (diag || subMs > 45_000) {
        console.warn(
          `[Home Cinema] TVDB episode serial series=${id} S${sn}E${en} in ${subMs}ms`
        );
      }
      if (tvdbEpisodeDetailsIsUseful(det) && det) {
        out.set(tvdbEpisodeLookupKey(sn, en), det);
      }
      opts?.onChunkProgress?.(satisfiedCount(), total);
    }
    opts?.onChunkProgress?.(satisfiedCount(), total);
    return out;
  }

  const remainTotal = remaining.length;
  for (let i = 0; i < remaining.length; i += chunkSize) {
    const slice = remaining.slice(i, i + chunkSize);
    const batchEnd = Math.min(i + slice.length, remainTotal);
    opts?.onChunkProgress?.(
      satisfiedCount(),
      total,
      `pair ${i + 1}–${batchEnd} of ${remainTotal} remaining`
    );
    const chunkT0 = Date.now();
    for (let j = 0; j < slice.length; j += TVDB_EPISODE_SUB_BATCH) {
      const sub = slice.slice(j, j + TVDB_EPISODE_SUB_BATCH);
      const subT0 = Date.now();
      const absFrom = i + j + 1;
      const absTo = i + j + sub.length;
      if (diag) {
        console.info(
          `[Home Cinema] TVDB episode sub-batch series=${id} pair-rows ${absFrom}–${absTo} of ${remainTotal} remain (conc=${episodicConcurrency})`
        );
      }
      const rows = await runTvdbPool(
        sub,
        episodicConcurrency,
        async ({ season: sn, episode: en }) => {
          const det = await tvdbEpisodeDetailsSafeWithHardTimeout(id, sn, en);
          return { key: tvdbEpisodeLookupKey(sn, en), det };
        }
      );
      for (const row of rows) {
        if (
          row &&
          tvdbEpisodeDetailsIsUseful(row.det) &&
          row.det != null
        ) {
          out.set(row.key, row.det);
        }
      }
      const subMs = Date.now() - subT0;
      if (diag || subMs > 45_000) {
        console.warn(
          `[Home Cinema] TVDB episode sub-batch done series=${id} pair-rows ${absFrom}–${absTo} in ${subMs}ms`
        );
      }
      opts?.onChunkProgress?.(satisfiedCount(), total);
    }
    opts?.onChunkProgress?.(satisfiedCount(), total);
    const chunkMs = Date.now() - chunkT0;
    if (diag || chunkMs > 120_000) {
      console.warn(
        `[Home Cinema] TVDB episode chunk done series=${id} pair ${i + 1}–${batchEnd} / ${remainTotal} remain in ${chunkMs}ms`
      );
    }
    if (i + slice.length < remainTotal) {
      await delay(TVDB_EPISODE_CHUNK_GAP_MS);
    }
  }
  opts?.onChunkProgress?.(satisfiedCount(), total);
  return out;
}

/** One-shot episode title (TheTVDB v4); prefer [tvdbEpisodeDetailsSafe] when you need overview/still. */
export async function tvdbEpisodeTitleSafe(
  seriesId: string,
  season: number,
  episode: number
): Promise<string | null> {
  const det = await tvdbEpisodeDetailsSafe(seriesId, season, episode);
  return det?.name ?? null;
}

function normalizeEpisodeTitleForMatch(raw: string): string {
  return raw
    .replace(/\.[^.]+$/, "")
    .replace(/[._]+/g, " ")
    .replace(/\s+/g, " ")
    .trim()
    .toLowerCase();
}

const seasonEpisodesByTitleCache = new Map<
  string,
  Map<string, { episode: number; details: TvdbEpisodeDetails }>
>();

/**
 * Match a specials / season-0 episode by title against TheTVDB episode list (bounded pages).
 */
export async function tvdbFindEpisodeByTitleInSeason(
  seriesId: string,
  season: number,
  titleHint: string
): Promise<{ episode: number; details: TvdbEpisodeDetails } | null> {
  const id = String(seriesId).trim();
  const want = normalizeEpisodeTitleForMatch(titleHint);
  if (!id || !want || want.length < 2) return null;
  if (!(process.env.TVDB_API_KEY ?? "").trim()) return null;
  const sn = Math.floor(season);
  if (!Number.isFinite(sn) || sn < 0) return null;

  const cacheKey = `${id}:s${sn}`;
  let byTitle = seasonEpisodesByTitleCache.get(cacheKey);
  if (!byTitle) {
    byTitle = new Map();
    seasonEpisodesByTitleCache.set(cacheKey, byTitle);
    const maxPages = 8;
    for (let page = 0; page < maxPages; page++) {
      try {
        const j = await tvdbFetch(
          `/series/${encodeURIComponent(id)}/episodes/default`,
          { page: String(page), season: String(sn) }
        );
        const eps = j?.data?.episodes;
        if (!Array.isArray(eps) || eps.length === 0) break;
        for (const row of eps) {
          const enRaw = row?.number;
          const en = typeof enRaw === "number" ? enRaw : Number(enRaw);
          if (!Number.isFinite(en) || en < 0) continue;
          const det = tvdbEpisodeDetailsFromBaseRecord(row);
          if (!det?.name?.trim()) continue;
          const nk = normalizeEpisodeTitleForMatch(det.name);
          if (nk.length >= 2 && !byTitle.has(nk)) {
            byTitle.set(nk, {
              episode: Math.floor(en),
              details: det,
            });
          }
        }
      } catch {
        break;
      }
    }
  }

  const exact = byTitle.get(want);
  if (exact) return exact;

  for (const [nk, hit] of byTitle) {
    if (nk.includes(want) || want.includes(nk)) return hit;
  }
  return null;
}

/** Test-only: clear title-match cache between unit tests. */
export function resetTvdbEpisodeTitleCacheForTests(): void {
  seasonEpisodesByTitleCache.clear();
}

/** Season extended JSON uses `artwork`; series extended uses `artworks`. */
export function seasonArtworksFromExtended(data: unknown): any[] {
  if (data == null || typeof data !== "object") return [];
  const d = data as Record<string, unknown>;
  const art = d["artwork"];
  if (Array.isArray(art)) return art;
  const arts = d["artworks"];
  if (Array.isArray(arts)) return arts;
  return [];
}

/** Pick season poster URL from `/seasons/{id}/extended` payload. */
export function seasonPosterUrlFromExtended(seasonExtended: unknown): string | null {
  if (seasonExtended == null || typeof seasonExtended !== "object") return null;
  const data = (seasonExtended as { data?: unknown }).data ?? seasonExtended;
  const arts = seasonArtworksFromExtended(data);
  const fromArt =
    pickArtworkUrl(arts, [7, 6, 2, 14]) ??
    pickArtworkUrl(arts, [8, 14, 2]);
  if (fromArt) return fromArt;
  if (data != null && typeof data === "object") {
    const image = (data as Record<string, unknown>)["image"];
    return absolutizeTvdbArtworkUrl(image);
  }
  return null;
}

/** TVDB v4 season list entries use `type` as object `{ id: 1 }` or legacy number. */
export function tvdbSeasonEntryTypeId(seasonRow: unknown): number | null {
  if (seasonRow == null || typeof seasonRow !== "object") return null;
  const t = (seasonRow as { type?: unknown }).type;
  if (t != null && typeof t === "object") {
    const id = (t as { id?: unknown }).id;
    if (id != null && Number.isFinite(Number(id))) return Math.floor(Number(id));
  }
  if (t != null && Number.isFinite(Number(t))) return Math.floor(Number(t));
  return null;
}

/** Prefer aired-order season rows when the extended list includes DVD duplicates. */
export function tvdbOfficialSeasonRows(seasons: unknown): any[] {
  if (!Array.isArray(seasons)) return [];
  const candidates = seasons.filter((s: any) => {
    const typeId = tvdbSeasonEntryTypeId(s);
    return (
      (typeId === 1 || typeId === 2) &&
      s?.id != null &&
      Number.isFinite(Number(s.number)) &&
      Number(s.number) >= 0
    );
  });
  const byNumber = new Map<number, any>();
  for (const s of candidates) {
    const sn = Math.floor(Number(s.number));
    const typeId = tvdbSeasonEntryTypeId(s) ?? 99;
    const prev = byNumber.get(sn);
    const prevType = prev != null ? tvdbSeasonEntryTypeId(prev) ?? 99 : 99;
    if (!prev || prevType > typeId) byNumber.set(sn, s);
  }
  return [...byNumber.values()].sort(
    (a, b) => Math.floor(Number(a.number)) - Math.floor(Number(b.number))
  );
}

export type TvdbSeasonPosterOpts = {
  /** Response from `GET /series/{id}/extended` when already loaded. */
  extendedJson?: any;
  /** When non-empty, only these TV season numbers fetch `/seasons/{id}/extended`. */
  onlySeasonNumbers?: ReadonlySet<number>;
};

/**
 * Per-season poster URLs (TheTVDB v4).
 *
 * `GET /series/{id}/extended` → each season id →
 * `GET /seasons/{seasonId}/extended` → highest-scored artwork (`type` 7/6,
 * fallback 2/14) or record `image` → absolutize onto `artworks.thetvdb.com`.
 */
export async function tvdbSeasonPosterUrls(
  seriesId: string,
  opts?: TvdbSeasonPosterOpts
): Promise<{ season: number; posterUrl: string }[]> {
  const id = String(seriesId).trim();
  if (!id || !(process.env.TVDB_API_KEY ?? "").trim()) return [];
  try {
    const only = opts?.onlySeasonNumbers;
    if (only && only.size === 0) return [];

    let j: any;
    if (opts?.extendedJson != null) {
      j = opts.extendedJson;
    } else {
      j = await tvdbFetch(`/series/${encodeURIComponent(id)}/extended`);
    }
    const seasons = j?.data?.seasons;
    let official = tvdbOfficialSeasonRows(seasons);
    if (only && only.size > 0) {
      official = official.filter((s: any) =>
        only.has(Math.floor(Number(s.number)))
      );
    }
    const capped = official.slice(0, 20);
    const rows = await runTvdbPool(
      capped,
      TVDB_SEASON_POSTER_CONCURRENCY,
      async (s: any) => {
        const sid = String(s.id);
        const sn = Number(s.number);
        if (!Number.isFinite(sn)) return null;
        try {
          const sj = await tvdbFetch(
            `/seasons/${encodeURIComponent(sid)}/extended`
          );
          const posterUrl = seasonPosterUrlFromExtended(sj);
          if (posterUrl) return { season: sn, posterUrl };
          return null;
        } catch {
          return null;
        }
      }
    );
    const pairs = rows.filter(
      (x): x is { season: number; posterUrl: string } => x != null
    );
    pairs.sort((a, b) => a.season - b.season);
    return pairs;
  } catch {
    return [];
  }
}

/** Per-process cache so enrich/refresh fetches season art once per series, not per episode. */
const seasonPosterUrlsCache = new Map<
  string,
  { season: number; posterUrl: string }[]
>();

/** Test-only: clear season poster cache between unit tests. */
export function resetTvdbSeasonPosterCacheForTests(): void {
  seasonPosterUrlsCache.clear();
}

/**
 * Like [tvdbSeasonPosterUrls] but dedupes full-series fetches within one server process
 * (catalog TV refresh touches every episode row for a show).
 */
export async function tvdbSeasonPosterUrlsCached(
  seriesId: string,
  opts?: TvdbSeasonPosterOpts
): Promise<{ season: number; posterUrl: string }[]> {
  const id = String(seriesId).trim();
  if (!id) return [];
  const scoped =
    opts?.extendedJson != null ||
    (opts?.onlySeasonNumbers != null && opts.onlySeasonNumbers.size > 0);
  if (!scoped) {
    const hit = seasonPosterUrlsCache.get(id);
    if (hit) return hit.map((r) => ({ ...r }));
  }
  const rows = await tvdbSeasonPosterUrls(id, opts);
  if (!scoped && rows.length > 0) {
    seasonPosterUrlsCache.set(id, rows.map((r) => ({ ...r })));
  }
  return rows;
}
