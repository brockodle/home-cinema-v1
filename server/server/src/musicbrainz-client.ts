/**
 * MusicBrainz API (same DB Picard uses). Rate-limited: one request at a time + ~1.1s gap.
 * https://musicbrainz.org/doc/MusicBrainz_API/Rate_Limiting
 */

import {
  isMetadataExternalFetchBlocked,
  MetadataExternalFetchPausedError,
} from "./metadata-external-fetch-gate.js";

const MB_BASE = "https://musicbrainz.org/ws/2";
const CAA_RELEASE_JSON = "https://coverartarchive.org/release";

function userAgent(): string {
  const custom = (process.env.MUSICBRAINZ_USER_AGENT ?? "").trim();
  if (custom) return custom;
  const mail = (process.env.MUSICBRAINZ_CONTACT_EMAIL ?? "").trim();
  if (mail) return `HomeCinema/1.0 (${mail})`;
  return "HomeCinema/1.0 (library metadata; contact via project maintainer)";
}

let mbChain: Promise<unknown> = Promise.resolve();
let lastMbAt = 0;

function mbFetchTimeoutMs(): number {
  const raw = (process.env.MUSICBRAINZ_FETCH_TIMEOUT_MS ?? "15000").trim();
  const n = Number(raw);
  if (Number.isFinite(n) && n >= 3000) return Math.min(120_000, Math.floor(n));
  return 15_000;
}

async function mbFetchJson(pathWithQuery: string): Promise<any> {
  const run = mbChain.then(async () => {
    if (isMetadataExternalFetchBlocked()) {
      throw new MetadataExternalFetchPausedError();
    }
    const gap = 1100 - (Date.now() - lastMbAt);
    if (gap > 0) await new Promise((r) => setTimeout(r, gap));
    lastMbAt = Date.now();
    const sep = pathWithQuery.includes("?") ? "&" : "?";
    const u = `${MB_BASE}${pathWithQuery}${sep}fmt=json`;
    const r = await fetch(u, {
      headers: {
        Accept: "application/json",
        "User-Agent": userAgent(),
      },
      signal: AbortSignal.timeout(mbFetchTimeoutMs()),
    });
    if (!r.ok) {
      const t = await r.text();
      throw new Error(`MusicBrainz ${r.status}: ${t.slice(0, 120)}`);
    }
    return r.json();
  });
  mbChain = run.then(
    () => undefined,
    () => undefined
  );
  return run;
}

export async function musicBrainzArtistWikidataId(
  artistMbid: string
): Promise<string | null> {
  const id = artistMbid.trim();
  if (!/^[0-9a-f-]{36}$/i.test(id)) return null;
  if ((process.env.MUSICBRAINZ_DISABLED ?? "").trim() === "1") return null;
  try {
    const j = await mbFetchJson(
      `/artist/${encodeURIComponent(id)}?inc=url-rels`
    );
    const rels = j?.relations;
    if (!Array.isArray(rels)) return null;
    for (const r of rels) {
      const type = String(r?.type ?? "").toLowerCase();
      if (type !== "wikidata") continue;
      const url = String(r?.url?.resource ?? "").trim();
      const m = /\/wiki\/(Q\d+)\b/.exec(url);
      if (m) return m[1]!;
    }
    return null;
  } catch (e) {
    if (e instanceof MetadataExternalFetchPausedError) throw e;
    return null;
  }
}

/**
 * Cover Art Archive index for a release MBID. `…/release/{id}/front-250` 404s when
 * this release has no front art — only use URLs returned from the JSON index.
 */
const releaseFrontCoverInflight = new Map<string, Promise<string | null>>();

/** Deduped Cover Art Archive fetch during a catalog run (many tracks share one release). */
export function musicBrainzReleaseFrontCoverUrlCached(
  releaseMbid: string
): Promise<string | null> {
  const id = releaseMbid.trim();
  if (!/^[0-9a-f-]{36}$/i.test(id)) return Promise.resolve(null);
  const k = id.toLowerCase();
  let p = releaseFrontCoverInflight.get(k);
  if (!p) {
    p = coverArtArchivePosterUrl(id);
    releaseFrontCoverInflight.set(k, p);
  }
  return p;
}

