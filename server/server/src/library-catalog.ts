import { access, mkdir, readFile, readdir, rename, stat, writeFile } from "node:fs/promises";
import { availableParallelism, cpus } from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";
import type { LibraryRootEntry } from "./library-config.js";
import {
  isAudioFile,
  isVideoFile,
  parseTvEpisodeFileName,
  refineTvEpisodeFilenameTitleStem,
  tvEpisodeTitleLooksLikeSeasonEpisodeCodeOnly,
  tvEpisodeTitleLooksLikeSeasonEpisodeFilenameHeadline,
} from "./parse-media-name.js";
import type { LibraryDirEntry } from "./library-storage-types.js";
import type { LibraryStoragePool } from "./library-storage-pool.js";
import {
  buildCatalogEnrichPrefetchMaps,
  type CatalogEnrichPrefetchMaps,
} from "./catalog-enrich-batch.js";
import {
  backfillCategoryVideoHeights,
  mergeOrProbeVideoCatalogFields,
} from "./library-video-resolution.js";
import {
  backfillCategoryPictureBounds,
} from "./library-video-picture-bounds.js";
import { formatUnknownError } from "./format-unknown-error.js";
import {
  MetadataExternalFetchPausedError,
  runWithMetadataExternalFetchAllowed,
} from "./metadata-external-fetch-gate.js";
import { logCatalogTrace } from "./catalog-trace.js";
import { logCatalogMutationPhase } from "./http-tracing.js";
import { resetMetadataApplyCancel } from "./metadata-apply-cancel.js";
import {
  getCatalogChangeBaselineSize,
  previousItemsForCatalogPersist,
  primeCatalogChangeBaseline,
  recordCatalogChanges,
} from "./catalog-changelog.js";
import { libraryPathToTargetEntry } from "./library-entry-path.js";
import { libraryRootBasePath } from "./library-root-path.js";
import { effectiveLibraryCategory } from "./library-root-category.js";
import { applyCatalogDerivedFields } from "./catalog-derived-fields.js";
import type { CatalogMultipartInfo } from "./movie-multipart.js";
import { normalizeLocalLibraryBase } from "./local-library-path.js";
import { sshAccessDirectory } from "./ssh-sftp-pool.js";
import { safeRelativeLibraryPath } from "./library-path-utils.js";
import {
  assignSiloCategory,
  strictMediaSilosEnabled,
} from "./library-silo.js";
import {
  configuredMusicVideoLibrarySmbScanEnabled,
  selectMusicVideoDiscoverRoots,
  libraryEntryMatchesConfiguredMusicVideoUrl,
} from "./library-music-video-env.js";
import {
  strictMusicFolderFieldsFromPath,
  pathHasMoviesFolder,
  pathHasMusicFolder,
  pathHasTvShowsFolder,
  parseStandardTvShowLayout,
  pathSegmentIsMovieSilo,
  pathSegmentIsMusicSilo,
  pathSegmentIsMusicVideoSilo,
  pathSegmentIsTvShowsSilo,
  stripRedundantRootScopePrefix,
} from "./library-path-hints.js";

import {
  buildLibraryFileMetadata,
  attachLibraryMetaSchema,
  buildLibraryMovieMetadataTmdbOnly,
  buildLibraryMusicVideoMetadataImvdbOnly,
  buildLibraryTvMetadataTvdbOnly,
  isSmbMetadataUserLocked,
  tmdbCreditMetadataNeedsRefresh,
  SMB_META_SCHEMA_VERSION,
} from "./library-metadata-resolve.js";
import {
  readLibraryEnvTrimmed,
} from "./library-env.js";
import {
  normalizeLibraryCatalogRelPath,
  libraryMetadataCacheKey,
} from "./library-catalog-path.js";
import {
  inferExternalRenamesFromReconcileDiff,
  migrateCatalogPathWithoutStorageRename,
  migrateRenameSideEffectsOnly,
} from "./library-external-rename.js";
import { metadataCacheGet, metadataCacheSet } from "./metadata-cache.js";
import {
  executeMusicLibraryScan,
  executeScopedMusicRemotePass,
  type MusicScanCallbacks,
  type MusicScanMode,
} from "./music-library/music-scan-engine.js";
import { runMusicArtistProfilesRefresh } from "./music-library/music-artist-profiles-refresh.js";
import {
  ensurePosterCached,
  ensurePosterCachedFromLibraryUrl,
  isLibrarySmbFileHttpImageUrl,
} from "./poster-cache.js";
import { isCatalogBackgroundPaused } from "./catalog-background-pause.js";
import {
  getMetadataApplyMutationDepth,
  isMetadataApplyMutationActive,
  registerUserCatalogSessionBeginHook,
  registerUserCatalogSessionEndHook,
} from "./metadata-apply-active.js";
import { isUserMetadataApplyQueueBusy } from "./user-metadata-apply-queue.js";
import { emitCatalogMeta } from "./catalog-events.js";
import {
  getSqliteCatalogStoreSync,
  isSqliteCatalogStoreEnabled,
  libraryCatalogJsonMirrorEnabled,
} from "./catalog-store/index.js";
import {
  filterOrphanSmbRootPathScanWarnings,
  filterStaleSmbLoginScanWarnings,
  mergeScanWarningsAfterRootResolve,
  scanWarningLooksLikeSmbRootPathIssue,
  scanWarningsArraysEqual,
} from "./catalog-scan-warnings.js";
import {
  buildUnmatchedTvCatalogStubItem,
  isNewTvPathEligibleForBackgroundMetadata,
} from "./catalog-automation-eligibility.js";
import {
  absolutizeTvdbArtworkUrl,
  sanitizeTvdbSeriesBackdropUrl,
  isTvdbSeriesBannerBackdropUrl,
  sanitizeTvdbSeriesLogoUrl,
} from "./tvdb-client.js";

function cpuParallelism(): number {
  try {
    const n = availableParallelism();
    if (Number.isFinite(n) && n > 0) return Math.floor(n);
  } catch {
    /* ignore */
  }
  const c = cpus()?.length ?? 1;
  return Math.max(1, c);
}

function clampInt(n: number, lo: number, hi: number): number {
  if (!Number.isFinite(n)) return lo;
  return Math.min(hi, Math.max(lo, Math.floor(n)));
}

function yieldEventLoop(): Promise<void> {
  return new Promise((resolve) => setImmediate(resolve));
}

const __dirname = path.dirname(fileURLToPath(import.meta.url));

export type CatalogCategory = "movie" | "tv" | "music" | "music_video";

export type CatalogBuildPhase =
  | "idle"
  | "resolveRoots"
  | "discover"
  /** Waiting behind another catalog mutation (interactive refresh queued). */
  | "queued"
  /** Interactive music scan acquired the mutation lock; loading catalog before Pass 1/2. */
  | "starting"
  /** MusicBrainz query dedupe pass before per-file enrich (see [buildCatalogEnrichPrefetchMaps]). */
  | "prefetch"
  | "enrich"
  /** Fanart.tv / Wikidata artist portrait warmup after music enrich. */
  | "portraits"
  /** Music tiered refresh: portrait then albums per artist A→Z. */
  | "artist"
  /** Music library scan Pass 1 (local tags + folder art). */
  | "music_local"
  /** Music library scan Pass 2 (MusicBrainz per artist). */
  | "music_remote"
  | "write"
  | "done"
  | "cancelled"
  | "error";

export type CatalogBuildStatus = {
  running: boolean;
  phase: CatalogBuildPhase;
  startedAt: string | null;
  updatedAt: string | null;
  /** Human-friendly root label (e.g. `vol1 › TV Shows`). */
  rootLabel: string | null;
  /** Current directory/file under scan/enrich. Relative to the SMB root. */
  currentPath: string | null;
  /** Current media file name under enrich. */
  currentFile: string | null;
  /** Discovered media file count (when known). */
  discoveredCount: number | null;
  /** Enriched count (when known). */
  enrichedCount: number | null;
  /** Total to enrich (when known). */
  totalToEnrich: number | null;
  /** Optional human-readable progress (e.g. MusicBrainz prefetch). */
  statusDetail: string | null;
  /** Per-tab metadata refresh in flight (`POST …/catalog/metadata-refresh`). */
  categoryRefresh: CatalogCategory | null;
  /**
   * Music tiered refresh sub-step within the current artist (portrait MBID, album prefetch, etc.).
   */
  musicSubPhase:
    | "portrait_mbid"
    | "portrait_fanart"
    | "album_prefetch"
    | "album_tracks"
    | null;
  /** Progress within [musicSubPhase] (e.g. track 3/12, MB query 2/5). */
  subEnrichedCount: number | null;
  subTotalToEnrich: number | null;
  /** Album index within the current artist (1-based). */
  musicAlbumIndex: number | null;
  musicAlbumTotal: number | null;
  /** Last completed/current artist MBID during music tiered refresh. */
  musicCurrentArtistMbid: string | null;
  /** 1-based index of the artist currently being processed (music tiered refresh). */
  musicCurrentArtistIndex: number | null;
  /** Artists fully verified complete (checkmarks); may lag [musicCurrentArtistIndex]. */
  musicArtistsCompleted: number | null;
  /** Catalog revision persisted at the last artist checkpoint (music tiered refresh). */
  savedCatalogRevision: number | null;
  /** Last error message if phase is `error`. */
  error: string | null;
};

let catalogStatus: CatalogBuildStatus = {
  running: false,
  phase: "idle",
  startedAt: null,
  updatedAt: null,
  rootLabel: null,
  currentPath: null,
  currentFile: null,
  discoveredCount: null,
  enrichedCount: null,
  totalToEnrich: null,
  statusDetail: null,
  categoryRefresh: null,
  musicSubPhase: null,
  subEnrichedCount: null,
  subTotalToEnrich: null,
  musicAlbumIndex: null,
  musicAlbumTotal: null,
    musicCurrentArtistMbid: null,
    musicCurrentArtistIndex: null,
    musicArtistsCompleted: null,
    savedCatalogRevision: null,
    error: null,
};

let catalogCancelRequested = false;
/** Set by [requestUserCatalogCancel] — must not be overwritten by preemption helpers. */
let userCatalogCancelRequested = false;

export function isUserCatalogCancelRequested(): boolean {
  return userCatalogCancelRequested;
}

export function requestCatalogCancel(): void {
  catalogCancelRequested = true;
}

/** User Stop — always publish cancelled status (distinct from background preemption). */
export function requestUserCatalogCancel(): void {
  catalogCancelRequested = true;
  userCatalogCancelRequested = true;
  activeCatalogMutationGen++;
  updateCatalogStatus({
    running: false,
    phase: "cancelled",
    categoryRefresh: null,
    statusDetail: "Cancelled",
    error: null,
    currentPath: null,
    currentFile: null,
    musicSubPhase: null,
    subEnrichedCount: null,
    subTotalToEnrich: null,
    musicAlbumIndex: null,
    musicAlbumTotal: null,
    musicCurrentArtistMbid: null,
    musicCurrentArtistIndex: null,
    musicArtistsCompleted: null,
    savedCatalogRevision: null,
  });
}
function resetCatalogCancel(): void {
  catalogCancelRequested = false;
  userCatalogCancelRequested = false;
}

/** Clear user cancel flags so a new catalog refresh can start after Stop. */
export function resetUserCatalogCancelState(): void {
  resetCatalogCancel();
}
function throwIfCatalogCancelled(): void {
  if (catalogCancelRequested) {
    throw new Error("catalog_cancelled");
  }
  // Stop in-flight **background** walks during user Fix metadata without blocking
  // another interactive user mutation (e.g. parallel Fix metadata catalog patches).
  if (isMetadataApplyMutationActive() && mutationPumpPriority !== "interactive") {
    throw new Error("catalog_cancelled");
  }
}

function interactiveCatalogMutationPending(): boolean {
  return (
    (mutationPumpRunning && mutationPumpPriority === "interactive") ||
    mutationQueue.some((j) => j.priorityRank === 1)
  );
}

/** Music scan is past the queue and actively running — do not regress to `queued`. */
export function isMusicCategoryRefreshActivelyRunning(): boolean {
  if (catalogStatus.categoryRefresh !== "music") return false;
  const ph = (catalogStatus.phase ?? "").toLowerCase();
  return (
    ph === "starting" ||
    ph === "music_local" ||
    ph === "music_remote" ||
    ph === "portraits" ||
    ph === "discover" ||
    ph === "write"
  );
}

/**
 * Background mutation was cancelled to make room for a user refresh. Do not publish
 * `phase: cancelled` / `running: false` while an interactive refresh is queued —
 * clients would drop the in-progress session before tiered music work starts.
 */
export function markCatalogCancelledUnlessInteractiveRefreshQueued(): void {
  if (isMusicCategoryRefreshActivelyRunning()) {
    return;
  }
  if (userCatalogCancelRequested) {
    updateCatalogStatus({
      running: false,
      phase: "cancelled",
      categoryRefresh: null,
      statusDetail: "Cancelled",
      error: null,
      currentPath: null,
      currentFile: null,
    });
    return;
  }
  if (
    interactiveCatalogMutationPending() ||
    (isMetadataApplyMutationActive() && catalogStatus.categoryRefresh != null)
  ) {
    const phase = (catalogStatus.phase ?? "").toLowerCase();
    const activeCategoryPhases = new Set([
      "queued",
      "starting",
      "enrich",
      "discover",
      "prefetch",
      "resolveroots",
      "music_local",
      "music_remote",
      "portraits",
      "artist",
    ]);
    if (
      catalogStatus.categoryRefresh != null &&
      activeCategoryPhases.has(phase)
    ) {
      logCatalogTrace("cancel-handoff", "preserve active category refresh", {
        categoryRefresh: catalogStatus.categoryRefresh,
        phase,
      });
      updateCatalogStatus({
        running: true,
        error: null,
        currentPath: null,
        currentFile: null,
      });
      return;
    }
    logCatalogTrace("cancel-handoff", "queue handoff for interactive refresh");
    updateCatalogStatus({
      running: true,
      phase: "queued",
      statusDetail: "Preparing refresh (stopped background catalog work)…",
      error: null,
      currentPath: null,
      currentFile: null,
    });
    return;
  }
  updateCatalogStatus({
    running: false,
    phase: "cancelled",
    categoryRefresh: null,
    error: null,
    currentPath: null,
    currentFile: null,
  });
}

let lastStatusWriteAt = 0;
function updateCatalogStatus(patch: Partial<CatalogBuildStatus>): void {
  const now = Date.now();
  /**
   * Throttle noisy SMB path updates, but always apply enrich progress so clients
   * can show a determinate bar (otherwise [bumpEnrichProgress] coalesces to every 20
   * files and slow IMVDb/TMDB calls look "stuck" for minutes).
   */
  const progressCounts =
    patch.enrichedCount != null ||
    patch.totalToEnrich != null ||
    patch.subEnrichedCount != null ||
    patch.subTotalToEnrich != null ||
    patch.savedCatalogRevision != null ||
    patch.musicCurrentArtistIndex != null ||
    patch.musicArtistsCompleted != null;
  if (
    !progressCounts &&
    now - lastStatusWriteAt < 125 &&
    patch.currentPath
  ) {
    return;
  }
  lastStatusWriteAt = now;
  catalogStatus = {
    ...catalogStatus,
    ...patch,
    updatedAt: new Date().toISOString(),
  };
}

export type RefreshUiPhase =
  | "idle"
  | "queued"
  | "resolution"
  | "enrich"
  | "discover"
  | "starting"
  | "music_local"
  | "music_remote"
  | "done"
  | "error"
  | "cancelled";

export function deriveRefreshUiFields(
  status: CatalogBuildStatus
): {
  refreshPhase: RefreshUiPhase;
  refreshCategory: CatalogCategory | null;
  refreshStepDetail: string | null;
  refreshProgress: { done: number; total: number } | null;
} {
  const phase = (status.phase ?? "idle").toLowerCase();
  const detail = (status.statusDetail ?? "").trim();
  const cat = status.categoryRefresh;

  let refreshPhase: RefreshUiPhase = "idle";
  if (
    status.running === true &&
    /assessing video resolution|probing video resolution/i.test(detail)
  ) {
    refreshPhase = "resolution";
  } else if (status.running === true && cat != null) {
    if (phase === "enrich" || phase === "prefetch") {
      refreshPhase = "enrich";
    } else if (phase === "discover" || phase === "resolveroots") {
      refreshPhase = "discover";
    } else if (
      phase === "music_local" ||
      phase === "music_remote" ||
      phase === "starting" ||
      phase === "artist" ||
      phase === "portraits" ||
      phase === "write"
    ) {
      refreshPhase = phase as RefreshUiPhase;
    } else if (phase === "queued") {
      refreshPhase = "queued";
    } else if (phase === "error") {
      refreshPhase = "error";
    } else {
      refreshPhase = "enrich";
    }
  } else if (phase === "done") {
    refreshPhase = "done";
  } else if (phase === "error") {
    refreshPhase = "error";
  } else if (phase === "cancelled") {
    refreshPhase = "cancelled";
  }

  let refreshProgress: { done: number; total: number } | null = null;
  const probeMatch = /probing video resolution \((\d+)\/(\d+)\)/i.exec(detail);
  if (probeMatch && status.running === true) {
    const doneN = Number(probeMatch[1]);
    const totalN = Number(probeMatch[2]);
    if (
      Number.isFinite(doneN) &&
      Number.isFinite(totalN) &&
      totalN > 0
    ) {
      refreshProgress = {
        done: Math.floor(doneN),
        total: Math.floor(totalN),
      };
    }
  }
  const total = status.totalToEnrich;
  const done = status.enrichedCount;
  if (
    refreshProgress == null &&
    total != null &&
    done != null &&
    Number.isFinite(total) &&
    Number.isFinite(done) &&
    total > 0
  ) {
    refreshProgress = { done: Math.floor(done), total: Math.floor(total) };
  }

  return {
    refreshPhase,
    refreshCategory: cat,
    refreshStepDetail: detail.length > 0 ? detail : null,
    refreshProgress,
  };
}

export function getCatalogBuildStatus(): CatalogBuildStatus {
  return catalogStatus;
}

/** Publish terminal failure for an async category metadata refresh (Flutter poll). */
export function markCategoryMetadataRefreshFailed(detail: string): void {
  updateCatalogStatus({
    running: false,
    phase: "error",
    categoryRefresh: null,
    statusDetail: detail,
    error: detail,
    currentPath: null,
    currentFile: null,
  });
}

/** Test hook: seed in-memory catalog build status without running a scan. */
export function patchCatalogBuildStatusForTests(
  patch: Partial<CatalogBuildStatus>
): void {
  updateCatalogStatus(patch);
}

/** Publish resolution backfill progress without leaving stale discover/reconcile fields. */
export function publishCategoryResolutionBackfillProgress(
  catalogCategory: CatalogCategory,
  done: number,
  total: number
): void {
  const detail =
    total > 0
      ? `Probing video resolution (${done}/${total})…`
      : "Probing video resolution…";
  updateCatalogStatus({
    running: true,
    phase:
      catalogCategory === "music"
        ? "music_local"
        : catalogCategory === "music_video"
          ? "discover"
          : "enrich",
    categoryRefresh: catalogCategory,
    statusDetail: detail,
    rootLabel: null,
    currentPath: null,
    currentFile: null,
    discoveredCount: null,
    error: null,
  });
}

/** Publish user category refresh before the mutation queue runs (Flutter sees it immediately). */
export function announceCategoryMetadataRefreshStarting(
  catalogCategory: CatalogCategory
): void {
  const sameCategoryInFlight =
    catalogStatus.running === true &&
    catalogStatus.categoryRefresh === catalogCategory;
  logCatalogTrace("refresh", `announce ${catalogCategory} refresh`, {
    sameCategoryInFlight,
    pumpRunning: mutationPumpRunning,
    queueLength: mutationQueue.length,
  });
  updateCatalogStatus({
    running: true,
    phase: "queued",
    categoryRefresh: catalogCategory,
    startedAt: sameCategoryInFlight
      ? catalogStatus.startedAt
      : new Date().toISOString(),
    statusDetail: `${catalogCategory} refresh starting…`,
    error: null,
    rootLabel: null,
    currentPath: null,
    currentFile: null,
    discoveredCount: null,
    ...(sameCategoryInFlight
      ? {}
      : {
          enrichedCount: 0,
          totalToEnrich: null,
          musicSubPhase: null,
          subEnrichedCount: null,
          subTotalToEnrich: null,
          musicAlbumIndex: null,
          musicAlbumTotal: null,
          musicCurrentArtistMbid: null,
          musicCurrentArtistIndex: null,
          musicArtistsCompleted: null,
          savedCatalogRevision: null,
        }),
  });
}

/** Serialized on catalog rows for cast carousel (from TMDB). */
export type CatalogTopCastEntry = {
  name: string;
  role?: string | null;
  profileUrl?: string | null;
  /** Cached copy served at `GET /api/library/smb/poster/:name`. */
  profileLocalKey?: string | null;
};

/** TV season row for detail / grids (URLs + optional cached poster file name). */
export type CatalogSeasonPosterEntry = {
  season: number;
  posterUrl?: string | null;
  posterLocalKey?: string | null;
};

/** Mirrors `musicEnrichment` on cached music metadata (`smb-metadata-resolve`). */
export type CatalogMusicEnrichment = {
  hasDisplayTitle: boolean;
  hasArtist: boolean;
  hasAlbum: boolean;
  hasTrackNumber: boolean;
  hasGenre: boolean;
  hasPoster: boolean;
  hasDuration: boolean;
  embeddedTagsUsable: boolean;
  musicBrainzConsulted: boolean;
  musicBrainzMatched: boolean;
  folderArtwork: boolean;
  blend: string;
};

export function parseCatalogMusicEnrichment(
  raw: unknown
): CatalogMusicEnrichment | undefined {
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) return undefined;
  const o = raw as Record<string, unknown>;
  if (typeof o["blend"] !== "string" || !o["blend"].trim()) return undefined;
  const blend = o["blend"].trim();
  const b = (k: string): boolean => o[k] === true;
  return {
    hasDisplayTitle: b("hasDisplayTitle"),
    hasArtist: b("hasArtist"),
    hasAlbum: b("hasAlbum"),
    hasTrackNumber: b("hasTrackNumber"),
    hasGenre: b("hasGenre"),
    hasPoster: b("hasPoster"),
    hasDuration: b("hasDuration"),
    embeddedTagsUsable: b("embeddedTagsUsable"),
    musicBrainzConsulted: b("musicBrainzConsulted"),
    musicBrainzMatched: b("musicBrainzMatched"),
    folderArtwork: b("folderArtwork"),
    blend,
  };
}

export type CatalogItem = {
  root: number;
  path: string;
  category: CatalogCategory;
  fileName: string;
  title: string | null;
  posterUrl: string | null;
  /** Cached copy served at `GET /api/library/smb/poster/:name` (file name under data/posters). */
  posterLocalKey?: string | null;
  /** Cached backdrop image (same endpoint as poster cache). */
  backdropLocalKey?: string | null;
  /** ffprobe duration in seconds when known. */
  durationSec?: number | null;
  /** ffprobe video width in pixels when known. */
  videoWidth?: number | null;
  /** ffprobe video height in pixels when known. */
  videoHeight?: number | null;
  /** Detected active picture crop insets (pixels from coded frame edges). */
  pictureCropLeft?: number | null;
  pictureCropRight?: number | null;
  pictureCropTop?: number | null;
  pictureCropBottom?: number | null;
  /** Active picture size within coded frame. */
  activePictureWidth?: number | null;
  activePictureHeight?: number | null;
  /** Active picture width / height. */
  displayAspectRatio?: number | null;
  /** 0–1 confidence from multi-frame black-bar consensus. */
  pictureBoundsConfidence?: number | null;
  /** ISO-8601 when picture bounds were last probed. */
  pictureBoundsProbedAt?: string | null;
  /** Music: track index from tags / MusicBrainz when known. */
  trackNumber?: number | null;
  /** TV: per-season posters (remote URLs and/or cached keys). */
  seasonPosters?: CatalogSeasonPosterEntry[] | null;
  /**
   * SMB list `fileSize` fingerprint (`s<size>` or `na` when unknown).
   * Used for incremental reconcile without re-querying APIs when unchanged.
   */
  contentStamp?: string | null;
  /** ISO-8601 UTC when this row first entered the catalog. */
  ingestedAt?: string | null;
  overview: string | null;
  kind: string | null;
  unmatched?: boolean;
  /** Resolver source: `tmdb`, `tvdb`, `local`, … */
  source?: string | null;
  /** TV: series title for grouping (usually same as `title`). */
  tvShowTitle?: string | null;
  seasonNumber?: number | null;
  episodeNumber?: number | null;
  /** TV: filename-derived episode label (no leading track index). */
  episodeTitle?: string | null;
  /** Music / music video: from MusicBrainz when found. */
  artist?: string | null;
  album?: string | null;
  /** MusicBrainz artist MBID when known (for artist images + bio). */
  musicArtistMbid?: string | null;
  /** Fanart artist portrait cached on server (`data/posters/` hex filename). */
  artistPortraitLocalKey?: string | null;
  /** MusicBrainz recording MBID when known (manual pick / matching). */
  musicRecordingMbid?: string | null;
  /** MusicBrainz release MBID when known (Cover Art Archive, release date). */
  musicReleaseMbid?: string | null;
  musicReleaseAligned?: boolean;
  /** Music: best-effort release date (YYYY-MM-DD) when known. */
  musicReleaseDate?: string | null;
  /** IMVDb catalog row id when [source] is `imvdb`. */
  imvdbVideoId?: number | null;
  /** User pinned this file to the Music videos tab (`POST …/pin-music-video`). */
  pinnedMusicVideo?: boolean | null;
  /** Music: folder layout `…/Artist/Album/file`. */
  pathArtist?: string | null;
  pathAlbum?: string | null;
  genre?: string | null;
  fileExtension?: string | null;
  /** TMDB id when matched (movies and TMDB-backed TV episodes). */
  tmdbId?: number | null;
  /** TheTVDB series id when matched (TV episodes). */
  tvdbId?: string | null;
  /** TMDB collection id when the movie belongs to an official set (sequels, saga, etc.). */
  tmdbCollectionId?: number | null;
  tmdbCollectionName?: string | null;
  /** Movie: primary release year from TMDB when known. */
  year?: number | null;
  releaseDate?: string | null;
  /** Movie/TV: hero backdrop from TMDB when known. */
  backdropUrl?: string | null;
  /** Series/movie title logo (TMDB `/images` logos or TVDB artwork); often wide PNG on transparent. */
  logoUrl?: string | null;
  logoLocalKey?: string | null;
  /** Movie: TMDB runtime in minutes. */
  runtime?: number | null;
  voteAverage?: number | null;
  voteCount?: number | null;
  contentRating?: string | null;
  tagline?: string | null;
  /** TMDB genre labels (movies + TV). */
  genreNames?: string[] | null;
  topCast?: CatalogTopCastEntry[] | null;
  /** TMDB credit / production fields (movies + TV). */
  directors?: string[] | null;
  writers?: string[] | null;
  studios?: string[] | null;
  keywords?: string[] | null;
  /** IMDb title id (`tt…`) when known from TMDB external_ids. */
  imdbId?: string | null;
  /** TV: series first air date (TMDB) when known. */
  firstAirDate?: string | null;
  /** TV: per-episode synopsis from TMDB season JSON. */
  episodeOverview?: string | null;
  /** TV: episode still (`still_path`) from TMDB. */
  episodeStillUrl?: string | null;
  /** TV: cached copy of [episodeStillUrl] under poster endpoint. */
  episodeStillLocalKey?: string | null;
  /** TV: episode air date (YYYY-MM-DD) when known. */
  episodeAirDate?: string | null;
  /** Cross-root exact filename replica key (Phase 2). */
  replicaKey?: string | null;
  replicaPeerCount?: number | null;
  crossRootReplica?: boolean | null;
  replicaPeers?: Array<{ root: number; path: string; fileName: string }> | null;
  /** Multi-part movie (` - partN` filename pattern). */
  multipart?: CatalogMultipartInfo | null;
  /**
   * Music: resolver snapshot for efficient UI/pipeline (gaps, provenance).
   * Omitted when cache predates the field or enrichment failed to parse.
   */
  musicEnrichment?: CatalogMusicEnrichment | null;
};

export type CatalogPayload = {
  /** v3 = siloed discovery + metadata cache bump; v1 never reused. */
  version: 1 | 2 | 3;
  generatedAt: string;
  itemCount: number;
  items: CatalogItem[];
  /** Monotonic on each successful catalog write (full build or reconcile). */
  catalogRevision?: number;
  /** SMB list errors (e.g. auth/share path); empty if none. */
  scanWarnings?: string[];
};

export type CatalogMeta = {
  catalogRevision: number;
  generatedAt: string;
  itemCount: number;
  /** Per-silo counts for thin-mode Home hub tiles. */
  categoryCounts?: Partial<Record<CatalogCategory, number>>;
  /** True after Pass 1 (local NAS walk + tags/folder art) has completed once. */
  musicLocalPassComplete?: boolean;
  /** Bump when music scan semantics change (`MUSIC_CATALOG_SCAN_VERSION`). */
  musicLibraryScanVersion?: number;
};

export type CatalogReconcileStats = {
  added: number;
  removed: number;
  updated: number;
  unchanged: number;
  stampMigrations: number;
};

