import path from "node:path";
import {
  musicFolderFieldsFromPath,
  pathHasMoviesFolder,
  pathHasMusicVideosFolder,
  parseStandardTvShowLayout,
} from "./library-path-hints.js";
import { isTvMetadataContext } from "./library-silo.js";
import {
  isAudioFile,
  isVideoFile,
  inferLooseMusicTrackNumberFromStem,
  parseMovieFolderOrFileName,
  parseTvEpisodeFileName,
  refineMusicStemForLookup,
  extractLooseYearFromTitle,
  tvEpisodeTitleLooksLikeSeasonEpisodeCodeOnly,
  tvEpisodeTitleLooksLikeSeasonEpisodeFilenameHeadline,
  tvShowSearchQueryFromTitle,
  type ParsedVideoHint,
} from "./parse-media-name.js";
import type { LibraryStoragePool } from "./library-storage-pool.js";
import { isMetadataExternalFetchBlocked } from "./metadata-external-fetch-gate.js";
import { metadataCacheGet, metadataCacheSet } from "./metadata-cache.js";
import {
  hydrateMetaRemoteImages,
  tryProbeVideoFileMeta,
} from "./metadata-asset-hydrate.js";
import {
  resolveMusicWithFfprobeTags,
  tryProbeEmbeddedAudioTagsAsync,
} from "./audio-tags-ffprobe.js";
import { ensurePosterCachedFromLibraryFile } from "./poster-cache.js";
import { resolveMusicTrackLocal } from "./music-library/music-local-resolver.js";
import {
  cacheAlbumFolderArtLocalKey,
  tryFindAlbumFolderArt,
} from "./music-library/music-album-art.js";
import {
  guessRecordingQuery,
  musicPrefetchCacheKey,
  musicBrainzFieldsFromReleaseTracklist,
  musicBrainzReleaseFrontCoverUrlCached,
  resolveMusicFromMusicBrainzByQuerySafe,
  resolveMusicFromMusicBrainzWithHints,
  type MusicBrainzTrackResolve,
} from "./musicbrainz-client.js";
import {
  buildImvdbMetadataRecord,
  imvdbAppKeyConfigured,
  imvdbSearchVideosFirst,
  stemForImvdbSearch,
} from "./imvdb-client.js";
import {
  resolveMetadataFromHint,
  tmdbCreditMetaFields,
  tmdbImageUrl,
  tmdbMovieDetail,
} from "./tmdb-client.js";
import {
  tvdbEpisodeDetailsSafe,
  tvdbEpisodeLookupKey,
  tvdbEpisodeTitleSafe,
  tvdbFindEpisodeByTitleInSeason,
  tvdbResolveSeriesBest,
  tvdbSearchSeriesSafe,
  tvdbSeasonPosterUrlsCached,
  sanitizeTvdbSeriesBackdropUrl,
  isTvdbSeriesBannerBackdropUrl,
  isTvdbSeriesHeroBackdropUrl,
  sanitizeTvdbSeriesLogoUrl,
  resolveTvdbSeriesBackgroundUrl,
  type TvdbEpisodeDetails,
} from "./tvdb-client.js";
import type { LibraryRootEntry } from "./library-config.js";
import { libraryPathToTargetEntry } from "./library-entry-path.js";
import { libraryMetadataCacheKey, normalizeLibraryCatalogRelPath } from "./library-catalog-path.js";

/**
 * Bumped when Library metadata shape changes (triggers the scheduled stale
 * metadata walk without requiring a client to open or manually refresh rows).
 *
 * v17 adds TMDB directors, writers, studios, keywords, and IMDb ids.
 */
export const LIBRARY_META_SCHEMA_VERSION = 17;

/** @deprecated use [LIBRARY_META_SCHEMA_VERSION] */
export const SMB_META_SCHEMA_VERSION = LIBRARY_META_SCHEMA_VERSION;

/**
 * True when the user picked a title via `POST /api/library/smb/metadata/apply`.
 * Locked rows are not replaced by `buildLibraryFileMetadata(..., refresh: true)` unless
 * [buildLibraryFileMetadata] `forceMusicMetadataReload` is set (Music tab “Refresh collection”).
 */
export function isSmbMetadataUserLocked(
  meta: Record<string, unknown> | null | undefined
): boolean {
  if (meta == null || meta.manualPick !== true) return false;
  /** Manual picks survive incremental enrich and stale-schema passes; Music tab “Refresh collection” bypasses for audio. */
  return true;
}

export function tmdbCreditMetadataNeedsRefresh(
  meta: Record<string, unknown> | null | undefined
): boolean {
  const source = String(meta?.["source"] ?? "").trim().toLowerCase();
  const kind = String(meta?.["kind"] ?? "").trim().toLowerCase();
  const tmdbId = Number(meta?.["tmdbId"]);
  const version = Number(meta?.["tmdbCreditMetadataVersion"]);
  return (
    source === "tmdb" &&
    kind === "movie" &&
    Number.isFinite(tmdbId) &&
    tmdbId > 0 &&
    (!Number.isFinite(version) || version < 1)
  );
}

export function lockedTmdbCreditMetadataNeedsRefresh(
  meta: Record<string, unknown> | null | undefined
): boolean {
  return isSmbMetadataUserLocked(meta) && tmdbCreditMetadataNeedsRefresh(meta);
}

async function supplementLockedTmdbCreditMetadata(
  cacheKey: string,
  existing: Record<string, unknown>
): Promise<Record<string, unknown>> {
  if (!lockedTmdbCreditMetadataNeedsRefresh(existing)) return existing;
  const detail = await tmdbMovieDetail(Math.floor(Number(existing["tmdbId"])));
  Object.assign(existing, tmdbCreditMetaFields(detail));
  // Preserve every manually selected identity/artwork field; this write is
  // additive credits only and never rematches by filename.
  attachLibraryMetaSchema(existing);
  await metadataCacheSet(cacheKey, existing);
  return existing;
}

