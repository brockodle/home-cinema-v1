import path from "node:path";
import { readCatalogPayloadFromDisk, type CatalogItem } from "./library-catalog.js";
import { normalizeLibraryCatalogRelPath } from "./library-catalog-path.js";
import { findTvShowEpisodesInCatalog } from "./metadata-translate.js";
import {
  listSrtsFromRarBuffer,
  listSrtsFromZipBuffer,
  parseSeasonEpisodeFromZipSrtName,
  type SubdlZipSrtEntry,
} from "./subdl-client.js";
import { writeCachedMuxedSubtitleSrt } from "./subtitle-local-cache.js";

export type SubdlZipCacheWrite = {
  normPath: string;
  text: string;
};

export type SubdlZipCachePlan = {
  triggerText: string;
  writes: SubdlZipCacheWrite[];
};

export type SubdlPersistResult = {
  triggerText: string;
  episodesCached: number;
  cachedPaths: string[];
};

/** Season/episode for a catalog row; path filename wins over stale metadata. */
export function seasonEpisodeFromCatalogItem(
  item: CatalogItem
): { season?: number; episode?: number } {
  const base = path.basename(item.path.replace(/[/\\]/g, "/"));
  const fromPath = parseSeasonEpisodeFromZipSrtName(base);
  const season =
    fromPath.season ??
    (item.seasonNumber != null ? Math.floor(item.seasonNumber) : undefined);
  const episode =
    fromPath.episode ??
    (item.episodeNumber != null ? Math.floor(item.episodeNumber) : undefined);
  return { season, episode };
}

function catalogEpisodeAt(
  episodes: CatalogItem[],
  season: number,
  episode: number
): CatalogItem | undefined {
  return episodes.find((it) => {
    const se = seasonEpisodeFromCatalogItem(it);
    return se.season === season && se.episode === episode;
  });
}

function pickTriggerText(
  entries: SubdlZipSrtEntry[],
  seasonNumber?: number,
  episodeNumber?: number
): string {
  if (entries.length === 0) throw new Error("subdl_zip_no_srt");
  if (
    entries.length === 1 ||
    seasonNumber == null ||
    episodeNumber == null ||
    !Number.isFinite(seasonNumber) ||
    !Number.isFinite(episodeNumber)
  ) {
    return entries[0]!.text;
  }
  const s = Math.floor(seasonNumber);
  const e = Math.floor(episodeNumber);
  let best = entries[0]!;
  let bestScore = -1;
  for (const entry of entries) {
    const n = entry.name.toLowerCase();
    let sc = 0;
    const s2 = String(s).padStart(2, "0");
    const e2 = String(e).padStart(2, "0");
    if (new RegExp(`\\bs${s2}e${e2}\\b`, "i").test(n)) sc = 100;
    else if (new RegExp(`\\b${s}x${e2}\\b`, "i").test(n)) sc = 95;
    else if (entry.season === s && entry.episode === e) sc = 90;
    else if (entry.episode === e) sc = 50;
    if (sc > bestScore) {
      bestScore = sc;
      best = entry;
    }
  }
  return best.text;
}

/** Map archive SRT entries to catalog episode paths for server-side cache fan-out. */
export function planSubdlArchiveCacheWrites(opts: {
  entries: SubdlZipSrtEntry[];
  triggerNormPath: string;
  seasonNumber?: number;
  episodeNumber?: number;
  showEpisodes: CatalogItem[];
}): SubdlZipCachePlan {
  const triggerText = pickTriggerText(
    opts.entries,
    opts.seasonNumber,
    opts.episodeNumber
  );
  const byPath = new Map<string, string>();
  byPath.set(opts.triggerNormPath, triggerText);

  const defaultSeason = opts.seasonNumber;
  if (opts.showEpisodes.length > 0 && opts.entries.length > 0) {
    for (const entry of opts.entries) {
      const season = entry.season ?? defaultSeason;
      const episode = entry.episode;
      if (season == null || episode == null) continue;
      const row = catalogEpisodeAt(opts.showEpisodes, season, episode);
      if (!row?.path?.trim()) continue;
      const norm = normalizeLibraryCatalogRelPath(row.path);
      byPath.set(norm, entry.text);
    }
  }

  return {
    triggerText,
    writes: [...byPath.entries()].map(([normPath, text]) => ({
      normPath,
      text,
    })),
  };
}