export type CatalogReconcileResult = {
  payload: CatalogPayload;
  stats: CatalogReconcileStats;
  /** True when no on-disk catalog mutation was needed. */
  noop: boolean;
  /**
   * True when [reconcileLibraryCatalog] returned early because
   * [isCatalogBackgroundPaused] — no SMB walk and no metadata work.
   */
  skippedForBackgroundPause?: boolean;
  /** True when user Fix metadata queue is non-empty — reconcile deferred. */
  skippedForUserApplyQueue?: boolean;
  /** True when an interactive mutation was deferred during an active metadata-apply session. */
  deferredForUserSession?: boolean;
  /** True when a duplicate timer reconcile was coalesced (no SMB walk). */
  coalesced?: boolean;
  /** Music rows added/updated during reconcile — candidates for scoped Pass 2. */
  musicAffectedPathArtists?: string[];
};

/** Optional filter for incremental reconcile: only SMB roots with this [LibraryRootEntry.libraryCategory]. */
export type CatalogIncrementalLibraryCategory =
  | "movie"
  | "tv"
  | "music"
  | "music_video";

type Discovered = {
  root: number;
  path: string;
  fileName: string;
  category: CatalogCategory;
  /** From SMB directory listing when available. */
  fileSize?: number;
};

function catalogFilePath(): string {
  const fromEnv = readLibraryEnvTrimmed(
    "LIBRARY_CATALOG_FILE",
    "SMB_CATALOG_FILE"
  );
  if (fromEnv) {
    return path.isAbsolute(fromEnv) ? fromEnv : path.join(process.cwd(), fromEnv);
  }
  return path.join(__dirname, "..", "data", "library-catalog.json");
}

function legacyCatalogFilePath(): string {
  return path.join(__dirname, "..", "data", "smb-catalog.json");
}

function catalogTtlSeconds(): number {
  const n = Number((process.env.SMB_CATALOG_TTL_SECONDS ?? "3600").trim());
  return Number.isFinite(n) && n > 0 ? n : 3600;
}

function catalogMaxDepth(): number {
  const n = Number((process.env.SMB_CATALOG_MAX_DEPTH ?? "32").trim());
  return Number.isFinite(n) && n > 0 ? Math.min(n, 64) : 32;
}

function catalogMaxFiles(): number {
  const n = Number((process.env.SMB_CATALOG_MAX_FILES ?? "25000").trim());
  return Number.isFinite(n) && n > 0 ? Math.min(n, 100000) : 25000;
}

/**
 * One smb:// root often maps to a whole NAS volume with sibling `Movies/`, `Music/`, `TV Shows/`.
 * When the root is labeled `movie` / `tv` / `music`, skip recursing into obvious *other* silo
 * folders so a “Movies” scan does not walk the entire music tree (and vice versa).
 * Set SMB_CATALOG_PRUNE_PARALLEL_SILOS=0 to recurse everywhere (legacy).
 */
function smbCatalogPruneParallelSilos(): boolean {
  const raw = (process.env.SMB_CATALOG_PRUNE_PARALLEL_SILOS ?? "").trim();
  if (raw === "0" || /^false$/i.test(raw)) return false;
  return true;
}

/**
 * Parallel-silo skipping is for one smb:// root that spans **multiple** top-level media
 * folders (`Movies/`, `Music/`, `TV Shows/`). When the URL already opens **inside** one
 * of those folders (e.g. `…/usbshare2/Movies`), a nested directory named `Music` is a
 * normal subfolder — do not prune it or drop files whose path contains a `Music` segment.
 */
function smbCatalogApplyParallelSiloGuards(entry: LibraryRootEntry): boolean {
  if (!smbCatalogPruneParallelSilos()) return false;
  const basePath = libraryRootBasePath(entry);
  const inner = basePath.replace(/\\/g, "/").replace(/^\/+|\/+$/g, "");
  if (!inner) return true;
  const firstSeg = inner.split("/")[0]!;
  if (pathSegmentIsMusicVideoSilo(firstSeg)) {
    return false;
  }
  const first = firstSeg
    .toLowerCase()
    .replace(/\s+/g, " ");
  const siloExclusive = new Set([
    "movies",
    "movie",
    "films",
    "tv shows",
    "tv-shows",
    "music",
  ]);
  return !siloExclusive.has(first);
}

/** Skip descending into obvious sibling silo folders (see [smbCatalogPruneParallelSilos]). */
function shouldPruneParallelSiloChildDir(
  entry: LibraryRootEntry,
  dirName: string
): boolean {
  if (!smbCatalogApplyParallelSiloGuards(entry)) return false;
  if (entry.libraryCategory === "movie") {
    if (pathSegmentIsMusicSilo(dirName) || pathSegmentIsTvShowsSilo(dirName)) {
      return true;
    }
  }
  if (entry.libraryCategory === "tv") {
    if (pathSegmentIsMovieSilo(dirName) || pathSegmentIsMusicSilo(dirName)) {
      return true;
    }
  }
  if (entry.libraryCategory === "music") {
    if (pathSegmentIsMovieSilo(dirName) || pathSegmentIsTvShowsSilo(dirName)) {
      return true;
    }
  }
  if (entry.libraryCategory === "music_video") {
    if (
      pathSegmentIsMovieSilo(dirName) ||
      pathSegmentIsTvShowsSilo(dirName) ||
      pathSegmentIsMusicSilo(dirName)
    ) {
      return true;
    }
  }
  return false;
}

function catalogMetaFilePath(): string {
  const p = catalogFilePath();
  return p.toLowerCase().endsWith(".json")
    ? `${p.slice(0, -".json".length)}.meta.json`
    : `${p}.meta.json`;
}

function stampFromSize(fileSize: number | undefined): string {
  return typeof fileSize === "number" &&
    Number.isFinite(fileSize) &&
    fileSize >= 0
    ? `s${Math.floor(fileSize)}`
    : "na";
}

function stampToFileSize(stamp: string | null | undefined): number | undefined {
  if (typeof stamp !== "string") return undefined;
  const m = /^s(\d+)$/.exec(stamp.trim());
  if (!m) return undefined;
  const n = parseInt(m[1]!, 10);
  return Number.isFinite(n) ? n : undefined;
}

function catalogItemToDiscovered(it: CatalogItem): Discovered {
  return {
    root: it.root,
    path: it.path,
    fileName: it.fileName,
    category: it.category,
    fileSize: stampToFileSize(it.contentStamp ?? undefined),
  };
}

function nonEmptyStr(v: unknown): string | null {
  return typeof v === "string" && v.trim().length > 0 ? v.trim() : null;
}

/** Backfill music folder fields on a catalog row without provider HTTP. */
export function repairMusicCatalogPathFields(it: CatalogItem): CatalogItem | null {
  if (it.category !== "music") return null;
  const inferred = strictMusicFolderFieldsFromPath(it.path, it.fileName);
  const pa = inferred.pathArtist?.trim();
  const pal = inferred.pathAlbum?.trim();
  if (!pa && !pal) return null;
  const next: CatalogItem = { ...it };
  let changed = false;
  const curPa = nonEmptyStr(it.pathArtist);
  const curPal = nonEmptyStr(it.pathAlbum);
  if (pa && (!curPa || curPa.toLowerCase() !== pa.toLowerCase())) {
    next.pathArtist = pa;
    changed = true;
  }
  if (pal && (!curPal || curPal.toLowerCase() !== pal.toLowerCase())) {
    next.pathAlbum = pal;
    changed = true;
  }
  if (changed && pa) {
    next.artist = pa;
  }
  return changed ? next : null;
}

/** Repair folder-based pathArtist/pathAlbum on all music catalog rows (no provider HTTP). */
export function repairMusicCatalogItems(items: CatalogItem[]): {
  items: CatalogItem[];
  changed: number;
} {
  let changed = 0;
  const out = items.map((it) => {
    if (it.category !== "music") return it;
    const repaired = repairMusicCatalogPathFields(it);
    if (!repaired) return it;
    changed++;
    return repaired;
  });
  return { items: out, changed };
}

/** Backfill TV folder fields on a catalog row without provider HTTP. */
export function repairTvCatalogPathFields(it: CatalogItem): CatalogItem | null {
  if (it.category !== "tv") return null;
  const layout = parseStandardTvShowLayout(it.path);
  const base = path.basename(it.path.replace(/\\/g, "/"));
  const epParse = parseTvEpisodeFileName(base);
  const layoutShow = layout.showTitle?.trim();
  const layoutSeason = layout.seasonNumber;
  const pathEpisode = epParse.episode;
  let changed = false;
  const next: CatalogItem = { ...it };
  if (layoutShow && layoutShow.length >= 2) {
    const cur = nonEmptyStr(it.tvShowTitle);
    if (!cur || cur.toLowerCase() !== layoutShow.toLowerCase()) {
      next.tvShowTitle = layoutShow;
      changed = true;
    }
  }
  if (layoutSeason != null && Number.isFinite(Number(layoutSeason))) {
    const sn = Math.floor(Number(layoutSeason));
    const curSn = it.seasonNumber;
    if (curSn == null || curSn !== sn) {
      next.seasonNumber = sn;
      changed = true;
    }
  }
  if (pathEpisode != null && Number.isFinite(Number(pathEpisode))) {
    const en = Math.floor(Number(pathEpisode));
    const curEn = it.episodeNumber;
    if (curEn == null || curEn !== en) {
      next.episodeNumber = en;
      if (curEn != null && curEn !== en) {
        next.episodeTitle = null;
        next.episodeOverview = null;
        next.episodeStillUrl = null;
        next.episodeStillLocalKey = null;
        next.episodeAirDate = null;
      }
      changed = true;
    }
  }
  return changed ? next : null;
}

function seasonEpisodeNumbersFromVideoRel(rel: string): {
  season?: number;
  episode?: number;
} {
  const norm = rel.replace(/\\/g, "/");
  const base = path.basename(norm);
  const layoutSeason = parseStandardTvShowLayout(norm).seasonNumber;
  const epParse = parseTvEpisodeFileName(base);
  const seMatch = /[Ss](\d{1,2})[Ee](\d{1,4})\b/.exec(norm);
  const season = seMatch
    ? Number.parseInt(seMatch[1]!, 10)
    : layoutSeason != null
      ? Math.floor(Number(layoutSeason))
      : undefined;
  const episode =
    epParse.episode ??
    (seMatch ? Number.parseInt(seMatch[2]!, 10) : undefined);
  return { season, episode };
}

/** True when a TV rename changes SxxExx identity or the on-disk basename. */
export function tvEpisodeIdentityChangedByRename(
  oldRel: string,
  newRel: string,
  newFileName: string
): boolean {
  const oldBase = path.basename(oldRel.replace(/\\/g, "/"));
  if (oldBase !== newFileName.trim()) return true;
  const oldSe = seasonEpisodeNumbersFromVideoRel(oldRel);
  const newSe = seasonEpisodeNumbersFromVideoRel(newRel);
  return oldSe.season !== newSe.season || oldSe.episode !== newSe.episode;
}

/** Drop per-episode artwork/metadata that must not follow a mistaken SxxExx rename. */
export function applyTvRenameRowPatch(
  it: CatalogItem,
  oldRel: string,
  newRel: string,
  newFileName: string
): CatalogItem {
  let next: CatalogItem = {
    ...it,
    path: newRel,
    fileName: newFileName,
  };
  if (it.category !== "tv") return next;
  if (!tvEpisodeIdentityChangedByRename(oldRel, newRel, newFileName)) {
    return next;
  }
  next = {
    ...next,
    episodeTitle: null,
    episodeOverview: null,
    episodeStillUrl: null,
    episodeStillLocalKey: null,
    episodeAirDate: null,
  };
  const repaired = repairTvCatalogPathFields(next);
  return repaired ?? next;
}

/** Repair folder-based TV fields on all catalog rows (no provider HTTP). */
export function repairTvCatalogItems(items: CatalogItem[]): {
  items: CatalogItem[];
  changed: number;
} {
  let changed = 0;
  const out = items.map((it) => {
    if (it.category !== "tv") return it;
    const repaired = repairTvCatalogPathFields(it);
    if (!repaired) return it;
    changed++;
    return repaired;
  });
  return { items: out, changed };
}

/** True when TheTVDB season art should be present on matched TV catalog rows. */
export function tvdbSeasonPostersConfigured(): boolean {
  return (process.env.TVDB_API_KEY ?? "").trim().length > 0;
}

/**
 * Matched TV rows still on legacy TMDB metadata, or TVDB rows missing shared
 * `seasonPosters[]` (hub season tabs).
 */
export function tvCatalogMissingSeasonPosters(it: CatalogItem): boolean {
  if (it.category !== "tv" || !tvdbSeasonPostersConfigured()) return false;
  if (it.unmatched === true) return false;
  const hasShow =
    nonEmptyStr(it.tvShowTitle) != null ||
    (parseStandardTvShowLayout(it.path).showTitle?.trim().length ?? 0) >= 2;
  if (!hasShow) return false;
  const src = (it.source ?? "").trim().toLowerCase();
  if (src === "tmdb") return true;
  if (src === "tvdb") {
    const sp = it.seasonPosters;
    return !(Array.isArray(sp) && sp.length > 0);
  }
  return false;
}

/** Sync guard: catalog row missing expected TV/TMDB fields (used during reconcile). */
export function catalogItemFieldsIncomplete(it: CatalogItem): boolean {
  if (it.category === "tv") {
    if (tvCatalogMissingSeasonPosters(it)) return true;
    const layout = parseStandardTvShowLayout(it.path);
    const base = path.basename(it.path.replace(/\\/g, "/"));
    const epParse = parseTvEpisodeFileName(base);
    const hasPoster =
      nonEmptyStr(it.posterUrl) != null || nonEmptyStr(it.posterLocalKey) != null;
    const layoutShow = layout.showTitle?.trim() ?? "";
    const hasShow =
      nonEmptyStr(it.tvShowTitle) != null ||
      (layoutShow.length >= 2 ? layoutShow : null) != null;
    const sn = it.seasonNumber;
    const en = it.episodeNumber;
    const hasNumbers =
      sn != null && en != null && Number.isFinite(Number(sn)) && Number.isFinite(Number(en));
    const hasEpisodeTitle = nonEmptyStr(it.episodeTitle) != null;
    const hasEpisodeStill =
      nonEmptyStr(it.episodeStillUrl) != null ||
      nonEmptyStr(it.episodeStillLocalKey) != null;
    if (
      layout.seasonNumber != null &&
      (sn == null || Math.floor(Number(sn)) !== Math.floor(Number(layout.seasonNumber)))
    ) {
      return true;
    }
    if (
      epParse.episode != null &&
      (en == null || Math.floor(Number(en)) !== Math.floor(Number(epParse.episode)))
    ) {
      return true;
    }
    const isTitleOnlySpecials =
      layout.seasonNumber === 0 && epParse.episode == null;
    if (isTitleOnlySpecials) {
      if (!hasShow && layoutShow.length >= 2) return true;
      if (hasShow && !hasPoster) return true;
      if (
        sn == null ||
        !Number.isFinite(Number(sn)) ||
        Math.floor(Number(sn)) !== 0
      ) {
        return true;
      }
      return false;
    }
    const src = (it.source ?? "").trim().toLowerCase();
    if (it.unmatched === true && (src === "tvdb" || hasEpisodeTitle || hasPoster)) {
      return true;
    }
    if (hasShow && !hasPoster) return true;
    if (hasShow && hasNumbers && !hasEpisodeTitle) return true;
    if (hasShow && hasNumbers && !hasEpisodeStill) return true;
    if (!hasShow && layoutShow.length >= 2) return true;
    if (hasShow && hasNumbers && src !== "tvdb" && src !== "tmdb") return true;
    return it.unmatched === true && hasShow;
  }
  if (it.category === "movie") {
    const hasPoster =
      nonEmptyStr(it.posterUrl) != null || nonEmptyStr(it.posterLocalKey) != null;
    const src = (it.source ?? "").trim().toLowerCase();
    if (it.unmatched === true && (src === "tmdb" || it.tmdbId != null || hasPoster)) {
      return true;
    }
    if (!hasPoster && nonEmptyStr(it.title) != null) return true;
    return it.unmatched === true;
  }
  if (it.category === "music") {
    const hasPoster =
      nonEmptyStr(it.posterUrl) != null || nonEmptyStr(it.posterLocalKey) != null;
    const enr = it.musicEnrichment;
    const mbMatched = enr?.musicBrainzMatched === true;
    const mbConsulted = enr?.musicBrainzConsulted === true;
    const folderArt = enr?.folderArtwork === true;
    if (mbMatched && !nonEmptyStr(it.musicArtistMbid)) return true;
    if (mbConsulted && !nonEmptyStr(it.musicRecordingMbid)) return true;
    if (folderArt && !hasPoster) return true;
    if (mbMatched && it.unmatched === true) return true;
    if (it.unmatched === true && (mbMatched || hasPoster)) return true;
    if (!hasPoster && nonEmptyStr(it.title) != null && folderArt) return true;
    return it.unmatched === true;
  }
  return false;
}

function metadataCacheEntryLooksComplete(
  meta: Record<string, unknown>,
  category: CatalogCategory
): boolean {
  if (category === "tv") {
    const src = nonEmptyStr(meta["source"])?.toLowerCase() ?? "";
    if (tvdbSeasonPostersConfigured()) {
      if (src === "tmdb") return false;
      if (src === "tvdb") {
        if (meta["unmatched"] === true) return false;
        const tvdbId = meta["tvdbId"];
        if (tvdbId == null || !String(tvdbId).trim()) return false;
        const sp = meta["seasonPosters"];
        if (!Array.isArray(sp) || sp.length === 0) return false;
      }
    }
    if (src !== "tvdb") return false;
    if (meta["unmatched"] === true) return false;
    const hasPoster =
      nonEmptyStr(meta["posterUrl"]) != null ||
      nonEmptyStr(meta["posterLocalKey"]) != null;
    const hasShow =
      nonEmptyStr(meta["tvShowTitle"]) != null || nonEmptyStr(meta["title"]) != null;
    if (!(hasPoster && hasShow)) return false;
    const vh = meta["videoHeight"];
    return vh != null && Number.isFinite(Number(vh)) && Number(vh) > 0;
  }
  if (category === "movie") {
    const src = nonEmptyStr(meta["source"])?.toLowerCase() ?? "";
    if (src !== "tmdb") return false;
    if (meta["unmatched"] === true) return false;
    const hasPoster =
      nonEmptyStr(meta["posterUrl"]) != null ||
      nonEmptyStr(meta["posterLocalKey"]) != null;
    if (!hasPoster) return false;
    const vh = meta["videoHeight"];
    return vh != null && Number.isFinite(Number(vh)) && Number(vh) > 0;
  }
  if (category === "music") {
    const enr = parseCatalogMusicEnrichment(meta["musicEnrichment"]);
    const mbMatched = enr?.musicBrainzMatched === true;
    const folderArt = enr?.folderArtwork === true;
    const hasPoster =
      nonEmptyStr(meta["posterUrl"]) != null ||
      nonEmptyStr(meta["posterLocalKey"]) != null;
    if (mbMatched && !nonEmptyStr(meta["musicArtistMbid"])) return false;
    if (folderArt && !hasPoster) return false;
    if (mbMatched && meta["unmatched"] === true) return false;
    if (mbMatched) return hasPoster || nonEmptyStr(meta["musicArtistMbid"]) != null;
    if (folderArt) return hasPoster;
    return meta["unmatched"] !== true || hasPoster;
  }
  return false;
}

function catalogItemBehindMetadataCache(
  it: CatalogItem,
  repaired: CatalogItem
): boolean {
  if (it.unmatched === true && repaired.unmatched !== true) return true;
  if (!nonEmptyStr(it.posterUrl) && nonEmptyStr(repaired.posterUrl)) return true;
  if (!nonEmptyStr(it.posterLocalKey) && nonEmptyStr(repaired.posterLocalKey)) {
    return true;
  }
  if (!nonEmptyStr(it.overview) && nonEmptyStr(repaired.overview)) return true;
  if (!nonEmptyStr(it.tvShowTitle) && nonEmptyStr(repaired.tvShowTitle)) return true;
  if (!nonEmptyStr(it.episodeTitle) && nonEmptyStr(repaired.episodeTitle)) return true;
  if (!nonEmptyStr(it.imdbId) && nonEmptyStr(repaired.imdbId)) return true;
  const gainedStringList = (
    current: string[] | null | undefined,
    next: string[] | null | undefined
  ): boolean => (current?.length ?? 0) === 0 && (next?.length ?? 0) > 0;
  if (gainedStringList(it.directors, repaired.directors)) return true;
  if (gainedStringList(it.writers, repaired.writers)) return true;
  if (gainedStringList(it.studios, repaired.studios)) return true;
  if (gainedStringList(it.keywords, repaired.keywords)) return true;
  if (it.category === "tv") {
    const catSp = it.seasonPosters?.length ?? 0;
    const repSp = repaired.seasonPosters?.length ?? 0;
    if (catSp === 0 && repSp > 0) return true;
  }
  if (it.title !== repaired.title && nonEmptyStr(repaired.title) != null) return true;
  if (it.category === "music") {
    if (!nonEmptyStr(it.musicArtistMbid) && nonEmptyStr(repaired.musicArtistMbid)) {
      return true;
    }
    const enr = it.musicEnrichment;
    const repEnr = repaired.musicEnrichment;
    if (enr?.musicBrainzMatched !== true && repEnr?.musicBrainzMatched === true) {
      return true;
    }
  }
  return false;
}

/** Rebuild a catalog row from a complete on-disk metadata-cache entry (no provider HTTP). */
async function tryRepairCatalogItemFromMetadataCache(
  it: CatalogItem,
  roots?: LibraryRootEntry[],
  storage?: LibraryStoragePool
): Promise<CatalogItem | null> {
  const cacheKey = libraryMetadataCacheKey(it.root, it.path);
  const hit = await metadataCacheGet<Record<string, unknown>>(cacheKey);
  if (!hit || isSmbMetadataUserLocked(hit)) return null;

  const v = hit.metaSchemaVersion;
  if (typeof v !== "number" || v < SMB_META_SCHEMA_VERSION) return null;
  if (!metadataCacheEntryLooksComplete(hit, it.category)) return null;
  const repaired = catalogItemFromMetadataCache(it.root, it.path, hit);
  if (!catalogItemBehindMetadataCache(it, repaired)) return null;
  return { ...repaired, contentStamp: it.contentStamp };
}

function deriveCatalogUnmatched(
  category: CatalogCategory,
  meta: Record<string, unknown>
): boolean {
  const src = nonEmptyStr(meta["source"])?.toLowerCase() ?? "";
  if (category === "tv" && src === "tvdb") {
    const tvdbId = meta["tvdbId"];
    if (tvdbId != null && String(tvdbId).trim().length > 0) return false;
  }
  if (category === "movie" && src === "tmdb") {
    const tmdbId = meta["tmdbId"];
    if (tmdbId != null && Number.isFinite(Number(tmdbId))) return false;
  }
  return meta.unmatched === true;
}

async function catalogItemNeedsMetadataRefresh(it: CatalogItem): Promise<boolean> {
  if (
    it.category !== "movie" &&
    it.category !== "tv" &&
    it.category !== "music" &&
    it.category !== "music_video"
  ) {
    return false;
  }
  const key = libraryMetadataCacheKey(it.root, it.path);
  const hit = await metadataCacheGet<Record<string, unknown>>(key);
  if (!hit) {
    return catalogItemFieldsIncomplete(it);
  }
  if (tmdbCreditMetadataNeedsRefresh(hit)) return true;
  if (isSmbMetadataUserLocked(hit)) return false;
  const v = hit.metaSchemaVersion;
  if (typeof v !== "number" || v < SMB_META_SCHEMA_VERSION) return true;
  if (metadataCacheEntryLooksComplete(hit, it.category)) {
    const repaired = catalogItemFromMetadataCache(it.root, it.path, hit);
    if (catalogItemBehindMetadataCache(it, repaired)) return true;
  }
  return catalogItemFieldsIncomplete(it);
}

async function collectStaleCatalogItems(
  items: CatalogItem[]
): Promise<CatalogItem[]> {
  const stale: CatalogItem[] = [];
  const chunk = 96;
  for (let i = 0; i < items.length; i += chunk) {
    const slice = items.slice(i, i + chunk);
    const flags = await Promise.all(
      slice.map((it) => catalogItemNeedsMetadataRefresh(it))
    );
    for (let j = 0; j < slice.length; j++) {
      if (flags[j]) stale.push(slice[j]!);
    }
  }
  return stale;
}

export function catalogItemKey(root: number, relPath: string): string {
  return `${root}:${normalizeLibraryCatalogRelPath(relPath)}`;
}

/** Prefer rows with posters/metadata when duplicate catalog keys appear. */
export function catalogItemRichnessScore(it: CatalogItem): number {
  let s = 0;
  if (it.posterUrl?.trim()) s += 4;
  if (it.posterLocalKey?.trim()) s += 3;
  if (it.overview?.trim()) s += 2;
  if (it.backdropUrl?.trim() || it.backdropLocalKey?.trim()) s += 1;
  if (it.unmatched !== true) s += 1;
  if (it.seasonPosters?.length) s += 2;
  return s;
}

/** Collapse duplicate root+path rows (can appear after path sync / metadata patches). */
export function dedupeCatalogItemsByKey(items: CatalogItem[]): {
  items: CatalogItem[];
  removed: number;
} {
  const byKey = new Map<string, CatalogItem>();
  let removed = 0;
  for (const it of items) {
    const k = catalogItemKey(it.root, it.path);
    const prev = byKey.get(k);
    if (!prev) {
      byKey.set(k, it);
      continue;
    }
    removed++;
    if (catalogItemRichnessScore(it) > catalogItemRichnessScore(prev)) {
      byKey.set(k, it);
    }
  }
  const out = [...byKey.values()];
  out.sort(compareCatalogItems);
  return { items: out, removed };
}

/** Keep stamped artist portrait / MBID when a catalog write omits those fields. */
export function carryForwardStickyMusicArtistFields(
  previous: CatalogItem | undefined,
  next: CatalogItem
): CatalogItem {
  if (!previous) return next;
  const portrait =
    (next.artistPortraitLocalKey ?? "").trim() ||
    (previous.artistPortraitLocalKey ?? "").trim() ||
    null;
  const mbid =
    (next.musicArtistMbid ?? "").trim() ||
    (previous.musicArtistMbid ?? "").trim() ||
    null;
  return {
    ...next,
    artistPortraitLocalKey: portrait,
    musicArtistMbid: mbid,
    ingestedAt:
      (next.ingestedAt ?? "").trim() ||
      (previous.ingestedAt ?? "").trim() ||
      null,
  };
}

/** Merge a row patch onto an existing catalog item. */
export function mergeCatalogItemPatch(
  existing: CatalogItem,
  patch: CatalogItem
): CatalogItem {
  const merged = carryForwardStickyMusicArtistFields(existing, {
    ...existing,
    ...patch,
    path: existing.path,
    fileName: existing.fileName,
  });
  const oldBackdrop = (existing.backdropUrl ?? "").trim();
  const newBackdrop = (patch.backdropUrl ?? "").trim();
  if (newBackdrop !== oldBackdrop && patch.backdropLocalKey == null) {
    delete merged.backdropLocalKey;
  }
  return merged;
}

async function atomicWriteUtf8(targetPath: string, data: string): Promise<void> {
  const dir = path.dirname(targetPath);
  await mkdir(dir, { recursive: true });
  const tmp = path.join(
    dir,
    `.${path.basename(targetPath)}.${process.pid}.${Date.now()}.tmp`
  );
  await writeFile(tmp, data, "utf8");
  await rename(tmp, targetPath);
}

export type CatalogMetaPatch = Partial<
  Pick<
    CatalogMeta,
    "musicLocalPassComplete" | "musicLibraryScanVersion" | "categoryCounts"
  >
>;

/** Count catalog rows per Home hub silo (movie, tv, music, music_video). */
export function computeCategoryCounts(
  items: CatalogItem[]
): Record<CatalogCategory, number> {
  const counts: Record<CatalogCategory, number> = {
    movie: 0,
    tv: 0,
    music: 0,
    music_video: 0,
  };
  for (const it of items) {
    const cat = it.category;
    if (cat === "movie" || cat === "tv" || cat === "music" || cat === "music_video") {
      counts[cat]++;
    }
  }
  return counts;
}

/** Meta fields for API/SSE, backfilling categoryCounts from catalog when sidecar lacks them. */
export async function catalogMetaWithCounts(
  meta: CatalogMeta
): Promise<CatalogMeta> {
  let categoryCounts = meta.categoryCounts;
  if (!categoryCounts || Object.keys(categoryCounts).length === 0) {
    const payload = await readCatalogPayloadFromDisk();
    if (payload?.items?.length) {
      categoryCounts = computeCategoryCounts(payload.items);
    }
  }
  return categoryCounts ? { ...meta, categoryCounts } : meta;
}