export function attachLibraryMetaSchema(meta: Record<string, unknown>): void {
  meta.metaSchemaVersion = SMB_META_SCHEMA_VERSION;
}

/** Persisted on music `meta` and copied to catalog rows (see `parseCatalogMusicEnrichment`). */
export function buildMusicCatalogEnrichmentSnapshot(input: {
  embeddedTagsUsable: boolean;
  musicBrainzConsulted: boolean;
  mbUnmatched: boolean;
  blend: string;
  folderArtUrl: string | null;
  title: unknown;
  artist: unknown;
  album: unknown;
  trackNumber: unknown;
  genre: unknown;
  posterUrl: unknown;
  durationSec: unknown;
}): Record<string, unknown> {
  const nonEmpty = (v: unknown) =>
    typeof v === "string" && v.trim().length > 0;
  const tn = input.trackNumber;
  const hasTn =
    tn != null && Number.isFinite(Number(tn)) && Math.floor(Number(tn)) > 0;
  const poster =
    typeof input.posterUrl === "string" && input.posterUrl.trim().length > 0;
  const dur = input.durationSec;
  const hasDur =
    dur != null && Number.isFinite(Number(dur)) && Number(dur) > 0;
  const blend =
    typeof input.blend === "string" && input.blend.trim().length > 0
      ? input.blend.trim()
      : "path";
  return {
    hasDisplayTitle: nonEmpty(input.title),
    hasArtist: nonEmpty(input.artist),
    hasAlbum: nonEmpty(input.album),
    hasTrackNumber: hasTn,
    hasGenre: nonEmpty(input.genre),
    hasPoster: poster,
    hasDuration: hasDur,
    embeddedTagsUsable: input.embeddedTagsUsable === true,
    musicBrainzConsulted: input.musicBrainzConsulted === true,
    musicBrainzMatched:
      input.musicBrainzConsulted === true && input.mbUnmatched !== true,
    folderArtwork:
      input.folderArtUrl != null &&
      String(input.folderArtUrl).trim().length > 0,
    blend,
  };
}

export type FinalizeLibraryMetadataCacheOptions = {
  /**
   * When true: persist immediately with remote image URLs only; run
   * [hydrateMetaRemoteImages] + [tryProbeVideoFileMeta] in the background.
   * Used for bulk metadata apply so the request does not await N× downloads + ffprobe.
   */
  deferHeavyHydration?: boolean;
  /** When set, deferred hydration may enqueue picture-bounds probes for video files. */
  storage?: LibraryStoragePool;
};

/** Download remote artwork, probe video duration (when missing), attach schema, persist cache. */
export async function finalizeLibraryMetadataCacheWrite(
  cacheKey: string,
  meta: Record<string, unknown>,
  entry: LibraryRootEntry,
  rel: string,
  baseFileName: string,
  options: FinalizeLibraryMetadataCacheOptions = {}
): Promise<void> {
  const prev = await metadataCacheGet<Record<string, unknown>>(cacheKey);
  const prevBackdrop =
    typeof prev?.["backdropUrl"] === "string" ? prev!["backdropUrl"].trim() : "";
  const nextBackdrop =
    typeof meta["backdropUrl"] === "string" ? meta["backdropUrl"].trim() : "";
  if (nextBackdrop !== prevBackdrop) {
    delete meta["backdropLocalKey"];
  }

  const defer = options.deferHeavyHydration === true;
  if (!defer) {
    await hydrateMetaRemoteImages(meta);
    await tryProbeVideoFileMeta(meta, entry, rel, baseFileName);
  }
  attachLibraryMetaSchema(meta);
  await metadataCacheSet(cacheKey, meta);
  if (defer) {
    void runDeferredLibraryMetadataHydration(
      cacheKey,
      entry,
      rel,
      baseFileName,
      options.storage
    ).catch(
      (e) =>
        console.warn(
          "[Home Cinema] deferred metadata hydrate failed:",
          e instanceof Error ? e.message : e
        )
    );
  } else if (
    options.storage &&
    isVideoFile(baseFileName) &&
    !isAudioFile(baseFileName)
  ) {
    void import("./library-video-picture-bounds.js")
      .then(({ enqueuePictureBoundsProbe }) => {
        void import("./library-catalog.js").then(({ catalogItemFromMetadataCache }) => {
          enqueuePictureBoundsProbe(
            options.storage!,
            entry,
            catalogItemFromMetadataCache(entry.id, rel, meta)
          );
        });
      })
      .catch(() => {});
  }
}

async function runDeferredLibraryMetadataHydration(
  cacheKey: string,
  entry: LibraryRootEntry,
  rel: string,
  baseFileName: string,
  storage?: LibraryStoragePool
): Promise<void> {
  if (isMetadataExternalFetchBlocked()) {
    return;
  }
  const meta = await metadataCacheGet<Record<string, unknown>>(cacheKey);
  if (!meta) return;
  await hydrateMetaRemoteImages(meta);
  await tryProbeVideoFileMeta(meta, entry, rel, baseFileName);
  attachLibraryMetaSchema(meta);
  await metadataCacheSet(cacheKey, meta);
  if (storage && isVideoFile(baseFileName) && !isAudioFile(baseFileName)) {
    const { enqueuePictureBoundsProbe } = await import(
      "./library-video-picture-bounds.js"
    );
    const { catalogItemFromMetadataCache } = await import("./library-catalog.js");
    enqueuePictureBoundsProbe(
      storage,
      entry,
      catalogItemFromMetadataCache(entry.id, rel, meta)
    );
  }
}

