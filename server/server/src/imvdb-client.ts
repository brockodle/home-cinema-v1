/**
 * IMVDb Data API (music videos only). https://imvdb.com/developers/api/
 * Requires IMVDB_APP_KEY (register at IMVDb → Developers).
 *
 * Used only from manual "re-fetch metadata" (force auto-resolve), never from catalog scans.
 */

import {
  isMetadataExternalFetchBlocked,
  MetadataExternalFetchPausedError,
} from "./metadata-external-fetch-gate.js";

const IMVDB_API = "https://imvdb.com/api/v1";

export function imvdbAppKeyConfigured(): boolean {
  return Boolean((process.env.IMVDB_APP_KEY ?? "").trim());
}

function appKey(): string | null {
  const k = (process.env.IMVDB_APP_KEY ?? "").trim();
  return k.length > 0 ? k : null;
}

function sleepMs(ms: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

const IMVDB_RETRYABLE = new Set([502, 503, 504]);

async function imvdbFetchJson(
  url: string,
  headers: Record<string, string>,
  logLabel: string
): Promise<Response | null> {
  if (isMetadataExternalFetchBlocked()) {
    throw new MetadataExternalFetchPausedError();
  }
  const maxAttempts = 4;
  for (let attempt = 0; attempt < maxAttempts; attempt++) {
    if (isMetadataExternalFetchBlocked()) {
      throw new MetadataExternalFetchPausedError();
    }
    let r: Response;
    try {
      r = await fetch(url, { headers });
    } catch (e) {
      if (attempt === maxAttempts - 1) {
        console.warn(
          `[Home Cinema] ${logLabel} failed:`,
          e instanceof Error ? e.message : e
        );
        return null;
      }
      await sleepMs(Math.min(15_000, 500 * 2 ** attempt));
      continue;
    }
    if (r.ok) return r;
    if (IMVDB_RETRYABLE.has(r.status) && attempt < maxAttempts - 1) {
      await sleepMs(Math.min(20_000, 800 * 2 ** attempt));
      continue;
    }
    return r;
  }
  return null;
}

export type ImvdbSearchHit = {
  id: number;
  songTitle: string;
  artistNames: string[];
  year: number | null;
  posterUrl: string | null;
};

function pickPosterUrl(image: unknown): string | null {
  if (!image || typeof image !== "object") return null;
  const o = image as Record<string, unknown>;
  for (const k of ["l", "b", "o", "t"] as const) {
    const u = o[k];
    if (typeof u === "string" && u.startsWith("http")) return u.trim();
  }
  return null;
}

function imvdbSearchHitFromApiRow(
  rec: Record<string, unknown>,
  fallbackTitle: string
): ImvdbSearchHit | null {
  const id = rec["id"];
  const idNum = typeof id === "number" ? id : Number(id);
  if (!Number.isFinite(idNum)) return null;
  const song = rec["song_title"];
  const songTitle =
    typeof song === "string" && song.trim()
      ? song.trim()
      : fallbackTitle.trim() || "Unknown";
  const yearRaw = rec["year"];
  const artistsRaw = rec["artists"];
  const artistNames: string[] = [];
  if (Array.isArray(artistsRaw)) {
    for (const a of artistsRaw) {
      if (a && typeof a === "object") {
        const n = (a as Record<string, unknown>)["name"];
        if (typeof n === "string" && n.trim()) artistNames.push(n.trim());
      }
    }
  }
  const year =
    typeof yearRaw === "number" && Number.isFinite(yearRaw)
      ? Math.floor(yearRaw)
      : typeof yearRaw === "string" && /^\d{4}$/.test(yearRaw)
        ? parseInt(yearRaw, 10)
        : null;
  const posterUrl = pickPosterUrl(rec["image"]);
  return {
    id: Math.floor(idNum),
    songTitle,
    artistNames,
    year,
    posterUrl,
  };
}

/**
 * Search IMVDb and return up to [maxResults] hits (no key or short query → []).
 */
export async function imvdbSearchVideos(
  query: string,
  maxResults = 16
): Promise<ImvdbSearchHit[]> {
  const key = appKey();
  const q = query.trim();
  if (!key || q.length < 2) return [];

  const perPage = Math.min(30, Math.max(5, maxResults));
  const url = `${IMVDB_API}/search/videos?q=${encodeURIComponent(q)}&per_page=${perPage}&page=1`;
  try {
    const r = await imvdbFetchJson(
      url,
      {
        "IMVDB-APP-KEY": key,
        Accept: "application/json",
        "User-Agent": "HomeCinema/1.0 (metadata)",
      },
      "IMVDb search"
    );
    if (!r) return [];
    if (!r.ok) {
      const t = await r.text();
      console.warn(
        `[Home Cinema] IMVDb search ${r.status}: ${t.slice(0, 160)}`
      );
      return [];
    }
    const j = (await r.json()) as Record<string, unknown>;
    const results = j["results"];
    if (!Array.isArray(results) || results.length === 0) return [];
    const out: ImvdbSearchHit[] = [];
    const seen = new Set<number>();
    for (const row of results) {
      if (!row || typeof row !== "object") continue;
      const hit = imvdbSearchHitFromApiRow(row as Record<string, unknown>, q);
      if (!hit || seen.has(hit.id)) continue;
      seen.add(hit.id);
      out.push(hit);
      if (out.length >= maxResults) break;
    }
    return out;
  } catch (e) {
    if (e instanceof MetadataExternalFetchPausedError) throw e;
    console.warn(
      "[Home Cinema] IMVDb search failed:",
      e instanceof Error ? e.message : e
    );
    return [];
  }
}

/**
 * `GET /api/v1/video/{id}` — full video payload; mapped to the same shape as search hits.
 */
export async function imvdbVideoById(videoId: number): Promise<ImvdbSearchHit | null> {
  const key = appKey();
  if (!key || !Number.isFinite(videoId) || videoId < 1) return null;
  const id = Math.floor(videoId);
  const url = `${IMVDB_API}/video/${id}`;
  try {
    const r = await imvdbFetchJson(
      url,
      {
        "IMVDB-APP-KEY": key,
        Accept: "application/json",
        "User-Agent": "HomeCinema/1.0 (metadata apply)",
      },
      "IMVDb video fetch"
    );
    if (!r) return null;
    if (!r.ok) {
      const t = await r.text();
      console.warn(
        `[Home Cinema] IMVDb video ${id} ${r.status}: ${t.slice(0, 160)}`
      );
      return null;
    }
    const j = (await r.json()) as Record<string, unknown>;
    return imvdbSearchHitFromApiRow(j, "");
  } catch (e) {
    if (e instanceof MetadataExternalFetchPausedError) throw e;
    console.warn(
      "[Home Cinema] IMVDb video fetch failed:",
      e instanceof Error ? e.message : e
    );
    return null;
  }
}

/**
 * Search IMVDb and return the first hit, or null (no key, HTTP error, empty results).
 */
export async function imvdbSearchVideosFirst(
  query: string
): Promise<ImvdbSearchHit | null> {
  const hits = await imvdbSearchVideos(query, 1);
  return hits[0] ?? null;
}

/** Strip common “official video” style tags for a cleaner search query. */
export function stemForImvdbSearch(fileName: string): string {
  let s = fileName.replace(/\.[^.]+$/i, "");
  s = s.replace(
    /\s*[\[(](?:official\s*video|lyric(s)?\s*video|music\s*video|hd\s*video|4k|mv)[\])]\s*/gi,
    " "
  );
  s = s.replace(/[._]+/g, " ").replace(/\s+/g, " ").trim();
  return s.length > 0 ? s.slice(0, 240) : fileName.trim();
}

/** True when the basename suggests a music video (conservative default). */
export function fileNameLooksLikeMusicVideo(fileName: string): boolean {
  const s = fileName.toLowerCase();
  return (
    /\bofficial\s*video\b/.test(s) ||
    /\bmusic\s*video\b/.test(s) ||
    /\blyric(s)?\s*video\b/.test(s) ||
    /\bvideoclip\b/.test(s) ||
    /\bpromo\s*video\b/.test(s) ||
    /\bmv\b/.test(s) ||
    /\[mv\]|\(mv\)/.test(s)
  );
}

export function imvdbMovieRefetchAlways(): boolean {
  return /^(1|true|yes)$/i.test((process.env.IMVDB_MOVIE_REFETCH_ALWAYS ?? "").trim());
}

export function buildImvdbMetadataRecord(
  hit: ImvdbSearchHit,
  rel: string,
  entryId: number,
  size: number | null
): Record<string, unknown> {
  const artist =
    hit.artistNames.length > 0 ? hit.artistNames.join(", ") : null;
  const title =
    artist != null ? `${artist} — ${hit.songTitle}` : hit.songTitle;
  return {
    source: "imvdb",
    kind: "music_video",
    title,
    artist,
    /** Filled when MusicBrainz finds a release (re-fetch / apply path). */
    album: null,
    imvdbVideoId: hit.id,
    year: hit.year,
    releaseDate: hit.year != null ? `${hit.year}-01-01` : null,
    overview: null,
    posterUrl: hit.posterUrl,
    unmatched: false,
    smbRoot: entryId,
    smbPath: rel,
    size,
    genre: "Music video",
  };
}