async function persistCatalogPayload(
  payload: CatalogPayload,
  metaPatch?: CatalogMetaPatch
): Promise<void> {
  const mainPath = catalogFilePath();
  const rev =
    typeof payload.catalogRevision === "number" &&
    Number.isFinite(payload.catalogRevision)
      ? Math.max(0, Math.floor(payload.catalogRevision))
      : 0;
  let prevItems = previousItemsForCatalogPersist(undefined);
  if (prevItems.length === 0) {
    try {
      const prevRaw = await readFile(mainPath, "utf8");
      const prevPayload = JSON.parse(prevRaw) as CatalogPayload;
      if (Array.isArray(prevPayload.items)) {
        prevItems = prevPayload.items;
      }
    } catch {
      /* first catalog write */
    }
  }
  const prevByKey = new Map(
    prevItems.map((it) => [catalogItemKey(it.root, it.path), it])
  );
  const itemsWithStickyFields = applyCatalogDerivedFields(
    payload.items.map((it) => {
      const prev = prevByKey.get(catalogItemKey(it.root, it.path));
      return carryForwardStickyMusicArtistFields(prev, it);
    })
  );
  const deduped = dedupeCatalogItemsByKey(itemsWithStickyFields);
  if (deduped.removed > 0) {
    console.log(
      `[Home Cinema] Catalog dedupe: removed ${deduped.removed} duplicate row(s) on persist.`
    );
  }
  const full: CatalogPayload = {
    ...payload,
    items: deduped.items,
    catalogRevision: rev,
    itemCount: deduped.items.length,
  };
  const sqlite = isSqliteCatalogStoreEnabled();
  if (!sqlite) {
    await recordCatalogChanges(prevItems, full.items, rev);
  }
  if (sqlite) {
    const store = getSqliteCatalogStoreSync();
    if (!store) {
      throw new Error("SQLite catalog store not initialized");
    }
    store.persistPayload(full, {
      metaPatch: {
        musicLocalPassComplete:
          metaPatch?.musicLocalPassComplete ??
          store.readMeta()?.musicLocalPassComplete,
        musicLibraryScanVersion:
          metaPatch?.musicLibraryScanVersion ??
          store.readMeta()?.musicLibraryScanVersion,
      },
      prevItems,
    });
  }
  const jsonMirror = libraryCatalogJsonMirrorEnabled();
  if (!sqlite || jsonMirror) {
    if (!sqlite) {
      /* changelog recorded above */
    }
    // Compact JSON: pretty-printing huge catalogs blocks the event loop for a long time and
    // can trigger client disconnects (Node HTTP timeouts) during metadata apply / reconcile.
    throwIfCatalogCancelled();
    await new Promise<void>((resolve) => setImmediate(resolve));
    const serialized = JSON.stringify(full);
    throwIfCatalogCancelled();
    await new Promise<void>((resolve) => setImmediate(resolve));
    await atomicWriteUtf8(mainPath, serialized);
    invalidateCatalogPayloadReadCache();
    try {
      const st = await stat(mainPath);
      primeCatalogPayloadReadCache(full, mainPath, st.mtimeMs);
    } catch {
      primeCatalogPayloadReadCache(full, mainPath, Date.now());
    }
  } else {
    invalidateCatalogPayloadReadCache();
    primeCatalogPayloadReadCache(full, mainPath, Date.now());
  }
  if (!sqlite || jsonMirror) {
    const existingMeta = await readCatalogMetaFromDiskUncached();
    const meta: CatalogMeta = {
      catalogRevision: rev,
      generatedAt: full.generatedAt,
      itemCount: full.itemCount,
      categoryCounts: computeCategoryCounts(full.items),
      ...(existingMeta?.musicLocalPassComplete !== undefined
        ? { musicLocalPassComplete: existingMeta.musicLocalPassComplete }
        : {}),
      ...(existingMeta?.musicLibraryScanVersion !== undefined
        ? { musicLibraryScanVersion: existingMeta.musicLibraryScanVersion }
        : {}),
      ...metaPatch,
    };
    await atomicWriteUtf8(catalogMetaFilePath(), JSON.stringify(meta, null, 0));
    emitCatalogMeta(meta);
    primeCatalogMetaReadCache(meta);
  }
}

/** Whether Pass 1 (local music scan) has completed for this library. */
export async function isMusicLocalPassComplete(
  _items?: CatalogItem[]
): Promise<boolean> {
  const meta = await readCatalogMeta();
  return meta?.musicLocalPassComplete === true;
}

/** TTL cache so rapid `/catalog/status` polls do not re-read/parse catalog JSON. */
let catalogMetaReadCache: { value: CatalogMeta | null; until: number } | null =
  null;

/** In-memory parsed catalog payload keyed by on-disk mtime (browse hot path). */
let catalogPayloadReadCache: {
  path: string;
  mtimeMs: number;
  value: CatalogPayload;
} | null = null;

export function invalidateCatalogPayloadReadCache(): void {
  catalogPayloadReadCache = null;
}

function primeCatalogPayloadReadCache(
  payload: CatalogPayload,
  filePath: string,
  mtimeMs: number
): void {
  catalogPayloadReadCache = { path: filePath, mtimeMs, value: payload };
}

function catalogMetaCacheTtlMs(): number {
  const n = Number((process.env.SMB_CATALOG_META_CACHE_MS ?? "4000").trim());
  if (!Number.isFinite(n) || n < 0) return 4000;
  return Math.min(120_000, Math.floor(n));
}

function primeCatalogMetaReadCache(meta: CatalogMeta): void {
  catalogMetaReadCache = {
    value: meta,
    until: Date.now() + catalogMetaCacheTtlMs(),
  };
}

/** Drop cached meta (e.g. if catalog files are replaced externally). */
export function invalidateCatalogMetaReadCache(): void {
  catalogMetaReadCache = null;
}

async function readCatalogMetaFromDiskUncached(): Promise<CatalogMeta | null> {
  if (isSqliteCatalogStoreEnabled()) {
    const store = getSqliteCatalogStoreSync();
    const meta = store?.readMeta();
    if (meta) return meta;
  }
  try {
    const raw = await readFile(catalogMetaFilePath(), "utf8");
    const j = JSON.parse(raw) as Partial<CatalogMeta>;
    if (
      typeof j.generatedAt === "string" &&
      typeof j.itemCount === "number" &&
      Number.isFinite(j.itemCount)
    ) {
      const cr = j.catalogRevision;
      const rev =
        typeof cr === "number" && Number.isFinite(cr) ? Math.floor(cr) : 0;
      const musicLocalPassComplete =
        j.musicLocalPassComplete === true ? true : undefined;
      const mlsv = j.musicLibraryScanVersion;
      const musicLibraryScanVersion =
        typeof mlsv === "number" && Number.isFinite(mlsv)
          ? Math.floor(mlsv)
          : undefined;
      return {
        catalogRevision: rev,
        generatedAt: j.generatedAt,
        itemCount: Math.max(0, Math.floor(j.itemCount)),
        ...(musicLocalPassComplete ? { musicLocalPassComplete } : {}),
        ...(musicLibraryScanVersion != null ? { musicLibraryScanVersion } : {}),
      };
    }
  } catch {
    /* fall through */
  }
  try {
    const raw = await readFile(catalogFilePath(), "utf8");
    const j = JSON.parse(raw) as CatalogPayload;
    if (
      (j.version === 2 || j.version === 3) &&
      Array.isArray(j.items) &&
      typeof j.generatedAt === "string"
    ) {
      const cr = j.catalogRevision;
      const rev =
        typeof cr === "number" && Number.isFinite(cr) ? Math.floor(cr) : 0;
      return {
        catalogRevision: rev,
        generatedAt: j.generatedAt,
        itemCount: j.items.length,
      };
    }
  } catch {
    /* empty */
  }
  return null;
}

/**
 * Lightweight meta for clients to poll (no full catalog parse).
 * Prefer sidecar written with each catalog save; falls back to parsing the catalog file once.
 * Cached briefly — use [invalidateCatalogMetaReadCache] if the on-disk files change externally.
 */
export async function readCatalogMeta(): Promise<CatalogMeta | null> {
  const now = Date.now();
  if (catalogMetaReadCache && now < catalogMetaReadCache.until) {
    return catalogMetaReadCache.value;
  }
  const meta = await readCatalogMetaFromDiskUncached();
  catalogMetaReadCache = {
    value: meta,
    until: now + catalogMetaCacheTtlMs(),
  };
  return meta;
}

export async function readCatalogPayloadFromDisk(): Promise<CatalogPayload | null> {
  if (isSqliteCatalogStoreEnabled()) {
    const store = getSqliteCatalogStoreSync();
    const payload = store?.readPayload();
    if (payload) {
      if (getCatalogChangeBaselineSize() === 0) {
        primeCatalogChangeBaseline(payload.items);
      }
      return payload;
    }
  }
  const mainPath = catalogFilePath();
  try {
    const st = await stat(mainPath);
    const cached = catalogPayloadReadCache;
    if (
      cached &&
      cached.path === mainPath &&
      cached.mtimeMs === st.mtimeMs
    ) {
      return cached.value;
    }
  } catch {
    /* fall through to legacy paths */
  }
  for (const p of [catalogFilePath(), legacyCatalogFilePath()]) {
    try {
      const st = await stat(p);
      const raw = await readFile(p, "utf8");
      const j = JSON.parse(raw) as CatalogPayload;
      if (
        (j.version === 2 || j.version === 3) &&
        Array.isArray(j.items) &&
        typeof j.generatedAt === "string"
      ) {
        if (getCatalogChangeBaselineSize() === 0) {
          primeCatalogChangeBaseline(j.items);
        }
        primeCatalogPayloadReadCache(j, p, st.mtimeMs);
        return j;
      }
    } catch {
      /* try next path */
    }
  }
  return null;
}

/** Baseline payload when nothing is on disk yet (metadata apply / re-fetch can still upsert rows). */
export function emptyCatalogPayload(): CatalogPayload {
  return {
    version: 3,
    generatedAt: new Date().toISOString(),
    itemCount: 0,
    items: [],
    catalogRevision: 0,
  };
}

const LIBRARYMETA_CACHE_KEY_RE = /^librarymeta:v3:(\d+):([\s\S]+)$/;
const LEGACY_SMBMETA_CACHE_KEY_RE = /^smbmeta:v3:(\d+):([\s\S]+)$/;

function metadataCacheShardsDirectory(): string {
  const fromEnv = (process.env.METADATA_CACHE_SHARD_DIR ?? "").trim();
  if (fromEnv) {
    return path.isAbsolute(fromEnv) ? fromEnv : path.join(process.cwd(), fromEnv);
  }
  return path.join(__dirname, "..", "data", "metadata-cache.d");
}

/**
 * Rebuild `library-catalog.json` from sharded metadata cache (TMDB/TVDB/MB/IMVDb fields).
 * Use after a bad reconcile wiped the catalog but cache shards remain.
 */
export async function rebuildCatalogFromMetadataCache(): Promise<CatalogPayload> {
  const shardDir = metadataCacheShardsDirectory();
  const items: CatalogItem[] = [];
  const seen = new Set<string>();
  let shardFiles: string[] = [];
  try {
    shardFiles = (await readdir(shardDir)).filter((f) => f.endsWith(".json"));
  } catch {
    shardFiles = [];
  }

  for (const file of shardFiles) {
    let parsed: { entries?: Record<string, unknown> };
    try {
      const raw = await readFile(path.join(shardDir, file), "utf8");
      parsed = JSON.parse(raw) as { entries?: Record<string, unknown> };
    } catch {
      continue;
    }
    const ents = parsed.entries;
    if (!ents || typeof ents !== "object") continue;
    for (const [key, val] of Object.entries(ents)) {
      if (!val || typeof val !== "object") continue;
      const m =
        LIBRARYMETA_CACHE_KEY_RE.exec(key) ?? LEGACY_SMBMETA_CACHE_KEY_RE.exec(key);
      if (!m) continue;
      const root = parseInt(m[1]!, 10);
      const rel = m[2]!;
      if (!Number.isFinite(root) || rel.length === 0) continue;
      const ck = catalogItemKey(root, rel);
      if (seen.has(ck)) continue;
      seen.add(ck);
      items.push(
        catalogItemFromMetadataCache(root, rel, val as Record<string, unknown>)
      );
    }
  }

  items.sort(compareCatalogItems);
  const prev = await readCatalogPayloadFromDisk();
  const byCat = new Map<CatalogCategory, number>();
  for (const it of items) {
    byCat.set(it.category, (byCat.get(it.category) ?? 0) + 1);
  }
  const payload: CatalogPayload = {
    version: 3,
    generatedAt: new Date().toISOString(),
    itemCount: items.length,
    items,
    catalogRevision: (prev?.catalogRevision ?? 0) + 1,
    scanWarnings: undefined,
  };
  await persistCatalogPayload(payload);
  console.log(
    `[Home Cinema] Catalog restored from metadata cache: ${items.length} row(s) ` +
      `(movie ${byCat.get("movie") ?? 0}, tv ${byCat.get("tv") ?? 0}, ` +
      `music ${byCat.get("music") ?? 0}, music_video ${byCat.get("music_video") ?? 0}; ` +
      `was ${prev?.items?.length ?? 0}).`
  );
  return payload;
}

function compareCatalogItems(a: CatalogItem, b: CatalogItem): number {
  if (a.root !== b.root) return a.root - b.root;
  return a.path.localeCompare(b.path, undefined, { sensitivity: "base" });
}

/**
 * Serialize catalog mutations (full rebuild + incremental reconcile).
 * `interactive` is scheduled before `background`. While a user metadata/catalog session
 * is active ([isMetadataApplyMutationActive]), background jobs are deferred — never queued.
 */
export type CatalogMutationPriority = "interactive" | "background";

/** Coalesced timer-driven work — only `reconcile` and `stale_metadata_refresh` collapse. */
export type CatalogMutationKind =
  | "generic"
  | "reconcile"
  | "stale_metadata_refresh"
  | "category_metadata_refresh";

const COALESCABLE_MUTATION_KINDS: ReadonlySet<CatalogMutationKind> = new Set([
  "reconcile",
  "stale_metadata_refresh",
]);

type QueuedCatalogMutation = {
  fn: () => Promise<unknown>;
  priorityRank: number;
  order: number;
  kind: CatalogMutationKind;
  resolve: (v: unknown) => void;
  reject: (e: unknown) => void;
};

const mutationQueue: QueuedCatalogMutation[] = [];
let mutationPumpRunning = false;
let mutationPumpPriority: CatalogMutationPriority | null = null;
let mutationPumpKind: CatalogMutationKind | null = null;
let mutationPumpScopePrefix: string | null = null;
let activeCatalogMutationJob: QueuedCatalogMutation | null = null;
let activeCatalogMutationGen = 0;
let catalogMutationSeq = 0;
let mutationOrderSeq = 0;
const deferredBackgroundKinds = new Set<CatalogMutationKind>();
const deferredBackgroundFns: Partial<
  Record<CatalogMutationKind, () => Promise<unknown>>
> = {};

function mutationRank(p: CatalogMutationPriority): number {
  return p === "interactive" ? 1 : 0;
}

/** No-op reconcile result with the on-disk catalog (never return payload-less noop). */
export async function noopReconcileResultFromDisk(
  extra: Partial<CatalogReconcileResult> = {}
): Promise<CatalogReconcileResult> {
  const existing = await readCatalogPayloadFromDisk();
  const payload = existing ?? emptyCatalogPayload();
  const n = payload.items.length;
  return {
    payload,
    noop: true,
    stats: {
      added: 0,
      removed: 0,
      updated: 0,
      unchanged: n,
      stampMigrations: 0,
    },
    ...extra,
  };
}

function coalescedMutationResult(kind: CatalogMutationKind): unknown {
  if (kind === "reconcile") {
    return noopReconcileResultFromDisk({ coalesced: true });
  }
  if (kind === "stale_metadata_refresh") {
    return { noop: true, coalesced: true };
  }
  return { noop: true, coalesced: true };
}

function resolveCoalescedMutationResult(
  resolve: (value: unknown) => void,
  kind: CatalogMutationKind
): void {
  void Promise.resolve(coalescedMutationResult(kind)).then(resolve);
}

function isSupersededBackgroundCatalogError(e: unknown): boolean {
  if (!(e instanceof Error)) return false;
  return e.message === "catalog_preempted" || e.message === "catalog_cancelled";
}

function coalescePendingBackgroundMutation(kind: CatalogMutationKind): void {
  for (let j = mutationQueue.length - 1; j >= 0; j--) {
    const q = mutationQueue[j]!;
    if (q.kind !== kind || q.priorityRank !== 0) continue;
    mutationQueue.splice(j, 1);
    resolveCoalescedMutationResult(q.resolve, kind);
  }
}

function logCatalogMutationQueueDepth(): void {
  if (mutationQueue.length <= 3) return;
  console.warn(
    `[Home Cinema] catalog: mutation queue depth ${mutationQueue.length} (pumpRunning=${mutationPumpRunning}, kind=${mutationPumpKind ?? "none"})`
  );
}

function drainDeferredBackgroundWork(): void {
  if (isMetadataApplyMutationActive()) return;
  if (mutationPumpRunning || mutationQueue.length > 0) return;
  for (const kind of COALESCABLE_MUTATION_KINDS) {
    if (!deferredBackgroundKinds.has(kind)) continue;
    const fn = deferredBackgroundFns[kind];
    deferredBackgroundKinds.delete(kind);
    delete deferredBackgroundFns[kind];
    if (!fn) continue;
    console.log(
      `[Home Cinema] catalog: replaying deferred background ${kind} after user session`
    );
    enqueueCatalogMutation(fn, "background", kind);
    return;
  }
}

/** Replay deferred timer reconciles when metadata-apply sessions end. */
export function drainDeferredCatalogBackgroundWork(): void {
  drainDeferredBackgroundWork();
}

/** True when a background reconcile is in-flight, queued, or already deferred for catch-up. */
export function isBackgroundReconcilePending(): boolean {
  if (mutationPumpRunning && mutationPumpKind === "reconcile") return true;
  if (deferredBackgroundKinds.has("reconcile")) return true;
  return mutationQueue.some(
    (q) => q.kind === "reconcile" && q.priorityRank === 0
  );
}

/**
 * Queue a background incremental reconcile for when the server becomes idle
 * (user apply session, apply queue, or operator pause blocked the timer tick).
 */
export function queueBackgroundReconcileCatchUp(
  storage: LibraryStoragePool,
  roots: LibraryRootEntry[],
  reason: string
): void {
  if (isBackgroundReconcilePending()) return;
  console.log(
    `[Home Cinema] catalog: background reconcile catch-up queued (${reason})`
  );
  deferredBackgroundFns.reconcile = () =>
    runCatalogMutation(
      () => reconcileLibraryCatalogLocked(storage, roots, {}),
      "background",
      "reconcile"
    );
  deferredBackgroundKinds.add("reconcile");
  drainDeferredBackgroundWork();
}

function enqueueCatalogMutation<T>(
  fn: () => Promise<T>,
  priority: CatalogMutationPriority,
  kind: CatalogMutationKind = "generic"
): Promise<T> {
  if (priority === "background" && isMetadataApplyMutationActive()) {
    if (COALESCABLE_MUTATION_KINDS.has(kind)) {
      deferredBackgroundFns[kind] = fn as () => Promise<unknown>;
      deferredBackgroundKinds.add(kind);
      return Promise.resolve(coalescedMutationResult(kind) as T);
    }
    return Promise.resolve({ noop: true, deferredForUserSession: true } as T);
  }
  if (
    priority === "background" &&
    COALESCABLE_MUTATION_KINDS.has(kind)
  ) {
    coalescePendingBackgroundMutation(kind);
    if (mutationPumpRunning && mutationPumpKind === kind) {
      deferredBackgroundFns[kind] = fn;
      deferredBackgroundKinds.add(kind);
      console.log(
        `[Home Cinema] catalog: deferring background ${kind} (pump busy, queue=${mutationQueue.length})`
      );
      return Promise.resolve(coalescedMutationResult(kind) as T);
    }
  }

  return new Promise<T>((resolve, reject) => {
    const order = ++mutationOrderSeq;
    const rank = mutationRank(priority);
    const entry: QueuedCatalogMutation = {
      fn: () => fn(),
      priorityRank: rank,
      order,
      kind,
      resolve: (v) => resolve(v as T),
      reject,
    };
    let insertAt = 0;
    if (kind === "category_metadata_refresh" && rank === 1) {
      insertAt = 0;
    } else {
      while (insertAt < mutationQueue.length) {
        const q = mutationQueue[insertAt]!;
        if (rank > q.priorityRank) break;
        if (rank === q.priorityRank && order < q.order) break;
        insertAt++;
      }
    }
    mutationQueue.splice(insertAt, 0, entry);
    logCatalogTrace("enqueue", `queued ${kind}`, {
      priority,
      insertAt,
      queueLength: mutationQueue.length,
      pumpRunning: mutationPumpRunning,
      pumpKind: mutationPumpKind,
      metadataApplyDepth: getMetadataApplyMutationDepth(),
    });
    logCatalogMutationQueueDepth();
    pumpMutationQueue();
  });
}

export function catalogMutationBusy(): boolean {
  return mutationPumpRunning || mutationQueue.length > 0;
}

export function getCatalogMutationQueueStats(): {
  mutationPumpRunning: boolean;
  mutationQueueLength: number;
  mutationPumpKind: CatalogMutationKind | null;
  deferredBackgroundKinds: CatalogMutationKind[];
  catalogMutationSeq: number;
  mutationOrderSeq: number;
} {
  return {
    mutationPumpRunning,
    mutationQueueLength: mutationQueue.length,
    mutationPumpKind,
    deferredBackgroundKinds: [...deferredBackgroundKinds],
    catalogMutationSeq,
    mutationOrderSeq,
  };
}

/** Test-only: reset mutation pump state between unit tests. */
export function resetCatalogMutationQueueForTests(): void {
  mutationQueue.length = 0;
  mutationPumpRunning = false;
  mutationPumpPriority = null;
  mutationPumpKind = null;
  mutationPumpScopePrefix = null;
  activeCatalogMutationJob = null;
  activeCatalogMutationGen = 0;
  deferredBackgroundKinds.clear();
  for (const kind of COALESCABLE_MUTATION_KINDS) {
    delete deferredBackgroundFns[kind];
  }
}

/**
 * User Fix metadata always wins over category refresh, reconcile, and timers.
 * Cancels the running pump and drops queued interactive bulk work.
 */
export function preemptCatalogMutationsForUserMetadataApply(): void {
  if (mutationPumpRunning) {
    const shouldForceAbort =
      mutationPumpPriority === "background" ||
      mutationPumpKind === "category_metadata_refresh" ||
      mutationPumpKind === "reconcile";
    if (shouldForceAbort) {
      console.log(
        `[Home Cinema] catalog: aborting in-flight ${mutationPumpKind ?? "catalog"} mutation (${mutationPumpPriority ?? "?"}) for user metadata apply.`
      );
      forceAbortActiveCatalogMutationForUserApply();
    } else {
      requestCatalogCancel();
      console.log(
        `[Home Cinema] catalog: cancelling in-flight ${mutationPumpKind ?? "catalog"} mutation (${mutationPumpPriority ?? "?"}) for user metadata apply.`
      );
    }
  }
  if (mutationQueue.length === 0) return;
  const kept: QueuedCatalogMutation[] = [];
  let deferred = 0;
  let dropped = 0;
  for (const job of mutationQueue) {
    if (job.priorityRank === 0 && COALESCABLE_MUTATION_KINDS.has(job.kind)) {
      deferredBackgroundFns[job.kind] = job.fn;
      deferredBackgroundKinds.add(job.kind);
      resolveCoalescedMutationResult(job.resolve, job.kind);
      deferred++;
      continue;
    }
    dropped++;
    job.reject(new Error("catalog_preempted"));
  }
  mutationQueue.length = 0;
  mutationQueue.push(...kept);
  if (deferred > 0) {
    console.log(
      `[Home Cinema] catalog: deferred ${deferred} background catalog mutation(s) for user metadata apply.`
    );
  }
  if (dropped > 0) {
    console.log(
      `[Home Cinema] catalog: dropped ${dropped} queued catalog mutation(s) for user metadata apply.`
    );
  }
}

/**
 * User-driven catalog work preempts queued background mutations and cancels a running
 * background mutation so interactive refresh is not stuck behind timers/reconcile.
 */
export function preemptBackgroundCatalogMutationsForInteractive(): void {
  if (mutationPumpRunning && mutationPumpPriority === "background") {
    console.log(
      "[Home Cinema] catalog: aborting in-flight background catalog mutation for interactive request."
    );
    forceAbortActiveCatalogMutationForUserApply();
  }
  if (mutationQueue.length === 0) return;
  const kept: QueuedCatalogMutation[] = [];
  let deferred = 0;
  let dropped = 0;
  for (const job of mutationQueue) {
    if (job.priorityRank >= 1) {
      kept.push(job);
      continue;
    }
    if (COALESCABLE_MUTATION_KINDS.has(job.kind)) {
      deferredBackgroundFns[job.kind] = job.fn;
      deferredBackgroundKinds.add(job.kind);
      resolveCoalescedMutationResult(job.resolve, job.kind);
      deferred++;
      continue;
    }
    dropped++;
    job.reject(new Error("catalog_preempted"));
  }
  mutationQueue.length = 0;
  mutationQueue.push(...kept);
  if (deferred > 0) {
    console.log(
      `[Home Cinema] catalog: deferred ${deferred} queued background catalog mutation(s) for interactive request.`
    );
  }
  if (dropped > 0) {
    console.log(
      `[Home Cinema] catalog: dropped ${dropped} queued background catalog mutation(s) for interactive request.`
    );
  }
}

/**
 * Category metadata refresh must not sit behind an interactive SMB reconcile
 * (e.g. client mistakenly awaited incremental before metadata refresh).
 */
/** @internal Exported for async route handshake before 202. */
export function preemptInteractiveReconcileForCategoryMetadataRefresh(): void {
  if (
    mutationPumpRunning &&
    mutationPumpPriority === "interactive" &&
    mutationPumpKind === "reconcile"
  ) {
    console.log(
      "[Home Cinema] catalog: aborting in-flight interactive reconcile for category metadata refresh."
    );
    forceAbortActiveCatalogMutationForUserApply();
  }
  if (mutationQueue.length === 0) return;
  const kept: QueuedCatalogMutation[] = [];
  let coalesced = 0;
  for (const job of mutationQueue) {
    if (job.priorityRank === 1 && job.kind === "reconcile") {
      resolveCoalescedMutationResult(job.resolve, "reconcile");
      coalesced++;
      continue;
    }
    kept.push(job);
  }
  if (coalesced === 0) return;
  mutationQueue.length = 0;
  mutationQueue.push(...kept);
  console.log(
    `[Home Cinema] catalog: coalesced ${coalesced} queued interactive reconcile(s) for category metadata refresh.`
  );
}

/**
 * After [yieldCatalogPumpForUserPatch] times out, a stuck catalog mutation would
 * otherwise block interactive catalog patches forever (mutationQueue never drains).
 */
export function forceAbortActiveCatalogMutationForUserApply(): void {
  if (!mutationPumpRunning) return;
  const kind = mutationPumpKind;
  activeCatalogMutationGen++;
  requestCatalogCancel();
  const job = activeCatalogMutationJob;
  activeCatalogMutationJob = null;
  mutationPumpRunning = false;
  mutationPumpPriority = null;
  mutationPumpKind = null;
  mutationPumpScopePrefix = null;
  if (job != null) {
    if (kind != null && COALESCABLE_MUTATION_KINDS.has(kind)) {
      resolveCoalescedMutationResult(job.resolve, kind);
    } else {
      job.reject(new Error("catalog_preempted"));
    }
  }
  pumpMutationQueue();
}

/** @deprecated use [forceAbortActiveCatalogMutationForUserApply] */
export function forceAbortStuckBackgroundCatalogMutation(): void {
  if (!mutationPumpRunning || mutationPumpPriority !== "background") return;
  forceAbortActiveCatalogMutationForUserApply();
}

/**
 * User Stop — drain the mutation pump and queue so a cancelled refresh does not
 * leave mutationPumpRunning stuck or catalog_cancelled poisoning the next walk.
 */
export function abortCatalogMutationsForUserCancel(): void {
  while (mutationQueue.length > 0) {
    const job = mutationQueue.shift();
    if (job != null) {
      job.reject(new Error("catalog_cancelled"));
    }
  }
  for (const kind of [...deferredBackgroundKinds]) {
    deferredBackgroundKinds.delete(kind);
    delete deferredBackgroundFns[kind];
  }
  if (mutationPumpRunning) {
    forceAbortActiveCatalogMutationForUserApply();
  }
  updateCatalogStatus({
    running: false,
    phase: "cancelled",
    categoryRefresh: null,
    statusDetail: "Cancelled",
    error: null,
    currentPath: null,
    currentFile: null,
    musicSubPhase: null,
    subEnrichedCount: null,
    subTotalToEnrich: null,
    musicAlbumIndex: null,
    musicAlbumTotal: null,
    musicCurrentArtistMbid: null,
    musicCurrentArtistIndex: null,
    musicArtistsCompleted: null,
    savedCatalogRevision: null,
  });
}

/**
 * User metadata apply owns the catalog pump. Bulk interactive jobs (category refresh,
 * reconcile) must yield so catalog patches are not stuck for minutes behind them.
 */
export async function yieldCatalogPumpForUserPatch(
  timeoutMs = 120_000
): Promise<void> {
  preemptCatalogMutationsForUserMetadataApply();
  const deadline = Date.now() + Math.max(1_000, timeoutMs);
  while (Date.now() < deadline) {
    if (!mutationPumpRunning) return;
    requestCatalogCancel();
    await new Promise((r) => setTimeout(r, 10));
  }
  if (mutationPumpRunning) {
    console.warn(
      "[Home Cinema] catalog: forcing stuck catalog mutation to yield for user metadata patch."
    );
    forceAbortActiveCatalogMutationForUserApply();
  }
}