function tvTitleLooksLikeEpisodeCode(title: string): boolean {
  const s = title.replace(/[\s._-]+/g, "").toLowerCase();
  return /^s\d{1,3}e\d{1,4}$/.test(s);
}

/** e.g. `…/Angry Beavers/Season 1/S01_E03.mkv` → title from parent folder. */
function applyTvShowFolderAsTitle(
  rel: string,
  hint: ParsedVideoHint & { kind: "tv" }
): ParsedVideoHint {
  const segs = rel.replace(/\\/g, "/").split("/").filter(Boolean);
  if (segs.length < 2) return hint;
  const parent = segs[segs.length - 2]!;
  const grand = segs.length >= 3 ? segs[segs.length - 3]! : "";
  const parentIsSeason = /^season\s*\d+$/i.test(parent);
  const folder = parentIsSeason ? grand : parent;
  const t = folder.replace(/[._]+/g, " ").trim();
  return t ? { ...hint, title: t } : hint;
}

export type ParsedVideoPathContext = {
  hint: ParsedVideoHint;
  /** Basename of `rel` (directory listing uses a synthetic single child name). */
  base: string;
  fileSize: number | null;
};

/**
 * Shared filename → TMDB/TVDB hint logic for catalog enrichment and manual rematch.
 */
export async function parseVideoHintForPath(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  rel: string
): Promise<ParsedVideoPathContext | null> {
  const target = libraryPathToTargetEntry(entry, rel);
  const base = path.basename(rel.replace(/[/\\]/g, "/"));
  const isFile = isVideoFile(base) || isAudioFile(base);
  if (isAudioFile(base)) return null;

  let hintSource = base;
  if (!isFile) {
    const list = await storage.listDirectory(target);
    const videos = list.filter(
      (e) => !e.isDirectory && isVideoFile(e.name)
    );
    if (videos.length !== 1) return null;
    hintSource = videos[0]!.name;
  }

  let hint: ParsedVideoHint = parseMovieFolderOrFileName(hintSource);
  const inTvVideoContext = isTvMetadataContext(entry, rel);
  const underMovies = pathHasMoviesFolder(rel);
  const tvLayout = parseStandardTvShowLayout(rel);

  if (isVideoFile(base) && inTvVideoContext) {
    if (tvLayout.showTitle) {
      const fromFile = parseMovieFolderOrFileName(hintSource);
      hint = {
        kind: "tv",
        title: tvLayout.showTitle,
        season:
          tvLayout.seasonNumber !== undefined
            ? tvLayout.seasonNumber
            : fromFile.kind === "tv"
              ? fromFile.season
              : undefined,
        episode: fromFile.kind === "tv" ? fromFile.episode : undefined,
      };
    } else {
      if (hint.kind !== "tv") {
        hint = { kind: "tv", title: hint.title };
      }
      if (hint.kind === "tv" && tvTitleLooksLikeEpisodeCode(hint.title)) {
        hint = applyTvShowFolderAsTitle(rel, hint);
      }
    }
  } else if (isVideoFile(base) && underMovies) {
    if (hint.kind === "tv" || hint.kind === "unknown") {
      hint = { kind: "movie", title: hint.title };
    }
  } else {
    if (entry.libraryCategory === "tv" && hint.kind !== "tv") {
      hint = { kind: "tv", title: hint.title };
    }
    if (entry.libraryCategory === "movie" && hint.kind === "unknown") {
      hint = { kind: "movie", title: hint.title };
    }
    if (hint.kind === "tv" && tvLayout.showTitle) {
      hint = {
        kind: "tv",
        title: tvLayout.showTitle,
        season:
          tvLayout.seasonNumber !== undefined
            ? tvLayout.seasonNumber
            : hint.season,
        episode: hint.episode,
      };
    }
    if (hint.kind === "tv" && tvTitleLooksLikeEpisodeCode(hint.title)) {
      hint = applyTvShowFolderAsTitle(rel, hint);
    }
  }

  if (isVideoFile(base) && inTvVideoContext && hint.kind === "tv") {
    const ep = parseTvEpisodeFileName(base);
    const fromFile = ep.episodeTitle.trim();
    const prevEt =
      typeof hint.episodeTitle === "string" ? hint.episodeTitle.trim() : "";
    hint = {
      ...hint,
      episode: hint.episode ?? ep.episode,
      episodeTitle:
          fromFile.length >= 2
              ? fromFile
              : prevEt.length >= 2
                  ? prevEt
                  : undefined,
    };
  }

  let fileSize: number | null = null;
  if (isFile) {
    try {
      fileSize = (await storage.stat(target)).size;
    } catch {
      fileSize = null;
    }
  }

  return { hint, base, fileSize };
}

/** Catalog paths are files; used for candidate search / manual pick APIs. */
export async function analyzeVideoFilePathForMetadata(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  rel: string
): Promise<
  | { ok: true; hint: ParsedVideoHint; base: string; fileSize: number | null }
  | { ok: false; error: string }
> {
  const base = path.basename(rel.replace(/[/\\]/g, "/"));
  if (!isVideoFile(base)) {
    return { ok: false, error: "not_a_video_file" };
  }
  const ctx = await parseVideoHintForPath(storage, entry, rel);
  if (!ctx) return { ok: false, error: "parse_failed" };
  return { ok: true, hint: ctx.hint, base: ctx.base, fileSize: ctx.fileSize };
}

/** One batched TheTVDB series + episode map for catalog enrich (see [buildCatalogEnrichPrefetchMaps]). */
type CatalogTvPrefetch = {
  tv: NonNullable<Awaited<ReturnType<typeof tvdbResolveSeriesBest>>>;
  episodes: Map<string, TvdbEpisodeDetails>;
  seasonPosters?: { season: number; posterUrl: string }[];
};

