/**
 * [SubDL](https://subdl.com/) subtitle search + download (HTTPS).
 * Requires `SUBDL_API_KEY` (free from account → API panel).
 */

import { unzipSync } from "fflate";
import { spawnSync } from "node:child_process";
import {
  mkdtempSync,
  readdirSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";

const SUBDL_SEARCH = "https://api.subdl.com/api/v1/subtitles";
const SUBDL_DL = "https://dl.subdl.com/subtitle";

export function subdlApiKeyConfigured(): boolean {
  return Boolean((process.env.SUBDL_API_KEY ?? "").trim());
}

function apiKey(): string {
  const k = (process.env.SUBDL_API_KEY ?? "").trim();
  if (!k) throw new Error("subdl_not_configured");
  return k;
}

function str(v: unknown): string | null {
  if (typeof v === "string" && v.trim()) return v.trim();
  if (typeof v === "number" && Number.isFinite(v)) return String(v);
  return null;
}

export type SubdlDownloadKind = "zip" | "rar" | "file";

/** Slug + archive type from SubDL row (`/subtitle/{id}.zip` or `.rar`). */
export function subdlArchiveIdFromSubtitleRow(
  row: Record<string, unknown>
): { fileId: string; downloadKind: "zip" | "rar" } | null {
  const parsePath = (raw: string): { fileId: string; downloadKind: "zip" | "rar" } | null => {
    const m = raw.match(/\/subtitle\/([^/?#]+)\.(zip|rar)\b/i);
    if (!m?.[1] || !m[2]) return null;
    const ext = m[2].toLowerCase() as "zip" | "rar";
    return { fileId: `${m[1]}.${ext}`, downloadKind: ext };
  };
  const dl = str(row.download_link ?? row.downloadLink ?? row.download_url);
  if (dl) {
    const parsed = parsePath(dl);
    if (parsed) return parsed;
  }
  const url = str(row.url ?? row.link ?? row.download ?? row.download_url);
  if (url) {
    const parsed = parsePath(url);
    if (parsed) return parsed;
  }
  const z = str(row.zip ?? row.zip_file ?? row.subtitle_zip ?? row.file);
  if (z?.includes("subtitle/")) {
    const parsed = parsePath(z);
    if (parsed) return parsed;
  }
  if (z && /^[\w.-]+\.(zip|rar)$/i.test(z)) {
    const ext = z.toLowerCase().endsWith(".rar") ? "rar" : "zip";
    return { fileId: z.replace(/\.(zip|rar)$/i, `.${ext}`), downloadKind: ext };
  }
  const slug = str(row.slug ?? row.subtitle_slug);
  if (slug && /^[\d\w.-]+$/.test(slug)) {
    return { fileId: `${slug.replace(/\.(zip|rar)$/i, "")}.zip`, downloadKind: "zip" };
  }
  const id = row.id;
  const sid = row.subtitle_id ?? row.sub_id;
  if (typeof id === "number" && typeof sid === "number") {
    return {
      fileId: `${Math.floor(id)}-${Math.floor(sid)}.zip`,
      downloadKind: "zip",
    };
  }
  if (typeof id === "string" && /^[\d-]+$/.test(id)) {
    return { fileId: `${id.replace(/\.(zip|rar)$/i, "")}.zip`, downloadKind: "zip" };
  }
  if (typeof id === "number" && Number.isFinite(id)) {
    return { fileId: `${String(Math.floor(id))}.zip`, downloadKind: "zip" };
  }
  return null;
}

/** @deprecated use subdlArchiveIdFromSubtitleRow */
export function subdlZipSlugFromSubtitleRow(
  row: Record<string, unknown>
): string | null {
  const parsed = subdlArchiveIdFromSubtitleRow(row);
  return parsed ? parsed.fileId.replace(/\.(zip|rar)$/i, "") : null;
}

export type SubdlSearchCandidate = {
  fileId: string;
  fileName: string;
  subtitleId: string;
  release: string | null;
  language: string | null;
  hearingImpaired: boolean;
  downloadCount: number | null;
  season: number | null;
  episode: number | null;
  episodeFrom: number | null;
  episodeEnd: number | null;
  fullSeason: boolean;
  /** `file` = direct `.srt` from `unpack_files`; `zip` = archive on CDN. */
  downloadKind: SubdlDownloadKind;
};

/** `https://dl.subdl.com/subtitle/{n_id}/{file_n_id}` path segment. */
export function subdlFileIdFromUnpackPath(pathOrUrl: string): string | null {
  const m = pathOrUrl.match(/\/subtitle\/([^/?#]+\/[^/?#]+)\/?$/i);
  return m?.[1] ?? null;
}

function numOrNull(v: unknown): number | null {
  if (typeof v === "number" && Number.isFinite(v)) {
    const n = Math.floor(v);
    return n > 0 ? n : null;
  }
  if (typeof v === "string") {
    const n = Math.floor(Number(v.trim()));
    return Number.isFinite(n) && n > 0 ? n : null;
  }
  return null;
}

export function mapSubdlUnpackFileToCandidate(
  parent: Record<string, unknown>,
  file: Record<string, unknown>
): SubdlSearchCandidate | null {
  const url = str(file.url);
  const fileId = url ? subdlFileIdFromUnpackPath(url) : null;
  if (!fileId) return null;
  const lang =
    str(file.language ?? file.lang ?? file.lang_code ?? file.lang_name) ??
    str(parent.lang ?? parent.language ?? parent.lang_code ?? parent.lang_name);
  const release =
    str(file.release_name ?? file.release) ??
    str(parent.release_name ?? parent.release ?? parent.version) ??
    str(parent.author ?? parent.uploader);
  const fileName =
    str(file.name ?? file.filename ?? file.file_name) ??
    (lang ? `${lang.toLowerCase().replace(/[^a-z0-9_-]/gi, "_")}.srt` : "subtitle.srt");
  return {
    fileId,
    fileName,
    subtitleId: fileId,
    release,
    language: lang,
    hearingImpaired:
      file.hi === true ||
      file.hearing_impaired === true ||
      file.hi === 1 ||
      parent.hi === true ||
      parent.hearing_impaired === true ||
      parent.hi === 1,
    downloadCount: null,
    season: numOrNull(file.season ?? parent.season),
    episode: numOrNull(file.episode ?? parent.episode),
    episodeFrom: null,
    episodeEnd: null,
    fullSeason: false,
    downloadKind: "file",
  };
}

export function collectCandidatesFromSubtitleRows(
  raw: unknown[]
): SubdlSearchCandidate[] {
  const candidates: SubdlSearchCandidate[] = [];
  const seen = new Set<string>();
  const add = (c: SubdlSearchCandidate | null) => {
    if (!c || seen.has(c.fileId)) return;
    seen.add(c.fileId);
    candidates.push(c);
  };

  for (const row of raw) {
    if (!row || typeof row !== "object") continue;
    const rec = row as Record<string, unknown>;
    const unpack = rec.unpack_files ?? rec.unpackFiles;
    const unpackCandidates: SubdlSearchCandidate[] = [];
    if (Array.isArray(unpack)) {
      for (const f of unpack) {
        if (!f || typeof f !== "object") continue;
        const c = mapSubdlUnpackFileToCandidate(rec, f as Record<string, unknown>);
        if (c) unpackCandidates.push(c);
      }
    }
    if (unpackCandidates.length > 0) {
      for (const c of unpackCandidates) add(c);
      if (rec.full_season === true || rec.fullSeason === true || rec.full_season === 1) {
        continue;
      }
    }
    add(mapSubdlRowToCandidate(rec));
  }
  return candidates;
}

/**
 * Infer a multi-episode range from SubDL release/name text when the API omits
 * `episode_from` / `episode_end` (common for packs labeled "Episodes 1-15").
 */
export function inferEpisodeRangeFromLabel(text: string): {
  from?: number;
  end?: number;
} {
  const t = text.replace(/\s+/g, " ").trim();
  if (!t) return {};

  const take = (a: string, b: string): { from?: number; end?: number } => {
    const from = Math.floor(Number(a));
    const end = Math.floor(Number(b));
    if (!Number.isFinite(from) || !Number.isFinite(end) || from <= 0 || end < from) {
      return {};
    }
    return { from, end };
  };

  let m = t.match(/\bepisodes?\s+(\d{1,3})\s*[-–—]\s*(\d{1,3})\b/i);
  if (m) return take(m[1]!, m[2]!);

  m = t.match(/\beps?\.?\s+(\d{1,3})\s*[-–—]\s*(\d{1,3})\b/i);
  if (m) return take(m[1]!, m[2]!);

  m = t.match(/\be(\d{1,3})\s*[-–—]\s*e(\d{1,3})\b/i);
  if (m) return take(m[1]!, m[2]!);

  m = t.match(/\bs\d{1,2}e(\d{1,3})\s*[-–—]\s*(?:s\d{1,2})?e?(\d{1,3})\b/i);
  if (m) return take(m[1]!, m[2]!);

  return {};
}

export function mapSubdlRowToCandidate(
  row: Record<string, unknown>
): SubdlSearchCandidate | null {
  const archive = subdlArchiveIdFromSubtitleRow(row);
  if (!archive) return null;
  const { fileId, downloadKind } = archive;
  const lang =
    str(row.lang ?? row.language ?? row.lang_code ?? row.lang_name) ??
    str(row.Lang);
  const release =
    str(row.release_name ?? row.release ?? row.version) ??
    str(row.author ?? row.uploader) ??
    str(row.comment);
  const fileName =
    str(row.name ?? row.filename ?? row.file_name) ??
    (lang ? `${lang.toLowerCase().replace(/[^a-z0-9_-]/gi, "_")}.srt` : "subtitle.srt");
  const seasonRaw = row.season;
  const episodeRaw = row.episode;
  let episodeFrom = numOrNull(row.episode_from ?? row.episodeFrom);
  let episodeEnd = numOrNull(row.episode_end ?? row.episodeEnd);
  const episode = numOrNull(episodeRaw);
  if (episodeFrom == null || episodeEnd == null) {
    const inferred = inferEpisodeRangeFromLabel(
      [release, fileName].filter(Boolean).join(" ")
    );
    if (inferred.from != null && inferred.end != null) {
      episodeFrom = inferred.from;
      episodeEnd = inferred.end;
    }
  }
  return {
    fileId,
    fileName,
    subtitleId: fileId,
    release,
    language: lang,
    hearingImpaired:
      row.hi === true ||
      row.hearing_impaired === true ||
      row.hi === 1 ||
      str(row.flags)?.toLowerCase().includes("hi") === true,
    downloadCount: null,
    season: numOrNull(seasonRaw),
    episode,
    episodeFrom,
    episodeEnd,
    fullSeason:
      row.full_season === true ||
      row.fullSeason === true ||
      row.full_season === 1,
    downloadKind,
  };
}

/** Whether a SubDL row covers a specific TV episode (exact, range, or season pack). */
export function candidateMatchesTvEpisode(
  c: SubdlSearchCandidate,
  season: number,
  episode: number
): boolean {
  if (c.season != null && c.season > 0 && c.season !== season) return false;

  const from = c.episodeFrom;
  const end = c.episodeEnd;
  // Ranges must win over a misleading `episode` start tag (SubDL often sets
  // episode=1 for "Episodes 1-15" packs).
  if (from != null && end != null && end >= from) {
    return episode >= from && episode <= end;
  }

  if (c.fullSeason) return true;

  if (c.episode != null && c.episode > 0) return c.episode === episode;

  // Season-level archive with no per-episode metadata.
  return true;
}

function rankTvEpisodeCandidate(
  c: SubdlSearchCandidate,
  episode: number
): number {
  const from = c.episodeFrom;
  const end = c.episodeEnd;
  if (from != null && end != null && from === end && from === episode) return 0;
  if (
    c.episode === episode &&
    (from == null || end == null || from === end)
  ) {
    return 0;
  }
  if (from != null && end != null && end > from) return 1;
  if (c.fullSeason) return 3;
  return 2;
}

/** Prefer exact episode rows, then multi-episode packs, then unlabeled/full-season. */
export function filterSubdlCandidatesForTvEpisode(
  candidates: SubdlSearchCandidate[],
  season: number,
  episode: number
): SubdlSearchCandidate[] {
  const matches = candidates.filter((c) =>
    candidateMatchesTvEpisode(c, season, episode)
  );
  if (matches.length === 0) return [];

  matches.sort((a, b) => {
    const ra = rankTvEpisodeCandidate(a, episode);
    const rb = rankTvEpisodeCandidate(b, episode);
    if (ra !== rb) return ra - rb;
    const ae = a.episode ?? a.episodeFrom ?? 0;
    const be = b.episode ?? b.episodeFrom ?? 0;
    return ae - be;
  });

  const nonFull = matches.filter((c) => !c.fullSeason);
  return nonFull.length > 0 ? nonFull : matches;
}

export type SubdlSearchHints = {
  tmdbId?: number;
  imdbId?: string;
  filmName?: string;
  fileName?: string;
  type?: "movie" | "tv";
  seasonNumber?: number;
  episodeNumber?: number;
  languages?: string;
};

/** `S02E05`, `2x05`, `Season 1 Episode 2` → strip from title + parsed season/episode. */
export function parseTvEpisodeFromFilmTitle(raw: string): {
  cleanTitle: string;
  season?: number;
  episode?: number;
} {
  let s = raw.replace(/\s+/g, " ").trim();
  let season: number | undefined;
  let episode: number | undefined;

  const apply = (re: RegExp, gS: number, gE: number) => {
    const m = s.match(re);
    if (!m) return false;
    const ss = Math.floor(Number(m[gS]));
    const ee = Math.floor(Number(m[gE]));
    if (!Number.isFinite(ss) || !Number.isFinite(ee) || ss < 0 || ee < 0) {
      return false;
    }
    season = ss;
    episode = ee;
    s = s.replace(re, " ");
    return true;
  };

  if (!apply(/\b[Ss](\d{1,2})[Ee](\d{1,4})\b/, 1, 2)) {
    if (!apply(/\b(\d{1,2})[xX](\d{1,4})\b/, 1, 2)) {
      apply(/\bSeason\s*(\d+)\s*(?:[,/-]|\s+)?\s*Episode\s*(\d+)\b/i, 1, 2);
    }
  }

  s = s
    .replace(/\s+/g, " ")
    .replace(/[._\-–—]+$/g, "")
    .trim();
  return { cleanTitle: s, season, episode };
}

function stableHintKey(h: SubdlSearchHints): string {
  return JSON.stringify({
    tmdbId: h.tmdbId ?? null,
    imdbId: h.imdbId ?? null,
    filmName: (h.filmName ?? "").trim(),
    fileName: (h.fileName ?? "").trim(),
    type: h.type ?? null,
    seasonNumber: h.seasonNumber ?? null,
    episodeNumber: h.episodeNumber ?? null,
    languages: (h.languages ?? "").trim(),
  });
}

function collectFilmNameFragments(film?: string, fileFallback?: string): string[] {
  const out: string[] = [];
  const seen = new Set<string>();
  const add = (x: string) => {
    const t = x.replace(/\s+/g, " ").trim();
    if (!t) return;
    const k = t.toLowerCase();
    if (seen.has(k)) return;
    seen.add(k);
    out.push(t);
  };
  if (film?.trim()) {
    add(film.trim());
    for (const part of film.split(/[|;,\n]+/)) add(part);
  }
  const fb = fileFallback
    ?.replace(/\.[^.]+$/, "")
    .replace(/[._]/g, " ")
    .replace(/\s+/g, " ")
    .trim();
  if (fb) add(fb);
  return out;
}

/** Ordered looser variants (clean title, drop S/E, movie fallback, split tokens, prefixes). */
function collectSubdlSearchHintVariants(base: SubdlSearchHints): SubdlSearchHints[] {
  const films = collectFilmNameFragments(base.filmName, base.fileName);
  const ordered: SubdlSearchHints[] = [];
  const seen = new Set<string>();
  const push = (h: SubdlSearchHints): boolean => {
    const fn = h.filmName?.replace(/\s+/g, " ").trim();
    if (!fn) return true;
    const k = stableHintKey(h);
    if (seen.has(k)) return true;
    seen.add(k);
    ordered.push(h);
    return ordered.length < 26;
  };

  for (const film of films) {
    const parsed = parseTvEpisodeFromFilmTitle(film);
    const mergedS =
      base.seasonNumber != null && Number.isFinite(base.seasonNumber)
        ? Math.floor(base.seasonNumber)
        : parsed.season;
    const mergedE =
      base.episodeNumber != null && Number.isFinite(base.episodeNumber)
        ? Math.floor(base.episodeNumber)
        : parsed.episode;
    const cleaned = parsed.cleanTitle.trim();
    const isTv = base.type === "tv";

    if (isTv && cleaned.length > 0) {
      if (
        mergedS != null &&
        mergedE != null &&
        Number.isFinite(mergedS) &&
        Number.isFinite(mergedE)
      ) {
        if (
          !push({
            ...base,
            filmName: cleaned,
            seasonNumber: mergedS,
            episodeNumber: mergedE,
          })
        )
          break;
      }
      if (!push({ ...base, filmName: cleaned })) break;
      if (
        !push({
          ...base,
          filmName: cleaned,
          seasonNumber: undefined,
          episodeNumber: undefined,
        })
      )
        break;
      if (
        !push({
          ...base,
          filmName: cleaned,
          type: "movie",
          seasonNumber: undefined,
          episodeNumber: undefined,
        })
      )
        break;

      if (cleaned.length > 24) {
        const words = cleaned.split(/\s+/).filter(Boolean);
        if (words.length >= 4) {
          for (let n = Math.min(5, words.length - 1); n >= 3; n--) {
            const shortT = words.slice(0, n).join(" ");
            if (mergedS != null && mergedE != null) {
              if (
                !push({
                  ...base,
                  filmName: shortT,
                  seasonNumber: mergedS,
                  episodeNumber: mergedE,
                })
              )
                break;
            }
            if (!push({ ...base, filmName: shortT })) break;
            if (
              !push({
                ...base,
                filmName: shortT,
                seasonNumber: undefined,
                episodeNumber: undefined,
              })
            )
              break;
            if (ordered.length >= 26) break;
          }
        }
      }
    }

    if (!push({ ...base, filmName: film })) break;
    if (ordered.length >= 26) break;
  }

  return ordered;
}

async function subdlSearchSubtitlesOnce(
  hints: SubdlSearchHints
): Promise<{ totalCount: number; candidates: SubdlSearchCandidate[] }> {
  const qs = new URLSearchParams();
  qs.set("api_key", apiKey());
  if (hints.tmdbId != null && Number.isFinite(hints.tmdbId)) {
    qs.set("tmdb_id", String(Math.floor(hints.tmdbId)));
  }
  const imdb = hints.imdbId?.trim();
  if (imdb) {
    const norm = /^tt\d+/i.test(imdb) ? imdb : `tt${imdb.replace(/\D/g, "")}`;
    if (/^tt\d+$/i.test(norm)) qs.set("imdb_id", norm);
  }
  const fn = hints.filmName?.replace(/\s+/g, " ").trim();
  if (fn) qs.set("film_name", fn);
  const file = hints.fileName?.trim();
  if (file) qs.set("file_name", file);
  if (hints.type === "movie" || hints.type === "tv") {
    qs.set("type", hints.type);
  }
  if (hints.seasonNumber != null && Number.isFinite(hints.seasonNumber)) {
    qs.set("season_number", String(Math.floor(hints.seasonNumber)));
  }
  // Episode is filtered locally — sending episode_number to SubDL often returns only
  // full-season packs and drops per-episode / multi-episode archives (.zip/.rar).
  const langs = (hints.languages ?? "EN").replace(/\s+/g, "").trim() || "EN";
  qs.set("languages", langs);
  qs.set("subs_per_page", "30");
  qs.set("unpack", "1");

  const url = `${SUBDL_SEARCH}?${qs.toString()}`;
  const r = await fetch(url, {
    method: "GET",
    headers: { Accept: "application/json" },
    signal: AbortSignal.timeout(60_000),
  });
  const j = (await r.json().catch(() => ({}))) as {
    status?: boolean;
    statusCode?: number;
    message?: string;
    error?: string;
    subtitles?: unknown[];
  };
  if (!r.ok || j.status === false) {
    const msg =
      typeof j.message === "string" && j.message.trim()
        ? j.message.trim()
        : typeof j.error === "string"
          ? j.error.trim()
          : `HTTP ${r.status}`;
    throw new Error(`subdl_search_failed: ${msg}`);
  }
  const raw = Array.isArray(j.subtitles) ? j.subtitles : [];
  const candidates = collectCandidatesFromSubtitleRows(raw);
  // For TV searches with a known target episode, prefer exact / range packs over
  // full-season zips. Multi-episode archives use episode_from/end (or inferred
  // "Episodes N-M" labels) — never treat episode=start as an exact-only match.
  if (
    hints.type === "tv" &&
    hints.seasonNumber != null &&
    Number.isFinite(hints.seasonNumber) &&
    hints.episodeNumber != null &&
    Number.isFinite(hints.episodeNumber)
  ) {
    const s = Math.floor(hints.seasonNumber);
    const e = Math.floor(hints.episodeNumber);
    const filtered = filterSubdlCandidatesForTvEpisode(candidates, s, e);
    if (filtered.length > 0) {
      return { totalCount: filtered.length, candidates: filtered };
    }
  }
  if (raw.length > 0 && candidates.length === 0) {
    console.warn(
      "[Home Cinema] subdl: API returned subtitles but none mapped to download ids; first row:",
      JSON.stringify(raw[0]).slice(0, 800)
    );
  }
  return { totalCount: candidates.length, candidates };
}

/**
 * SubDL search with **fallback hints**: strips `S02E05` / `2x05` into show title + S/E,
 * retries without season/episode, tries `type=movie`, splits `film_name` on `|;,`,
 * shortens long titles, and retries **without TMDB** when a TMDB id was sent (wrong match).
 */
export async function subdlSearchSubtitles(
  hints: SubdlSearchHints
): Promise<{ totalCount: number; candidates: SubdlSearchCandidate[] }> {
  const variants = collectSubdlSearchHintVariants(hints);
  let lastErr: Error | null = null;
  let bestEmpty: { totalCount: number; candidates: SubdlSearchCandidate[] } | null =
    null;

  const tryOne = async (
    h: SubdlSearchHints
  ): Promise<{ totalCount: number; candidates: SubdlSearchCandidate[] } | null> => {
    const res = await subdlSearchSubtitlesOnce(h);
    if (res.totalCount > 0) return res;
    bestEmpty = res;
    return null;
  };

  for (const h of variants) {
    try {
      const ok = await tryOne(h);
      if (ok) return ok;
    } catch (e) {
      lastErr = e instanceof Error ? e : new Error(String(e));
    }
    if (h.tmdbId != null) {
      try {
        const ok = await tryOne({ ...h, tmdbId: undefined });
        if (ok) return ok;
      } catch (e) {
        lastErr = e instanceof Error ? e : new Error(String(e));
      }
    }
  }

  if (bestEmpty) return bestEmpty;
  if (lastErr) throw lastErr;
  return { totalCount: 0, candidates: [] };
}

export function extractFirstSrtFromZipBuffer(buf: Buffer): string {
  const files = unzipSync(new Uint8Array(buf));
  const names = Object.keys(files);
  const srtName = names.find((n) => n.toLowerCase().endsWith(".srt"));
  if (!srtName) {
    throw new Error("subdl_zip_no_srt");
  }
  const text = new TextDecoder("utf-8", { fatal: false }).decode(
    files[srtName]!
  );
  const t = text.replace(/^\uFEFF/, "").trim();
  if (!t) throw new Error("subdl_zip_empty_srt");
  return t;
}

/** Best-effort season/episode from a `.srt` path inside a SubDL zip. */
export function parseSeasonEpisodeFromZipSrtName(name: string): {
  season?: number;
  episode?: number;
} {
  const n = name.replace(/\\/g, "/");
  const seMatch =
    n.match(/(?:^|[/._\-[(\s])s(\d{1,2})e(\d{1,2})(?:[._\-\])\s]|$|\.)/i) ??
    n.match(/(?:^|[/._\-[(\s])(\d{1,2})x(\d{1,2})(?:[._\-\])\s]|$|\.)/i);
  if (seMatch) {
    return {
      season: Number.parseInt(seMatch[1]!, 10),
      episode: Number.parseInt(seMatch[2]!, 10),
    };
  }
  const epOnly = n.match(/(?:^|[/._-])e(\d{1,3})(?:[._-]|$|\.)/i);
  if (epOnly) {
    return { episode: Number.parseInt(epOnly[1]!, 10) };
  }
  const epWord = n.match(/(?:^|[/._-])ep[\s._-]*(\d{1,3})(?:[._-]|$|\.)/i);
  if (epWord) {
    return { episode: Number.parseInt(epWord[1]!, 10) };
  }
  return {};
}

export type SubdlZipSrtEntry = {
  name: string;
  text: string;
  season?: number;
  episode?: number;
};

export function listSrtsFromZipBuffer(buf: Buffer): SubdlZipSrtEntry[] {
  const files = unzipSync(new Uint8Array(buf));
  const out: SubdlZipSrtEntry[] = [];
  for (const name of Object.keys(files)) {
    if (name.endsWith("/") || !name.toLowerCase().endsWith(".srt")) continue;
    const text = new TextDecoder("utf-8", { fatal: false })
      .decode(files[name]!)
      .replace(/^\uFEFF/, "")
      .trim();
    if (!text) continue;
    const parsed = parseSeasonEpisodeFromZipSrtName(name);
    out.push({ name, text, ...parsed });
  }
  return out;
}

function scoreZipEntryForEpisode(
  name: string,
  season?: number,
  episode?: number
): number {
  const n = name.toLowerCase();
  if (!n.endsWith(".srt")) return -1;
  if (season == null || episode == null) return 0;
  const s2 = String(season).padStart(2, "0");
  const e2 = String(episode).padStart(2, "0");
  if (new RegExp(`\\bs${s2}e${e2}\\b`, "i").test(n)) return 100;
  if (new RegExp(`\\b${season}x${e2}\\b`, "i").test(n)) return 95;
  if (new RegExp(`\\b${season}x${episode}\\b`, "i").test(n)) return 95;
  if (new RegExp(`\\be${e2}\\b`, "i").test(n)) return 50;
  if (new RegExp(`\\bep\\s*${episode}\\b`, "i").test(n)) return 45;
  return 0;
}

export function extractBestSrtFromZipBuffer(
  buf: Buffer,
  opts?: { seasonNumber?: number; episodeNumber?: number }
): string {
  const files = unzipSync(new Uint8Array(buf));
  const names = Object.keys(files).filter((n) => n.toLowerCase().endsWith(".srt"));
  if (names.length === 0) throw new Error("subdl_zip_no_srt");
  if (names.length === 1 || !opts?.seasonNumber || !opts?.episodeNumber) {
    return extractFirstSrtFromZipBuffer(buf);
  }
  const s = Math.floor(opts.seasonNumber);
  const e = Math.floor(opts.episodeNumber);
  let best = names[0]!;
  let bestScore = -1;
  for (const n of names) {
    const sc = scoreZipEntryForEpisode(n, s, e);
    if (sc > bestScore) {
      bestScore = sc;
      best = n;
    }
  }
  const text = new TextDecoder("utf-8", { fatal: false }).decode(files[best]!);
  const t = text.replace(/^\uFEFF/, "").trim();
  if (!t) throw new Error("subdl_zip_empty_srt");
  return t;
}

function listSrtPathsInDir(dir: string): string[] {
  const out: string[] = [];
  for (const ent of readdirSync(dir, { withFileTypes: true })) {
    const fp = path.join(dir, ent.name);
    if (ent.isDirectory()) out.push(...listSrtPathsInDir(fp));
    else if (ent.name.toLowerCase().endsWith(".srt")) out.push(fp);
  }
  return out;
}

export function extractBestSrtFromRarBuffer(
  buf: Buffer,
  opts?: { seasonNumber?: number; episodeNumber?: number }
): string {
  const entries = listSrtsFromRarBuffer(buf);
  if (entries.length === 0) throw new Error("subdl_rar_no_srt");
  if (entries.length === 1 || !opts?.seasonNumber || !opts?.episodeNumber) {
    const t = entries[0]!.text;
    if (!t) throw new Error("subdl_zip_empty_srt");
    return t;
  }
  const s = Math.floor(opts.seasonNumber);
  const e = Math.floor(opts.episodeNumber);
  let best = entries[0]!;
  let bestScore = -1;
  for (const entry of entries) {
    const sc = scoreZipEntryForEpisode(entry.name, s, e);
    if (sc > bestScore) {
      bestScore = sc;
      best = entry;
    }
  }
  if (!best.text) throw new Error("subdl_zip_empty_srt");
  return best.text;
}

/** Extract every non-empty `.srt` from a SubDL `.rar` (via `unar`). */
export function listSrtsFromRarBuffer(buf: Buffer): SubdlZipSrtEntry[] {
  const dir = mkdtempSync(path.join(tmpdir(), "subdl-rar-"));
  try {
    const archive = path.join(dir, "pack.rar");
    writeFileSync(archive, buf);
    const r = spawnSync(
      "unar",
      ["-force-overwrite", "-no-directory", "-o", dir, archive],
      { encoding: "utf8", timeout: 120_000, maxBuffer: 256 * 1024 }
    );
    if (r.status !== 0) {
      const msg = (r.stderr || r.stdout || "").trim();
      throw new Error(msg ? `subdl_rar_extract_failed: ${msg}` : "subdl_rar_extract_failed");
    }
    const out: SubdlZipSrtEntry[] = [];
    for (const fp of listSrtPathsInDir(dir)) {
      const text = readFileSync(fp, "utf8").replace(/^\uFEFF/, "").trim();
      if (!text) continue;
      const name = path.basename(fp);
      const parsed = parseSeasonEpisodeFromZipSrtName(name);
      out.push({ name, text, ...parsed });
    }
    return out;
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

function subdlArchiveDownloadUrl(fileId: string): string {
  const id = fileId.trim();
  if (id.includes("/")) {
    if (!/^[\w./-]+$/.test(id)) {
      throw new Error("subdl_bad_subtitle_id");
    }
    return `${SUBDL_DL}/${id
      .split("/")
      .map((part) => encodeURIComponent(part))
      .join("/")}`;
  }
  if (!/^[\w.-]+$/.test(id)) {
    throw new Error("subdl_bad_subtitle_id");
  }
  if (/\.(zip|rar)$/i.test(id)) {
    return `${SUBDL_DL}/${encodeURIComponent(id)}`;
  }
  return `${SUBDL_DL}/${encodeURIComponent(id)}.zip`;
}

/** SubDL often labels multi-episode RAR packs as `.zip` in the API. */
export function bufferLooksLikeRar(buf: Buffer): boolean {
  return (
    buf.length >= 7 &&
    buf[0] === 0x52 &&
    buf[1] === 0x61 &&
    buf[2] === 0x72 &&
    buf[3] === 0x21
  );
}

export function bufferLooksLikeZip(buf: Buffer): boolean {
  return buf.length >= 2 && buf[0] === 0x50 && buf[1] === 0x4b;
}

/**
 * CDN slug variants: SubDL search may advertise `.rar` while only `.zip`
 * (still RAR bytes) is published, or the reverse.
 */
export function subdlArchiveSlugCandidates(fileId: string): string[] {
  const id = fileId.trim();
  if (!id || id.includes("/")) return [id];
  const out: string[] = [];
  const seen = new Set<string>();
  const add = (s: string) => {
    const t = s.trim();
    if (!t || seen.has(t)) return;
    seen.add(t);
    out.push(t);
  };
  add(id);
  if (/\.rar$/i.test(id)) {
    add(id.replace(/\.rar$/i, ".zip"));
    add(id.replace(/\.rar$/i, ""));
  } else if (/\.zip$/i.test(id)) {
    add(id.replace(/\.zip$/i, ".rar"));
    add(id.replace(/\.zip$/i, ""));
  } else {
    add(`${id}.zip`);
    add(`${id}.rar`);
  }
  return out;
}

export async function subdlDownloadZipBuffer(zipSlug: string): Promise<Buffer> {
  if (zipSlug.trim().includes("/")) {
    throw new Error("subdl_bad_subtitle_id");
  }
  let saw404 = false;
  let lastErr: Error | null = null;
  for (const slug of subdlArchiveSlugCandidates(zipSlug)) {
    const url = subdlArchiveDownloadUrl(slug);
    try {
      const r = await fetch(url, {
        method: "GET",
        headers: { Accept: "*/*" },
        signal: AbortSignal.timeout(120_000),
      });
      if (r.status === 404) {
        saw404 = true;
        continue;
      }
      if (!r.ok) {
        lastErr = new Error(`subdl_download_failed: HTTP ${r.status}`);
        continue;
      }
      return Buffer.from(await r.arrayBuffer());
    } catch (e) {
      lastErr = e instanceof Error ? e : new Error(String(e));
    }
  }
  if (saw404 && !lastErr) {
    throw new Error("subdl_subtitle_not_found");
  }
  throw lastErr ?? new Error("subdl_subtitle_not_found");
}

async function subdlDownloadRawSubtitleText(subtitleId: string): Promise<string> {
  const url = subdlArchiveDownloadUrl(subtitleId);
  const r = await fetch(url, {
    method: "GET",
    headers: { Accept: "text/plain, application/octet-stream, */*" },
    signal: AbortSignal.timeout(120_000),
  });
  if (r.status === 404) {
    throw new Error("subdl_subtitle_not_found");
  }
  if (!r.ok) {
    throw new Error(`subdl_download_failed: HTTP ${r.status}`);
  }
  const text = (await r.text()).replace(/^\uFEFF/, "").trim();
  if (!text) throw new Error("subdl_zip_empty_srt");
  return text;
}

export async function subdlDownloadSubtitleSrt(
  subtitleId: string,
  opts?: { seasonNumber?: number; episodeNumber?: number }
): Promise<string> {
  const id = subtitleId.trim();
  if (id.includes("/")) {
    return subdlDownloadRawSubtitleText(id);
  }
  const buf = await subdlDownloadZipBuffer(id);
  if (/\.rar$/i.test(id) || bufferLooksLikeRar(buf)) {
    return extractBestSrtFromRarBuffer(buf, opts);
  }
  return extractBestSrtFromZipBuffer(buf, opts);
}