async function coverArtArchivePosterUrl(releaseMbid: string): Promise<string | null> {
  const id = releaseMbid.trim();
  if (!/^[0-9a-f-]{36}$/i.test(id)) return null;
  try {
    if (isMetadataExternalFetchBlocked()) {
      throw new MetadataExternalFetchPausedError();
    }
    const r = await fetch(`${CAA_RELEASE_JSON}/${id}`, {
      headers: {
        Accept: "application/json",
        "User-Agent": userAgent(),
      },
      signal: AbortSignal.timeout(mbFetchTimeoutMs()),
    });
    if (!r.ok) return null;
    const j = (await r.json()) as {
      images?: Array<{
        front?: boolean;
        types?: string[];
        image?: string;
        thumbnails?: Record<string, string>;
      }>;
    };
    const images = j?.images;
    if (!Array.isArray(images)) return null;
    for (const img of images) {
      if (!img || typeof img !== "object") continue;
      const types = img.types;
      const isFront =
        img.front === true ||
        (Array.isArray(types) &&
          types.some((t) => String(t).toLowerCase() === "front"));
      if (!isFront) continue;
      const th = img.thumbnails;
      if (th && typeof th === "object") {
        for (const key of ["500", "1200", "250", "large", "small"] as const) {
          const u = th[key];
          if (typeof u === "string" && /^https?:\/\//i.test(u)) return u;
        }
        for (const u of Object.values(th)) {
          if (typeof u === "string" && /^https?:\/\//i.test(u)) return u;
        }
      }
      const direct = img.image;
      if (typeof direct === "string" && /^https?:\/\//i.test(direct)) {
        return direct;
      }
    }
    return null;
  } catch (e) {
    if (e instanceof MetadataExternalFetchPausedError) throw e;
    return null;
  }
}

export type GuessRecordingQueryOpts = {
  tagArtist?: string | null;
  tagRecording?: string | null;
  pathArtist?: string | null;
  pathAlbum?: string | null;
  /** When true, prefer embedded tag artist/title over filename stem parsing. */
  preferTags?: boolean;
};

function escLucene(s: string): string {
  return s.replace(/"/g, '\\"').trim();
}

/** Strip decorative quotes and collapse whitespace for search/compare (not display). */
export function normalizeMusicSearchText(s: string): string {
  return s
    .replace(/[\u2018\u2019\u201C\u201D]/g, "'")
    .replace(/['"]/g, "")
    .replace(/[^\p{L}\p{N}\s]+/gu, " ")
    .replace(/\s+/g, " ")
    .trim()
    .toLowerCase();
}

/** Folder/tag artist name safe for Lucene `artist:"…"` clauses. */
export function sanitizeMusicArtistForLucene(artist: string): string {
  return artist
    .replace(/[\u2018\u2019\u201C\u201D]/g, "'")
    .replace(/['"]/g, "")
    .replace(/\s+/g, " ")
    .trim();
}

function tokenSet(s: string): Set<string> {
  const n = normalizeMusicSearchText(s);
  if (!n) return new Set();
  return new Set(n.split(" ").filter((t) => t.length >= 2));
}

/** 0–1 similarity for ranking MusicBrainz hits (flexible, not exact string match). */
export function musicArtistNameSimilarity(want: string, got: string): number {
  const a = normalizeMusicSearchText(want);
  const b = normalizeMusicSearchText(got);
  if (!a || !b) return 0;
  if (a === b) return 1;
  if (a.includes(b) || b.includes(a)) return 0.92;
  const ta = tokenSet(a);
  const tb = tokenSet(b);
  if (ta.size === 0 || tb.size === 0) return 0;
  let overlap = 0;
  for (const t of ta) {
    if (tb.has(t)) overlap++;
  }
  const union = new Set([...ta, ...tb]).size;
  const jaccard = union > 0 ? overlap / union : 0;
  if (jaccard >= 0.75) return 0.85;
  if (jaccard >= 0.5) return 0.72;
  if (jaccard >= 0.34) return 0.55;
  return jaccard;
}

export type MusicBrainzRecordingPickHints = {
  pathArtist?: string | null;
  pathAlbum?: string | null;
  recordingTitle?: string | null;
};

function recordingArtistName(rec: Record<string, unknown>): string {
  const ac = rec["artist-credit"];
  if (!Array.isArray(ac) || !ac[0]) return "";
  const a0 = ac[0] as { name?: string; artist?: { name?: string } };
  return String(a0.name ?? a0.artist?.name ?? "").trim();
}

/** True when [pathAlbum] is a real album folder (not Singles / sorted buckets). */
export function isRealPathAlbumFolder(
  pathAlbum: string | null | undefined
): boolean {
  const a = (pathAlbum ?? "").trim();
  if (!a) return false;
  if (a.toLowerCase() === "singles") return false;
  if (a.toLowerCase() === "unknown album") return false;
  if (/^sorted ·/i.test(a)) return false;
  return true;
}

export type MusicBrainzReleasePick = {
  releaseMbid?: string;
  album?: string;
  releaseDate?: string;
  similarity: number;
};

/** Pick the release on a recording that best matches the on-disk album folder name. */
export function pickBestReleaseForPathAlbum(
  releases: unknown[],
  pathAlbum: string | null | undefined
): MusicBrainzReleasePick | null {
  if (!Array.isArray(releases) || releases.length === 0) return null;
  const want = (pathAlbum ?? "").trim();
  if (!isRealPathAlbumFolder(want)) {
    const rel0 = releases[0] as { id?: string; title?: string; date?: string };
    const rid = String(rel0?.id ?? "").trim();
    const title = String(rel0?.title ?? "").trim();
    return {
      releaseMbid: /^[0-9a-f-]{36}$/i.test(rid) ? rid : undefined,
      album: title || undefined,
      releaseDate: String(rel0?.date ?? "").trim() || undefined,
      similarity: title ? 1 : 0,
    };
  }

  let best: MusicBrainzReleasePick | null = null;
  for (const rel of releases) {
    if (!rel || typeof rel !== "object") continue;
    const row = rel as { id?: string; title?: string; date?: string };
    const title = String(row.title ?? "").trim();
    if (!title) continue;
    const sim = musicArtistNameSimilarity(want, title);
    if (!best || sim > best.similarity) {
      const rid = String(row.id ?? "").trim();
      best = {
        releaseMbid: /^[0-9a-f-]{36}$/i.test(rid) ? rid : undefined,
        album: title,
        releaseDate: String(row.date ?? "").trim() || undefined,
        similarity: sim,
      };
    }
  }
  if (!best || best.similarity < 0.34) return null;
  return best;
}

function recordingAlbumName(
  rec: Record<string, unknown>,
  wantAlbum?: string
): string {
  const releases = rec.releases;
  if (!Array.isArray(releases) || releases.length === 0) return "";
  if (wantAlbum && isRealPathAlbumFolder(wantAlbum)) {
    const pick = pickBestReleaseForPathAlbum(releases, wantAlbum);
    if (pick?.album) return pick.album;
  }
  return String((releases[0] as { title?: string }).title ?? "").trim();
}

/** Pick the best `/recording` hit when Lucene order is not trustworthy. */
export function pickBestMusicBrainzRecording(
  recs: unknown[],
  hints: MusicBrainzRecordingPickHints = {}
): Record<string, unknown> | null {
  if (!Array.isArray(recs) || recs.length === 0) return null;
  const wantArtist = hints.pathArtist?.trim() ?? "";
  const wantAlbum = hints.pathAlbum?.trim() ?? "";
  const wantTitle = hints.recordingTitle?.trim() ?? "";
  if (!wantArtist && !wantAlbum && !wantTitle) {
    const first = recs[0];
    return first && typeof first === "object" ? (first as Record<string, unknown>) : null;
  }

  const scored = recs
    .filter((r): r is Record<string, unknown> => !!r && typeof r === "object")
    .map((rec) => {
      let score = 0;
      const artist = recordingArtistName(rec);
      const album = recordingAlbumName(rec, wantAlbum);
      const title = String(rec.title ?? "").trim();
      if (wantArtist) {
        const sim = musicArtistNameSimilarity(wantArtist, artist);
        score += sim * 500;
        if (sim < 0.34) score -= 400;
      }
      if (wantTitle) {
        const sim = musicArtistNameSimilarity(wantTitle, title);
        score += sim * 220;
      }
      if (wantAlbum && album) {
        const sim = musicArtistNameSimilarity(wantAlbum, album);
        score += sim * 180;
      }
      return { rec, score };
    });
  scored.sort((a, b) => b.score - a.score);
  const best = scored[0];
  if (!best) return null;
  if (wantArtist) {
    const sim = musicArtistNameSimilarity(
      wantArtist,
      recordingArtistName(best.rec)
    );
    if (sim < 0.34) return null;
  }
  return best.rec;
}

/** Dedupe key for music MB prefetch — include album folder so hits are not shared across albums. */
export function musicPrefetchCacheKey(
  luceneQuery: string,
  pathAlbum: string | null | undefined
): string {
  const album = (pathAlbum ?? "").trim().toLowerCase();
  if (!album) return luceneQuery;
  return `${luceneQuery}\0${album}`;
}

/** Ordered Lucene queries from strict → relaxed (path artist, album, title). */
export function buildMusicRecordingSearchQueries(
  stem: string,
  relPath: string,
  opts?: GuessRecordingQueryOpts
): string[] {
  const out: string[] = [];
  const push = (q: string) => {
    const t = q.replace(/\s+/g, " ").trim();
    if (t.length >= 2 && !out.includes(t)) out.push(t);
  };
  push(guessRecordingQuery(stem, relPath, opts));
  const pathArtist = opts?.pathArtist?.trim();
  const pathAlbum = opts?.pathAlbum?.trim();
  const tagTitle = opts?.tagRecording?.trim();
  const recording =
    tagTitle ||
    escLucene(stem.replace(/^\d+\s*/, "")).slice(0, 120);
  if (pathArtist) {
    const clean = sanitizeMusicArtistForLucene(pathArtist);
    if (clean && clean !== pathArtist) {
      push(
        guessRecordingQuery(stem, relPath, {
          ...opts,
          pathArtist: clean,
        })
      );
    }
    if (recording) {
      push(`artist:"${escLucene(clean || pathArtist)}" AND recording:"${recording}"`);
      if (pathAlbum && pathAlbum !== "Singles" && !/^sorted ·/i.test(pathAlbum)) {
        push(
          `artist:"${escLucene(clean || pathArtist)}" AND release:"${escLucene(pathAlbum)}" AND recording:"${recording}"`
        );
        push(`release:"${escLucene(pathAlbum)}" AND recording:"${recording}"`);
      }
      const loose = normalizeMusicSearchText(clean || pathArtist);
      if (loose.length >= 3) {
        push(`artist:${loose.split(" ").slice(0, 4).join(" ")} AND recording:"${recording}"`);
      }
    }
  }
  if (recording) {
    push(`recording:"${recording}"`);
  }
  return out;
}

/** `Artist - Title` or `Title` plus optional tag/path hints from `relPath`. */
export function guessRecordingQuery(
  stem: string,
  relPath: string,
  opts?: GuessRecordingQueryOpts
): string {
  const tagArtist = escLucene(opts?.tagArtist ?? "");
  const tagTitle = escLucene(opts?.tagRecording ?? "");
  const pathArtist = escLucene(opts?.pathArtist ?? "");
  const pathAlbum = escLucene(opts?.pathAlbum ?? "");

  const pathArtistClean = pathArtist
    ? sanitizeMusicArtistForLucene(pathArtist)
    : "";
  const artistForQuery = pathArtistClean || pathArtist || "";

  const rawPathAlbum = (opts?.pathAlbum ?? "").trim();
  const recordingTitle =
    tagTitle || escLucene(stem.replace(/^\d+\s*/, "")).slice(0, 120);

  if (
    artistForQuery &&
    pathAlbum &&
    recordingTitle &&
    isRealPathAlbumFolder(rawPathAlbum)
  ) {
    return `artist:"${escLucene(artistForQuery)}" AND release:"${escLucene(pathAlbum)}" AND recording:"${recordingTitle}"`;
  }

  if (opts?.preferTags && tagArtist && tagTitle) {
    return `artist:"${escLucene(sanitizeMusicArtistForLucene(tagArtist) || tagArtist)}" AND recording:"${tagTitle}"`;
  }
  if (tagArtist && tagTitle) {
    return `artist:"${escLucene(sanitizeMusicArtistForLucene(tagArtist) || tagArtist)}" AND recording:"${tagTitle}"`;
  }
  if (artistForQuery && tagTitle) {
    return `artist:"${escLucene(artistForQuery)}" AND recording:"${tagTitle}"`;
  }
  if (artistForQuery && pathAlbum && tagTitle) {
    return `artist:"${escLucene(artistForQuery)}" AND release:"${escLucene(pathAlbum)}" AND recording:"${tagTitle}"`;
  }

  const dash = /^\s*(.+?)\s*[-–—]\s*(.+?)\s*$/.exec(stem);
  if (dash) {
    const a = escLucene(dash[1]!);
    const t = escLucene(dash[2]!);
    return `artist:"${a}" AND recording:"${t}"`;
  }
  const segs = relPath.replace(/\\/g, "/").split("/").filter(Boolean);
  if (segs.length >= 2) {
    const folder = escLucene(segs[segs.length - 2]!.replace(/[._]+/g, " "));
    const t = escLucene(stem.replace(/^\d+\s*/, ""));
    if (folder && t && !/^season\s*\d+$/i.test(folder)) {
      if (artistForQuery && artistForQuery !== folder) {
        return `artist:"${escLucene(artistForQuery)}" AND recording:"${t}"`;
      }
      return `artist:"${folder}" AND recording:"${t}"`;
    }
  }
  if (artistForQuery && artistForQuery.length >= 2) {
    const t = escLucene(stem.replace(/^\d+\s*/, "").slice(0, 120));
    if (t) return `artist:"${escLucene(artistForQuery)}" AND recording:"${t}"`;
  }
  const esc = escLucene(stem).slice(0, 120);
  return `recording:"${esc}"`;
}

export type MusicBrainzTrackResolve = {
  title: string;
  artist?: string;
  album?: string;
  posterUrl?: string | null;
  /** Recording length from MusicBrainz (`length` ms), when present. */
  durationSec?: number;
  /** Embedded tags / filename parsing when not from MusicBrainz. */
  trackNumber?: number;
  recordingMbid?: string;
  artistMbid?: string;
  releaseMbid?: string;
  releaseDate?: string;
  /** True when [releaseMbid] was chosen to match [pathAlbum] folder name. */
  releaseAligned?: boolean;
  unmatched: boolean;
};

export type MusicBrainzRecordingResolveOptions = {
  /**
   * When false, skip Cover Art Archive HTTP during batch prefetch (recording data only).
   * Per-file enrich fills art via [musicBrainzReleaseFrontCoverUrlCached] when folder art is absent.
   */
  includeReleaseArt?: boolean;
  /** Rank `/recording` hits when multiple results are returned. */
  pickHints?: MusicBrainzRecordingPickHints;
};

/**
 * One MusicBrainz `/recording` Lucene query (used to batch identical queries during catalog enrich).
 */
export async function resolveMusicFromMusicBrainzByQuerySafe(
  luceneQuery: string,
  titleFallback: string,
  opts?: MusicBrainzRecordingResolveOptions
): Promise<MusicBrainzTrackResolve> {
  const includeReleaseArt = opts?.includeReleaseArt !== false;
  const fb = titleFallback.replace(/[._]+/g, " ").trim() || titleFallback;
  if ((process.env.MUSICBRAINZ_DISABLED ?? "").trim() === "1") {
    return { title: fb, unmatched: true };
  }
  const q = luceneQuery.replace(/\s+/g, " ").trim();
  if (q.length < 2) {
    return { title: fb, unmatched: true };
  }
  try {
    const j = await mbFetchJson(
      `/recording?query=${encodeURIComponent(q)}&limit=8`
    );
    const recs = j?.recordings;
    if (!Array.isArray(recs) || recs.length === 0) {
      return { title: fb, unmatched: true };
    }
    const picked =
      pickBestMusicBrainzRecording(recs, opts?.pickHints ?? {}) ?? recs[0];
    const rec = picked as Record<string, unknown>;
    const name = String(rec.title ?? fb);
    const durationSec = mbLengthMsToDurationSec(rec.length);
    const ac = rec["artist-credit"];
    let artist: string | undefined;
    let artistMbid: string | undefined;
    if (Array.isArray(ac) && ac[0]) {
      artist =
        String(ac[0].name ?? ac[0]?.artist?.name ?? "").trim() || undefined;
      const aid = String(ac[0]?.artist?.id ?? "").trim();
      if (/^[0-9a-f-]{36}$/i.test(aid)) artistMbid = aid;
    }
    const releases = rec.releases;
    let album: string | undefined;
    let posterUrl: string | null = null;
    let releaseMbid: string | undefined;
    let releaseDate: string | undefined;
    let releaseAligned = false;
    const wantAlbum = opts?.pickHints?.pathAlbum ?? null;
    if (Array.isArray(releases) && releases.length > 0) {
      const picked = pickBestReleaseForPathAlbum(releases, wantAlbum);
      if (picked) {
        album = picked.album;
        releaseMbid = picked.releaseMbid;
        releaseDate = picked.releaseDate;
        if (isRealPathAlbumFolder(wantAlbum)) {
          releaseAligned = picked.similarity >= 0.55;
        }
      }
      if (includeReleaseArt && releaseMbid) {
        posterUrl = await coverArtArchivePosterUrl(releaseMbid);
      }
    }
    return {
      title: name,
      artist,
      album,
      posterUrl,
      durationSec,
      recordingMbid:
        typeof rec.id === "string" ? rec.id : undefined,
      artistMbid,
      releaseMbid,
      releaseDate,
      releaseAligned,
      unmatched: false,
    };
  } catch (e) {
    if (e instanceof MetadataExternalFetchPausedError) throw e;
    return { title: fb, unmatched: true };
  }
}

/**
 * Best-effort track + cover (Cover Art Archive release front). Never throws.
 */
export async function resolveMusicFromMusicBrainzSafe(
  stem: string,
  relPath: string
): Promise<MusicBrainzTrackResolve> {
  const titleFallback = stem.replace(/[._]+/g, " ").trim() || stem;
  const q = guessRecordingQuery(stem, relPath);
  return resolveMusicFromMusicBrainzByQuerySafe(q, titleFallback);
}

/**
 * Try strict then relaxed Lucene queries; rank hits against path artist/album/title.
 */
export async function resolveMusicFromMusicBrainzWithHints(
  stem: string,
  relPath: string,
  opts?: GuessRecordingQueryOpts & {
    includeReleaseArt?: boolean;
    pathArtist?: string | null;
    pathAlbum?: string | null;
    recordingTitle?: string | null;
  }
): Promise<MusicBrainzTrackResolve> {
  const titleFallback = stem.replace(/[._]+/g, " ").trim() || stem;
  const pickHints: MusicBrainzRecordingPickHints = {
    pathArtist: opts?.pathArtist ?? opts?.tagArtist ?? null,
    pathAlbum: opts?.pathAlbum ?? null,
    recordingTitle:
      opts?.recordingTitle ?? opts?.tagRecording ?? titleFallback,
  };
  const queries = buildMusicRecordingSearchQueries(stem, relPath, opts);
  for (const q of queries) {
    const hit = await resolveMusicFromMusicBrainzByQuerySafe(q, titleFallback, {
      includeReleaseArt: opts?.includeReleaseArt,
      pickHints,
    });
    if (hit.unmatched !== true) return hit;
  }
  return { title: titleFallback, unmatched: true };
}

export type MusicBrainzArtistHit = { id: string; name: string };

/** Lucene query variants for folder-artist MusicBrainz lookup. */
export function buildMusicBrainzArtistSearchQueries(artistName: string): string[] {
  const raw = artistName.replace(/\s+/g, " ").trim();
  if (raw.length < 2) return [];
  const clean = sanitizeMusicArtistForLucene(raw);
  const base = clean || raw;
  const variants = new Set<string>();
  variants.add(base);
  const noThe = base.replace(/^the\s+/i, "").trim();
  if (noThe) variants.add(noThe);
  const noFeat = base.split(/\s+(?:feat\.?|ft\.?|featuring)\s+/i)[0]!.trim();
  if (noFeat) variants.add(noFeat);
  const noParens = base.replace(/\s*\([^)]*\)\s*/g, " ").replace(/\s+/g, " ").trim();
  if (noParens) variants.add(noParens);

  const queries: string[] = [];
  const seen = new Set<string>();
  for (const v of variants) {
    const quoted = `artist:"${escLucene(v)}"`;
    if (!seen.has(quoted)) {
      seen.add(quoted);
      queries.push(quoted);
    }
    const tokens = normalizeMusicSearchText(v).split(" ").filter((t) => t.length >= 2);
    if (tokens.length > 0) {
      const loose = `artist:${tokens.slice(0, 6).join(" ")}`;
      if (!seen.has(loose)) {
        seen.add(loose);
        queries.push(loose);
      }
    }
    const alias = `alias:"${escLucene(v)}"`;
    if (!seen.has(alias)) {
      seen.add(alias);
      queries.push(alias);
    }
  }
  return queries;
}

function musicArtistHitScore(
  want: string,
  rec: Record<string, unknown>
): number {
  const name = String(rec.name ?? "").trim();
  let best = name ? musicArtistNameSimilarity(want, name) : 0;
  const aliases = rec.aliases;
  if (Array.isArray(aliases)) {
    for (const al of aliases) {
      if (!al || typeof al !== "object") continue;
      const an = String((al as { name?: string }).name ?? "").trim();
      if (!an) continue;
      best = Math.max(best, musicArtistNameSimilarity(want, an));
    }
  }
  return best;
}

function musicBrainzArtistMatchThreshold(want: string): number {
  const tokens = normalizeMusicSearchText(want).split(" ").filter((t) => t.length >= 2);
  if (tokens.length <= 1) return 0.48;
  if (tokens.length === 2) return 0.52;
  return 0.55;
}

/** Best-effort artist lookup by display/folder name (portrait tier, missing MBID). */
export async function musicBrainzArtistSearchBest(
  artistName: string
): Promise<MusicBrainzArtistHit | null> {
  const raw = artistName.replace(/\s+/g, " ").trim();
  if (raw.length < 2) return null;
  if ((process.env.MUSICBRAINZ_DISABLED ?? "").trim() === "1") return null;
  const threshold = musicBrainzArtistMatchThreshold(raw);
  const queries = buildMusicBrainzArtistSearchQueries(raw);
  const seenQ = new Set<string>();
  for (const q of queries) {
    if (seenQ.has(q)) continue;
    seenQ.add(q);
    try {
      const j = await mbFetchJson(
        `/artist?query=${encodeURIComponent(q)}&limit=12`
      );
      const artists = j?.artists;
      if (!Array.isArray(artists) || artists.length === 0) continue;
      let best: MusicBrainzArtistHit | null = null;
      let bestScore = -1;
      for (const a of artists) {
        if (!a || typeof a !== "object") continue;
        const id = String((a as { id?: string }).id ?? "").trim();
        const name = String((a as { name?: string }).name ?? "").trim();
        if (!/^[0-9a-f-]{36}$/i.test(id) || !name) continue;
        const score = musicArtistHitScore(raw, a as Record<string, unknown>);
        if (score > bestScore) {
          bestScore = score;
          best = { id, name };
        }
      }
      if (best && bestScore >= threshold) return best;
    } catch (e) {
      if (e instanceof MetadataExternalFetchPausedError) throw e;
    }
  }
  return null;
}

/** Artist search for manual rematch UI (multiple candidates). */
export async function musicBrainzArtistSearchCandidates(
  query: string,
  limit = 12
): Promise<MusicBrainzArtistHit[]> {
  const raw = query.replace(/\s+/g, " ").trim();
  if (raw.length < 2) return [];
  if ((process.env.MUSICBRAINZ_DISABLED ?? "").trim() === "1") return [];
  const clean = sanitizeMusicArtistForLucene(raw);
  const lucene = `artist:"${escLucene(clean || raw)}"`;
  try {
    const j = await mbFetchJson(
      `/artist?query=${encodeURIComponent(lucene)}&limit=${Math.min(25, Math.max(1, limit))}`
    );
    const artists = j?.artists;
    if (!Array.isArray(artists)) return [];
    const out: MusicBrainzArtistHit[] = [];
    const seen = new Set<string>();
    for (const a of artists) {
      if (!a || typeof a !== "object") continue;
      const id = String((a as { id?: string }).id ?? "").trim();
      const name = String((a as { name?: string }).name ?? "").trim();
      if (!/^[0-9a-f-]{36}$/i.test(id) || !name || seen.has(id)) continue;
      seen.add(id);
      out.push({ id, name });
      if (out.length >= limit) break;
    }
    return out;
  } catch (e) {
    if (e instanceof MetadataExternalFetchPausedError) throw e;
    return [];
  }
}

export type MusicBrainzRecordingHit = {
  id: string;
  title: string;
  artist?: string;
  album?: string;
};

function mapRecordingSearchRows(
  recs: unknown,
  limit: number
): MusicBrainzRecordingHit[] {
  if (!Array.isArray(recs) || recs.length === 0) return [];
  const out: MusicBrainzRecordingHit[] = [];
  for (const rec of recs) {
    if (!rec || typeof rec !== "object") continue;
    const id = String((rec as { id?: string }).id ?? "").trim();
    if (!id) continue;
    const title = String((rec as { title?: string }).title ?? "").trim();
    if (title.length < 1) continue;
    const ac = (rec as { "artist-credit"?: unknown[] })["artist-credit"];
    let artist: string | undefined;
    if (Array.isArray(ac) && ac[0]) {
      const a0 = ac[0] as { name?: string; artist?: { name?: string } };
      artist =
        String(a0.name ?? a0.artist?.name ?? "").trim() || undefined;
    }
    const releases = (rec as { releases?: { title?: string }[] }).releases;
    let album: string | undefined;
    if (Array.isArray(releases) && releases.length > 0) {
      album = String(releases[0].title ?? "").trim() || undefined;
    }
    out.push({ id, title, artist, album });
    if (out.length >= limit) break;
  }
  return out;
}

/** Full Lucene query (e.g. from [guessRecordingQuery]). */
export async function musicBrainzRecordingSearchLucene(
  luceneQuery: string,
  limit = 12
): Promise<MusicBrainzRecordingHit[]> {
  const q = luceneQuery.replace(/\s+/g, " ").trim();
  if (q.length < 2) return [];
  if ((process.env.MUSICBRAINZ_DISABLED ?? "").trim() === "1") {
    return [];
  }
  try {
    const j = await mbFetchJson(
      `/recording?query=${encodeURIComponent(q)}&limit=${Math.min(25, Math.max(1, limit))}`
    );
    return mapRecordingSearchRows(j?.recordings, limit);
  } catch {
    return [];
  }
}

/**
 * Simple title-style search on `/recording` for rematch UI (no path context).
 */
export async function musicBrainzSearchRecordingCandidates(
  query: string,
  limit = 12
): Promise<MusicBrainzRecordingHit[]> {
  const raw = query.replace(/\s+/g, " ").trim();
  if (raw.length < 2) return [];
  const esc = raw.replace(/"/g, '\\"').slice(0, 200);
  return musicBrainzRecordingSearchLucene(`recording:"${esc}"`, limit);
}

/**
 * Load one recording + releases for metadata cache (manual pick).
 */
export async function musicBrainzRecordingMetaById(
  recordingMbid: string,
  relPath: string
): Promise<{
  title: string;
  artist?: string;
  album?: string;
  posterUrl?: string | null;
  artistMbid?: string;
  releaseMbid?: string;
  releaseDate?: string;
  /** From MB `recording.length` (ms), when present. */
  durationSec?: number;
  unmatched: boolean;
}> {
  const id = recordingMbid.trim();
  const titleFallback = id;
  if ((process.env.MUSICBRAINZ_DISABLED ?? "").trim() === "1") {
    return { title: titleFallback, unmatched: true };
  }
  if (!/^[0-9a-f-]{36}$/i.test(id)) {
    return { title: titleFallback, unmatched: true };
  }
  try {
    const j = await mbFetchJson(
      `/recording/${encodeURIComponent(id)}?inc=artist-credits+releases`
    );
    const title = String(j?.title ?? "").trim() || titleFallback;
    const durationSec = mbLengthMsToDurationSec(j?.length);
    const ac = j?.["artist-credit"];
    let artist: string | undefined;
    let artistMbid: string | undefined;
    if (Array.isArray(ac) && ac[0]) {
      artist =
        String(ac[0].name ?? ac[0]?.artist?.name ?? "").trim() || undefined;
      const aid = String(ac[0]?.artist?.id ?? "").trim();
      if (/^[0-9a-f-]{36}$/i.test(aid)) artistMbid = aid;
    }
    const releases = j?.releases;
    let album: string | undefined;
    let posterUrl: string | null = null;
    let releaseMbid: string | undefined;
    let releaseDate: string | undefined;
    if (Array.isArray(releases) && releases.length > 0) {
      album = String(releases[0].title ?? "").trim() || undefined;
      for (const rel of releases.slice(0, 8)) {
        const rid = String(rel?.id ?? "").trim();
        if (!rid) continue;
        if (!releaseMbid && /^[0-9a-f-]{36}$/i.test(rid)) {
          releaseMbid = rid;
          const d = String(rel?.date ?? "").trim();
          if (d) releaseDate = d;
        }
        const url = await coverArtArchivePosterUrl(rid);
        if (url) {
          posterUrl = url;
          break;
        }
      }
    }
    return {
      title,
      artist,
      album,
      posterUrl,
      artistMbid,
      releaseMbid,
      releaseDate,
      durationSec,
      unmatched: false,
    };
  } catch {
    return { title: titleFallback, unmatched: true };
  }
}

export type MusicBrainzReleaseSearchHit = {
  id: string;
  title: string;
  artist?: string;
  date?: string;
};

/**
 * Lucene query on `/release` (e.g. `release:"Dark Side" AND artist:"Pink Floyd"`).
 */
export async function musicBrainzReleaseSearchLucene(
  luceneQuery: string,
  limit = 12
): Promise<MusicBrainzReleaseSearchHit[]> {
  const q = luceneQuery.replace(/\s+/g, " ").trim();
  if (q.length < 2) return [];
  if ((process.env.MUSICBRAINZ_DISABLED ?? "").trim() === "1") return [];
  try {
    const j = await mbFetchJson(
      `/release?query=${encodeURIComponent(q)}&limit=${Math.min(25, Math.max(1, limit))}`
    );
    const rels = j?.releases;
    if (!Array.isArray(rels)) return [];
    const out: MusicBrainzReleaseSearchHit[] = [];
    for (const r of rels) {
      if (!r || typeof r !== "object") continue;
      const id = String((r as { id?: string }).id ?? "").trim();
      if (!/^[0-9a-f-]{36}$/i.test(id)) continue;
      const title = String((r as { title?: string }).title ?? "").trim();
      if (!title) continue;
      let artist: string | undefined;
      const ac = (r as { "artist-credit"?: unknown[] })["artist-credit"];
      if (Array.isArray(ac) && ac[0]) {
        const a0 = ac[0] as { name?: string; artist?: { name?: string } };
        artist =
          String(a0.name ?? a0.artist?.name ?? "").trim() || undefined;
      }
      const date = String((r as { date?: string }).date ?? "").trim() || undefined;
      out.push({ id, title, artist, date });
      if (out.length >= limit) break;
    }
    return out;
  } catch (e) {
    if (e instanceof MetadataExternalFetchPausedError) throw e;
    return [];
  }
}

export type MbReleaseRecordingRow = {
  /** 1-based index in flattened medium order */
  index: number;
  recordingId: string;
  title: string;
  /** From MB `recording.length` (ms → seconds), when present. */
  durationSec?: number;
};

function mbLengthMsToDurationSec(lenRaw: unknown): number | undefined {
  if (lenRaw == null) return undefined;
  const lenMs =
    typeof lenRaw === "number" && Number.isFinite(lenRaw)
      ? lenRaw
      : Number(String(lenRaw).trim());
  if (!Number.isFinite(lenMs) || lenMs < 1000) return undefined;
  const sec = Math.round(lenMs / 1000);
  return sec > 0 ? sec : undefined;
}

/**
 * Flattened recording rows for one release (all media tracks in order).
 */
export async function musicBrainzFlatReleaseRecordings(
  releaseMbid: string
): Promise<{
  releaseTitle: string;
  releaseDate?: string;
  rows: MbReleaseRecordingRow[];
}> {
  const id = releaseMbid.trim();
  if (!/^[0-9a-f-]{36}$/i.test(id)) {
    return { releaseTitle: "", rows: [] };
  }
  if ((process.env.MUSICBRAINZ_DISABLED ?? "").trim() === "1") {
    return { releaseTitle: "", rows: [] };
  }
  try {
    const j = await mbFetchJson(
      `/release/${encodeURIComponent(id)}?inc=recordings+artist-credits`
    );
    const title = String(j?.title ?? "").trim();
    const dateRaw = String((j as { date?: string }).date ?? "").trim();
    const releaseDate = dateRaw.length >= 4 ? dateRaw : undefined;
    const media = Array.isArray(j?.media) ? j.media : [];
    const rows: MbReleaseRecordingRow[] = [];
    let idx = 0;
    for (const medium of media) {
      if (!medium || typeof medium !== "object") continue;
      const tracks = Array.isArray((medium as { tracks?: unknown[] }).tracks)
        ? (medium as { tracks: unknown[] }).tracks
        : [];
      for (const tr of tracks) {
        if (!tr || typeof tr !== "object") continue;
        idx++;
        const rec = (tr as {
          recording?: { id?: string; title?: string; length?: unknown };
        }).recording;
        const rid = String(rec?.id ?? "").trim();
        if (!/^[0-9a-f-]{36}$/i.test(rid)) continue;
        const trTitle = String((tr as { title?: string }).title ?? "").trim();
        const recTitle = String(rec?.title ?? "").trim();
        const t = trTitle || recTitle || `Track ${idx}`;
        const durationSec = mbLengthMsToDurationSec(rec?.length);
        rows.push({ index: idx, recordingId: rid, title: t, durationSec });
      }
    }
    return { releaseTitle: title, releaseDate, rows };
  } catch (e) {
    if (e instanceof MetadataExternalFetchPausedError) throw e;
    return { releaseTitle: "", rows: [] };
  }
}

type ReleaseFlatPack = Awaited<ReturnType<typeof musicBrainzFlatReleaseRecordings>>;

const releaseFlatMemo = new Map<string, { at: number; data: ReleaseFlatPack }>();
const RELEASE_FLAT_MEMO_TTL_MS = 300_000;

/**
 * Dedupe `/release?inc=recordings` fetches during catalog background walks — many files share one album.
 */
export async function musicBrainzReleaseFlatMemoized(
  releaseMbid: string
): Promise<ReleaseFlatPack> {
  const id = releaseMbid.trim();
  const k = id.toLowerCase();
  const now = Date.now();
  const hit = releaseFlatMemo.get(k);
  if (hit && now - hit.at < RELEASE_FLAT_MEMO_TTL_MS) return hit.data;
  const data = await musicBrainzFlatReleaseRecordings(id);
  releaseFlatMemo.set(k, { at: now, data });
  return data;
}

export type MusicBrainzReleaseTracklistFields = {
  trackNumber?: number;
  albumTitle?: string;
  releaseDate?: string;
  durationSec?: number;
};

/**
 * Positions a recording on a release’s flattened medium order (same ordering as manual release rematch).
 * Background catalog enrich uses this so track order, canonical album title, release date, and track
 * durations align with MusicBrainz for the matched release.
 */
export async function musicBrainzFieldsFromReleaseTracklist(
  releaseMbid: string | undefined,
  recordingMbid: string | undefined
): Promise<MusicBrainzReleaseTracklistFields> {
  const rel = releaseMbid?.trim();
  const rec = recordingMbid?.trim();
  if (
    !rel ||
    !rec ||
    !/^[0-9a-f-]{36}$/i.test(rel) ||
    !/^[0-9a-f-]{36}$/i.test(rec)
  ) {
    return {};
  }
  if ((process.env.MUSICBRAINZ_DISABLED ?? "").trim() === "1") return {};
  try {
    const flat = await musicBrainzReleaseFlatMemoized(rel);
    const row = flat.rows.find(
      (r) => r.recordingId.toLowerCase() === rec.toLowerCase()
    );
    if (!row) return {};
    const out: MusicBrainzReleaseTracklistFields = {
      trackNumber: row.index,
      albumTitle: flat.releaseTitle?.trim() || undefined,
      durationSec: row.durationSec,
    };
    if (flat.releaseDate?.trim()) out.releaseDate = flat.releaseDate.trim();
    return out;
  } catch {
    return {};
  }
}