function readTvdbEpisodeFromPrefetch(
  prefetch: CatalogTvPrefetch | undefined,
  tvdbId: string,
  sn: number,
  en: number
): TvdbEpisodeDetails | null {
  if (!prefetch) return null;
  if (String(prefetch.tv.tvdbId) !== String(tvdbId)) return null;
  return prefetch.episodes.get(tvdbEpisodeLookupKey(sn, en)) ?? null;
}

/** TV show hub: always prefer TVDB type-3 Background over stale graphical banners. */
async function resolveTvShowHeroBackdropUrl(
  tvdbId: string,
  currentBackdrop: unknown
): Promise<string | null> {
  const id = String(tvdbId).trim();
  if (!id) return null;
  const sanitized = sanitizeTvdbSeriesBackdropUrl(currentBackdrop);
  if (sanitized && isTvdbSeriesHeroBackdropUrl(sanitized)) return sanitized;
  if (isTvdbSeriesBannerBackdropUrl(currentBackdrop) || !sanitized) {
    return sanitizeTvdbSeriesBackdropUrl(
      await resolveTvdbSeriesBackgroundUrl(id, undefined)
    );
  }
  return sanitized;
}

/**
 * TV episodes: **TheTVDB only** (no TMDB). Used for catalog enrich, TV Shows tab re-fetch / refresh.
 */
async function resolveTvMetadataTvdbOnly(
  hint: ParsedVideoHint & { kind: "tv" },
  rel: string,
  tvPrefetch?: CatalogTvPrefetch
): Promise<Record<string, unknown>> {
  const relNorm = rel.replace(/\\/g, "/");
  const preferYear =
    extractLooseYearFromTitle(hint.title) ??
    extractLooseYearFromTitle(relNorm);

  const hintEpTitle =
    typeof hint.episodeTitle === "string" && hint.episodeTitle.trim()
      ? hint.episodeTitle.trim()
      : null;
  const hintEpUsable =
    hintEpTitle &&
    !tvEpisodeTitleLooksLikeSeasonEpisodeCodeOnly(hintEpTitle) &&
    !tvEpisodeTitleLooksLikeSeasonEpisodeFilenameHeadline(hintEpTitle)
      ? hintEpTitle
      : null;

  const tvdbKey = (process.env.TVDB_API_KEY ?? "").trim();
  const searchName = String(hint.title).replace(/\s+/g, " ").trim();

  const bareLocal = (unmatched: boolean): Record<string, unknown> => ({
    source: tvdbKey ? "tvdb" : "local",
    kind: "tv",
    relPath: relNorm,
    title: hint.title,
    tvShowTitle: hint.title,
    overview: null,
    posterUrl: null,
    backdropUrl: null,
    logoUrl: null,
    season: hint.season ?? null,
    episode: hint.episode ?? null,
    episodeTitle: hintEpUsable,
    unmatched,
  });

  if (!tvdbKey || !searchName) {
    return bareLocal(true);
  }

  const tv = tvPrefetch
    ? tvPrefetch.tv
    : await tvdbResolveSeriesBest(searchName, preferYear);
  if (!tv) {
    return bareLocal(true);
  }

  const sn = hint.season;
  const en = hint.episode;
  let episodeTitle: string | null = null;
  let episodeOverview: string | undefined;
  let episodeStillUrl: string | undefined;
  let episodeAirDate: string | undefined;
  let seasonNumber: number | undefined;
  let episodeNumber: number | undefined;

  if (
    sn != null &&
    en != null &&
    Number.isFinite(Number(sn)) &&
    Number.isFinite(Number(en))
  ) {
    const snI = Math.floor(Number(sn));
    const enI = Math.floor(Number(en));
    seasonNumber = snI;
    episodeNumber = enI;
    const detPref = readTvdbEpisodeFromPrefetch(tvPrefetch, tv.tvdbId, snI, enI);
    const det =
      detPref ??
      (await tvdbEpisodeDetailsSafe(tv.tvdbId, snI, enI));
    if (det?.name?.trim()) {
      episodeTitle = det.name.trim();
    } else {
      episodeTitle =
        (await tvdbEpisodeTitleSafe(tv.tvdbId, snI, enI)) ?? hintEpUsable;
    }
    if (det?.overview?.trim()) {
      episodeOverview = det.overview.trim();
    }
    if (det?.image?.trim()) {
      episodeStillUrl = det.image.trim();
    }
    const ad = det?.aired?.trim();
    if (ad && ad.length >= 10) {
      episodeAirDate = ad.slice(0, 10);
    }
  } else if (
    sn != null &&
    Number.isFinite(Number(sn)) &&
    Math.floor(Number(sn)) === 0 &&
    hintEpUsable
  ) {
    seasonNumber = 0;
    const found = await tvdbFindEpisodeByTitleInSeason(
      tv.tvdbId,
      0,
      hintEpUsable
    );
    if (found) {
      episodeNumber = found.episode;
      if (found.details.name?.trim()) {
        episodeTitle = found.details.name.trim();
      }
      if (found.details.overview?.trim()) {
        episodeOverview = found.details.overview.trim();
      }
      if (found.details.image?.trim()) {
        episodeStillUrl = found.details.image.trim();
      }
      const ad = found.details.aired?.trim();
      if (ad && ad.length >= 10) {
        episodeAirDate = ad.slice(0, 10);
      }
    } else {
      episodeTitle = hintEpUsable;
    }
  } else {
    episodeTitle = hintEpUsable;
  }

  const episodeResolved =
    seasonNumber != null &&
    episodeNumber != null &&
    Number.isFinite(seasonNumber) &&
    Number.isFinite(episodeNumber);
  const hasFiniteHintPair =
    sn != null &&
    en != null &&
    Number.isFinite(Number(sn)) &&
    Number.isFinite(Number(en));
  const unmatched =
    hasFiniteHintPair || episodeResolved
      ? false
      : true;

  let seasonPosters = tvPrefetch?.seasonPosters;
  if ((!seasonPosters || seasonPosters.length === 0) && tv.tvdbId) {
    try {
      const rows = await tvdbSeasonPosterUrlsCached(tv.tvdbId);
      if (rows.length > 0) seasonPosters = rows;
    } catch {
      /* season art is optional */
    }
  }

  const backdropUrl = await resolveTvShowHeroBackdropUrl(tv.tvdbId, tv.backdropUrl);

  return {
    source: "tvdb",
    kind: "tv",
    relPath: relNorm,
    tvdbId: tv.tvdbId,
    title: tv.name,
    tvShowTitle: tv.name,
    overview: tv.overview,
    posterUrl: tv.posterUrl,
    backdropUrl,
    logoUrl: sanitizeTvdbSeriesLogoUrl(tv.logoUrl),
    season: seasonNumber ?? hint.season ?? null,
    episode: episodeNumber ?? hint.episode ?? null,
    ...(seasonNumber != null ? { seasonNumber } : {}),
    ...(episodeNumber != null ? { episodeNumber } : {}),
    episodeTitle,
    ...(episodeOverview != null ? { episodeOverview } : {}),
    ...(episodeStillUrl != null ? { episodeStillUrl } : {}),
    ...(episodeAirDate != null ? { episodeAirDate } : {}),
    ...(seasonPosters?.length ? { seasonPosters } : {}),
    unmatched,
  };
}