registerUserCatalogSessionBeginHook(preemptCatalogMutationsForUserMetadataApply);
registerUserCatalogSessionEndHook(drainDeferredCatalogBackgroundWork);

function pumpMutationQueue(): void {
  if (mutationPumpRunning) return;
  const job = mutationQueue.shift();
  if (!job) return;
  if (job.priorityRank === 0 && isMetadataApplyMutationActive()) {
    if (COALESCABLE_MUTATION_KINDS.has(job.kind)) {
      deferredBackgroundFns[job.kind] = job.fn;
      deferredBackgroundKinds.add(job.kind);
    }
    resolveCoalescedMutationResult(job.resolve, job.kind);
    pumpMutationQueue();
    return;
  }
  mutationPumpRunning = true;
  mutationPumpPriority = job.priorityRank === 1 ? "interactive" : "background";
  mutationPumpKind = job.kind;
  activeCatalogMutationJob = job;
  const gen = ++activeCatalogMutationGen;
  if (job.priorityRank === 1) {
    // Concurrent user metadata applies share one session; do not clear cancel flags
    // mid-flight or background walks can resume and race catalog patches.
    if (getMetadataApplyMutationDepth() <= 1) {
      resetCatalogCancel();
      resetMetadataApplyCancel();
    }
    if (
      catalogStatus.categoryRefresh === "music" &&
      catalogStatus.phase === "queued"
    ) {
      updateCatalogStatus({
        phase: "starting",
        statusDetail: "Starting music library scan…",
        error: null,
      });
    }
    if (
      job.kind === "category_metadata_refresh" &&
      catalogStatus.categoryRefresh != null &&
      (catalogStatus.phase ?? "").toLowerCase() === "queued"
    ) {
      const cat = catalogStatus.categoryRefresh;
      updateCatalogStatus({
        phase:
          cat === "music"
            ? "music_local"
            : cat === "music_video"
              ? "discover"
              : "enrich",
        statusDetail: `${cat}: metadata refresh starting…`,
        error: null,
      });
    }
  }
  const seq = ++catalogMutationSeq;
  logCatalogTrace("pump", `mutation#${seq} start`, {
    kind: job.kind,
    priority: job.priorityRank === 1 ? "interactive" : "background",
    metadataApplyDepth: getMetadataApplyMutationDepth(),
  });
  void (async () => {
    logCatalogMutationPhase(`mutation#${seq} start`);
    const t0 = Date.now();
    try {
      const r = await job.fn();
      if (gen === activeCatalogMutationGen) {
        logCatalogMutationPhase(`mutation#${seq} done`, `${Date.now() - t0}ms`);
        logCatalogTrace("pump", `mutation#${seq} done`, {
          kind: job.kind,
          ms: Date.now() - t0,
        });
        job.resolve(r);
      }
    } catch (e) {
      if (gen === activeCatalogMutationGen) {
        logCatalogMutationPhase(
          `mutation#${seq} failed`,
          `${Date.now() - t0}ms ${e instanceof Error ? e.message : String(e)}`
        );
        logCatalogTrace("pump", `mutation#${seq} failed`, {
          kind: job.kind,
          ms: Date.now() - t0,
          error: e instanceof Error ? e.message : String(e),
        });
        if (
          job.priorityRank === 0 &&
          COALESCABLE_MUTATION_KINDS.has(job.kind) &&
          isSupersededBackgroundCatalogError(e)
        ) {
          deferredBackgroundFns[job.kind] = job.fn;
          deferredBackgroundKinds.add(job.kind);
          resolveCoalescedMutationResult(job.resolve, job.kind);
        } else {
          job.reject(e);
        }
      }
    } finally {
      if (activeCatalogMutationJob === job) {
        activeCatalogMutationJob = null;
        mutationPumpRunning = false;
        mutationPumpPriority = null;
        mutationPumpKind = null;
        mutationPumpScopePrefix = null;
        pumpMutationQueue();
        if (gen === activeCatalogMutationGen) {
          drainDeferredBackgroundWork();
        }
      }
    }
  })();
}

export function runCatalogMutation<T>(
  fn: () => Promise<T>,
  priority: CatalogMutationPriority = "background",
  kind: CatalogMutationKind = "generic"
): Promise<T> {
  return enqueueCatalogMutation(fn, priority, kind);
}

/**
 * After catalog rows were persisted with remote poster/still URLs, download/cache artwork
 * and merge `posterLocalKey` / `episodeStillLocalKey` in a **second** [runCatalogMutation] —
 * never await this inside the first mutation (reconcile / refresh / patch would block metadata
 * apply on "Saving catalog…" for as long as N× HTTP fetches take).
 */
async function hydratePatchPostersAndMerge(
  toHydrate: CatalogItem[],
  storage?: LibraryStoragePool,
  roots?: LibraryRootEntry[]
): Promise<void> {
  if (toHydrate.length === 0) return;
  try {
    await hydratePosterLocalKeys(toHydrate, {
      concurrencyMode: storage ? "blocking" : "background",
      storage,
      roots,
    });
  } catch (e) {
    console.warn(
      "[Home Cinema] catalog poster hydrate (post-save) failed (remote URLs already on disk):",
      formatUnknownError(e)
    );
    return;
  }
  await runCatalogMutation(
    async () => {
    const payload = await readCatalogPayloadFromDisk();
    if (!payload) return;
    const hydratedByKey = new Map(
      toHydrate.map((it) => [catalogItemKey(it.root, it.path), it])
    );
    let touched = false;
    const merged = payload.items.map((it) => {
      const h = hydratedByKey.get(catalogItemKey(it.root, it.path));
      if (!h) return it;
      touched = true;
      return { ...it, ...h, path: it.path, fileName: it.fileName };
    });
    if (!touched) return;
    const prevRev = payload.catalogRevision ?? 0;
    const nextPayload: CatalogPayload = {
      ...payload,
      items: merged,
      itemCount: merged.length,
      generatedAt: new Date().toISOString(),
      catalogRevision: prevRev + 1,
    };
    await persistCatalogPayload(nextPayload);
    },
    "background"
  );
}

/**
 * Merge catalog row updates and persist. Caller must already hold the catalog mutation
 * lock when invoked from inside [runCatalogMutation] (avoids nested-mutation deadlock).
 */
export async function applyCatalogItemPatches(
  updates: Array<{ root: number; path: string; item: CatalogItem }>
): Promise<{ payload: CatalogPayload; toHydrate: CatalogItem[] } | null> {
  if (updates.length === 0) return null;

  const payload =
    (await readCatalogPayloadFromDisk()) ?? emptyCatalogPayload();
  const byKey = new Map(
    updates.map((u) => [catalogItemKey(u.root, u.path), u.item])
  );
  const toHydrate: CatalogItem[] = [];
  let touched = false;
  const patchedKeys = new Set<string>();
  const newItems = payload.items.map((it) => {
    const k = catalogItemKey(it.root, it.path);
    const rep = byKey.get(k);
    if (rep) {
      touched = true;
      patchedKeys.add(k);
      const merged = mergeCatalogItemPatch(it, rep);
      toHydrate.push(merged);
      return merged;
    }
    return it;
  });
  for (const u of updates) {
    const k = catalogItemKey(u.root, u.path);
    if (patchedKeys.has(k)) continue;
    touched = true;
    patchedKeys.add(k);
    const normPath = normalizeLibraryCatalogRelPath(u.path);
    const inserted: CatalogItem = {
      ...u.item,
      root: u.root,
      path: normPath,
      fileName:
        u.item.fileName ??
        (path.basename(normPath.replace(/\\/g, "/")) || normPath),
    };
    newItems.push(inserted);
    toHydrate.push(inserted);
  }
  if (!touched) {
    const tried = updates
      .map((u) => catalogItemKey(u.root, u.path))
      .join("; ");
    throw new Error(`catalog_patch_no_matching_row: ${tried}`);
  }
  newItems.sort(compareCatalogItems);
  const prevRev = payload.catalogRevision ?? 0;
  const nextPayload: CatalogPayload = {
    ...payload,
    items: newItems,
    itemCount: newItems.length,
    generatedAt: new Date().toISOString(),
    catalogRevision: prevRev + 1,
  };
  await persistCatalogPayload(nextPayload);
  return { payload: nextPayload, toHydrate };
}

/**
 * Replace specific catalog rows (e.g. after manual metadata pick). Bumps `catalogRevision`.
 */
export async function patchCatalogItemsByPath(
  updates: Array<{ root: number; path: string; item: CatalogItem }>
): Promise<CatalogPayload | null> {
  if (updates.length === 0) return null;

  let toHydrateOut: CatalogItem[] = [];

  const applyInline = async (): Promise<CatalogPayload | null> => {
    const applied = await applyCatalogItemPatches(updates);
    if (!applied) return null;
    toHydrateOut = applied.toHydrate;
    return applied.payload;
  };

  const next =
    mutationPumpRunning && mutationPumpKind != null
      ? await applyInline()
      : await runCatalogMutation(
          async () => applyInline(),
          "interactive"
        );

  if (!next) return null;

  if (toHydrateOut.length > 0) {
    void hydratePatchPostersAndMerge(toHydrateOut).catch((e) =>
      console.warn(
        "[Home Cinema] catalog patch poster hydrate:",
        formatUnknownError(e)
      )
    );
  }

  return next;
}

/**
 * After a file rename on the share: update the catalog row path/fileName (metadata cache moved by caller).
 */
export async function patchCatalogItemRename(
  root: number,
  oldPath: string,
  newPath: string,
  newFileName: string
): Promise<CatalogPayload | null> {
  const oldK = catalogItemKey(root, oldPath);
  const normNew = normalizeLibraryCatalogRelPath(newPath);
  return runCatalogMutation(async () => {
    const payload = await readCatalogPayloadFromDisk();
    if (!payload) return null;
    let touched = false;
    const newItems = payload.items.map((it) => {
      if (catalogItemKey(it.root, it.path) !== oldK) return it;
      touched = true;
      return applyTvRenameRowPatch(
        it,
        oldPath,
        normNew,
        newFileName
      );
    });
    if (!touched) {
      throw new Error(`catalog_rename_no_matching_row: ${oldK}`);
    }
    newItems.sort(compareCatalogItems);
    const prevRev = payload.catalogRevision ?? 0;
    const next: CatalogPayload = {
      ...payload,
      items: newItems,
      itemCount: newItems.length,
      generatedAt: new Date().toISOString(),
      catalogRevision: prevRev + 1,
    };
    await persistCatalogPayload(next);
    return next;
  },
    "interactive"
  );
}

/**
 * Same rules as the catalog walk (`assignSiloCategory`). `skip` is coerced to `movie` for callers
 * that cannot represent excluded paths.
 */
export function inferCatalogCategory(
  entry: LibraryRootEntry,
  relPath: string,
  fileName: string
): CatalogCategory {
  const c = assignSiloCategory(entry, relPath, fileName);
  if (c === "music_video") return "music_video";
  return c === "skip" ? "movie" : c;
}

/** Rows that belong on the Music videos tab — path silo still says `movie` under `Movies/`. */
export function catalogItemIsMusicVideoPlacement(it: CatalogItem): boolean {
  if (it.pinnedMusicVideo === true) return true;
  if (it.category === "music_video") return true;
  const src = `${it.source ?? ""}`.trim().toLowerCase();
  const kind = `${it.kind ?? ""}`.trim().toLowerCase();
  return src === "imvdb" || kind === "music_video";
}

/**
 * Final tab category: IMVDb-backed rows become `music_video` even when the path
 * silo is `movie` (discovered before metadata is read).
 */
function pinnedMusicVideoFlag(meta: Record<string, unknown>): boolean {
  const v = meta["pinnedMusicVideo"];
  return v === true || v === "true" || v === 1;
}

function resolveCatalogItemCategory(
  raw: Discovered,
  meta: Record<string, unknown>
): CatalogCategory {
  if (pinnedMusicVideoFlag(meta)) {
    return "music_video";
  }
  const src =
    typeof meta["source"] === "string" ? meta["source"].trim().toLowerCase() : "";
  const kind =
    typeof meta["kind"] === "string" ? meta["kind"].trim().toLowerCase() : "";
  if (src === "imvdb" || kind === "music_video") {
    return "music_video";
  }
  return raw.category;
}

export { assignSiloCategory, strictMediaSilosEnabled } from "./library-silo.js";

function stemFileName(fileName: string): string {
  return fileName
    .replace(/\.[^.]+$/, "")
    .replace(/[._]+/g, " ")
    .trim();
}

/** Names without `.` are usually folders; probe fixes NAS stacks that mark them as files. */
function likelyFolderName(name: string): boolean {
  return name.length > 0 && !name.includes(".");
}

/**
 * NAS / OS trash and metadata folders that appear on SMB shares but are not part of the
 * media library. We skip them so scans are faster and status does not show e.g. `#recycle`
 * (Synology network recycle) even when desktop clients hide that directory.
 */
function shouldSkipSmbCatalogDirName(name: string): boolean {
  const n = name.trim().toLowerCase();
  if (!n) return true;
  if (n === "#recycle" || n === "@recycle" || n === "$recycle.bin") return true;
  if (n === "@eadir" || n.startsWith("@ea")) return true;
  if (
    n === "#snapshot" ||
    n === "@recently-snapshot" ||
    n === "@snapshots"
  ) {
    return true;
  }
  if (n === "lost+found" || n === "system volume information") return true;
  if (n === ".synology" || n === "@synology" || n === "synologydrive") {
    return true;
  }
  return false;
}

export function catalogItemFromVideoMeta(
  root: number,
  relPath: string,
  fileName: string,
  category: CatalogCategory,
  meta: Record<string, unknown>,
  fileSize?: number
): CatalogItem {
  return toCatalogItem(
    { root, path: relPath, fileName, category, fileSize },
    meta
  );
}

/**
 * Rebuild a catalog row from an on-disk metadata-cache entry (`smbmeta:v3:…` value).
 */
export function catalogItemFromMetadataCache(
  root: number,
  relPath: string,
  meta: Record<string, unknown>
): CatalogItem {
  const norm = normalizeLibraryCatalogRelPath(relPath);
  const fileName = path.basename(norm.replace(/\\/g, "/")) || norm;
  const kind = String(meta.kind ?? "").trim().toLowerCase();
  const category: CatalogCategory =
    kind === "movie" ||
    kind === "tv" ||
    kind === "music" ||
    kind === "music_video"
      ? kind
      : "movie";
  const sz = meta.size;
  const fileSize =
    typeof sz === "number" && Number.isFinite(sz) ? Math.floor(Number(sz)) : undefined;
  return toCatalogItem(
    { root, path: norm, fileName, category, fileSize },
    meta
  );
}

/** TMDB-rich fields for movies and TV episodes (also stored on catalog for offline clients). */
function applyRichVideoCatalogFields(
  item: CatalogItem,
  meta: Record<string, unknown>
): void {
  const bu = meta["backdropUrl"];
  if (typeof bu === "string" && bu.trim()) {
    const trimmed = bu.trim();
    const isTvdbUrl = trimmed.includes("artworks.thetvdb.com");
    const isTvdbMeta = String(meta.source ?? "").toLowerCase() === "tvdb";
    if (isTvdbUrl || isTvdbMeta) {
      const sanitized = sanitizeTvdbSeriesBackdropUrl(trimmed);
      if (sanitized) item.backdropUrl = sanitized;
    } else {
      item.backdropUrl = trimmed;
    }
  }

  const bdlk = meta["backdropLocalKey"];
  if (typeof bdlk === "string" && bdlk.trim()) item.backdropLocalKey = bdlk.trim();

  const lu = meta["logoUrl"];
  if (typeof lu === "string" && lu.trim()) {
    const isTvdbUrl = lu.trim().includes("artworks.thetvdb.com");
    const isTvdbMeta = String(meta.source ?? "").toLowerCase() === "tvdb";
    if (isTvdbUrl || isTvdbMeta) {
      const sanitized = sanitizeTvdbSeriesLogoUrl(lu.trim());
      if (sanitized) item.logoUrl = sanitized;
    } else {
      item.logoUrl = lu.trim();
    }
  }
  const llk = meta["logoLocalKey"];
  if (typeof llk === "string" && llk.trim() && item.logoUrl?.trim()) {
    item.logoLocalKey = llk.trim();
  }

  const dur = meta["durationSec"];
  if (dur != null && Number.isFinite(Number(dur)) && Number(dur) > 0) {
    item.durationSec = Number(dur);
  }

  const vw = meta["videoWidth"];
  if (vw != null && Number.isFinite(Number(vw)) && Number(vw) > 0) {
    item.videoWidth = Math.floor(Number(vw));
  }

  const vh = meta["videoHeight"];
  if (vh != null && Number.isFinite(Number(vh)) && Number(vh) > 0) {
    item.videoHeight = Math.floor(Number(vh));
  }

  const pcl = meta["pictureCropLeft"];
  if (pcl != null && Number.isFinite(Number(pcl)) && Number(pcl) >= 0) {
    item.pictureCropLeft = Math.floor(Number(pcl));
  }
  const pcr = meta["pictureCropRight"];
  if (pcr != null && Number.isFinite(Number(pcr)) && Number(pcr) >= 0) {
    item.pictureCropRight = Math.floor(Number(pcr));
  }
  const pct = meta["pictureCropTop"];
  if (pct != null && Number.isFinite(Number(pct)) && Number(pct) >= 0) {
    item.pictureCropTop = Math.floor(Number(pct));
  }
  const pcb = meta["pictureCropBottom"];
  if (pcb != null && Number.isFinite(Number(pcb)) && Number(pcb) >= 0) {
    item.pictureCropBottom = Math.floor(Number(pcb));
  }
  const apw = meta["activePictureWidth"];
  if (apw != null && Number.isFinite(Number(apw)) && Number(apw) > 0) {
    item.activePictureWidth = Math.floor(Number(apw));
  }
  const aph = meta["activePictureHeight"];
  if (aph != null && Number.isFinite(Number(aph)) && Number(aph) > 0) {
    item.activePictureHeight = Math.floor(Number(aph));
  }
  const dar = meta["displayAspectRatio"];
  if (dar != null && Number.isFinite(Number(dar)) && Number(dar) > 0) {
    item.displayAspectRatio = Number(dar);
  }
  const pbc = meta["pictureBoundsConfidence"];
  if (pbc != null && Number.isFinite(Number(pbc))) {
    item.pictureBoundsConfidence = Number(pbc);
  }
  const pbp = meta["pictureBoundsProbedAt"];
  if (typeof pbp === "string" && pbp.trim()) {
    item.pictureBoundsProbedAt = pbp.trim();
  }

  const rt = meta["runtime"];
  if (rt != null && Number.isFinite(Number(rt))) {
    item.runtime = Math.floor(Number(rt));
  }

  const va = meta["voteAverage"];
  if (va != null && Number.isFinite(Number(va))) {
    item.voteAverage = Number(va);
  }

  const vc = meta["voteCount"];
  if (vc != null && Number.isFinite(Number(vc))) {
    item.voteCount = Math.floor(Number(vc));
  }

  const cr = meta["contentRating"];
  if (typeof cr === "string" && cr.trim()) item.contentRating = cr.trim();

  const tl = meta["tagline"];
  if (typeof tl === "string" && tl.trim()) item.tagline = tl.trim();

  const gn = meta["genreNames"];
  if (Array.isArray(gn) && gn.length > 0) {
    const names = gn
      .map((x) => (typeof x === "string" ? x.trim() : String(x).trim()))
      .filter((s) => s.length > 0);
    if (names.length > 0) item.genreNames = names;
  }

  const tc = meta["topCast"];
  if (Array.isArray(tc) && tc.length > 0) {
    const cast: CatalogTopCastEntry[] = [];
    for (const row of tc) {
      if (!row || typeof row !== "object") continue;
      const r = row as Record<string, unknown>;
      const name = typeof r["name"] === "string" ? r["name"].trim() : "";
      if (!name) continue;
      const role = r["role"];
      const profileUrl = r["profileUrl"];
      const profileLocalKey = r["profileLocalKey"];
      cast.push({
        name,
        role: typeof role === "string" ? role : null,
        profileUrl: typeof profileUrl === "string" ? profileUrl : null,
        profileLocalKey:
          typeof profileLocalKey === "string" && profileLocalKey.trim()
            ? profileLocalKey.trim()
            : null,
      });
    }
    if (cast.length > 0) item.topCast = cast.slice(0, 24);
  }

  const readStringList = (key: string, max: number): string[] | null => {
    const raw = meta[key];
    if (!Array.isArray(raw) || raw.length === 0) return null;
    const names = raw
      .map((x) => (typeof x === "string" ? x.trim() : String(x ?? "").trim()))
      .filter((s) => s.length > 0);
    return names.length > 0 ? names.slice(0, max) : null;
  };
  const directors = readStringList("directors", 6);
  if (directors) item.directors = directors;
  const writers = readStringList("writers", 8);
  if (writers) item.writers = writers;
  const studios = readStringList("studios", 8);
  if (studios) item.studios = studios;
  const keywords = readStringList("keywords", 24);
  if (keywords) item.keywords = keywords;
  const imdbId = meta["imdbId"];
  if (typeof imdbId === "string" && /^tt\d+$/i.test(imdbId.trim())) {
    item.imdbId = imdbId.trim();
  }

  const fad = meta["firstAirDate"];
  if (typeof fad === "string" && fad.trim()) item.firstAirDate = fad.trim();

  const tmid = meta["tmdbId"];
  if (tmid != null && Number.isFinite(Number(tmid))) {
    item.tmdbId = Math.floor(Number(tmid));
  }

  const src = meta["source"];
  if (typeof src === "string" && src.trim()) {
    item.source = src.trim();
  }

  if (item.category === "tv") {
    const sp = meta["seasonPosters"];
    if (Array.isArray(sp) && sp.length > 0) {
      const rows: CatalogSeasonPosterEntry[] = [];
      for (const row of sp) {
        if (!row || typeof row !== "object") continue;
        const r = row as Record<string, unknown>;
        const sn = r["season"];
        const season = typeof sn === "number" ? sn : Number(sn);
        if (!Number.isFinite(season) || season < 0) continue;
        const pu = r["posterUrl"];
        const lk = r["posterLocalKey"];
        const posterUrlRaw =
          typeof pu === "string" && pu.trim() ? pu.trim() : null;
        const posterUrl =
          posterUrlRaw != null
            ? absolutizeTvdbArtworkUrl(posterUrlRaw) ?? posterUrlRaw
            : null;
        rows.push({
          season: Math.floor(season),
          posterUrl,
          posterLocalKey:
            typeof lk === "string" && lk.trim() ? lk.trim() : null,
        });
      }
      if (rows.length > 0) {
        rows.sort((a, b) => a.season - b.season);
        item.seasonPosters = rows;
      }
    }
  }
}

function toCatalogItem(
  raw: Discovered,
  meta: Record<string, unknown>
): CatalogItem {
  const category = resolveCatalogItemCategory(raw, meta);
  const title =
    typeof meta.title === "string"
      ? meta.title
      : stemFileName(raw.fileName);
  const item: CatalogItem = {
    root: raw.root,
    path: raw.path,
    category,
    fileName: raw.fileName,
    title,
    posterUrl: typeof meta.posterUrl === "string" ? meta.posterUrl : null,
    overview: typeof meta.overview === "string" ? meta.overview : null,
    kind: typeof meta.kind === "string" ? meta.kind : category,
    unmatched: deriveCatalogUnmatched(category, meta),
  };
  if (category === "tv") {
    const metaTv =
      typeof meta.tvShowTitle === "string" ? meta.tvShowTitle.trim() : "";
    const metaT = typeof meta.title === "string" ? meta.title.trim() : "";
    const layoutShow = parseStandardTvShowLayout(raw.path).showTitle?.trim() ?? "";
    /**
     * Prefer Plex folder layout, then API [tvShowTitle], then [title]. Folder name keeps
     * year-tagged shows and Specials under one hub when TVDB returns a different series title.
     */
    const show =
      (layoutShow.length >= 2 ? layoutShow : null) ??
      (metaTv.length >= 2 ? metaTv : null) ??
      (metaT.length >= 2 ? metaT : null);
    if (show) item.tvShowTitle = show;
    const layout = parseStandardTvShowLayout(raw.path);
    const baseName = path.basename(raw.path.replace(/\\/g, "/"));
    const epParse = parseTvEpisodeFileName(baseName);
    const sn = meta.season;
    const en = meta.episode;
    if (sn != null && Number.isFinite(Number(sn))) {
      item.seasonNumber = Number(sn);
    } else if (layout.seasonNumber != null) {
      item.seasonNumber = layout.seasonNumber;
    }
    if (en != null && Number.isFinite(Number(en))) {
      item.episodeNumber = Number(en);
    } else if (epParse.episode != null) {
      item.episodeNumber = epParse.episode;
    }
    const et = meta["episodeTitle"];
    if (typeof et === "string" && et.trim()) {
      const raw = et.trim();
      const src = String(meta["source"] ?? "").toLowerCase();
      // Filename refinement must not run on API titles — patterns like `part 2`
      // match legitimate TMDB episode names and can strip them to empty / junk.
      const cleaned =
          src === "tmdb" || src === "tvdb"
              ? raw
              : refineTvEpisodeFilenameTitleStem(raw);
      if (
        cleaned.length >= 2 &&
        !tvEpisodeTitleLooksLikeSeasonEpisodeCodeOnly(cleaned) &&
        !tvEpisodeTitleLooksLikeSeasonEpisodeFilenameHeadline(cleaned)
      ) {
        item.episodeTitle = cleaned;
      }
    }
    const eov = meta["episodeOverview"];
    if (typeof eov === "string" && eov.trim()) item.episodeOverview = eov.trim();
    const esu = meta["episodeStillUrl"];
    if (typeof esu === "string" && esu.trim()) item.episodeStillUrl = esu.trim();
    const eslk = meta["episodeStillLocalKey"];
    if (typeof eslk === "string" && eslk.trim()) {
      item.episodeStillLocalKey = eslk.trim();
    }
    const ead = meta["episodeAirDate"];
    if (typeof ead === "string" && ead.trim()) item.episodeAirDate = ead.trim();
    const gtv = meta["genre"];
    if (typeof gtv === "string" && gtv.trim()) item.genre = gtv.trim();
    const tmdbTv = meta["tmdbId"];
    if (tmdbTv != null && Number.isFinite(Number(tmdbTv))) {
      item.tmdbId = Math.floor(Number(tmdbTv));
    }
    const tvdbTv = meta["tvdbId"];
    if (tvdbTv != null && String(tvdbTv).trim()) {
      item.tvdbId = String(tvdbTv).trim();
    }
    applyRichVideoCatalogFields(item, meta);
  }
  if (category === "music") {
    if (typeof meta.album === "string") item.album = meta.album;
    const tn = meta["trackNumber"];
    if (tn != null && Number.isFinite(Number(tn))) {
      item.trackNumber = Math.floor(Number(tn));
    }
    const durMusic = meta["durationSec"];
    if (durMusic != null && Number.isFinite(Number(durMusic)) && Number(durMusic) > 0) {
      item.durationSec = Number(durMusic);
    }
    const am = meta["musicArtistMbid"];
    const rm = meta["musicRecordingMbid"];
    const relm = meta["musicReleaseMbid"];
    const rd = meta["musicReleaseDate"];
    if (typeof am === "string" && am.trim()) item.musicArtistMbid = am.trim();
    if (typeof rm === "string" && rm.trim()) item.musicRecordingMbid = rm.trim();
    if (typeof relm === "string" && relm.trim()) item.musicReleaseMbid = relm.trim();
    if (meta["musicReleaseAligned"] === true) item.musicReleaseAligned = true;
    if (typeof rd === "string" && rd.trim()) {
      const rdt = rd.trim();
      item.musicReleaseDate = rdt;
      const ym = /^(\d{4})\b/.exec(rdt);
      if (ym) {
        const y = Number(ym[1]);
        if (Number.isFinite(y) && y >= 1800 && y <= 2100) item.year = y;
      }
    }
    const strict = strictMusicFolderFieldsFromPath(raw.path, raw.fileName);
    const pa = strict.pathArtist?.trim();
    const pal = strict.pathAlbum?.trim();
    const g = meta["genre"];
    const fe = meta["fileExtension"];
    if (pa) {
      item.pathArtist = pa;
      item.artist = pa;
    } else if (typeof meta.artist === "string") {
      item.artist = meta.artist;
    }
    if (pal) item.pathAlbum = pal;
    if (typeof g === "string" && g.trim()) item.genre = g.trim();
    if (typeof fe === "string" && fe.trim()) item.fileExtension = fe.trim();
    const enr = parseCatalogMusicEnrichment(meta["musicEnrichment"]);
    if (enr) item.musicEnrichment = enr;
  }
  if (category === "music_video") {
    if (typeof meta.artist === "string" && meta.artist.trim()) {
      item.artist = meta.artist.trim();
    }
    if (typeof meta.album === "string" && meta.album.trim()) {
      item.album = meta.album.trim();
    }
    const yMv = meta["year"];
    if (yMv != null && Number.isFinite(Number(yMv))) {
      item.year = Math.floor(Number(yMv));
    }
    const rdMv = meta["releaseDate"];
    if (typeof rdMv === "string" && rdMv.trim()) {
      item.releaseDate = rdMv.trim();
    }
    const gMv = meta["genre"];
    if (typeof gMv === "string" && gMv.trim()) item.genre = gMv.trim();
    const iv = meta["imvdbVideoId"];
    if (iv != null && Number.isFinite(Number(iv))) {
      item.imvdbVideoId = Math.floor(Number(iv));
    }
    applyRichVideoCatalogFields(item, meta);
  }
  if (category === "movie") {
    const mvArtist = meta["artist"];
    if (typeof mvArtist === "string" && mvArtist.trim()) {
      item.artist = mvArtist.trim();
    }
    const tid = meta["tmdbId"];
    if (tid != null && Number.isFinite(Number(tid))) {
      item.tmdbId = Math.floor(Number(tid));
    }
    const cid = meta["tmdbCollectionId"];
    if (cid != null && Number.isFinite(Number(cid))) {
      item.tmdbCollectionId = Math.floor(Number(cid));
    }
    const cname = meta["tmdbCollectionName"];
    if (typeof cname === "string" && cname.trim()) {
      item.tmdbCollectionName = cname.trim();
    }
    const y = meta["year"];
    if (y != null && Number.isFinite(Number(y))) {
      item.year = Math.floor(Number(y));
    }
    const rd = meta["releaseDate"];
    if (typeof rd === "string" && rd.trim()) {
      item.releaseDate = rd.trim();
    }
    const gmv = meta["genre"];
    if (typeof gmv === "string" && gmv.trim()) item.genre = gmv.trim();
    applyRichVideoCatalogFields(item, meta);
  }
  item.contentStamp = stampFromSize(raw.fileSize);

  const plk = meta["posterLocalKey"];
  if (typeof plk === "string" && plk.trim()) {
    item.posterLocalKey = plk.trim();
  }

  if (pinnedMusicVideoFlag(meta)) {
    item.pinnedMusicVideo = true;
  }

  return item;
}

