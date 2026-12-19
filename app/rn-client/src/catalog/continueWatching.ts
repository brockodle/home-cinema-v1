/**
 * Continue Watching helpers — Flutter `library_home_screen` collapse + labels.
 */

import {
  episodeNumberFromTvPath,
  seasonNumberFromTvPath,
} from './tvSeasonEpisode';
import {
  resolveBackdropUri,
  resolveEpisodeStillUri,
  resolvePosterUri,
} from './catalogImages';

export type ContinueWatchingRow = {
  path: string;
  root: number;
  positionSec: number;
  durationSec: number | null;
  updatedAt?: string;
  completed?: boolean;
  /** Display title (show name for TV, movie title for movies). */
  title: string;
  /** Season · Episode · timestamp (TV) or timestamp (movie). */
  subtitle: string;
  /** Landscape thumb URI (still/backdrop preferred). */
  thumbUri: string | null;
  isTv: boolean;
  meta?: Record<string, unknown>;
};

function pathNorm(p: string): string {
  return p.replace(/\\/g, '/');
}

export function inferTvShowFolderTitleFromRelPath(
  relPath: string
): string | null {
  const segs = pathNorm(relPath)
    .split('/')
    .map((s) => {
      try {
        return decodeURIComponent(s);
      } catch {
        return s;
      }
    })
    .filter((s) => s.trim());
  if (segs.length < 2) return null;

  const videoRe =
    /\.(mkv|mp4|m4v|avi|mov|webm|ts|m2ts|mpg|mpeg|wmv|flv|ogv)$/i;
  const fileSeg = segs[segs.length - 1] ?? '';
  if (!videoRe.test(fileSeg)) return null;

  const tvIdx = segs.findIndex((s) => {
    const n = s.trim().toLowerCase();
    return n === 'tv shows' || n === 'tv-shows';
  });
  const tail = tvIdx >= 0 ? segs.slice(tvIdx + 1) : segs;
  if (tail.length < 2) return null;

  const pretty = (s: string) => s.replace(/[._]+/g, ' ').trim();

  const isSeason = (name: string) =>
    /^(?:season|series|s)\s*\d+/i.test(name.trim()) ||
    /^s\d{1,2}$/i.test(name.trim()) ||
    /^specials?$/i.test(name.trim()) ||
    /^extras?$/i.test(name.trim());

  if (tail.length === 2) {
    const t = pretty(tail[0]!);
    return t || null;
  }

  // Show / Season / file — or Show / file under TV Shows
  if (isSeason(tail[tail.length - 2]!)) {
    const t = pretty(tail[0]!);
    return t || null;
  }
  const t = pretty(tail[0]!);
  return t || null;
}

export function progressRowLooksLikeTv(
  path: string,
  meta?: Record<string, unknown> | null
): boolean {
  if (meta) {
    const k = String(meta.kind ?? '').toLowerCase();
    const c = String(meta.category ?? '').toLowerCase();
    if (k === 'tv' || c === 'tv') return true;
  }
  const norm = pathNorm(path).toLowerCase();
  if (norm.includes('/tv shows/') || norm.includes('/tv-shows/')) return true;
  return seasonNumberFromTvPath(path) != null;
}

function formatResumeHhMm(sec: number): string {
  const s = Math.max(0, Math.floor(sec));
  let mins = Math.floor(s / 60);
  if (mins === 0 && s >= 1) mins = 1;
  const h = Math.floor(mins / 60);
  const m = mins % 60;
  return `${h.toString().padStart(2, '0')}:${m.toString().padStart(2, '0')}`;
}

export function continueWatchingTimestamp(
  pos: number,
  dur: number | null | undefined
): string {
  if (dur != null && dur > 1) {
    return `${formatResumeHhMm(pos)} / ${formatResumeHhMm(dur)}`;
  }
  return formatResumeHhMm(pos);
}

export function continueWatchingShowKey(
  path: string,
  meta?: Record<string, unknown> | null
): string {
  const fromMeta =
    (typeof meta?.tvShowTitle === 'string' && meta.tvShowTitle.trim()) ||
    (typeof meta?.showTitle === 'string' && meta.showTitle.trim()) ||
    '';
  if (fromMeta) return fromMeta.toLowerCase();
  const inferred = inferTvShowFolderTitleFromRelPath(path);
  if (inferred) return inferred.toLowerCase();
  return pathNorm(path).toLowerCase();
}