export async function buildLibraryFileMetadata(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  rel: string,
  options: {
    refresh?: boolean;
    forceAutoResolve?: boolean;
    /** Batched TheTVDB series + episodes from [buildCatalogEnrichPrefetchMaps] (key = normalized rel path). */
    catalogTvPrefetchByPath?: Map<string, CatalogTvPrefetch>;
    /** Batched MusicBrainz first-hit keyed by Lucene query from [guessRecordingQuery]. */
    catalogMusicMbByQuery?: Map<string, MusicBrainzTrackResolve>;
    /**
     * Music only: embedded tags + path/folder art, no MusicBrainz (no prefetch map reads either).
     */
    skipMusicBrainz?: boolean;
    /**
     * Music tab “Refresh Music collection”: re-run MusicBrainz + release tracklist even when
     * the metadata cache row has `manualPick: true` from a prior Fix metadata apply.
     */
    forceMusicMetadataReload?: boolean;
  } = {}
): Promise<Record<string, unknown>> {
  const forceAuto = options.forceAutoResolve === true;
  const refresh = options.refresh === true || forceAuto;
  const cacheKey = libraryMetadataCacheKey(entry.id, rel);
  const base = path.basename(rel.replace(/[/\\]/g, "/"));
  const pathKey = normalizeLibraryCatalogRelPath(rel);
  const catalogTvPrefetch = options.catalogTvPrefetchByPath?.get(pathKey);

  if (!refresh) {
    const hit = await metadataCacheGet<Record<string, unknown>>(cacheKey);
    if (hit) {
      return hit;
    }
  }

  /** User manual picks are preserved on normal refresh; `forceAutoResolve` re-runs filename matching. */
  if (refresh && !forceAuto) {
    const existing = await metadataCacheGet<Record<string, unknown>>(cacheKey);
    if (existing != null && isSmbMetadataUserLocked(existing)) {
      const bypassMusicLock =
        options.forceMusicMetadataReload === true && isAudioFile(base);
      if (!bypassMusicLock) {
        return supplementLockedTmdbCreditMetadata(cacheKey, existing);
      }
    }
    // IMVDb rows are stable; a library-wide metadata refresh should not re-run TMDB for each
    // (slow and can mis-classify). Use “Re-fetch metadata” (forceAutoResolve) to re-resolve.
    if (existing != null && isVideoFile(base) && !isAudioFile(base)) {
      const src = typeof existing["source"] === "string" ? existing["source"] : "";
      if (src === "imvdb") {
        return existing;
      }
      const pmv = existing["pinnedMusicVideo"];
      if (pmv === true || pmv === "true" || pmv === 1) {
        return existing;
      }
    }
  }

  if (refresh && forceAuto) {
    const peek = await metadataCacheGet<Record<string, unknown>>(cacheKey);
    const pmv = peek?.["pinnedMusicVideo"];
    const pinnedMv = pmv === true || pmv === "true" || pmv === 1;
    if (
      peek != null &&
      pinnedMv &&
      isVideoFile(base) &&
      !isAudioFile(base)
    ) {
      return buildLibraryMusicVideoMetadataImvdbOnly(storage, entry, rel);
    }
  }

  if (isVideoFile(base) && !isAudioFile(base) && pathHasMusicVideosFolder(rel)) {
    return buildLibraryMusicVideoMetadataImvdbOnly(storage, entry, rel);
  }

  const target = libraryPathToTargetEntry(entry, rel);
  const isFile = isVideoFile(base) || isAudioFile(base);

  if (isAudioFile(base)) {
    const { meta } = await resolveMusicTrackLocal(storage, entry, rel, {
      force: options.forceMusicMetadataReload === true,
    });
    return meta;
  }

  const parsed = await parseVideoHintForPath(storage, entry, rel);
  if (!parsed) {
    const meta: Record<string, unknown> = {
      source: "local",
      kind: "unknown",
      relPath: rel,
      title: base,
      overview: null,
      posterUrl: null,
      unmatched: true,
      smbRoot: entry.id,
      smbPath: rel,
      posterThumb: tmdbImageUrl(null),
      size: null,
    };
    await finalizeLibraryMetadataCacheWrite(cacheKey, meta, entry, rel, base);
    return meta;
  }
  const { hint, fileSize: size } = parsed;

  let meta: Record<string, unknown>;
  if (hint.kind === "tv") {
    meta = await resolveTvMetadataTvdbOnly(hint, rel, catalogTvPrefetch);
  } else {
    meta = await resolveMetadataFromHint(hint, rel);
  }

  if (
    (process.env.TVDB_API_KEY ?? "").trim() &&
    meta.kind === "tv" &&
    meta.source !== "tvdb"
  ) {
    const tvdb = await tvdbSearchSeriesSafe(
      tvShowSearchQueryFromTitle(String(meta.title ?? hint.title))
    );
    if (tvdb.length) {
      meta = {
        ...meta,
        tvdb: {
          candidates: tvdb.slice(0, 5),
        },
      };
    }
  }

  meta = {
    ...meta,
    smbRoot: entry.id,
    smbPath: rel,
    posterThumb: meta.posterUrl ?? tmdbImageUrl(null),
    size,
  };

  await finalizeLibraryMetadataCacheWrite(cacheKey, meta, entry, rel, base);
  return meta;
}