async function walkRoot(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  relDir: string,
  depth: number,
  maxDepth: number,
  maxFiles: number,
  out: Discovered[],
  scanWarnings: string[],
  publishPathsInCatalogStatus: boolean
): Promise<void> {
  throwIfCatalogCancelled();
  if (depth > maxDepth || out.length >= maxFiles) return;
  try {
    if (relDir) safeRelativeLibraryPath(relDir);
  } catch {
    return;
  }
  let list: LibraryDirEntry[];
  try {
    if (publishPathsInCatalogStatus) {
      updateCatalogStatus({
        phase: "discover",
        rootLabel: entry.label,
        currentPath: relDir || "/",
        currentFile: null,
        discoveredCount: out.length,
      });
    }
    const target = libraryPathToTargetEntry(entry, relDir);
    list = await storage.listDirectory(target);
  } catch (e) {
    const msg = formatUnknownError(e);
    const at = relDir ? `"${relDir}"` : "library root";
    scanWarnings.push(`${entry.label} (${at}): ${msg}`);
    console.warn(`[Home Cinema] Library catalog list failed — ${entry.label} ${at}: ${msg}`);
    return;
  }
  const sorted = [...list].sort((a, b) => {
    if (a.isDirectory !== b.isDirectory) return a.isDirectory ? -1 : 1;
    return a.name.localeCompare(b.name, undefined, { sensitivity: "base" });
  });
  const subdirs: typeof sorted = [];
  const mediaFiles: typeof sorted = [];
  const folderProbes: typeof sorted = [];
  for (const e of sorted) {
    if (!e.name || e.name === "." || e.name === "..") continue;
    if (e.name.startsWith(".")) continue;
    if (shouldSkipSmbCatalogDirName(e.name)) continue;
    if (e.isDirectory) subdirs.push(e);
    else if (isVideoFile(e.name) || isAudioFile(e.name)) mediaFiles.push(e);
    else if (likelyFolderName(e.name)) folderProbes.push(e);
  }

  for (const e of subdirs) {
    if (out.length >= maxFiles) break;
    const childRel = relDir ? `${relDir}/${e.name}` : e.name;
    const normRel = childRel.replace(/\\/g, "/");
    if (shouldPruneParallelSiloChildDir(entry, e.name)) continue;
    await walkRoot(
      storage,
      entry,
      normRel,
      depth + 1,
      maxDepth,
      maxFiles,
      out,
      scanWarnings,
      publishPathsInCatalogStatus
    );
  }

  let capOverrunWarned = false;
  for (const e of mediaFiles) {
    const childRel = relDir ? `${relDir}/${e.name}` : e.name;
    const normRel = childRel.replace(/\\/g, "/");
    if (out.length >= maxFiles) {
      if (!capOverrunWarned) {
        const at = relDir ? `"${relDir}"` : "library root";
        scanWarnings.push(
          `Catalog scan passed SMB_CATALOG_MAX_FILES (${maxFiles}) while finishing media in ${at} so a season folder is not split — raise the cap if many folders are missing.`
        );
        capOverrunWarned = true;
      }
    }
    if (smbCatalogApplyParallelSiloGuards(entry)) {
      if (
        entry.libraryCategory === "movie" &&
        (pathHasMusicFolder(normRel) || pathHasTvShowsFolder(normRel))
      ) {
        continue;
      }
      if (
        entry.libraryCategory === "tv" &&
        (pathHasMoviesFolder(normRel) || pathHasMusicFolder(normRel))
      ) {
        continue;
      }
      if (
        entry.libraryCategory === "music" &&
        (pathHasMoviesFolder(normRel) || pathHasTvShowsFolder(normRel))
      ) {
        continue;
      }
      if (
        entry.libraryCategory === "music_video" &&
        (pathHasMoviesFolder(normRel) ||
          pathHasTvShowsFolder(normRel) ||
          pathHasMusicFolder(normRel))
      ) {
        continue;
      }
    }
    const silo = assignSiloCategory(entry, normRel, e.name);
    if (silo === "skip") continue;
    const category = inferCatalogCategory(entry, normRel, e.name);
    out.push({
      root: entry.id,
      path: normRel,
      fileName: e.name,
      category,
      fileSize: e.size,
    });
  }

  for (const e of folderProbes) {
    if (out.length >= maxFiles) break;
    const childRel = relDir ? `${relDir}/${e.name}` : e.name;
    const normRel = childRel.replace(/\\/g, "/");
    if (shouldPruneParallelSiloChildDir(entry, e.name)) continue;
    try {
      const probeTarget = libraryPathToTargetEntry(entry, normRel);
      await storage.listDirectory(probeTarget);
      await walkRoot(
        storage,
        entry,
        normRel,
        depth + 1,
        maxDepth,
        maxFiles,
        out,
        scanWarnings,
        publishPathsInCatalogStatus
      );
    } catch {
      /* not listable as a directory */
    }
  }
}

/**
 * After a catalog walk, list season/specials folders that already have TV rows and add any
 * on-disk siblings missing from [discovered] (e.g. S01E07/E08 added while a global scan cap
 * skipped the tail of an earlier root).
 */
async function supplementDiscoveredTvSiblingsFromDisk(
  storage: LibraryStoragePool,
  roots: LibraryRootEntry[],
  discovered: Discovered[],
  catalogTvPaths: ReadonlyArray<{
    root: number;
    path: string;
    category: CatalogCategory;
    fileName: string;
  }>
): Promise<Discovered[]> {
  const byKey = new Map<string, Discovered>();
  for (const d of discovered) {
    byKey.set(catalogItemKey(d.root, d.path), d);
  }
  const parents = new Set<string>();
  const noteParent = (
    root: number,
    rel: string,
    category: CatalogCategory
  ) => {
    if (category !== "tv") return;
    const norm = rel.replace(/\\/g, "/");
    const parent = path.posix.dirname(norm);
    if (!parent || parent === ".") return;
    parents.add(`${root}\0${parent}`);
  };
  for (const d of discovered) {
    noteParent(d.root, d.path, d.category);
  }
  for (const p of catalogTvPaths) {
    noteParent(p.root, p.path, p.category);
  }
  for (const pk of parents) {
    const nul = pk.indexOf("\0");
    if (nul < 0) continue;
    const rootId = Number(pk.slice(0, nul));
    const parentRel = pk.slice(nul + 1);
    if (!Number.isFinite(rootId)) continue;
    const entry = roots.find((r) => r.id === rootId);
    if (!entry) continue;
    try {
      const target = libraryPathToTargetEntry(entry, parentRel);
      const entries = await storage.listDirectory(target);
      for (const e of entries) {
        if (e.isDirectory || !isVideoFile(e.name)) continue;
        const rel = `${parentRel}/${e.name}`;
        const key = catalogItemKey(rootId, rel);
        if (byKey.has(key)) continue;
        const category = inferCatalogCategory(entry, rel, e.name);
        if (category !== "tv") continue;
        byKey.set(key, {
          root: rootId,
          path: rel,
          fileName: e.name,
          category,
          fileSize: e.size,
        });
      }
    } catch {
      /* unreadable folder */
    }
  }
  return [...byKey.values()];
}

/** When `SMB_MUSIC_VIDEOS_LIBRARY_URL` is set, walk that root (and other `music_video` roots) before the rest. */
function orderLibraryRootsForDiscover(
  roots: LibraryRootEntry[]
): LibraryRootEntry[] {
  if (!configuredMusicVideoLibrarySmbScanEnabled()) return roots;
  const first: LibraryRootEntry[] = [];
  const rest: LibraryRootEntry[] = [];
  for (const e of roots) {
    if (
      libraryEntryMatchesConfiguredMusicVideoUrl(e) ||
      e.libraryCategory === "music_video"
    ) {
      first.push(e);
    } else {
      rest.push(e);
    }
  }
  if (first.length === 0) return roots;
  first.sort((a, b) => {
    const am = libraryEntryMatchesConfiguredMusicVideoUrl(a) ? 0 : 1;
    const bm = libraryEntryMatchesConfiguredMusicVideoUrl(b) ? 0 : 1;
    if (am !== bm) return am - bm;
    return a.id - b.id;
  });
  return [...first, ...rest];
}

/** Normalize a catalog-relative folder prefix for scoped incremental walks. */
export function normalizeScopePrefix(raw: string): string {
  let p = raw.replace(/\\/g, "/").trim();
  while (p.startsWith("/")) p = p.slice(1);
  while (p.endsWith("/")) p = p.slice(0, -1);
  if (p.length === 0) throw new Error("scope_prefix_empty");
  const segments = p.split("/").filter(Boolean);
  if (segments.some((s) => s === ".." || s === ".")) {
    throw new Error("scope_prefix_relative");
  }
  safeRelativeLibraryPath(p);
  return p;
}

/** True when [relPath] is the prefix folder or a file/dir beneath it. */
export function catalogPathUnderScopePrefix(
  relPath: string,
  prefix: string
): boolean {
  const norm = relPath.replace(/\\/g, "/");
  const pre = normalizeScopePrefix(prefix);
  return norm === pre || norm.startsWith(`${pre}/`);
}

async function discoverUnderPrefix(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  prefix: string,
  scanWarnings: string[],
  maxDepth = catalogMaxDepth(),
  maxFiles = catalogMaxFiles()
): Promise<Discovered[]> {
  const normPrefix = normalizeScopePrefix(prefix);
  let walkPrefix = normPrefix;
  try {
    walkPrefix = stripRedundantRootScopePrefix(
      libraryRootBasePath(entry),
      normPrefix
    );
  } catch {
    /* keep normPrefix */
  }
  const batch: Discovered[] = [];
  await walkRoot(
    storage,
    entry,
    walkPrefix,
    0,
    maxDepth,
    maxFiles,
    batch,
    scanWarnings,
    true
  );
  return batch;
}

async function discoverAll(
  storage: LibraryStoragePool,
  roots: LibraryRootEntry[],
  failedRoots: Set<number>,
  scanWarnings: string[],
  maxDepth = catalogMaxDepth(),
  maxFiles = catalogMaxFiles(),
  publishPathsInCatalogStatus = true
): Promise<Discovered[]> {
  const out: Discovered[] = [];
  /** Each library root gets its own [maxFiles] budget so a huge syno1 tree cannot skip movietime rows. */
  const globalCap = Math.min(
    100_000,
    maxFiles * Math.max(1, roots.length)
  );
  for (const entry of orderLibraryRootsForDiscover(roots)) {
    throwIfCatalogCancelled();
    if (failedRoots.has(entry.id)) continue;
    if (publishPathsInCatalogStatus) {
      updateCatalogStatus({
        phase: "discover",
        rootLabel: entry.label,
        currentPath: "/",
        currentFile: null,
        discoveredCount: out.length,
      });
    } else {
      updateCatalogStatus({
        phase: "discover",
        rootLabel: null,
        currentPath: null,
        currentFile: null,
        discoveredCount: out.length,
      });
    }
    const rootBatch: Discovered[] = [];
    await walkRoot(
      storage,
      entry,
      "",
      0,
      maxDepth,
      maxFiles,
      rootBatch,
      scanWarnings,
      publishPathsInCatalogStatus
    );
    out.push(...rootBatch);
    if (!publishPathsInCatalogStatus) {
      updateCatalogStatus({
        phase: "discover",
        rootLabel: null,
        currentPath: null,
        currentFile: null,
        discoveredCount: out.length,
      });
    }
    if (out.length >= globalCap) {
      scanWarnings.push(
        `Catalog scan reached global cap (${globalCap} files across ${roots.length} root(s)); later roots may be incomplete — raise SMB_CATALOG_MAX_FILES.`
      );
      break;
    }
  }
  return out;
}

export type SmbDiscoveryPreviewRow = {
  root: number;
  path: string;
  fileName: string;
  category: CatalogCategory;
};

/**
 * Shallow SMB walk for diagnostics (does not write catalog). Uses path cache unless cleared.
 */
export async function libraryDiscoveryPreview(
  storage: LibraryStoragePool,
  roots: LibraryRootEntry[],
  options: {
    maxDepth: number;
    maxFiles: number;
    clearPathCache?: boolean;
  }
): Promise<{
  pathWarnings: string[];
  failedRootIds: number[];
  discovered: SmbDiscoveryPreviewRow[];
  truncated: boolean;
}> {
  const scanWarnings: string[] = [];
  const { working, failedRoots } = await verifyLibraryRootsForCatalog(
    storage,
    roots,
    scanWarnings,
    options.clearPathCache === true
  );
  const cap = Math.min(5000, Math.max(1, options.maxFiles));
  const depth = Math.min(64, Math.max(1, options.maxDepth));
  const out = await discoverAll(
    storage,
    working,
    failedRoots,
    scanWarnings,
    depth,
    cap
  );
  return {
    pathWarnings: scanWarnings,
    failedRootIds: [...failedRoots],
    discovered: out.map((d) => ({
      root: d.root,
      path: d.path,
      fileName: d.fileName,
      category: d.category,
    })),
    truncated: out.length >= cap,
  };
}

/**
 * Verify local/SSH library roots are reachable before catalog work (best-effort).
 */
export async function primeLibraryPathCacheIfNeeded(
  storage: LibraryStoragePool,
  roots: LibraryRootEntry[]
): Promise<void> {
  await verifyLibraryRootsForCatalog(storage, roots, [], false);
}

async function verifyLibraryRootsForCatalog(
  storage: LibraryStoragePool,
  roots: LibraryRootEntry[],
  scanWarnings: string[],
  _clearCache: boolean
): Promise<{ working: LibraryRootEntry[]; failedRoots: Set<number> }> {
  const failedRoots = new Set<number>();
  const working: LibraryRootEntry[] = [];

  for (const e of roots) {
    if (e.backend === "local") {
      const base = e.localBasePath?.trim();
      if (!base) {
        scanWarnings.push(`${e.label} (library root): missing localBasePath`);
        failedRoots.add(e.id);
        working.push(e);
        continue;
      }
      try {
        const abs = normalizeLocalLibraryBase(base);
        await access(abs);
        working.push(e);
      } catch (err) {
        scanWarnings.push(
          `${e.label} (library root): ${formatUnknownError(err)}`
        );
        failedRoots.add(e.id);
        working.push(e);
      }
      continue;
    }
    const base = e.remoteBasePath?.trim();
    if (!base) {
      scanWarnings.push(`${e.label} (library root): missing remoteBasePath`);
      failedRoots.add(e.id);
      working.push(e);
      continue;
    }
    try {
      await sshAccessDirectory(normalizeLocalLibraryBase(base));
      working.push(e);
    } catch (err) {
      scanWarnings.push(
        `${e.label} (library root): ${formatUnknownError(err)}`
      );
      failedRoots.add(e.id);
      working.push(e);
    }
  }

  return { working, failedRoots };
}

/**
 * Refresh [scanWarnings] for an on-disk catalog snapshot: drop messages for removed roots,
 * re-resolve SMB base paths when path-style warnings remain for active roots.
 */
export async function catalogPayloadScanWarningHygiene(
  storage: LibraryStoragePool,
  roots: LibraryRootEntry[],
  payload: CatalogPayload
): Promise<CatalogPayload> {
  const prev = payload.scanWarnings ?? [];
  const filtered = filterStaleSmbLoginScanWarnings(
    filterOrphanSmbRootPathScanWarnings(prev, roots),
    roots
  );
  const needsResolve =
    roots.length > 0 && filtered.some(scanWarningLooksLikeSmbRootPathIssue);
  if (!needsResolve) {
    if (
      scanWarningsArraysEqual(
        filtered.length ? filtered : undefined,
        prev.length ? prev : undefined
      )
    ) {
      return payload;
    }
    return {
      ...payload,
      scanWarnings: filtered.length ? filtered : undefined,
    };
  }
  const sw: string[] = [];
  await verifyLibraryRootsForCatalog(storage, roots, sw, false);
  const merged = mergeScanWarningsAfterRootResolve(filtered, sw) ?? [];
  const nextWarnings = merged.length ? merged : undefined;
  if (scanWarningsArraysEqual(nextWarnings, prev.length ? prev : undefined)) {
    return payload;
  }
  return {
    ...payload,
    scanWarnings: nextWarnings,
  };
}

/** When hygiene changes [scanWarnings], persist so /catalog/page and delta stay consistent. */
export async function persistCatalogHygieneIfDirty(
  storage: LibraryStoragePool,
  roots: LibraryRootEntry[],
  payload: CatalogPayload
): Promise<CatalogPayload> {
  const next = await catalogPayloadScanWarningHygiene(storage, roots, payload);
  if (scanWarningsArraysEqual(next.scanWarnings, payload.scanWarnings)) {
    return payload;
  }
  const out: CatalogPayload = {
    ...next,
    generatedAt: new Date().toISOString(),
    catalogRevision: (payload.catalogRevision ?? 0) + 1,
  };
  await persistCatalogPayload(out);
  return out;
}

function rootEntryFor(
  roots: LibraryRootEntry[],
  rootId: number
): LibraryRootEntry | undefined {
  return roots.find((r) => r.id === rootId);
}

type CatalogEnrichConcurrencyMode = "blocking" | "background";

/**
 * Background enrich (incremental new files, metadata-refresh): keep concurrency modest so
 * interactive browsing + playback stay responsive on the same host.
 */
function catalogEnrichConcurrencyBackground(): number {
  const cpu = cpuParallelism();
  const recommended = clampInt(cpu - 1, 2, 8);
  const raw = (process.env.SMB_CATALOG_ENRICH_CONCURRENCY ?? "").trim();
  if (raw !== "") {
    const n = Math.floor(Number(raw));
    if (Number.isFinite(n) && n > 0) return Math.min(20, n);
  }
  return recommended;
}

/**
 * Full catalog rebuild (client is blocked on `GET /catalog?refresh=1` or first cold build):
 * higher default so metadata + SMB work finish sooner; override with
 * `SMB_CATALOG_ENRICH_CONCURRENCY_BLOCKING` or lower `SMB_CATALOG_ENRICH_CONCURRENCY` for NAS.
 */
function catalogEnrichConcurrencyBlocking(): number {
  const cpu = cpuParallelism();
  const recommended = clampInt(Math.floor(cpu * 1.25), 4, 12);
  const raw = (process.env.SMB_CATALOG_ENRICH_CONCURRENCY_BLOCKING ?? "").trim();
  if (raw !== "") {
    const n = Math.floor(Number(raw));
    if (Number.isFinite(n) && n > 0) return Math.min(32, n);
  }
  return recommended;
}

function catalogEnrichMusicConcurrency(): number {
  const raw = (process.env.SMB_CATALOG_ENRICH_MUSIC_CONCURRENCY ?? "").trim();
  if (raw !== "") {
    const n = Math.floor(Number(raw));
    if (Number.isFinite(n) && n > 0) return Math.min(16, n);
  }
  return 3;
}

function catalogEnrichConcurrencyFor(
  mode: CatalogEnrichConcurrencyMode,
  siloRefresh?: CatalogCategory
): number {
  if (siloRefresh === "music") {
    return catalogEnrichMusicConcurrency();
  }
  return mode === "blocking"
    ? catalogEnrichConcurrencyBlocking()
    : catalogEnrichConcurrencyBackground();
}

/**
 * For each discovered file: parse filename → TMDB for movies, **TheTVDB only** for TV,
 * **path/folder art then MusicBrainz** for music (no embedded file tags; unless `skipMusicBrainzApi`).
 * Matched rows get MB release track order, canonical album title, durations, and MBIDs when applicable.
 * Runs concurrent workers so large libraries don’t stall on sequential HTTP.
 */
async function enrichItems(
  storage: LibraryStoragePool,
  roots: LibraryRootEntry[],
  discovered: Discovered[],
  options: {
    refreshMetadata?: boolean;
    concurrencyMode?: CatalogEnrichConcurrencyMode;
    /**
     * Per-tab category refresh: one provider only (Movies→TMDB, TV→TheTVDB,
     * Music→MusicBrainz, Music videos→IMVDb). When unset, full stack resolution.
     */
    siloRefresh?: CatalogCategory;
    /**
     * When true with [siloRefresh] `music`, skips MusicBrainz prefetch and per-file MB (path/folder only).
     */
    skipMusicBrainzApi?: boolean;
    /**
     * Music tab “Refresh Music collection”: bypass `manualPick` locks and re-resolve every audio row.
     */
    forceMusicMetadataReload?: boolean;
    /** @deprecated Prefer [siloRefresh] `music_video`. */
    musicVideoImvdbOnly?: boolean;
    /** Optional: called after each item is enriched (for checkpoint persistence). */
    onItemEnriched?: (idx: number, item: CatalogItem) => void | Promise<void>;
    /**
     * When true, new TV rows only call TVDB when [isNewTvPathEligibleForBackgroundMetadata]
     * passes; otherwise a filename-only stub is written (scheduled reconcile / path sync).
     */
    backgroundFilenameMetadataGuard?: boolean;
    /** Catalog snapshot for show-folder sync checks when [backgroundFilenameMetadataGuard] is set. */
    catalogPayloadForAutomation?: CatalogPayload;
    /** Prior catalog rows keyed by [catalogItemKey] for video-field merge during silo refresh. */
    existingByKey?: ReadonlyMap<string, CatalogItem>;
  } = {}
): Promise<CatalogItem[]> {
  if (discovered.length === 0) return [];

  const siloRefresh: CatalogCategory | undefined =
    options.siloRefresh ??
    (options.musicVideoImvdbOnly === true ? "music_video" : undefined);
  const concurrency = catalogEnrichConcurrencyFor(
    options.concurrencyMode ?? "background",
    siloRefresh
  );
  const siloLabel =
    siloRefresh === "music_video"
      ? "IMVDb only"
      : siloRefresh === "movie"
        ? "TMDB only"
        : siloRefresh === "tv"
          ? "TheTVDB only"
          : siloRefresh === "music"
            ? options.skipMusicBrainzApi === true
              ? "music: path + folder art (no MusicBrainz)"
              : "music: MusicBrainz + release art (folder art preferred)"
            : "TMDB/TVDB/MusicBrainz";
  console.log(
    `[Home Cinema] Library catalog: metadata for ${discovered.length} file(s) (${siloLabel}; concurrency ${concurrency})…`
  );

  let prefetchMaps: CatalogEnrichPrefetchMaps = {
    tvPrefetchByPath: new Map(),
    musicMbByQuery: new Map(),
  };
  try {
    prefetchMaps = await buildCatalogEnrichPrefetchMaps(
      storage,
      roots,
      discovered,
      siloRefresh,
      {
        skipMusicBrainzPrefetch: options.skipMusicBrainzApi === true,
        skipMusicPrefetchForCached: options.forceMusicMetadataReload !== true,
        onMusicPrefetchProgress: (completed, total) => {
          updateCatalogStatus({
            phase: "prefetch",
            enrichedCount: completed,
            totalToEnrich: total,
            statusDetail: `MusicBrainz prefetch: ${completed}/${total} queries`,
            currentPath: null,
            currentFile: null,
          });
        },
      }
    );
  } catch (e) {
    if (e instanceof MetadataExternalFetchPausedError) {
      throw e;
    }
    console.warn(
      "[Home Cinema] catalog enrich batch prefetch skipped:",
      formatUnknownError(e)
    );
  }

  console.log(
    `[Home Cinema] Library catalog: enrich prefetch stage done; processing ${discovered.length} file(s) with ${concurrency} worker(s) (${siloLabel})…`
  );

  const items: CatalogItem[] = new Array(discovered.length);
  let next = 0;
  let enrichDone = 0;
  updateCatalogStatus({
    phase: "enrich",
    discoveredCount: discovered.length,
    enrichedCount: 0,
    totalToEnrich: discovered.length,
    statusDetail:
      siloRefresh === "music"
        ? `Enriching tracks: 0/${discovered.length}`
        : null,
    currentPath: null,
    currentFile: null,
  });

  function bumpEnrichProgress(): void {
    throwIfCatalogCancelled();
    enrichDone++;
    const n = discovered.length;
    if (
      enrichDone === 1 ||
      enrichDone === n ||
      (enrichDone > 1 && enrichDone % 100 === 0)
    ) {
      const pct = n > 0 ? Math.floor((enrichDone * 100) / n) : 100;
      console.log(
        `[Home Cinema] Library catalog enrich: ${enrichDone}/${n} (${pct}%) — ${siloLabel}`
      );
    }
    /** Always publish counts so Flutter can show a determinate bar (coalescing hid progress). */
    updateCatalogStatus({
      phase: "enrich",
      enrichedCount: enrichDone,
      totalToEnrich: n,
      statusDetail:
        siloRefresh === "music"
          ? `Enriching tracks: ${enrichDone}/${n}`
          : undefined,
    });
  }

  async function enrichOne(idx: number): Promise<void> {
    throwIfCatalogCancelled();
    const raw = discovered[idx]!;
    const entry = rootEntryFor(roots, raw.root);
    if (!entry) {
      items[idx] = {
        root: raw.root,
        path: raw.path,
        category: raw.category,
        fileName: raw.fileName,
        title: stemFileName(raw.fileName) || raw.fileName,
        posterUrl: null,
        overview: null,
        kind: raw.category,
        unmatched: true,
        contentStamp: stampFromSize(raw.fileSize),
      };
      bumpEnrichProgress();
      if (options.onItemEnriched) {
        try {
          await options.onItemEnriched(idx, items[idx]!);
        } catch {
          /* checkpoint failures should not fail the scan */
        }
      }
      return;
    }
    try {
      const nFiles = discovered.length;
      updateCatalogStatus({
        phase: "enrich",
        rootLabel: entry.label,
        currentPath: raw.path,
        currentFile: raw.fileName,
        /** Coalesce with [lastStatusWriteAt] throttle: path-only patches were dropped <125ms apart. */
        enrichedCount: enrichDone,
        totalToEnrich: nFiles,
      });
      if (
        siloRefresh === "music" &&
        isAudioFile(raw.fileName) &&
        (idx < 3 || idx % 200 === 0)
      ) {
        console.log(
          `[Home Cinema] Library catalog enrich (music): starting ${idx + 1}/${nFiles} — ${String(
            raw.path
          ).replace(/\\/g, "/")}`
        );
      }
      let meta: Record<string, unknown>;
      let wroteItem = false;
      if (
        siloRefresh === "music_video" &&
        isVideoFile(raw.fileName) &&
        !isAudioFile(raw.fileName)
      ) {
        meta = await buildLibraryMusicVideoMetadataImvdbOnly(
          storage,
          entry,
          raw.path
        );
      } else if (siloRefresh === "music_video") {
        const title = stemFileName(raw.fileName) || raw.fileName;
        meta = {
          source: "local",
          kind: "music_video",
          title,
          overview: null,
          posterUrl: null,
          unmatched: true,
          smbRoot: entry.id,
          smbPath: raw.path,
          posterThumb: null,
          size: raw.fileSize,
          genre: "Music video",
        };
      } else if (
        siloRefresh === "movie" &&
        isVideoFile(raw.fileName) &&
        !isAudioFile(raw.fileName)
      ) {
        const cacheKey = libraryMetadataCacheKey(entry.id, raw.path);
        const cached = await metadataCacheGet<Record<string, unknown>>(cacheKey);
        if (cached && isSmbMetadataUserLocked(cached)) {
          meta = cached;
        } else {
          meta = await buildLibraryMovieMetadataTmdbOnly(storage, entry, raw.path);
        }
      } else if (
        siloRefresh === "tv" &&
        isVideoFile(raw.fileName) &&
        !isAudioFile(raw.fileName)
      ) {
        const cacheKey = libraryMetadataCacheKey(entry.id, raw.path);
        const cached = await metadataCacheGet<Record<string, unknown>>(cacheKey);
        if (cached && isSmbMetadataUserLocked(cached)) {
          meta = cached;
        } else {
          meta = await buildLibraryTvMetadataTvdbOnly(
            storage,
            entry,
            raw.path,
            prefetchMaps.tvPrefetchByPath.get(
              normalizeLibraryCatalogRelPath(raw.path)
            )
          );
        }
      } else if (siloRefresh === "music" && isAudioFile(raw.fileName)) {
        meta = await buildLibraryFileMetadata(storage, entry, raw.path, {
          refresh: options.refreshMetadata === true,
          catalogTvPrefetchByPath: prefetchMaps.tvPrefetchByPath,
          catalogMusicMbByQuery: prefetchMaps.musicMbByQuery,
          skipMusicBrainz: options.skipMusicBrainzApi === true,
          forceMusicMetadataReload: options.forceMusicMetadataReload === true,
        });
      } else {
        const cacheKey = libraryMetadataCacheKey(entry.id, raw.path);
        const cached = await metadataCacheGet<Record<string, unknown>>(cacheKey);
        if (
          raw.category === "tv" &&
          isVideoFile(raw.fileName) &&
          !isAudioFile(raw.fileName)
        ) {
          if (cached && isSmbMetadataUserLocked(cached)) {
            meta = cached;
          } else if (
            options.backgroundFilenameMetadataGuard === true &&
            options.catalogPayloadForAutomation != null &&
            !isNewTvPathEligibleForBackgroundMetadata(
              entry.id,
              raw.path,
              raw.fileName,
              options.catalogPayloadForAutomation
            )
          ) {
            let stub = buildUnmatchedTvCatalogStubItem(
              entry.id,
              raw.path,
              raw.fileSize
            );
            const pathFixed = repairTvCatalogPathFields(stub);
            if (pathFixed) stub = pathFixed;
            items[idx] = stub;
            wroteItem = true;
          } else {
            meta = await buildLibraryTvMetadataTvdbOnly(
              storage,
              entry,
              raw.path,
              prefetchMaps.tvPrefetchByPath.get(
                normalizeLibraryCatalogRelPath(raw.path)
              )
            );
          }
        } else {
          meta = await buildLibraryFileMetadata(storage, entry, raw.path, {
            refresh: options.refreshMetadata === true,
            catalogTvPrefetchByPath: prefetchMaps.tvPrefetchByPath,
            catalogMusicMbByQuery: prefetchMaps.musicMbByQuery,
            forceMusicMetadataReload: options.forceMusicMetadataReload === true,
          });
        }
      }
      if (!wroteItem) {
        items[idx] = toCatalogItem(raw, meta!);
        if (
          (siloRefresh === "movie" || siloRefresh === "tv") &&
          isVideoFile(raw.fileName) &&
          !isAudioFile(raw.fileName)
        ) {
          const prior = options.existingByKey?.get(
            catalogItemKey(raw.root, raw.path)
          );
          items[idx] = await mergeOrProbeVideoCatalogFields(
            storage,
            entry,
            raw,
            items[idx]!,
            prior
          );
        }
      }
    } catch {
      let stub: CatalogItem = {
        root: raw.root,
        path: raw.path,
        category: raw.category,
        fileName: raw.fileName,
        title: stemFileName(raw.fileName) || raw.fileName,
        posterUrl: null,
        overview: null,
        kind: raw.category,
        unmatched: true,
        contentStamp: stampFromSize(raw.fileSize),
      };
      if (raw.category === "tv") {
        const pathFixed = repairTvCatalogPathFields(stub);
        if (pathFixed) stub = pathFixed;
      }
      items[idx] = stub;
    } finally {
      bumpEnrichProgress();
      if (options.onItemEnriched) {
        try {
          await options.onItemEnriched(idx, items[idx]!);
        } catch {
          /* checkpoint failures should not fail the scan */
        }
      }
    }
  }

  async function worker(): Promise<void> {
    let processed = 0;
    for (;;) {
      throwIfCatalogCancelled();
      const idx = next++;
      if (idx >= discovered.length) break;
      await enrichOne(idx);
      processed++;
      if ((processed & 7) === 0) await yieldEventLoop();
    }
  }

  await Promise.all(
    Array.from({ length: concurrency }, () => worker())
  );
  updateCatalogStatus({
    phase: "enrich",
    enrichedCount: discovered.length,
    currentPath: null,
    currentFile: null,
  });
  console.log(`[Home Cinema] Library catalog: metadata pass finished (${items.length} items).`);
  return items;
}