/** Map zip SRT entries to catalog episode paths for server-side cache fan-out. */
export function planSubdlZipCacheWrites(opts: {
  zipBuffer: Buffer;
  triggerNormPath: string;
  seasonNumber?: number;
  episodeNumber?: number;
  showEpisodes: CatalogItem[];
}): SubdlZipCachePlan {
  return planSubdlArchiveCacheWrites({
    entries: listSrtsFromZipBuffer(opts.zipBuffer),
    triggerNormPath: opts.triggerNormPath,
    seasonNumber: opts.seasonNumber,
    episodeNumber: opts.episodeNumber,
    showEpisodes: opts.showEpisodes,
  });
}

async function showEpisodesForPersist(opts: {
  rootId: number;
  tmdbTvId?: number;
  showTitle?: string;
  triggerNormPath?: string;
}): Promise<CatalogItem[]> {
  if (
    opts.tmdbTvId == null &&
    !opts.showTitle?.trim() &&
    !opts.triggerNormPath?.trim()
  ) {
    return [];
  }
  const payload = await readCatalogPayloadFromDisk();
  if (!payload) return [];
  return findTvShowEpisodesInCatalog(payload.items, {
    preferredRoot: opts.rootId,
    tmdbTvId: opts.tmdbTvId,
    showTitle: opts.showTitle,
    pathPrefix: opts.triggerNormPath,
  }).filter((ep) => {
    const se = seasonEpisodeFromCatalogItem(ep);
    return se.season != null && se.episode != null;
  });
}

export async function persistSubdlArchiveSubtitles(opts: {
  entries: SubdlZipSrtEntry[];
  rootId: number;
  triggerNormPath: string;
  seasonNumber?: number;
  episodeNumber?: number;
  tmdbTvId?: number;
  showTitle?: string;
}): Promise<SubdlPersistResult> {
  const showEpisodes = await showEpisodesForPersist({
    rootId: opts.rootId,
    tmdbTvId: opts.tmdbTvId,
    showTitle: opts.showTitle,
    triggerNormPath: opts.triggerNormPath,
  });
  const plan = planSubdlArchiveCacheWrites({
    entries: opts.entries,
    triggerNormPath: opts.triggerNormPath,
    seasonNumber: opts.seasonNumber,
    episodeNumber: opts.episodeNumber,
    showEpisodes,
  });

  const cachedPaths: string[] = [];
  for (const w of plan.writes) {
    await writeCachedMuxedSubtitleSrt(opts.rootId, w.normPath, w.text);
    cachedPaths.push(w.normPath);
  }

  return {
    triggerText: plan.triggerText,
    episodesCached: plan.writes.length,
    cachedPaths,
  };
}

export async function persistSubdlZipSubtitles(opts: {
  zipBuffer: Buffer;
  rootId: number;
  triggerNormPath: string;
  seasonNumber?: number;
  episodeNumber?: number;
  tmdbTvId?: number;
  showTitle?: string;
}): Promise<SubdlPersistResult> {
  return persistSubdlArchiveSubtitles({
    entries: listSrtsFromZipBuffer(opts.zipBuffer),
    rootId: opts.rootId,
    triggerNormPath: opts.triggerNormPath,
    seasonNumber: opts.seasonNumber,
    episodeNumber: opts.episodeNumber,
    tmdbTvId: opts.tmdbTvId,
    showTitle: opts.showTitle,
  });
}

export async function persistSubdlRarSubtitles(opts: {
  rarBuffer: Buffer;
  rootId: number;
  triggerNormPath: string;
  seasonNumber?: number;
  episodeNumber?: number;
  tmdbTvId?: number;
  showTitle?: string;
}): Promise<SubdlPersistResult> {
  return persistSubdlArchiveSubtitles({
    entries: listSrtsFromRarBuffer(opts.rarBuffer),
    rootId: opts.rootId,
    triggerNormPath: opts.triggerNormPath,
    seasonNumber: opts.seasonNumber,
    episodeNumber: opts.episodeNumber,
    tmdbTvId: opts.tmdbTvId,
    showTitle: opts.showTitle,
  });
}