/**
 * Music videos only: **IMVDb** search — no TMDB, TVDB, or MusicBrainz.
 * Used for the Music videos tab re-fetch, “Refresh Music videos collection”, and
 * `POST …/metadata/auto-resolve` with `musicVideoOnly: true`.
 */
export async function buildLibraryMusicVideoMetadataImvdbOnly(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  rel: string
): Promise<Record<string, unknown>> {
  const cacheKey = libraryMetadataCacheKey(entry.id, rel);
  const base = path.basename(rel.replace(/[/\\]/g, "/"));
  if (!isVideoFile(base) || isAudioFile(base)) {
    throw new Error("buildLibraryMusicVideoMetadataImvdbOnly: not a video file");
  }
  const target = libraryPathToTargetEntry(entry, rel);
  let size: number | null = null;
  try {
    size = (await storage.stat(target)).size;
  } catch {
    size = null;
  }

  const stemQ = stemForImvdbSearch(base);
  let title =
    stemQ.length >= 2 ? stemQ : base.replace(/\.[^.]+$/i, "").trim();
  if (title.length < 1) title = base;

  if (!imvdbAppKeyConfigured()) {
    const meta: Record<string, unknown> = {
      source: "local",
      kind: "music_video",
      title,
      overview: null,
      posterUrl: null,
      unmatched: true,
      smbRoot: entry.id,
      smbPath: rel,
      posterThumb: tmdbImageUrl(null),
      size,
      genre: "Music video",
    };
    await finalizeLibraryMetadataCacheWrite(cacheKey, meta, entry, rel, base);
    return meta;
  }

  const hit = await imvdbSearchVideosFirst(stemQ);
  if (hit == null) {
    const meta: Record<string, unknown> = {
      source: "local",
      kind: "music_video",
      title,
      overview: null,
      posterUrl: null,
      unmatched: true,
      smbRoot: entry.id,
      smbPath: rel,
      posterThumb: tmdbImageUrl(null),
      size,
      genre: "Music video",
    };
    await finalizeLibraryMetadataCacheWrite(cacheKey, meta, entry, rel, base);
    return meta;
  }

  const meta: Record<string, unknown> = buildImvdbMetadataRecord(
    hit,
    rel,
    entry.id,
    size
  );
  meta.posterThumb =
    (typeof meta.posterUrl === "string" && meta.posterUrl
      ? meta.posterUrl
      : null) ?? tmdbImageUrl(null);

  await finalizeLibraryMetadataCacheWrite(cacheKey, meta, entry, rel, base);
  return meta;
}

/** Movies tab: **TMDB only** (no TVDB / IMVDb). */
export async function buildLibraryMovieMetadataTmdbOnly(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  rel: string
): Promise<Record<string, unknown>> {
  const cacheKey = libraryMetadataCacheKey(entry.id, rel);
  const base = path.basename(rel.replace(/[/\\]/g, "/"));
  if (!isVideoFile(base) || isAudioFile(base)) {
    throw new Error("buildLibraryMovieMetadataTmdbOnly: not a video file");
  }
  const ctx = await parseVideoHintForPath(storage, entry, rel);
  if (!ctx) {
    const meta: Record<string, unknown> = {
      source: "local",
      kind: "movie",
      title: base.replace(/\.[^.]+$/i, "").trim() || base,
      overview: null,
      posterUrl: null,
      unmatched: true,
      smbRoot: entry.id,
      smbPath: rel,
      posterThumb: tmdbImageUrl(null),
      size: null,
    };
    await finalizeLibraryMetadataCacheWrite(cacheKey, meta, entry, rel, base);
    return meta;
  }
  const movieHint: ParsedVideoHint =
    ctx.hint.kind === "movie" || ctx.hint.kind === "unknown"
      ? ctx.hint
      : { kind: "movie", title: ctx.hint.title };
  let meta = await resolveMetadataFromHint(movieHint, rel);
  meta = {
    ...meta,
    smbRoot: entry.id,
    smbPath: rel,
    posterThumb: meta.posterUrl ?? tmdbImageUrl(null),
    size: ctx.fileSize,
  };
  await finalizeLibraryMetadataCacheWrite(cacheKey, meta, entry, rel, base);
  return meta;
}