/**
 * After metadata enrich: download each distinct poster URL once (deduped), bounded
 * concurrency, timeouts — so enrich is not blocked per file and bad URLs cannot stall the build.
 */
export async function hydratePosterLocalKeysForItems(
  items: CatalogItem[],
  options: { concurrencyMode?: CatalogEnrichConcurrencyMode } = {}
): Promise<void> {
  return hydratePosterLocalKeys(items, options);
}

async function hydrateLibrarySmbPosterLocalKeys(
  storage: LibraryStoragePool,
  roots: LibraryRootEntry[],
  items: CatalogItem[]
): Promise<void> {
  const rootsById = new Map(roots.map((r) => [r.id, r]));
  for (const it of items) {
    if (it.posterLocalKey) continue;
    const u = typeof it.posterUrl === "string" ? it.posterUrl.trim() : "";
    if (!u || !isLibrarySmbFileHttpImageUrl(u)) continue;
    try {
      const fn = await ensurePosterCachedFromLibraryUrl(storage, rootsById, u);
      if (fn) it.posterLocalKey = fn;
    } catch {
      /* keep posterUrl only */
    }
  }
}

async function hydratePosterLocalKeys(
  items: CatalogItem[],
  options: {
    concurrencyMode?: CatalogEnrichConcurrencyMode;
    storage?: LibraryStoragePool;
    roots?: LibraryRootEntry[];
  } = {}
): Promise<void> {
  if ((process.env.POSTER_CACHE_DISABLE ?? "").trim() === "1") return;

  if (options.storage && options.roots?.length) {
    await hydrateLibrarySmbPosterLocalKeys(options.storage, options.roots, items);
  }

  const urls = new Set<string>();
  for (const it of items) {
    const u = it.posterUrl;
    if (typeof u === "string" && /^https?:\/\//i.test(u.trim())) {
      const t = u.trim();
      if (!isLibrarySmbFileHttpImageUrl(t)) urls.add(t);
    }
    const bd = it.backdropUrl;
    if (typeof bd === "string" && /^https?:\/\//i.test(bd.trim())) {
      const t = bd.trim();
      if (!isLibrarySmbFileHttpImageUrl(t)) urls.add(t);
    }
    const lo = it.logoUrl;
    if (typeof lo === "string" && /^https?:\/\//i.test(lo.trim())) {
      const t = lo.trim();
      if (!isLibrarySmbFileHttpImageUrl(t)) urls.add(t);
    }
    for (const c of it.topCast ?? []) {
      const pu = c.profileUrl;
      if (typeof pu === "string" && /^https?:\/\//i.test(pu.trim())) {
        const t = pu.trim();
        if (!isLibrarySmbFileHttpImageUrl(t)) urls.add(t);
      }
    }
    for (const sp of it.seasonPosters ?? []) {
      const su = sp.posterUrl;
      if (typeof su === "string" && /^https?:\/\//i.test(su.trim())) {
        const t = su.trim();
        if (!isLibrarySmbFileHttpImageUrl(t)) urls.add(t);
      }
    }
    const est = it.episodeStillUrl;
    if (typeof est === "string" && /^https?:\/\//i.test(est.trim())) {
      const t = est.trim();
      if (!isLibrarySmbFileHttpImageUrl(t)) urls.add(t);
    }
  }
  if (urls.size === 0) return;

  const list = [...urls];
  const urlToKey = new Map<string, string>();
  const blocking = options.concurrencyMode === "blocking";
  const cpu = cpuParallelism();
  const recommended = blocking
    ? clampInt(cpu * 2, 4, 12)
    : clampInt(cpu, 2, 8);
  const concEnv = blocking
    ? process.env.POSTER_CACHE_CONCURRENCY_BLOCKING
    : process.env.POSTER_CACHE_CONCURRENCY;
  const raw = (concEnv ?? "").trim();
  const concurrency =
    raw !== "" &&
    Number.isFinite(Number(raw)) &&
    Math.floor(Number(raw)) > 0
      ? Math.min(blocking ? 24 : 16, Math.max(2, Math.floor(Number(raw))))
      : recommended;

  let next = 0;
  async function worker(): Promise<void> {
    let processed = 0;
    for (;;) {
      const i = next++;
      if (i >= list.length) break;
      const u = list[i]!;
      try {
        const fn = await ensurePosterCached(u);
        if (fn) urlToKey.set(u, fn);
      } catch {
        /* keep posterUrl only */
      }
      processed++;
      if ((processed & 7) === 0) await yieldEventLoop();
    }
  }

  console.log(
    `[Home Cinema] Library catalog: caching ${list.length} distinct artwork URL(s) (concurrency ${concurrency})…`
  );
  updateCatalogStatus({
    phase: "write",
    rootLabel: null,
    currentPath: "poster cache",
    currentFile: `${list.length} unique URLs`,
    discoveredCount: null,
    enrichedCount: null,
    totalToEnrich: null,
  });

  await Promise.all(
    Array.from({ length: concurrency }, () => worker())
  );

  for (const it of items) {
    const u =
      typeof it.posterUrl === "string" ? it.posterUrl.trim() : "";
    if (u && urlToKey.has(u)) it.posterLocalKey = urlToKey.get(u)!;

    const bdu =
      typeof it.backdropUrl === "string" ? it.backdropUrl.trim() : "";
    if (bdu && urlToKey.has(bdu)) it.backdropLocalKey = urlToKey.get(bdu)!;

    const lou =
      typeof it.logoUrl === "string" ? it.logoUrl.trim() : "";
    if (lou && urlToKey.has(lou)) it.logoLocalKey = urlToKey.get(lou)!;

    if (it.topCast?.length) {
      for (const c of it.topCast) {
        const pu =
          typeof c.profileUrl === "string" ? c.profileUrl.trim() : "";
        if (pu && urlToKey.has(pu)) c.profileLocalKey = urlToKey.get(pu)!;
      }
    }

    if (it.seasonPosters?.length) {
      for (const sp of it.seasonPosters) {
        const su =
          typeof sp.posterUrl === "string" ? sp.posterUrl.trim() : "";
        if (su && urlToKey.has(su)) sp.posterLocalKey = urlToKey.get(su)!;
      }
    }

    const esu =
      typeof it.episodeStillUrl === "string" ? it.episodeStillUrl.trim() : "";
    if (esu && urlToKey.has(esu)) it.episodeStillLocalKey = urlToKey.get(esu)!;
  }
}

async function buildFullCatalog(
  storage: LibraryStoragePool,
  roots: LibraryRootEntry[],
  options: { forceRefresh?: boolean }
): Promise<CatalogPayload> {
  resetCatalogCancel();
  try {
    updateCatalogStatus({ phase: "resolveRoots" });
    const scanWarnings: string[] = [];
    const { working, failedRoots } = await verifyLibraryRootsForCatalog(
      storage,
      roots,
      scanWarnings,
      true
    );
    updateCatalogStatus({ phase: "discover", discoveredCount: 0 });
    throwIfCatalogCancelled();
    const discovered = await discoverAll(
      storage,
      working,
      failedRoots,
      scanWarnings,
      catalogMaxDepth(),
      catalogMaxFiles()
    );
    const walkedRoots = working.length - failedRoots.size;
    if (strictMediaSilosEnabled()) {
      scanWarnings.unshift(
        "SMB_STRICT_MEDIA_SILOS=1: only files under Movies/, TV Shows/, Music/, Music Videos/ (or /music/ paths) are cataloged."
      );
    }
    console.log(
      `[Home Cinema] Library catalog scan: ${discovered.length} media file(s) from ${walkedRoots}/${working.length} library root(s).`
    );
    if (discovered.length === 0 && failedRoots.size < working.length) {
      scanWarnings.push(
        "No video or audio files found under the configured smb:// roots. Subfolders are scanned recursively; extensions include mkv, mp4, m4v, avi, mov, webm, ts, m2ts, …"
      );
    }
    if (walkedRoots === 0) {
      const prev = await readCatalogPayloadFromDisk();
      if (prev?.items?.length) {
        scanWarnings.unshift(
          "Full catalog build aborted: no SMB root was reachable; kept existing catalog unchanged."
        );
        updateCatalogStatus({
          running: false,
          phase: "done",
          currentPath: null,
          currentFile: null,
        });
        return {
          ...prev,
          scanWarnings: scanWarnings.length
            ? scanWarnings.slice(0, 80)
            : prev.scanWarnings,
        };
      }
    }
    const items = await enrichItems(storage, working, discovered, {
      refreshMetadata: options.forceRefresh === true,
      concurrencyMode: "blocking",
    });
    const sorted = [...items].sort(compareCatalogItems);
    throwIfCatalogCancelled();
    await hydratePosterLocalKeys(sorted, { concurrencyMode: "blocking" });
    updateCatalogStatus({ phase: "write" });
    const prev = await readCatalogPayloadFromDisk();
    const nextRev = (prev?.catalogRevision ?? 0) + 1;
    const payload: CatalogPayload = {
      version: 3,
      generatedAt: new Date().toISOString(),
      itemCount: sorted.length,
      items: sorted,
      scanWarnings: scanWarnings.length ? scanWarnings.slice(0, 80) : undefined,
      catalogRevision: nextRev,
    };
    await persistCatalogPayload(payload);
    updateCatalogStatus({
      running: false,
      phase: "done",
      currentPath: null,
      currentFile: null,
    });
    return payload;
  } catch (e) {
    if (e instanceof Error && e.message === "catalog_cancelled") {
      markCatalogCancelledUnlessInteractiveRefreshQueued();
      throw e;
    }
    updateCatalogStatus({
      running: false,
      phase: "error",
      error: formatUnknownError(e),
      currentPath: null,
      currentFile: null,
    });
    throw e;
  }
}

async function reconcileLibraryCatalogLocked(
  storage: LibraryStoragePool,
  roots: LibraryRootEntry[],
  options: {
    refreshMetadata?: boolean;
    libraryCategory?: CatalogIncrementalLibraryCategory;
    mutationPriority?: CatalogMutationPriority;
    scopeRoot?: number;
    scopePrefix?: string;
  }
): Promise<CatalogReconcileResult> {
  resetCatalogCancel();
  const scopedPrefix =
    options.scopePrefix != null && options.scopePrefix.trim().length > 0
      ? normalizeScopePrefix(options.scopePrefix)
      : null;
  const scopedRoot = options.scopeRoot;
  if ((scopedRoot != null) !== (scopedPrefix != null)) {
    throw new Error("scope_root_and_prefix_required_together");
  }
  if (scopedRoot != null && options.libraryCategory !== "music") {
    throw new Error("scope_prefix_requires_music_category");
  }

  let catalogRoots =
    options.libraryCategory != null
      ? roots.filter(
          (r) => effectiveLibraryCategory(r) === options.libraryCategory
        )
      : roots;
  if (scopedRoot != null) {
    catalogRoots = catalogRoots.filter((r) => r.id === scopedRoot);
    if (catalogRoots.length === 0) {
      throw new Error(`scope_root_not_found:${scopedRoot}`);
    }
    if (effectiveLibraryCategory(catalogRoots[0]!) !== "music") {
      throw new Error(`scope_root_not_music:${scopedRoot}`);
    }
  }
  if (options.libraryCategory != null && catalogRoots.length === 0) {
    updateCatalogStatus({
      running: false,
      phase: "error",
      error: `no_roots_for_library_category:${options.libraryCategory}`,
      currentPath: null,
      currentFile: null,
    });
    throw new Error(
      `no_roots_for_library_category:${options.libraryCategory}`
    );
  }

  /** When set, only these root ids were walked; other roots' catalog rows must be carried over. */
  const scannedRootIdSet =
    options.libraryCategory != null
      ? new Set(catalogRoots.map((r) => r.id))
      : null;

  const stats: CatalogReconcileStats = {
    added: 0,
    removed: 0,
    updated: 0,
    unchanged: 0,
    stampMigrations: 0,
  };

  updateCatalogStatus({
    running: true,
    phase: "resolveRoots",
    startedAt: new Date().toISOString(),
    updatedAt: new Date().toISOString(),
    rootLabel: null,
    currentPath: null,
    currentFile: null,
    discoveredCount: null,
    enrichedCount: null,
    totalToEnrich: null,
    error: null,
    ...(options.libraryCategory != null
      ? { categoryRefresh: options.libraryCategory }
      : {}),
  });

  try {
    const scanWarnings: string[] = [];
    const { working, failedRoots } = await verifyLibraryRootsForCatalog(
      storage,
      catalogRoots,
      scanWarnings,
      false
    );
    updateCatalogStatus({ phase: "discover", discoveredCount: 0 });
    console.log(
      scopedRoot != null
        ? `[Home Cinema] Library catalog reconcile: scoped discover root=${scopedRoot} prefix="${scopedPrefix}"`
        : `[Home Cinema] Library catalog reconcile: discover walk (${catalogRoots.length} root(s): ${catalogRoots.map((r) => r.label).join(" · ")})`
    );
    throwIfCatalogCancelled();
    const existing = await readCatalogPayloadFromDisk();
    let discoveredRaw: Discovered[];
    if (scopedRoot != null && scopedPrefix != null) {
      const scopeEntry = catalogRoots[0]!;
      discoveredRaw = await discoverUnderPrefix(
        storage,
        scopeEntry,
        scopedPrefix,
        scanWarnings
      );
    } else {
      discoveredRaw = await discoverAll(
        storage,
        working,
        failedRoots,
        scanWarnings,
        catalogMaxDepth(),
        catalogMaxFiles()
      );
    }
    const discovered = scopedRoot != null
      ? discoveredRaw
      : await supplementDiscoveredTvSiblingsFromDisk(
      storage,
      working,
      discoveredRaw,
      (existing?.items ?? [])
        .filter((it) => it.category === "tv")
        .map((it) => ({
          root: it.root,
          path: it.path,
          category: it.category,
          fileName: it.fileName,
        }))
    );

    const walkedRoots = working.length - failedRoots.size;
    const walkedRootIds = new Set(
      working.filter((e) => !failedRoots.has(e.id)).map((e) => e.id)
    );
    if (strictMediaSilosEnabled()) {
      scanWarnings.unshift(
        "SMB_STRICT_MEDIA_SILOS=1: only files under Movies/, TV Shows/, Music/, Music Videos/ (or /music/ paths) are cataloged."
      );
    }
    console.log(
      `[Home Cinema] Library catalog reconcile scan: ${discovered.length} media file(s) from ${walkedRoots}/${working.length} library root(s).`
    );
    if (discovered.length === 0 && failedRoots.size < working.length) {
      scanWarnings.push(
        "No video or audio files found under the configured smb:// roots. Subfolders are scanned recursively; extensions include mkv, mp4, m4v, avi, mov, webm, ts, m2ts, …"
      );
    }

    if (existing?.items?.length && walkedRootIds.size === 0) {
      scanWarnings.unshift(
        "SMB reconcile skipped: no library root was reachable (check VPN, host/IP, credentials); kept existing catalog unchanged."
      );
      updateCatalogStatus({
        running: false,
        phase: "done",
        currentPath: null,
        currentFile: null,
        ...(options.libraryCategory != null ? { categoryRefresh: null } : {}),
      });
      console.log(
        `[Home Cinema] Library catalog reconcile: skipped — 0/${working.length} root(s) reachable; preserved ${existing.items.length} catalog row(s).`
      );
      return {
        payload: {
          ...existing,
          scanWarnings: scanWarnings.length
            ? scanWarnings.slice(0, 80)
            : existing.scanWarnings,
        },
        stats,
        noop: true,
      };
    }
    const oldMap = new Map<string, CatalogItem>();
    for (const it of existing?.items ?? []) {
      oldMap.set(catalogItemKey(it.root, it.path), it);
    }

    const newByKey = new Map<string, Discovered>();
    for (const d of discovered) {
      newByKey.set(catalogItemKey(d.root, d.path), d);
    }

    const toEnrich: Discovered[] = [];
    const preserved = new Map<string, CatalogItem>();
    const musicAffectedPathArtists = new Set<string>();

    const renameMigratedKeys = new Set<string>();
    const renamedOldKeys = new Set<string>();
    // For scoped scans, only consider items within the scope prefix for rename
    // inference. Without this, ALL items on the root are treated as candidates,
    // producing false renames and triggering expensive catalog I/O.
    const renameOldMap =
      scopedRoot != null && scopedPrefix != null
        ? new Map(
            [...oldMap].filter(
              ([, it]) =>
                it.root === scopedRoot &&
                catalogPathUnderScopePrefix(it.path, scopedPrefix)
            )
          )
        : oldMap;
    const inferredRenames = inferExternalRenamesFromReconcileDiff(
      renameOldMap,
      newByKey,
      walkedRootIds,
      stampFromSize
    );
    if (inferredRenames.length > 0) {
      console.log(`[Home Cinema] reconcile: ${inferredRenames.length} inferred rename(s)`);
    }
    for (const pair of inferredRenames) {
      const oldKey = catalogItemKey(pair.oldItem.root, pair.oldItem.path);
      const newKey = catalogItemKey(pair.oldItem.root, pair.newPath);
      renamedOldKeys.add(oldKey);
      await migrateRenameSideEffectsOnly(
        pair.oldItem.root,
        pair.oldItem.path,
        pair.newPath,
        pair.newFileName
      );
      preserved.set(newKey, {
        ...pair.oldItem,
        path: pair.newPath,
        fileName: pair.newFileName,
        contentStamp: pair.contentStamp,
      });
      renameMigratedKeys.add(newKey);
      stats.updated++;
    }

    const userLockedKeys = new Set<string>();
    const newlyAddedKeys = new Set<string>();
    for (const [key, oldIt] of oldMap) {
      if (!newByKey.has(key)) continue;
      const cached = await metadataCacheGet<Record<string, unknown>>(
        libraryMetadataCacheKey(oldIt.root, oldIt.path)
      );
      if (isSmbMetadataUserLocked(cached)) userLockedKeys.add(key);
    }

    for (const d of discovered) {
      const key = catalogItemKey(d.root, d.path);
      const stampNew = stampFromSize(d.fileSize);
      const old = oldMap.get(key);
      if (!old) {
        if (renameMigratedKeys.has(key)) {
          continue;
        }
        toEnrich.push(d);
        newlyAddedKeys.add(key);
        stats.added++;
        if (d.category === "music" && options.libraryCategory === "music") {
          const pa = strictMusicFolderFieldsFromPath(d.path, d.fileName).pathArtist;
          if (pa?.trim()) musicAffectedPathArtists.add(pa.trim());
        }
      } else {
        if (userLockedKeys.has(key)) {
          preserved.set(key, { ...old, contentStamp: stampNew });
          stats.unchanged++;
          continue;
        }
        const oldStamp =
          typeof old.contentStamp === "string" && old.contentStamp.length > 0
            ? old.contentStamp
            : null;
        if (oldStamp === stampNew) {
          // Silo rules can change without the file size changing (e.g. after fixing
          // mixed movie+TV roots). Re-enrich so category + metadata match discovery.
          if (old.category !== d.category) {
            /**
             * Path-based discovery still yields `movie` for MV files under `Movies/…`,
             * while the catalog row is `music_video` (pinned / IMVDb). Re-enriching would
             * re-run TMDB movie search for every reconcile — treat as unchanged.
             */
            if (catalogItemIsMusicVideoPlacement(old)) {
              preserved.set(key, old);
              stats.unchanged++;
            } else {
              toEnrich.push(d);
              stats.updated++;
              if (d.category === "music" && options.libraryCategory === "music") {
                const pa =
                  old.pathArtist?.trim() ||
                  strictMusicFolderFieldsFromPath(d.path, d.fileName).pathArtist?.trim();
                if (pa) musicAffectedPathArtists.add(pa);
              }
            }
          } else if (catalogItemFieldsIncomplete(old)) {
            if (old.category === "music") {
              const pathFixed = repairMusicCatalogPathFields(old);
              if (pathFixed && !catalogItemFieldsIncomplete(pathFixed)) {
                preserved.set(key, pathFixed);
                stats.updated++;
                continue;
              }
            }
            if (old.category === "tv") {
              const pathFixed = repairTvCatalogPathFields(old);
              const workItem = pathFixed ?? old;
              const repaired = await tryRepairCatalogItemFromMetadataCache(
                workItem,
                working,
                storage
              );
              if (repaired) {
                preserved.set(key, repaired);
                stats.updated++;
                continue;
              }
              if (pathFixed) {
                preserved.set(key, pathFixed);
                stats.updated++;
                continue;
              }
            }
            const repaired = await tryRepairCatalogItemFromMetadataCache(
              old,
              working,
              storage
            );
            if (repaired) {
              preserved.set(key, repaired);
              stats.updated++;
            } else {
              toEnrich.push(d);
              stats.updated++;
              if (d.category === "music" && options.libraryCategory === "music") {
                const pa =
                  old.pathArtist?.trim() ||
                  strictMusicFolderFieldsFromPath(d.path, d.fileName).pathArtist?.trim();
                if (pa) musicAffectedPathArtists.add(pa);
              }
            }
          } else {
            preserved.set(key, old);
            stats.unchanged++;
          }
        } else if (oldStamp === null) {
          preserved.set(key, { ...old, contentStamp: stampNew });
          stats.stampMigrations++;
        } else {
          toEnrich.push(d);
          stats.updated++;
          if (d.category === "music" && options.libraryCategory === "music") {
            const pa =
              old.pathArtist?.trim() ||
              strictMusicFolderFieldsFromPath(d.path, d.fileName).pathArtist?.trim();
            if (pa) musicAffectedPathArtists.add(pa);
          }
        }
      }
    }

    for (const key of oldMap.keys()) {
      if (newByKey.has(key)) continue;
      if (renamedOldKeys.has(key)) continue;
      const oldIt = oldMap.get(key);
      if (oldIt == null) continue;
      if (scannedRootIdSet && !scannedRootIdSet.has(oldIt.root)) continue;
      if (
        scopedRoot != null &&
        scopedPrefix != null &&
        (oldIt.root !== scopedRoot ||
          !catalogPathUnderScopePrefix(oldIt.path, scopedPrefix))
      ) {
        continue;
      }
      /** Do not drop rows for roots we never connected to (VPN/DNS/auth outage). */
      if (!walkedRootIds.has(oldIt.root)) continue;
      const rootEntry = working.find((e) => e.id === oldIt.root);
      if (rootEntry) {
        try {
          const target = libraryPathToTargetEntry(rootEntry, oldIt.path);
          await storage.stat(target);
          /** Exists on disk but missing from discover — re-enrich instead of dropping. */
          toEnrich.push(catalogItemToDiscovered(oldIt));
          stats.updated++;
          continue;
        } catch {
          const { findParentFolderRenameCandidates } = await import(
            "./library-path-disk-sync.js"
          );
          const candidates = await findParentFolderRenameCandidates(
            storage,
            rootEntry,
            oldIt.path,
            oldIt
          );
          if (candidates.length === 1) {
            const c = candidates[0]!;
            try {
              await migrateRenameSideEffectsOnly(
                oldIt.root,
                oldIt.path,
                c.rel,
                c.fileName
              );
              const newKey = catalogItemKey(oldIt.root, c.rel);
              preserved.set(newKey, {
                ...oldIt,
                path: c.rel,
                fileName: c.fileName,
              });
              renameMigratedKeys.add(newKey);
              stats.updated++;
              continue;
            } catch {
              /* fall through to remove */
            }
          }
        }
      }
      stats.removed++;
    }

    const noopCore =
      toEnrich.length === 0 &&
      stats.removed === 0 &&
      stats.stampMigrations === 0;

    if (noopCore && existing) {
      const tvPathRepair = repairTvCatalogItems(existing.items);
      if (tvPathRepair.changed > 0) {
        const nextRev = (existing.catalogRevision ?? 0) + 1;
        const repairedPayload: CatalogPayload = {
          ...existing,
          items: tvPathRepair.items,
          itemCount: tvPathRepair.items.length,
          catalogRevision: nextRev,
          generatedAt: new Date().toISOString(),
        };
        await persistCatalogPayload(repairedPayload);
        stats.updated += tvPathRepair.changed;
        updateCatalogStatus({
          running: false,
          phase: "done",
          currentPath: null,
          currentFile: null,
          ...(options.libraryCategory != null ? { categoryRefresh: null } : {}),
        });
        console.log(
          `[Home Cinema] Library catalog reconcile: TV path repair only (+${tvPathRepair.changed} row(s)).`
        );
        return { payload: repairedPayload, stats, noop: false };
      }
      updateCatalogStatus({
        running: false,
        phase: "done",
        currentPath: null,
        currentFile: null,
        ...(options.libraryCategory != null ? { categoryRefresh: null } : {}),
      });
      console.log(
        `[Home Cinema] Library catalog reconcile: no changes (${stats.unchanged} item(s) unchanged).`
      );
      return { payload: existing, stats, noop: true };
    }

    const noop = noopCore;

    if (toEnrich.length > 0) {
      console.log(
        `[Home Cinema] reconcile: enriching ${toEnrich.length} item(s)…`
      );
    }
    const _enrichT0 = Date.now();
    const enrichedSlice =
      toEnrich.length > 0
        ? await enrichItems(storage, working, toEnrich, {
            refreshMetadata: options.refreshMetadata === true,
            backgroundFilenameMetadataGuard: true,
            catalogPayloadForAutomation: existing ?? {
              version: 3,
              generatedAt: new Date().toISOString(),
              itemCount: 0,
              items: [],
              catalogRevision: 0,
            },
          })
        : [];

    if (toEnrich.length > 0) {
      console.log(
        `[Home Cinema] reconcile: enrichment done in ${Date.now() - _enrichT0}ms`
      );
      updateCatalogStatus({
        phase: "write",
        statusDetail: `Saving catalog after reconcile (${toEnrich.length} updated file(s))…`,
        currentPath: null,
        currentFile: null,
      });
    }

    if (options.libraryCategory === "music") {
      for (let i = 0; i < toEnrich.length; i++) {
        if (toEnrich[i]!.category !== "music") continue;
        const pa = enrichedSlice[i]?.pathArtist?.trim();
        if (pa) musicAffectedPathArtists.add(pa);
      }
    }

    const enrichedByKey = new Map<string, CatalogItem>();
    const ingestedNow = new Date().toISOString();
    for (let i = 0; i < toEnrich.length; i++) {
      const key = catalogItemKey(toEnrich[i]!.root, toEnrich[i]!.path);
      const enriched = enrichedSlice[i]!;
      enrichedByKey.set(
        key,
        newlyAddedKeys.has(key) && !(enriched.ingestedAt ?? "").trim()
          ? { ...enriched, ingestedAt: ingestedNow }
          : enriched,
      );
    }

    const sortedDiscover = [...discovered].sort((a, b) => {
      if (a.root !== b.root) return a.root - b.root;
      return a.path.localeCompare(b.path, undefined, { sensitivity: "base" });
    });

    const finalItems: CatalogItem[] = [];
    for (const d of sortedDiscover) {
      const key = catalogItemKey(d.root, d.path);
      const hit = enrichedByKey.get(key);
      if (hit) finalItems.push(hit);
      else {
        const pr = preserved.get(key);
        if (pr) finalItems.push(pr);
      }
    }

    let mergedItems = finalItems;
    if (existing?.items?.length) {
      const inFinal = new Set(
        finalItems.map((it) => catalogItemKey(it.root, it.path))
      );
      const carry: CatalogItem[] = [];
      for (const it of existing.items) {
        const k = catalogItemKey(it.root, it.path);
        if (inFinal.has(k)) continue;
        if (scannedRootIdSet != null) {
          if (!scannedRootIdSet.has(it.root)) {
            carry.push(it);
          } else if (
            scopedRoot != null &&
            scopedPrefix != null &&
            it.root === scopedRoot &&
            !catalogPathUnderScopePrefix(it.path, scopedPrefix)
          ) {
            /** Scoped music walk: keep rows on this root outside the artist prefix. */
            carry.push(it);
          }
        } else if (!walkedRootIds.has(it.root)) {
          carry.push(it);
        }
      }
      if (carry.length > 0) {
        mergedItems = [...finalItems, ...carry];
        mergedItems.sort(compareCatalogItems);
      }
    }

    const tvPathRepair = repairTvCatalogItems(mergedItems);
    if (tvPathRepair.changed > 0) {
      mergedItems = tvPathRepair.items;
      stats.updated += tvPathRepair.changed;
    }

    const prevRev = existing?.catalogRevision ?? 0;
    const nextRev = prevRev + 1;
    const payload: CatalogPayload = {
      version: 3,
      generatedAt: new Date().toISOString(),
      itemCount: mergedItems.length,
      items: mergedItems,
      scanWarnings: scanWarnings.length ? scanWarnings.slice(0, 80) : undefined,
      catalogRevision: nextRev,
    };
    await persistCatalogPayload(payload);
    const affectedArtists = [...musicAffectedPathArtists];
    if (
      options.libraryCategory === "music" &&
      affectedArtists.length > 0 &&
      (await isMusicLocalPassComplete(mergedItems))
    ) {
      console.log(
        `[Home Cinema] Music reconcile: scoped Pass 2 for ${affectedArtists.length} artist(s).`
      );
      updateCatalogStatus({
        running: true,
        phase: "music_remote",
        categoryRefresh: "music",
        totalToEnrich: affectedArtists.length,
        enrichedCount: 0,
        statusDetail: `Pass 2: MusicBrainz enrichment for ${affectedArtists.length} artist(s)…`,
        currentPath: null,
        currentFile: null,
      });
      await runWithMetadataExternalFetchAllowed(() =>
        executeScopedMusicRemotePass(
          {
            storage,
            roots: working,
            scanWarnings,
            pathArtists: affectedArtists,
          },
          buildMusicScanCallbacks(existing ?? emptyCatalogPayload(), scanWarnings)
        )
      );
    }
    updateCatalogStatus({
      running: false,
      phase: "done",
      currentPath: null,
      currentFile: null,
      ...(options.libraryCategory != null ? { categoryRefresh: null } : {}),
    });
    console.log(
      `[Home Cinema] Library catalog reconcile: revision ${nextRev} (+${stats.added} ~${stats.updated} −${stats.removed} stampMigr ${stats.stampMigrations}).`
    );
    void hydratePatchPostersAndMerge(mergedItems).catch((e) =>
      console.warn(
        "[Home Cinema] Library catalog reconcile poster hydrate:",
        formatUnknownError(e)
      )
    );
    if (
      options.mutationPriority !== "interactive" &&
      toEnrich.some((d) => d.category === "tv")
    ) {
      const tvKeys = new Set(
        toEnrich
          .filter((d) => d.category === "tv")
          .map((d) => catalogItemKey(d.root, d.path))
      );
      const tvCandidates = mergedItems.filter((it) =>
        tvKeys.has(catalogItemKey(it.root, it.path))
      );
      if (tvCandidates.length > 0) {
        void import("./metadata-translate-idle.js")
          .then(({ runIdleTvTranslationPass }) =>
            runIdleTvTranslationPass(working, tvCandidates)
          )
          .catch((e) =>
            console.warn(
              "[Home Cinema] idle TV translate pass:",
              formatUnknownError(e)
            )
          );
      }
      const videoCandidates = mergedItems.filter(
        (it) => it.category === "movie" || it.category === "tv"
      );
      if (videoCandidates.length > 0) {
        void import("./metadata-picture-bounds-idle.js")
          .then(({ runIdlePictureBoundsPass }) =>
            runIdlePictureBoundsPass(storage, working, videoCandidates)
          )
          .catch((e) =>
            console.warn(
              "[Home Cinema] idle picture bounds pass:",
              formatUnknownError(e)
            )
          );
      }
    }
    return {
      payload,
      stats,
      noop: false,
      ...(affectedArtists.length > 0
        ? { musicAffectedPathArtists: affectedArtists }
        : {}),
    };
  } catch (e) {
    if (e instanceof Error && e.message === "catalog_cancelled") {
      markCatalogCancelledUnlessInteractiveRefreshQueued();
      throw e;
    }
    updateCatalogStatus({
      running: false,
      phase: "error",
      error: formatUnknownError(e),
      currentPath: null,
      currentFile: null,
    });
    throw e;
  }
}