export function continueWatchingLabels(
  path: string,
  pos: number,
  dur: number | null | undefined,
  meta?: Record<string, unknown> | null
): { title: string; subtitle: string; isTv: boolean } {
  const ts = continueWatchingTimestamp(pos, dur);
  const isTv = progressRowLooksLikeTv(path, meta);

  if (isTv) {
    const showTitle =
      (typeof meta?.tvShowTitle === 'string' && meta.tvShowTitle.trim()) ||
      inferTvShowFolderTitleFromRelPath(path) ||
      pathNorm(path).split('/').slice(0, -2)[0] ||
      pathNorm(path).split('/').pop() ||
      path;

    let season =
      typeof meta?.seasonNumber === 'number'
        ? meta.seasonNumber
        : typeof meta?.season === 'number'
          ? meta.season
          : null;
    if (season != null && season < 0) season = null;
    season ??= seasonNumberFromTvPath(path);

    let episode =
      typeof meta?.episodeNumber === 'number'
        ? meta.episodeNumber
        : typeof meta?.episode === 'number'
          ? meta.episode
          : null;
    episode ??= episodeNumberFromTvPath(path);

    const parts: string[] = [];
    if (season != null && episode != null) {
      parts.push(`Season ${season} · Episode ${episode}`);
    } else if (season != null) {
      parts.push(`Season ${season}`);
    } else if (episode != null) {
      parts.push(`Episode ${episode}`);
    }

    const epTitle = String(
      meta?.episodeTitle ?? meta?.title ?? ''
    ).trim();
    if (
      epTitle &&
      epTitle.toLowerCase() !== showTitle.trim().toLowerCase()
    ) {
      parts.push(epTitle);
    }
    parts.push(ts);
    return { title: showTitle, subtitle: parts.join(' · '), isTv: true };
  }

  const movieTitle =
    (typeof meta?.title === 'string' && meta.title.trim()) ||
    pathNorm(path).split('/').pop() ||
    path;
  return { title: movieTitle, subtitle: ts, isTv: false };
}

/** Landscape thumb: episode still → backdrop → poster. */
export function continueWatchingThumbUri(
  meta?: Record<string, unknown> | null,
  isTv = false
): string | null {
  if (!meta) return null;
  if (isTv) {
    return (
      resolveEpisodeStillUri(meta) ||
      resolveBackdropUri(meta) ||
      (typeof meta.stillUrl === 'string' ? meta.stillUrl : null) ||
      resolvePosterUri(meta)
    );
  }
  return (
    resolveBackdropUri(meta) ||
    resolvePosterUri(meta) ||
    (typeof meta.posterUrl === 'string' ? meta.posterUrl : null)
  );
}

function sortKey(row: { updatedAt?: string; positionSec?: number }): number {
  if (row.updatedAt) {
    const t = Date.parse(row.updatedAt);
    if (Number.isFinite(t)) return t;
  }
  return row.positionSec ?? 0;
}

/**
 * One CW tile per TV series (latest by updatedAt); movies stay separate.
 * Skips completed rows.
 */
export function collapseContinueWatchingByShow(
  entries: Record<string, unknown>[],
  metaByPath?: Map<string, Record<string, unknown>>
): ContinueWatchingRow[] {
  const movies: ContinueWatchingRow[] = [];
  const tvByShow = new Map<string, ContinueWatchingRow>();

  for (const e of entries) {
    if (e.completed === true) continue;
    const path = String(e.path ?? '');
    if (!path) continue;
    const root = typeof e.root === 'number' ? e.root : Number(e.root) || 0;
    const pos =
      typeof e.positionSec === 'number' ? e.positionSec : Number(e.positionSec) || 0;
    const dur =
      typeof e.durationSec === 'number'
        ? e.durationSec
        : e.durationSec == null
          ? null
          : Number(e.durationSec) || null;
    if (dur != null && dur > 10 && pos / dur > 0.92) continue;

    const key = `${root}:${pathNorm(path)}`;
    const meta = metaByPath?.get(key) ?? null;
    const labels = continueWatchingLabels(path, pos, dur, meta);
    const row: ContinueWatchingRow = {
      path,
      root,
      positionSec: pos,
      durationSec: dur,
      updatedAt: typeof e.updatedAt === 'string' ? e.updatedAt : undefined,
      title: labels.title,
      subtitle: labels.subtitle,
      thumbUri: continueWatchingThumbUri(meta, labels.isTv),
      isTv: labels.isTv,
      meta: meta ?? undefined,
    };

    if (!labels.isTv) {
      movies.push(row);
      continue;
    }
    const showKey = continueWatchingShowKey(path, meta);
    const prev = tvByShow.get(showKey);
    if (!prev || sortKey(row) >= sortKey(prev)) {
      tvByShow.set(showKey, row);
    }
  }

  const tv = [...tvByShow.values()];
  const out = [...movies, ...tv];
  out.sort((a, b) => sortKey(b) - sortKey(a));
  return out.slice(0, 24);
}

/** Browser-native containers that usually have AAC/Opus audio Chrome can play. */
export function isBrowserNativeVideoPath(path: string): boolean {
  return /\.(mp4|m4v|webm|ogg|ogv)$/i.test(path);
}

/** Audio library extensions (music silo). */
export function isAudioLibraryPath(path: string): boolean {
  return /\.(mp3|m4a|aac|flac|ogg|opus|wav|wma|aiff|aif|alac|ape|wv)$/i.test(
    path
  );
}

/** Formats HTMLAudioElement can usually decode in Chromium. */
export function isBrowserNativeAudioPath(path: string): boolean {
  return /\.(mp3|m4a|aac|flac|ogg|opus|wav|webm)$/i.test(path);
}