/** TV Shows tab: **TheTVDB only** (no TMDB). */
export async function buildLibraryTvMetadataTvdbOnly(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  rel: string,
  catalogTvPrefetch?: CatalogTvPrefetch
): Promise<Record<string, unknown>> {
  const cacheKey = libraryMetadataCacheKey(entry.id, rel);
  const base = path.basename(rel.replace(/[/\\]/g, "/"));
  if (!isVideoFile(base) || isAudioFile(base)) {
    throw new Error("buildLibraryTvMetadataTvdbOnly: not a video file");
  }
  const ctx = await parseVideoHintForPath(storage, entry, rel);
  if (!ctx) {
    const meta: Record<string, unknown> = {
      source: "local",
      kind: "tv",
      title: base.replace(/\.[^.]+$/i, "").trim() || base,
      tvShowTitle: base.replace(/\.[^.]+$/i, "").trim() || base,
      overview: null,
      posterUrl: null,
      unmatched: true,
      smbRoot: entry.id,
      smbPath: rel,
      posterThumb: tmdbImageUrl(null),
      size: null,
    };
    await finalizeLibraryMetadataCacheWrite(cacheKey, meta, entry, rel, base);
    return meta;
  }
  const tvHint: ParsedVideoHint & { kind: "tv" } =
    ctx.hint.kind === "tv"
      ? ctx.hint
      : { kind: "tv", title: ctx.hint.title };
  let meta = await resolveTvMetadataTvdbOnly(tvHint, rel, catalogTvPrefetch);
  meta = {
    ...meta,
    smbRoot: entry.id,
    smbPath: rel,
    posterThumb: meta.posterUrl ?? tmdbImageUrl(null),
    size: ctx.fileSize,
  };
  await finalizeLibraryMetadataCacheWrite(cacheKey, meta, entry, rel, base);
  return meta;
}