async function refreshStaleCatalogMetadataLocked(
  storage: LibraryStoragePool,
  roots: LibraryRootEntry[]
): Promise<{
  noop: boolean;
  refreshedCount?: number;
  catalogRevision?: number;
}> {
  const existing = await readCatalogPayloadFromDisk();
  if (!existing?.items?.length) {
    return { noop: true };
  }

  const pathRepair = repairMusicCatalogItems(existing.items);
  if (pathRepair.changed > 0) {
    const repairRev = (existing.catalogRevision ?? 0) + 1;
    await persistCatalogPayload({
      version: 3,
      generatedAt: new Date().toISOString(),
      itemCount: pathRepair.items.length,
      items: pathRepair.items,
      scanWarnings: existing.scanWarnings,
      catalogRevision: repairRev,
    });
    existing.items = pathRepair.items;
    existing.catalogRevision = repairRev;
    console.log(
      `[Home Cinema] Library catalog metadata refresh: repaired ${pathRepair.changed} music row(s) from folder paths (no API).`
    );
  }

  const tvPathRepair = repairTvCatalogItems(existing.items);
  if (tvPathRepair.changed > 0) {
    const repairRev = (existing.catalogRevision ?? 0) + 1;
    await persistCatalogPayload({
      version: 3,
      generatedAt: new Date().toISOString(),
      itemCount: tvPathRepair.items.length,
      items: tvPathRepair.items,
      scanWarnings: existing.scanWarnings,
      catalogRevision: repairRev,
    });
    existing.items = tvPathRepair.items;
    existing.catalogRevision = repairRev;
    console.log(
      `[Home Cinema] Library catalog metadata refresh: repaired ${tvPathRepair.changed} TV row(s) from folder paths (no API).`
    );
  }

  const musicPassComplete = await isMusicLocalPassComplete(existing.items);

  updateCatalogStatus({
    running: true,
    phase: "enrich",
    categoryRefresh: null,
    startedAt: new Date().toISOString(),
    updatedAt: new Date().toISOString(),
    rootLabel: null,
    currentPath: null,
    currentFile: null,
    discoveredCount: null,
    enrichedCount: null,
    totalToEnrich: null,
    statusDetail: "Probing video resolution…",
    error: null,
  });

  const scanWarningsEarly: string[] = [];
  const { working: rootsForResolution } = await verifyLibraryRootsForCatalog(
    storage,
    roots,
    scanWarningsEarly,
    false
  );

  let resolutionBackfilled = 0;
  try {
    const onProgress = (p: { done: number; total: number }) => {
      updateCatalogStatus({
        phase: "enrich",
        statusDetail: `Probing video resolution (${p.done}/${p.total})…`,
        rootLabel: null,
        currentPath: null,
        currentFile: null,
        discoveredCount: null,
      });
    };
    for (const cat of ["movie", "tv"] as const) {
      resolutionBackfilled += await backfillCategoryVideoHeights(
        storage,
        rootsForResolution,
        cat,
        existing.items,
        onProgress
      );
    }
    if (resolutionBackfilled > 0) {
      const reloaded = await readCatalogPayloadFromDisk();
      if (reloaded?.items) {
        existing.items = reloaded.items;
        existing.catalogRevision = reloaded.catalogRevision;
      }
      console.log(
        `[Home Cinema] Backfilled video resolution for ${resolutionBackfilled} item(s).`
      );
    }
  } catch (e) {
    console.warn(
      "[Home Cinema] Video resolution backfill failed:",
      formatUnknownError(e)
    );
  }

  void (async () => {
    try {
      const onBoundsProgress = (p: { done: number; total: number }) => {
        updateCatalogStatus({
          phase: "enrich",
          statusDetail: `Detecting picture bounds (${p.done}/${p.total})…`,
          rootLabel: null,
          currentPath: null,
          currentFile: null,
          discoveredCount: null,
        });
      };
      let count = 0;
      for (const cat of ["movie", "tv"] as const) {
        count += await backfillCategoryPictureBounds(
          storage,
          rootsForResolution,
          cat,
          existing.items,
          onBoundsProgress
        );
      }
      if (count > 0) {
        console.log(
          `[Home Cinema] Backfilled picture bounds for ${count} item(s).`
        );
      }
    } catch (e) {
      console.warn(
        "[Home Cinema] Picture bounds backfill failed:",
        formatUnknownError(e)
      );
    }
  })();

  let stale = await collectStaleCatalogItems(existing.items);
  if (musicPassComplete) {
    const before = stale.length;
    stale = stale.filter((it) => it.category !== "music");
    const skipped = before - stale.length;
    if (skipped > 0) {
      console.log(
        `[Home Cinema] Library catalog metadata refresh: skipping ${skipped} music row(s) (Pass 1 complete — use Music scan for enrichment).`
      );
    }
  }
  if (stale.length === 0) {
    updateCatalogStatus({
      running: false,
      phase: "idle",
      currentPath: null,
      currentFile: null,
      statusDetail: null,
    });
    if (resolutionBackfilled > 0) {
      console.log(
        `[Home Cinema] Library catalog metadata refresh: probe backfill only (resolution=${resolutionBackfilled}, schema v${SMB_META_SCHEMA_VERSION}).`
      );
      return {
        noop: false,
        refreshedCount: resolutionBackfilled,
        catalogRevision: existing.catalogRevision,
      };
    }
    console.log(
      `[Home Cinema] Library catalog metadata refresh: nothing stale (schema v${SMB_META_SCHEMA_VERSION}).`
    );
    return { noop: true };
  }

  updateCatalogStatus({
    running: true,
    phase: "enrich",
    categoryRefresh: null,
    startedAt: new Date().toISOString(),
    updatedAt: new Date().toISOString(),
    rootLabel: null,
    currentPath: null,
    currentFile: null,
    discoveredCount: null,
    enrichedCount: null,
    totalToEnrich: null,
    statusDetail: `Library-wide stale metadata refresh (${stale.length} item(s))…`,
    error: null,
  });

  try {
    const scanWarnings: string[] = [...scanWarningsEarly];
    const working = rootsForResolution;

    const repairedByKey = new Map<string, CatalogItem>();
    const needsApi: CatalogItem[] = [];
    for (const it of stale) {
      const repaired = await tryRepairCatalogItemFromMetadataCache(
        it,
        working,
        storage
      );
      const k = catalogItemKey(it.root, it.path);
      if (repaired) repairedByKey.set(k, repaired);
      else needsApi.push(it);
    }
    if (repairedByKey.size > 0) {
      const repairedItems = existing.items.map((it) => {
        const k = catalogItemKey(it.root, it.path);
        return repairedByKey.get(k) ?? it;
      });
      const repairRev = (existing.catalogRevision ?? 0) + 1;
      await persistCatalogPayload({
        version: 3,
        generatedAt: new Date().toISOString(),
        itemCount: repairedItems.length,
        items: repairedItems,
        scanWarnings: existing.scanWarnings,
        catalogRevision: repairRev,
      });
      existing.items = repairedItems;
      existing.catalogRevision = repairRev;
      console.log(
        `[Home Cinema] Library catalog metadata refresh: repaired ${repairedByKey.size} row(s) from on-disk cache (no API).`
      );
    }
    if (needsApi.length === 0) {
      updateCatalogStatus({
        running: false,
        phase: "done",
        currentPath: null,
        currentFile: null,
      });
      return {
        noop: repairedByKey.size === 0,
        refreshedCount: repairedByKey.size,
        catalogRevision: existing.catalogRevision,
      };
    }
    stale = needsApi;
    const toDiscover = stale.map(catalogItemToDiscovered);

    const existingIndexByKey = new Map<string, number>();
    for (let i = 0; i < existing.items.length; i++) {
      const it = existing.items[i]!;
      existingIndexByKey.set(catalogItemKey(it.root, it.path), i);
    }
    const checkpointItems: CatalogItem[] = [...existing.items];
    const prevRev = existing.catalogRevision ?? 0;
    let nextRev = prevRev + 1;
    let lastCheckpointAt = 0;
    let persistChain: Promise<void> = Promise.resolve();
    let checkpointDirty = false;
    let sinceCheckpoint = 0;
    /** Mixed-category stale pass: checkpoint often enough for live UI without thrashing disk. */
    const checkpointMinItems = 15;
    const checkpointMinMs = 2000;

    const maybeCheckpoint = async (force: boolean) => {
      const now = Date.now();
      if (!checkpointDirty) return;
      if (
        !force &&
        sinceCheckpoint < checkpointMinItems &&
        now - lastCheckpointAt < checkpointMinMs
      ) {
        return;
      }
      lastCheckpointAt = now;
      checkpointDirty = false;
      sinceCheckpoint = 0;
      const payload: CatalogPayload = {
        version: 3,
        generatedAt: new Date().toISOString(),
        itemCount: checkpointItems.length,
        items: [...checkpointItems].sort(compareCatalogItems),
        scanWarnings: mergeScanWarningsAfterRootResolve(
          existing.scanWarnings,
          scanWarnings
        ),
        catalogRevision: nextRev++,
      };
      persistChain = persistChain.then(() => persistCatalogPayload(payload));
      await persistChain;
    };

    updateCatalogStatus({
      phase: "enrich",
      enrichedCount: 0,
      totalToEnrich: toDiscover.length,
    });

    const enrichedSlice = await enrichItems(storage, working, toDiscover, {
      refreshMetadata: true,
      concurrencyMode: "blocking",
      onItemEnriched: async (_idx, item) => {
        const k = catalogItemKey(item.root, item.path);
        const at = existingIndexByKey.get(k);
        if (at != null) {
          checkpointItems[at] = item;
        } else {
          checkpointItems.push(item);
          existingIndexByKey.set(k, checkpointItems.length - 1);
        }
        checkpointDirty = true;
        sinceCheckpoint++;
        try {
          await maybeCheckpoint(false);
        } catch {
          /* ignore checkpoint failures */
        }
      },
    });
    updateCatalogStatus({
      phase: "write",
      statusDetail: `Saving catalog after metadata refresh (${stale.length} item(s))…`,
      currentPath: null,
      currentFile: null,
    });
    checkpointDirty = true;
    console.log(
      `[Home Cinema] Library catalog metadata refresh: writing ${checkpointItems.length} catalog row(s) to disk…`
    );
    await maybeCheckpoint(true);

    const savedRev = nextRev - 1;
    updateCatalogStatus({
      running: false,
      phase: "done",
      categoryRefresh: null,
      statusDetail: null,
      currentPath: null,
      currentFile: null,
    });
    console.log(
      `[Home Cinema] Library catalog metadata refresh: ${stale.length} item(s) → revision ${savedRev}.`
    );
    void hydratePatchPostersAndMerge(checkpointItems).catch((e) =>
      console.warn(
        "[Home Cinema] Library catalog metadata refresh poster hydrate:",
        formatUnknownError(e)
      )
    );
    return {
      noop: false,
      refreshedCount: stale.length,
      catalogRevision: savedRev,
    };
  } catch (e) {
    if (e instanceof Error && e.message === "catalog_cancelled") {
      markCatalogCancelledUnlessInteractiveRefreshQueued();
      throw e;
    }
    updateCatalogStatus({
      running: false,
      phase: "error",
      error: formatUnknownError(e),
      currentPath: null,
      currentFile: null,
    });
    throw e;
  }
}

function buildMusicScanCallbacks(
  existing: CatalogPayload,
  scanWarnings: string[]
): MusicScanCallbacks {
  let memoryCatalog: CatalogPayload = existing;
  return {
    publishStatus: (patch) => updateCatalogStatus(patch),
    assertNotCancelled: throwIfCatalogCancelled,
    readCatalog: async () => memoryCatalog,
    persistCatalog: async (items, warnings, rev, metaPatch) => {
      console.log(
        `[Home Cinema] Music scan: writing catalog checkpoint (rev ${rev}, ${items.length} row(s))…`
      );
      const payload: CatalogPayload = {
        version: 3,
        generatedAt: new Date().toISOString(),
        itemCount: items.length,
        items: [...items].sort(compareCatalogItems),
        scanWarnings: mergeScanWarningsAfterRootResolve(
          existing.scanWarnings,
          warnings
        ),
        catalogRevision: rev,
      };
      await persistCatalogPayload(payload, metaPatch);
      memoryCatalog = payload;
      invalidateCatalogMetaReadCache();
      console.log(`[Home Cinema] Music scan: catalog checkpoint saved (rev ${rev}).`);
    },
    onArtistCheckpoint: () => {},
    readMusicLocalPassComplete: () => isMusicLocalPassComplete(),
  };
}

export async function runMusicLibraryScanLocked(
  storage: LibraryStoragePool,
  roots: LibraryRootEntry[],
  options: {
    mode?: MusicScanMode;
    scopePaths?: string[];
    forcePurge?: boolean;
  } = {}
): Promise<{
  noop: boolean;
  refreshedCount?: number;
  catalogRevision?: number;
}> {
  const existing =
    (await readCatalogPayloadFromDisk()) ?? emptyCatalogPayload();
  const scanWarnings: string[] = [];
  const { working, failedRoots } = await verifyLibraryRootsForCatalog(
    storage,
    roots,
    scanWarnings,
    false
  );

  const passComplete = await isMusicLocalPassComplete(existing.items);
  const mode = options.mode ?? "smart";
  console.log(
    `[Home Cinema] Music library scan running (mode=${mode}, pass1Complete=${passComplete}, tracks=${existing.items.filter((it) => it.category === "music").length}).`
  );

  const scopeItemKeysFromPaths =
    options.scopePaths && options.scopePaths.length > 0
      ? new Set(
          options.scopePaths.flatMap((p) => {
            const parts = p.split(":");
            if (parts.length >= 2) {
              const root = Math.floor(Number(parts[0]));
              const rel = parts.slice(1).join(":");
              if (Number.isFinite(root) && rel) {
                return [catalogItemKey(root, rel)];
              }
            }
            const matches = existing.items.filter(
              (it) => it.category === "music" && it.path === p
            );
            return matches.map((it) => catalogItemKey(it.root, it.path));
          })
        )
      : undefined;

  const scopedLocalOnly =
    mode === "local" &&
    scopeItemKeysFromPaths != null &&
    scopeItemKeysFromPaths.size > 0;

  const needsDiscover =
    !scopedLocalOnly &&
    (mode === "local" ||
      mode === "full" ||
      (mode === "smart" && !passComplete));

  let musicTracks: Array<Discovered & { category: "music" }> | undefined;
  if (scopedLocalOnly) {
    musicTracks = existing.items
      .filter(
        (it) =>
          it.category === "music" &&
          scopeItemKeysFromPaths!.has(catalogItemKey(it.root, it.path))
      )
      .map((it) => ({
        root: it.root,
        path: it.path,
        fileName: it.fileName,
        fileSize: undefined,
        category: "music" as const,
      }));
    updateCatalogStatus({
      running: true,
      phase: "music_local",
      categoryRefresh: "music",
      statusDetail: `Pass 1 (local): ${musicTracks.length} track(s)`,
    });
  } else if (needsDiscover) {
    updateCatalogStatus({
      running: true,
      phase: "discover",
      categoryRefresh: "music",
      discoveredCount: 0,
      statusDetail: "Discovering music files on NAS…",
    });
    const discovered = await discoverAll(
      storage,
      working,
      failedRoots,
      scanWarnings,
      catalogMaxDepth(),
      catalogMaxFiles(),
      false
    );
    musicTracks = discovered
      .filter((d) => d.category === "music")
      .map((d) => ({ ...d, category: "music" as const }));
    if (strictMediaSilosEnabled()) {
      scanWarnings.unshift(
        "SMB_STRICT_MEDIA_SILOS=1: only files under Movies/, TV Shows/, Music/, or Music Videos/ (or /music/ paths) are cataloged."
      );
    }
    if (musicTracks.length === 0 && !passComplete) {
      const purged = existing.items.filter((it) => it.category !== "music");
      const rev = (existing.catalogRevision ?? 0) + 1;
      await persistCatalogPayload({
        version: 3,
        generatedAt: new Date().toISOString(),
        itemCount: purged.length,
        items: purged,
        scanWarnings: mergeScanWarningsAfterRootResolve(
          existing.scanWarnings,
          scanWarnings
        ),
        catalogRevision: rev,
      });
      updateCatalogStatus({
        running: false,
        phase: "done",
        categoryRefresh: null,
        statusDetail: null,
      });
      return { noop: true };
    }
  } else {
    updateCatalogStatus({
      running: true,
      phase: "music_remote",
      categoryRefresh: "music",
      statusDetail: "MusicBrainz enrichment…",
    });
  }

  const scanResult = await executeMusicLibraryScan(
    {
      storage,
      roots: working,
      musicTracks,
      scanWarnings,
      mode,
      forcePurge: options.forcePurge === true,
      scopeItemKeys: scopeItemKeysFromPaths,
    },
    buildMusicScanCallbacks(existing, scanWarnings)
  );

  const finalPayload = await readCatalogPayloadFromDisk();
  const finalItems = finalPayload?.items ?? [];
  await hydratePatchPostersAndMerge(finalItems, storage, working);

  updateCatalogStatus({
    running: false,
    phase: "done",
    categoryRefresh: null,
    statusDetail: null,
    currentPath: null,
    currentFile: null,
    musicSubPhase: null,
    subEnrichedCount: null,
    subTotalToEnrich: null,
    musicAlbumIndex: null,
    musicAlbumTotal: null,
    musicCurrentArtistMbid: null,
    musicCurrentArtistIndex: null,
    musicArtistsCompleted: null,
    savedCatalogRevision: null,
  });
  return {
    noop: false,
    refreshedCount: scanResult.itemCount,
    catalogRevision: scanResult.catalogRevision,
  };
}

async function refreshCatalogMetadataForCategoryLocked(
  storage: LibraryStoragePool,
  roots: LibraryRootEntry[],
  catalogCategory: CatalogCategory
): Promise<{
  noop: boolean;
  refreshedCount?: number;
  catalogRevision?: number;
  deferredForUserSession?: boolean;
}> {
  return refreshCatalogMetadataForCategoryLockedInner(
    storage,
    roots,
    catalogCategory
  );
}