/** Music tab: **MusicBrainz only** (same as catalog audio enrich, no TMDB). */
export async function buildLibraryMusicMetadataMusicbrainzOnly(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  rel: string,
  catalogMusicMbByQuery?: Map<string, MusicBrainzTrackResolve>
): Promise<Record<string, unknown>> {
  const cacheKey = libraryMetadataCacheKey(entry.id, rel);
  const base = path.basename(rel.replace(/[/\\]/g, "/"));
  if (!isAudioFile(base)) {
    throw new Error("buildLibraryMusicMetadataMusicbrainzOnly: not an audio file");
  }
  const target = libraryPathToTargetEntry(entry, rel);
  let size: number | null = null;
  try {
    size = (await storage.stat(target)).size;
  } catch {
    size = null;
  }
  const stemRaw = base.replace(/\.[^.]+$/, "");
  const stemForMb = refineMusicStemForLookup(stemRaw);
  const stem = stemRaw.replace(/[._]+/g, " ").trim();
  const { pathArtist, pathAlbum } = musicFolderFieldsFromPath(rel, base, entry.label);
  const trackNumMatchMb =
    /^\s*(\d{1,3})\s*[-–—.)_: ]\s*(.+?)\s*$/i.exec(stem) ??
    /^\s*(\d{1,3})\s+(.+?)\s*$/i.exec(stem);
  const trackNumberFromStemMb =
    trackNumMatchMb && Number.isFinite(Number(trackNumMatchMb[1]))
      ? Math.floor(Number(trackNumMatchMb[1]))
      : null;
  const titleFromStem = (
    trackNumMatchMb?.[2] ??
    stemForMb ??
    stem ??
    base
  ).trim();

  const folderArt = await tryFindAlbumFolderArt(storage, entry, rel);
  const folderArtUrl = folderArt?.url ?? null;
  const folderPosterLocalKey = await cacheAlbumFolderArtLocalKey(
    storage,
    entry,
    folderArt
  );
  const embeddedEarly = await tryProbeEmbeddedAudioTagsAsync(entry.id, rel);
  const mbQueryOpts = {
    tagArtist: embeddedEarly?.artist ?? embeddedEarly?.albumArtist,
    tagRecording: embeddedEarly?.title,
    pathArtist: pathArtist ?? undefined,
    pathAlbum: pathAlbum ?? undefined,
    recordingTitle: titleFromStem,
  };
  const mbQuery = guessRecordingQuery(stemForMb, rel, mbQueryOpts);
  const mbCacheKey = musicPrefetchCacheKey(mbQuery, pathAlbum);
  let mb =
    catalogMusicMbByQuery?.get(mbCacheKey) ??
    (await resolveMusicFromMusicBrainzWithHints(stemForMb, rel, mbQueryOpts));
  let mbRecordingMatched = mb.unmatched !== true;
  if (!mbRecordingMatched && embeddedEarly) {
    const altOpts = {
      ...mbQueryOpts,
      tagArtist: embeddedEarly.artist ?? embeddedEarly.albumArtist,
      tagRecording: embeddedEarly.title,
      preferTags: true as const,
    };
    const altQ = guessRecordingQuery(stemForMb, rel, altOpts);
    const altCacheKey = musicPrefetchCacheKey(altQ, pathAlbum);
    if (altCacheKey !== mbCacheKey) {
      const retry =
        catalogMusicMbByQuery?.get(altCacheKey) ??
        (await resolveMusicFromMusicBrainzWithHints(stemForMb, rel, altOpts));
      if (retry.unmatched !== true) {
        mb = retry;
        mbRecordingMatched = true;
      }
    }
  }
  const mbMatched = mb.unmatched !== true;

  const displayArtist =
    (pathArtist?.trim() || mb.artist?.trim() || "").trim() || null;
  const trackNumMb =
    mb.trackNumber != null &&
    Number.isFinite(Number(mb.trackNumber)) &&
    Number(mb.trackNumber) > 0
      ? Math.floor(Number(mb.trackNumber))
      : null;
  const looseTnMb = inferLooseMusicTrackNumberFromStem(stemRaw);
  let resolvedTrackNumber =
    trackNumMb ?? trackNumberFromStemMb ?? looseTnMb;
  const displayAlbumFromPathMb = pathAlbum?.trim() || null;
  let resolvedAlbum =
    (displayAlbumFromPathMb || mb.album?.trim() || "").trim() || null;
  let resolvedReleaseDate: string | null =
    mbMatched && mb.releaseDate?.trim() ? mb.releaseDate.trim() : null;
  let resolvedDurationSec: number | undefined =
    mb.durationSec != null &&
    Number.isFinite(mb.durationSec) &&
    mb.durationSec > 0
      ? mb.durationSec
      : undefined;

  if (mbMatched && mb.releaseMbid && mb.recordingMbid) {
    try {
      const rel = await musicBrainzFieldsFromReleaseTracklist(
        mb.releaseMbid,
        mb.recordingMbid
      );
      if (rel.trackNumber != null) resolvedTrackNumber = rel.trackNumber;
      if (rel.albumTitle?.trim() && !displayAlbumFromPathMb) {
        resolvedAlbum = rel.albumTitle.trim();
      }
      if (rel.releaseDate?.trim()) resolvedReleaseDate = rel.releaseDate.trim();
      if (
        rel.durationSec != null &&
        Number.isFinite(rel.durationSec) &&
        rel.durationSec > 0
      ) {
        resolvedDurationSec = rel.durationSec;
      }
    } catch {
      /* offline / rate limit */
    }
  }

  let displayTitleResolved = mbMatched
      ? (mb.title?.trim() || titleFromStem)
      : titleFromStem;
  if (!mbMatched && looseTnMb != null) {
    const seg = stemRaw.replace(/[._]+/g, " ").split(/\s*[-–—]\s+/);
    const lastSeg = seg[seg.length - 1]?.trim() ?? "";
    const shortTitle = lastSeg.replace(/^\d{1,3}\s*[-–—.)_: ]?\s*/i, "").trim();
    if (shortTitle.length >= 1) displayTitleResolved = shortTitle;
  }

  let posterUrl: string | null = folderArtUrl;
  if (!posterUrl && mb.releaseMbid) {
    posterUrl = await musicBrainzReleaseFrontCoverUrlCached(mb.releaseMbid);
  }

  const musicSource = mbMatched
    ? folderArtUrl
      ? "folder+musicbrainz"
      : "musicbrainz"
    : folderArtUrl
      ? "path+folder"
      : "path";

  const ext = base.includes(".")
    ? base.split(".").pop()!.toLowerCase()
    : null;
  const meta: Record<string, unknown> = {
    source: musicSource,
    kind: "music",
    title: displayTitleResolved || stemForMb || stem || "Unknown track",
    artist: displayArtist,
    album: resolvedAlbum,
    pathArtist: pathArtist ?? null,
    pathAlbum: pathAlbum ?? null,
    genre: null,
    trackNumber: resolvedTrackNumber,
    fileExtension: ext,
    overview: null,
    posterUrl,
    unmatched: !mbMatched,
    smbRoot: entry.id,
    smbPath: rel,
    posterThumb: posterUrl ?? tmdbImageUrl(null),
    size,
    musicRecordingMbid: mbRecordingMatched ? (mb.recordingMbid ?? null) : null,
    musicArtistMbid:
      pathArtist?.trim()
        ? null
        : mb.artistMbid?.trim()
          ? mb.artistMbid.trim()
          : null,
    musicReleaseMbid: mbRecordingMatched ? (mb.releaseMbid ?? null) : null,
    musicReleaseDate:
      mbRecordingMatched && resolvedReleaseDate ? resolvedReleaseDate : null,
    musicReleaseAligned: mb.releaseAligned === true,
  };
  if (folderPosterLocalKey) meta["posterLocalKey"] = folderPosterLocalKey;
  if (resolvedDurationSec != null) meta["durationSec"] = resolvedDurationSec;

  await tryProbeVideoFileMeta(meta, entry, rel, base);

  meta["musicEnrichment"] = buildMusicCatalogEnrichmentSnapshot({
    embeddedTagsUsable: false,
    musicBrainzConsulted: true,
    mbUnmatched: !mbRecordingMatched,
    blend: musicSource,
    folderArtUrl,
    title: meta["title"],
    artist: meta["artist"],
    album: meta["album"],
    trackNumber: meta["trackNumber"],
    genre: meta["genre"],
    posterUrl: meta["posterUrl"],
    durationSec: meta["durationSec"],
  });
  await finalizeLibraryMetadataCacheWrite(cacheKey, meta, entry, rel, base);
  return meta;
}

/** @deprecated use [finalizeLibraryMetadataCacheWrite] */
export const finalizeSmbMetadataCacheWrite = finalizeLibraryMetadataCacheWrite;

/** @deprecated use [attachLibraryMetaSchema] */
export const attachSmbMetaSchema = attachLibraryMetaSchema;

/** @deprecated use [buildLibraryMusicVideoMetadataImvdbOnly] */
export const buildSmbMusicVideoMetadataImvdbOnly =
  buildLibraryMusicVideoMetadataImvdbOnly;

/** @deprecated use [buildLibraryMovieMetadataTmdbOnly] */
export const buildSmbMovieMetadataTmdbOnly = buildLibraryMovieMetadataTmdbOnly;

/** @deprecated use [buildLibraryTvMetadataTvdbOnly] */
export const buildSmbTvMetadataTvdbOnly = buildLibraryTvMetadataTvdbOnly;

/** @deprecated use [buildLibraryMusicMetadataMusicbrainzOnly] */
export const buildSmbMusicMetadataMusicbrainzOnly =
  buildLibraryMusicMetadataMusicbrainzOnly;