async function refreshCatalogMetadataForCategoryLockedInner(
  storage: LibraryStoragePool,
  roots: LibraryRootEntry[],
  catalogCategory: CatalogCategory
): Promise<{
  noop: boolean;
  refreshedCount?: number;
  catalogRevision?: number;
  deferredForUserSession?: boolean;
}> {
  resetUserCatalogCancelState();
  const existing =
    (await readCatalogPayloadFromDisk()) ?? emptyCatalogPayload();
  if (existing.items.length === 0 && catalogCategory !== "music_video") {
    updateCatalogStatus({
      running: false,
      phase: "done",
      categoryRefresh: null,
      statusDetail: null,
    });
    return { noop: true };
  }

  const targets =
    catalogCategory === "music_video"
      ? existing.items.filter(catalogItemIsMusicVideoPlacement)
      : existing.items.filter((it) => it.category === catalogCategory);
  if (catalogCategory !== "music_video" && targets.length === 0) {
    console.log(
      `[Home Cinema] Library catalog category metadata refresh (${catalogCategory}): no rows.`
    );
    updateCatalogStatus({
      running: false,
      phase: "done",
      categoryRefresh: null,
      statusDetail: null,
    });
    return { noop: true };
  }

  updateCatalogStatus({
    running: true,
    phase:
      catalogCategory === "music"
        ? "music_local"
        : catalogCategory === "music_video"
          ? "discover"
          : "enrich",
    categoryRefresh: catalogCategory,
    startedAt: new Date().toISOString(),
    updatedAt: new Date().toISOString(),
    rootLabel: null,
    currentPath: null,
    currentFile: null,
    discoveredCount: null,
    enrichedCount: 0,
    totalToEnrich: null,
    statusDetail:
      catalogCategory === "music"
        ? `Music library scan starting…`
        : `${catalogCategory}: metadata refresh starting…`,
    error: null,
  });
  console.log(
    `[Home Cinema] Library catalog category metadata refresh (${catalogCategory}): starting (${targets.length} item(s)).`
  );

  try {
    const scanWarnings: string[] = [];
    const { working, failedRoots } = await verifyLibraryRootsForCatalog(
      storage,
      roots,
      scanWarnings,
      false
    );

    if (catalogCategory === "movie" || catalogCategory === "tv") {
      publishCategoryResolutionBackfillProgress(catalogCategory, 0, 0);
      try {
        const resolutionCount = await backfillCategoryVideoHeights(
          storage,
          working,
          catalogCategory,
          targets,
          (p) => {
            publishCategoryResolutionBackfillProgress(
              catalogCategory,
              p.done,
              p.total
            );
          }
        );
        if (resolutionCount > 0) {
          const reloaded = await readCatalogPayloadFromDisk();
          if (reloaded?.items) {
            existing.items = reloaded.items;
            existing.catalogRevision = reloaded.catalogRevision;
            const reloadedTargets = existing.items.filter(
              (it) => it.category === catalogCategory
            );
            targets.splice(0, targets.length, ...reloadedTargets);
          }
          console.log(
            `[Home Cinema] Backfilled video resolution for ${resolutionCount} ${catalogCategory} item(s).`
          );
        }
      } catch (e) {
        console.warn(
          "[Home Cinema] Video resolution backfill failed:",
          formatUnknownError(e)
        );
      }
      try {
        const boundsCount = await backfillCategoryPictureBounds(
          storage,
          working,
          catalogCategory,
          targets,
          (p) => {
            updateCatalogStatus({
              statusDetail: `Detecting picture bounds (${p.done}/${p.total})…`,
            });
          }
        );
        if (boundsCount > 0) {
          const reloaded = await readCatalogPayloadFromDisk();
          if (reloaded?.items) {
            existing.items = reloaded.items;
            existing.catalogRevision = reloaded.catalogRevision;
            const reloadedTargets = existing.items.filter(
              (it) => it.category === catalogCategory
            );
            targets.splice(0, targets.length, ...reloadedTargets);
          }
          console.log(
            `[Home Cinema] Backfilled picture bounds for ${boundsCount} ${catalogCategory} item(s).`
          );
        }
      } catch (e) {
        console.warn(
          "[Home Cinema] Picture bounds backfill failed:",
          formatUnknownError(e)
        );
      }
    }

    let toDiscover: Discovered[];
    if (catalogCategory === "music_video") {
      updateCatalogStatus({ phase: "discover", discoveredCount: 0 });
      let discoverRoots: LibraryRootEntry[];
      if (configuredMusicVideoLibrarySmbScanEnabled()) {
        const sel = selectMusicVideoDiscoverRoots(working);
        discoverRoots = sel.roots;
        if (sel.scanWarning) scanWarnings.push(sel.scanWarning);
      } else {
        const tagged = working.filter((e) => e.libraryCategory === "music_video");
        discoverRoots = tagged.length > 0 ? tagged : working;
      }
      /** Full multi-root walk would publish every silo's paths — misleading during MV-only refresh UI. */
      const publishDiscoverPathsInStatus = !(
        discoverRoots.length === working.length && working.length > 1
      );
      const discovered = await discoverAll(
        storage,
        discoverRoots,
        failedRoots,
        scanWarnings,
        catalogMaxDepth(),
        catalogMaxFiles(),
        publishDiscoverPathsInStatus
      );
      const mvFromDisk = discovered.filter((d) => d.category === "music_video");
      const byKey = new Map<string, Discovered>();
      for (const t of targets) {
        byKey.set(catalogItemKey(t.root, t.path), catalogItemToDiscovered(t));
      }
      for (const d of mvFromDisk) {
        byKey.set(catalogItemKey(d.root, d.path), d);
      }
      toDiscover = [...byKey.values()];
      if (toDiscover.length === 0) {
        console.log(
          "[Home Cinema] Library catalog category metadata refresh (music_video): no rows on disk or in catalog."
        );
        updateCatalogStatus({
          running: false,
          phase: "done",
          categoryRefresh: null,
          statusDetail: null,
          currentPath: null,
          currentFile: null,
        });
        return { noop: true };
      }
      if (strictMediaSilosEnabled()) {
        scanWarnings.unshift(
          "SMB_STRICT_MEDIA_SILOS=1: only files under Movies/, TV Shows/, Music/, or Music Videos/ (or /music/ paths) are cataloged."
        );
      }
    } else if (catalogCategory === "music") {
      toDiscover = [];
    } else if (catalogCategory === "movie" || catalogCategory === "tv") {
      updateCatalogStatus({ phase: "discover", discoveredCount: 0 });
      const discoverRoots = working.filter(
        (e) => effectiveLibraryCategory(e) === catalogCategory
      );
      if (discoverRoots.length === 0) {
        console.log(
          `[Home Cinema] Library catalog category metadata refresh (${catalogCategory}): no library roots for category — skipping filesystem discover.`
        );
        toDiscover = targets.map(catalogItemToDiscovered);
      } else {
        const discovered = await discoverAll(
          storage,
          discoverRoots,
          failedRoots,
          scanWarnings,
          catalogMaxDepth(),
          catalogMaxFiles(),
          true
        );
        const fromDisk = discovered.filter((d) => d.category === catalogCategory);
        const byKey = new Map<string, Discovered>();
        for (const t of targets) {
          byKey.set(catalogItemKey(t.root, t.path), catalogItemToDiscovered(t));
        }
        for (const d of fromDisk) {
          byKey.set(catalogItemKey(d.root, d.path), d);
        }
        toDiscover = [...byKey.values()];
      }
      if (strictMediaSilosEnabled()) {
        scanWarnings.unshift(
          "SMB_STRICT_MEDIA_SILOS=1: only files under Movies/, TV Shows/, Music/, or Music Videos/ (or /music/ paths) are cataloged."
        );
      }
    } else {
      toDiscover = targets.map(catalogItemToDiscovered);
    }

    if (catalogCategory === "music") {
      console.log("[Home Cinema] Music library refresh (smart scan modes).");
      return runMusicLibraryScanLocked(storage, roots, { mode: "smart" });
    }

    updateCatalogStatus({
      phase: "enrich",
      enrichedCount: 0,
      totalToEnrich: toDiscover.length,
    });

    const existingIndexByKey = new Map<string, number>();
    for (let i = 0; i < existing.items.length; i++) {
      const it = existing.items[i]!;
      existingIndexByKey.set(catalogItemKey(it.root, it.path), i);
    }
    const checkpointItems: CatalogItem[] = [...existing.items];
    const prevRev = existing.catalogRevision ?? 0;
    let nextRev = prevRev + 1;
    let lastPersistedRevision: number | null = prevRev > 0 ? prevRev : null;
    let lastCheckpointAt = 0;
    let persistChain: Promise<void> = Promise.resolve();
    let checkpointDirty = false;
    let sinceCheckpoint = 0;
    const checkpointMinItems = catalogCategory === "music_video" ? 12 : 50;
    const checkpointMinMs = catalogCategory === "music_video" ? 2000 : 5000;

    const maybeCheckpoint = async (force: boolean): Promise<number | null> => {
      const now = Date.now();
      if (!checkpointDirty) return force ? lastPersistedRevision : null;
      if (
        !force &&
        sinceCheckpoint < checkpointMinItems &&
        now - lastCheckpointAt < checkpointMinMs
      ) {
        return null;
      }
      const rev = nextRev++;
      const payload: CatalogPayload = {
        version: 3,
        generatedAt: new Date().toISOString(),
        itemCount: checkpointItems.length,
        items: [...checkpointItems].sort(compareCatalogItems),
        scanWarnings: mergeScanWarningsAfterRootResolve(
          existing.scanWarnings,
          scanWarnings
        ),
        catalogRevision: rev,
      };
      try {
        persistChain = persistChain.then(() => persistCatalogPayload(payload));
        await persistChain;
        lastCheckpointAt = now;
        checkpointDirty = false;
        sinceCheckpoint = 0;
        lastPersistedRevision = rev;
        return rev;
      } catch (e) {
        if (force) throw e;
        console.warn(
          "[Home Cinema] Library catalog checkpoint persist failed:",
          formatUnknownError(e)
        );
        return null;
      }
    };

    const repairArtistCheckpointItemsFromCache = async (
      artistPaths: ReadonlySet<string>
    ): Promise<void> => {
      for (let i = 0; i < checkpointItems.length; i++) {
        const it = checkpointItems[i]!;
        if (it.category !== "music") continue;
        if (!artistPaths.has(catalogItemKey(it.root, it.path))) continue;
        const repaired = await tryRepairCatalogItemFromMetadataCache(it);
        if (repaired) {
          checkpointItems[i] = repaired;
          checkpointDirty = true;
        }
      }
    };

    const onCategoryRefreshItem = async (_idx: number, item: CatalogItem) => {
      const k = catalogItemKey(item.root, item.path);
      const at = existingIndexByKey.get(k);
      if (at != null) {
        checkpointItems[at] = item;
      } else {
        checkpointItems.push(item);
        existingIndexByKey.set(k, checkpointItems.length - 1);
      }
      checkpointDirty = true;
      sinceCheckpoint++;
      try {
        await maybeCheckpoint(false);
      } catch {
        /* non-forced checkpoint failures are retried on next item */
      }
    };

    const existingByKey = new Map(
      existing.items.map((it) => [catalogItemKey(it.root, it.path), it] as const)
    );

    const enrichedSlice = await enrichItems(storage, working, toDiscover, {
      refreshMetadata: true,
      siloRefresh: catalogCategory,
      concurrencyMode: "blocking",
      onItemEnriched: onCategoryRefreshItem,
      existingByKey,
    });
    // Late checkpoint persists must not overwrite the final payload written below.
    await persistChain;
    const enrichedByKey = new Map<string, CatalogItem>();
    for (let i = 0; i < toDiscover.length; i++) {
      enrichedByKey.set(
        catalogItemKey(toDiscover[i]!.root, toDiscover[i]!.path),
        enrichedSlice[i]!
      );
    }

    const existingKeys = new Set(
      existing.items.map((it) => catalogItemKey(it.root, it.path))
    );
    const finalItems = [
      ...existing.items.map((it) => {
        const k = catalogItemKey(it.root, it.path);
        return enrichedByKey.get(k) ?? it;
      }),
      ...[...enrichedByKey.entries()]
        .filter(([k]) => !existingKeys.has(k))
        .map(([, v]) => v),
    ].sort(compareCatalogItems);

    if (catalogCategory === "movie" || catalogCategory === "tv") {
      const fileSizeByKey = new Map<string, number>();
      for (const d of toDiscover) {
        if (typeof d.fileSize === "number" && Number.isFinite(d.fileSize)) {
          fileSizeByKey.set(catalogItemKey(d.root, d.path), d.fileSize);
        }
      }
      const { catalogItemNeedsVideoReprobe, probeVideoDimensions, applyProbedDimensionsToCatalogItem } =
        await import("./library-video-resolution.js");
      for (let i = 0; i < finalItems.length; i++) {
        const it = finalItems[i]!;
        if (it.category !== catalogCategory) continue;
        const discoveredSize = fileSizeByKey.get(catalogItemKey(it.root, it.path));
        if (!catalogItemNeedsVideoReprobe(it, discoveredSize)) continue;
        const entry = working.find((r) => r.id === it.root);
        if (!entry) continue;
        try {
          const dims = await probeVideoDimensions(storage, entry, it.path);
          if (dims.videoHeight == null && dims.videoWidth == null) continue;
          let patched = applyProbedDimensionsToCatalogItem(it, dims);
          if (discoveredSize != null && Number.isFinite(discoveredSize)) {
            const { contentStampFromFileSize } = await import(
              "./library-video-resolution.js"
            );
            patched = {
              ...patched,
              contentStamp: contentStampFromFileSize(discoveredSize),
            };
          }
          finalItems[i] = patched;
        } catch {
          /* skip failed probe */
        }
      }
    }

    const payload: CatalogPayload = {
      version: 3,
      generatedAt: new Date().toISOString(),
      itemCount: finalItems.length,
      items: finalItems,
      scanWarnings: mergeScanWarningsAfterRootResolve(
        existing.scanWarnings,
        scanWarnings
      ),
      catalogRevision: nextRev,
    };
    await persistCatalogPayload(payload);

    void hydratePatchPostersAndMerge(finalItems).catch((e) =>
      console.warn(
        "[Home Cinema] Library catalog category refresh poster hydrate:",
        formatUnknownError(e)
      )
    );

    updateCatalogStatus({
      running: false,
      phase: "done",
      categoryRefresh: null,
      statusDetail: null,
      currentPath: null,
      currentFile: null,
      musicSubPhase: null,
      subEnrichedCount: null,
      subTotalToEnrich: null,
      musicAlbumIndex: null,
      musicAlbumTotal: null,
      musicCurrentArtistMbid: null,
    });
    console.log(
      `[Home Cinema] Library catalog category metadata refresh (${catalogCategory}): ${toDiscover.length} item(s) → revision ${nextRev}.`
    );
    return {
      noop: false,
      refreshedCount: toDiscover.length,
      catalogRevision: nextRev,
    };
  } catch (e) {
    if (e instanceof Error && e.message === "catalog_cancelled") {
      markCatalogCancelledUnlessInteractiveRefreshQueued();
      throw e;
    }
    updateCatalogStatus({
      running: false,
      phase: "error",
      categoryRefresh: null,
      error: formatUnknownError(e),
      currentPath: null,
      currentFile: null,
    });
    throw e;
  }
}

/**
 * User-driven music library scan — queued like other interactive catalog mutations so it
 * does not race a cancelled background stale refresh / reconcile.
 */
export async function runMusicLibraryScanInteractive(
  storage: LibraryStoragePool,
  roots: LibraryRootEntry[],
  options: {
    mode?: MusicScanMode;
    scopePaths?: string[];
    forcePurge?: boolean;
  } = {}
): Promise<{
  noop: boolean;
  refreshedCount?: number;
  catalogRevision?: number;
}> {
  preemptBackgroundCatalogMutationsForInteractive();
  const busy = catalogMutationBusy();
  if (busy) {
    const ahead = mutationPumpRunning
      ? mutationQueue.length + 1
      : mutationQueue.length;
    updateCatalogStatus({
      running: true,
      phase: "queued",
      categoryRefresh: "music",
      startedAt: catalogStatus.startedAt ?? new Date().toISOString(),
      statusDetail:
        ahead > 1
          ? `Music refresh queued (${ahead - 1} job(s) ahead)…`
          : `Music refresh queued (waiting for current job)…`,
      error: null,
    });
    console.log(
      `[Home Cinema] Music library scan queued (${ahead} job(s) including this one).`
    );
  } else {
    updateCatalogStatus({
      running: true,
      phase: "starting",
      categoryRefresh: "music",
      startedAt: new Date().toISOString(),
      statusDetail: "Starting music library scan…",
      error: null,
      rootLabel: null,
      currentPath: null,
      currentFile: null,
    });
  }
  return runCatalogMutation(async () => {
    try {
      return await runWithMetadataExternalFetchAllowed(() =>
        runMusicLibraryScanLocked(storage, roots, options)
      );
    } catch (e) {
      if (e instanceof Error && e.message === "catalog_cancelled") {
        markCatalogCancelledUnlessInteractiveRefreshQueued();
        throw e;
      }
      updateCatalogStatus({
        running: false,
        phase: "error",
        categoryRefresh: null,
        error: formatUnknownError(e),
        currentPath: null,
        currentFile: null,
      });
      throw e;
    }
  }, "interactive");
}

/**
 * User-driven music artist portrait + Wikidata bio refresh (folder artists A→Z).
 */
export async function runMusicArtistProfilesRefreshInteractive(
  storage: LibraryStoragePool,
  roots: LibraryRootEntry[]
): Promise<{
  artistCount: number;
  profilesFetched: number;
  mbidsStamped: number;
}> {
  preemptBackgroundCatalogMutationsForInteractive();
  const busy = catalogMutationBusy();
  if (busy) {
    const ahead = mutationPumpRunning
      ? mutationQueue.length + 1
      : mutationQueue.length;
    updateCatalogStatus({
      running: true,
      phase: "queued",
      categoryRefresh: "music",
      startedAt: catalogStatus.startedAt ?? new Date().toISOString(),
      statusDetail:
        ahead > 1
          ? `Artist profiles queued (${ahead - 1} job(s) ahead)…`
          : `Artist profiles queued (waiting for current job)…`,
      error: null,
    });
  } else {
    updateCatalogStatus({
      running: true,
      phase: "portraits",
      categoryRefresh: "music",
      startedAt: new Date().toISOString(),
      statusDetail: "Refreshing artist profiles…",
      error: null,
      rootLabel: null,
      currentPath: null,
      currentFile: null,
      enrichedCount: 0,
      totalToEnrich: null,
      musicArtistsCompleted: 0,
    });
  }
  return runCatalogMutation(async () => {
    const rootsById = new Map(roots.map((r) => [r.id, r]));
    try {
      const result = await runWithMetadataExternalFetchAllowed(() =>
        runMusicArtistProfilesRefresh(storage, rootsById, {
          publishStatus: (patch) => {
            updateCatalogStatus({
              running: true,
              phase: "portraits",
              categoryRefresh: "music",
              ...patch,
            });
          },
          assertNotCancelled: throwIfCatalogCancelled,
          readCatalog: async () =>
            (await readCatalogPayloadFromDisk()) ?? emptyCatalogPayload(),
        })
      );
      updateCatalogStatus({
        running: false,
        phase: "done",
        categoryRefresh: null,
        statusDetail: `Artist profiles complete (${result.profilesFetched}/${result.artistCount})`,
        enrichedCount: result.artistCount,
        totalToEnrich: result.artistCount,
        musicArtistsCompleted: result.artistCount,
        musicCurrentArtistIndex: null,
        musicCurrentArtistMbid: null,
        currentFile: null,
        currentPath: null,
        error: null,
      });
      return result;
    } catch (e) {
      if (e instanceof Error && e.message === "catalog_cancelled") {
        markCatalogCancelledUnlessInteractiveRefreshQueued();
        throw e;
      }
      updateCatalogStatus({
        running: false,
        phase: "error",
        categoryRefresh: null,
        error: formatUnknownError(e),
        currentPath: null,
        currentFile: null,
      });
      throw e;
    }
  }, "interactive");
}

/**
 * Re-resolve TMDB/TVDB/MusicBrainz for every catalog row in [catalogCategory] (expensive).
 * Music runs a local-only pass first, then MusicBrainz (see route docs).
 */
export async function refreshCatalogMetadataForCategory(
  storage: LibraryStoragePool,
  roots: LibraryRootEntry[],
  catalogCategory: CatalogCategory
): Promise<{
  noop: boolean;
  refreshedCount?: number;
  catalogRevision?: number;
}> {
  preemptBackgroundCatalogMutationsForInteractive();
  preemptInteractiveReconcileForCategoryMetadataRefresh();
  announceCategoryMetadataRefreshStarting(catalogCategory);
  if (catalogMutationBusy()) {
    const ahead = mutationPumpRunning
      ? mutationQueue.length + 1
      : mutationQueue.length;
    updateCatalogStatus({
      statusDetail:
        ahead > 1
          ? `${catalogCategory} refresh queued (${ahead - 1} job(s) ahead)…`
          : `${catalogCategory} refresh queued (waiting for current job)…`,
    });
    console.log(
      `[Home Cinema] Library catalog ${catalogCategory} metadata refresh queued (${ahead} job(s) including this one).`
    );
  }
  return runCatalogMutation(
    () =>
      refreshCatalogMetadataForCategoryLocked(storage, roots, catalogCategory),
    "interactive",
    "category_metadata_refresh"
  ).then((result) => {
    if (
      result != null &&
      typeof result === "object" &&
      (result as { deferredForUserSession?: boolean }).deferredForUserSession ===
        true
    ) {
      const msg =
        "Category refresh could not start — another metadata session owns the catalog queue. Try again in a moment.";
      console.warn(
        `[Home Cinema] Library catalog ${catalogCategory} metadata refresh deferred (metadata apply session active).`
      );
      markCategoryMetadataRefreshFailed(msg);
      return { noop: true, deferredForUserSession: true };
    }
    return result;
  });
}

/**
 * Re-resolve TMDB/TVDB/MusicBrainz for catalog rows whose on-disk metadata cache is older than
 * {@link SMB_META_SCHEMA_VERSION}. Queued like other catalog mutations.
 */
export async function refreshStaleCatalogMetadata(
  storage: LibraryStoragePool,
  roots: LibraryRootEntry[],
  opts?: { mutationPriority?: CatalogMutationPriority }
): Promise<{
  noop: boolean;
  refreshedCount?: number;
  catalogRevision?: number;
}> {
  if (isCatalogBackgroundPaused()) {
    return { noop: true };
  }
  if (
    catalogStatus.running === true &&
    catalogStatus.categoryRefresh != null
  ) {
    return { noop: true };
  }
  if (
    catalogStatus.running === true &&
    catalogStatus.categoryRefresh === "music"
  ) {
    return { noop: true };
  }
  if (isMetadataApplyMutationActive()) {
    return { noop: true };
  }
  return runCatalogMutation(
    () => refreshStaleCatalogMetadataLocked(storage, roots),
    opts?.mutationPriority ?? "background",
    "stale_metadata_refresh"
  );
}

/**
 * Incremental catalog update: SMB walk + metadata only for new/changed files (by `contentStamp`).
 * Queued behind the same mutex as full rebuilds.
 */
export async function reconcileLibraryCatalog(
  storage: LibraryStoragePool,
  roots: LibraryRootEntry[],
  options: {
    refreshMetadata?: boolean;
    libraryCategory?: CatalogIncrementalLibraryCategory;
    /** Timers omit this (default `background`); user HTTP passes `interactive`. */
    mutationPriority?: CatalogMutationPriority;
    scopeRoot?: number;
    scopePrefix?: string;
  } = {}
): Promise<CatalogReconcileResult> {
  const mutationPriority = options.mutationPriority ?? "background";

  // ── Interactive path: user-triggered actions always proceed ──
  // Manual commands bypass ALL background guards unconditionally.
  if (mutationPriority === "interactive") {
    console.log(
      `[Home Cinema] interactive catalog reconcile — WILL RUN ` +
        `(scope=${options.scopePrefix ?? "full"}, ` +
        `bgPauseState=${isCatalogBackgroundPaused()}, ` +
        `pumpBusy=${mutationPumpRunning})`
    );
    preemptBackgroundCatalogMutationsForInteractive();
    // Scoped scans should not wait behind a running FULL reconcile — cancel
    // the full walk so the narrow scan starts immediately.  But do NOT cancel
    // a scan for the same scope (the user double-clicked) — let it finish.
    if (
      options.scopePrefix &&
      mutationPumpRunning &&
      mutationPumpKind === "reconcile" &&
      mutationPumpScopePrefix !== options.scopePrefix
    ) {
      console.log(
        `[Home Cinema] catalog: cancelling in-flight reconcile ` +
          `(scope=${mutationPumpScopePrefix ?? "full"}) ` +
          `for scoped scan (${options.scopePrefix})`
      );
      requestCatalogCancel();
    }
    // If the same scope is already running, coalesce: skip the duplicate
    if (
      options.scopePrefix &&
      mutationPumpRunning &&
      mutationPumpKind === "reconcile" &&
      mutationPumpScopePrefix === options.scopePrefix
    ) {
      console.log(
        `[Home Cinema] catalog: scan for "${options.scopePrefix}" already in-flight — coalescing`
      );
      const existing = await readCatalogPayloadFromDisk();
      const payload: CatalogPayload = existing ?? emptyCatalogPayload();
      return {
        payload,
        noop: true,
        coalesced: true,
        stats: { added: 0, removed: 0, updated: 0, unchanged: 0, stampMigrations: 0 },
      };
    }
    try {
      return await runCatalogMutation(
        () => {
          mutationPumpScopePrefix = options.scopePrefix ?? null;
          return reconcileLibraryCatalogLocked(storage, roots, {
            refreshMetadata: options.refreshMetadata,
            libraryCategory: options.libraryCategory,
            scopeRoot: options.scopeRoot,
            scopePrefix: options.scopePrefix,
          });
        },
        "interactive",
        "reconcile"
      );
    } catch (e) {
      if (!isSupersededBackgroundCatalogError(e)) throw e;
      const existing = await readCatalogPayloadFromDisk();
      const payload: CatalogPayload =
        existing != null
          ? existing
          : {
              version: 3,
              generatedAt: new Date().toISOString(),
              itemCount: 0,
              items: [],
              catalogRevision: 0,
            };
      const n = payload.items.length;
      return {
        payload,
        noop: true,
        stats: {
          added: 0,
          removed: 0,
          updated: 0,
          unchanged: n,
          stampMigrations: 0,
        },
      };
    }
  }

  // ── Background path: subject to pause / queue guards ──
  if (
    isCatalogBackgroundPaused() &&
    !isMetadataApplyMutationActive()
  ) {
    const existing = await readCatalogPayloadFromDisk();
    const payload: CatalogPayload =
      existing != null
        ? existing
        : {
            version: 3,
            generatedAt: new Date().toISOString(),
            itemCount: 0,
            items: [],
            catalogRevision: 0,
          };
    const n = payload.items.length;
    return {
      payload,
      noop: true,
      skippedForBackgroundPause: true,
      stats: {
        added: 0,
        removed: 0,
        updated: 0,
        unchanged: n,
        stampMigrations: 0,
      },
    };
  }
  if (isUserMetadataApplyQueueBusy()) {
    console.warn(
      "[Home Cinema] catalog reconcile deferred (user metadata apply queue busy)"
    );
    queueBackgroundReconcileCatchUp(
      storage,
      roots,
      "user metadata apply queue busy"
    );
    const existing = await readCatalogPayloadFromDisk();
    const payload: CatalogPayload =
      existing != null
        ? existing
        : {
            version: 3,
            generatedAt: new Date().toISOString(),
            itemCount: 0,
            items: [],
            catalogRevision: 0,
          };
    const n = payload.items.length;
    return {
      payload,
      noop: true,
      skippedForUserApplyQueue: true,
      stats: {
        added: 0,
        removed: 0,
        updated: 0,
        unchanged: n,
        stampMigrations: 0,
      },
    };
  }
  try {
    return await runCatalogMutation(
      () =>
        reconcileLibraryCatalogLocked(storage, roots, {
          refreshMetadata: options.refreshMetadata,
          libraryCategory: options.libraryCategory,
          scopeRoot: options.scopeRoot,
          scopePrefix: options.scopePrefix,
        }),
      "background",
      "reconcile"
    );
  } catch (e) {
    if (!isSupersededBackgroundCatalogError(e)) throw e;
    const existing = await readCatalogPayloadFromDisk();
    const payload: CatalogPayload =
      existing != null
        ? existing
        : {
            version: 3,
            generatedAt: new Date().toISOString(),
            itemCount: 0,
            items: [],
            catalogRevision: 0,
          };
    const n = payload.items.length;
    return {
      payload,
      noop: true,
      stats: {
        added: 0,
        removed: 0,
        updated: 0,
        unchanged: n,
        stampMigrations: 0,
      },
    };
  }
}

/**
 * Remove catalog rows (after the backing file was deleted on the share).
 */
export async function removeCatalogItemsByPaths(
  deletes: Array<{ root: number; path: string }>
): Promise<CatalogPayload | null> {
  if (deletes.length === 0) return null;
  return runCatalogMutation(
    async () => {
    const payload = await readCatalogPayloadFromDisk();
    if (!payload) return null;
    const drop = new Set(
      deletes.map((d) =>
        catalogItemKey(d.root, normalizeLibraryCatalogRelPath(d.path))
      )
    );
    let touched = false;
    const newItems = payload.items.filter((it) => {
      const k = catalogItemKey(it.root, it.path);
      if (drop.has(k)) {
        touched = true;
        return false;
      }
      return true;
    });
    if (!touched) {
      throw new Error("catalog_delete_no_matching_row");
    }
    newItems.sort(compareCatalogItems);
    const prevRev = payload.catalogRevision ?? 0;
    const next: CatalogPayload = {
      ...payload,
      items: newItems,
      itemCount: newItems.length,
      generatedAt: new Date().toISOString(),
      catalogRevision: prevRev + 1,
    };
    await persistCatalogPayload(next);
    return next;
  },
    "interactive"
  );
}

export async function getOrBuildCatalog(
  storage: LibraryStoragePool,
  roots: LibraryRootEntry[],
  options: { forceRefresh?: boolean } = {}
): Promise<CatalogPayload> {
  const p = catalogFilePath();
  const ttl = catalogTtlSeconds();

  if (options.forceRefresh) {
    updateCatalogStatus({
      running: true,
      phase: "resolveRoots",
      startedAt: new Date().toISOString(),
      updatedAt: new Date().toISOString(),
      rootLabel: null,
      currentPath: null,
      currentFile: null,
      discoveredCount: null,
      enrichedCount: null,
      totalToEnrich: null,
      error: null,
    });
  }

  if (!options.forceRefresh) {
    try {
      const raw = await readFile(p, "utf8");
      const j = JSON.parse(raw) as CatalogPayload;
      // Never reuse v1 files: they may be empty from pre-fix SMB directory detection or stale scans.
      if (
        (j?.version === 2 || j?.version === 3) &&
        Array.isArray(j.items) &&
        j.generatedAt
      ) {
        const t = new Date(j.generatedAt).getTime();
        if (Number.isFinite(t)) {
          const ageSec = (Date.now() - t) / 1000;
          // Past TTL and server time ≥ generatedAt → optional full rebuild. Future timestamps
          // (clock skew) must still serve the file or a follow-up GET after metadata/apply can
          // spuriously rebuild and replace the catalog the client just patched.
          const pastTtl = ageSec >= ttl && ageSec >= 0;
          if (!pastTtl) {
            return await persistCatalogHygieneIfDirty(storage, roots, j);
          }
          /**
           * Past TTL normally triggers an implicit full rebuild below. When background work
           * is paused, serve the stale snapshot instead (same policy as timer reconciles).
           * Include the metadata-apply pause: otherwise a concurrent `GET …/catalog` can queue
           * [buildFullCatalog] on [runCatalogMutation] ahead of [patchCatalogItemsByPath] and
           * leave apply jobs stuck at 100% until the full rebuild finishes.
           */
          if (isCatalogBackgroundPaused()) {
            return await persistCatalogHygieneIfDirty(storage, roots, j);
          }
        } else {
          return await persistCatalogHygieneIfDirty(storage, roots, j);
        }
      }
    } catch {
      /* build */
    }
  }

  if (roots.length === 0) {
    return {
      version: 3,
      generatedAt: new Date().toISOString(),
      itemCount: 0,
      items: [],
    };
  }

  /**
   * No readable v2/v3 snapshot (or only v1 / corrupt JSON): a cold build would run here.
   * While background work is paused, avoid walking SMB + TMDB until the operator unpauses
   * or calls `GET …/catalog?refresh=1`.
   */
  if (
    !options.forceRefresh &&
    isCatalogBackgroundPaused() &&
    !isMetadataApplyMutationActive()
  ) {
    try {
      const raw = await readFile(p, "utf8");
      const j = JSON.parse(raw) as CatalogPayload;
      if ((j?.version === 2 || j?.version === 3) && Array.isArray(j.items)) {
        return await persistCatalogHygieneIfDirty(storage, roots, j);
      }
    } catch {
      /* no catalog file */
    }
    return {
      version: 3,
      generatedAt: new Date().toISOString(),
      itemCount: 0,
      items: [],
    };
  }

  return runCatalogMutation(
    () => buildFullCatalog(storage, roots, options),
    "interactive"
  );
}
