import type { Context, Hono } from "hono";
import path from "node:path";
import { setImmediate } from "node:timers";
import { isAudioFile, isVideoFile } from "./parse-media-name.js";
import type { LibraryStoragePool } from "./library-storage-pool.js";
import type { LibraryRootEntry } from "./library-config.js";
import { libraryPathToTargetEntry } from "./library-entry-path.js";
import { safeRelativeLibraryPath } from "./library-path-utils.js";
import {
  musicArtistGroupingKey,
  parseStandardMusicLayout,
} from "./library-path-hints.js";
import { libraryFileRefToDirectPlayUrlOrNull } from "./library-direct-play-url.js";
import { respondWithLibraryRange, respondWithLocalFileRange } from "./library-range-response.js";
import {
  castHlsCorsHeaders,
  readCastHlsAssetRangedAsync,
} from "./cast-hls.js";
import { castFileNeedsRemux } from "./cast-playback.js";
import {
  ensureCastRemuxFile,
  peekReadyCastRemuxFile,
} from "./cast-remux-spool.js";
import { resolveCastRemuxInput } from "./cast-remux-input.js";
import {
  isFfmpegAvailable,
  remuxLibraryInputToFmp4,
  type RemuxStreamOptions,
} from "./remux.js";
import {
  parseOptionalFfprobeStreamIndex,
  parseOptionalFfprobeSubtitleIndex,
  probeMediaStreamsForLibraryFile,
} from "./media-streams-probe.js";
import { getChapterThumbForLibraryFile } from "./media-chapter-thumb.js";
import { buildLibraryInternalFileUrl } from "./library-internal-file-url.js";
import {
  subdlApiKeyConfigured,
  subdlDownloadSubtitleSrt,
  subdlDownloadZipBuffer,
  extractBestSrtFromZipBuffer,
  extractBestSrtFromRarBuffer,
  bufferLooksLikeRar,
  parseSeasonEpisodeFromZipSrtName,
  subdlSearchSubtitles,
  type SubdlSearchHints,
} from "./subdl-client.js";
import {
  persistSubdlRarSubtitles,
  persistSubdlZipSubtitles,
} from "./subdl-subtitle-persist.js";
import {
  buildLibraryBrowsePage,
  catalogBrowsePageSize,
  resolveCatalogBrowseLimit,
  type LibraryBrowseCategory,
} from "./library-browse.js";
import {
  buildSqlCatalogChangesResponse,
  getSqliteCatalogStoreSync,
  isSqliteCatalogStoreEnabled,
} from "./catalog-store/index.js";
import { buildLibraryFileMetadata } from "./library-metadata-resolve.js";
import { buildLibraryItemDetailBundle } from "./library-item-detail-bundle.js";
import { probePictureBoundsOnDemand } from "./library-video-picture-bounds.js";
import { resolveAndCacheTvSeriesHeroBackdrop } from "./tv-hero-backdrop.js";
import {
  cancelMetadataApplyJobs,
  getMetadataApplyJobStatus,
  getUserMetadataApplyQueueStats,
  queueMetadataApplySync,
  queueMetadataAutoResolveSync,
  startMetadataApplyJob,
} from "./library-metadata-apply-job.js";
import {
  isUserMetadataApplyQueueBusy,
} from "./user-metadata-apply-queue.js";
import {
  applyMetadataPickToPaths,
  getMetadataCandidatesForPath,
  getMusicAlbumReleaseCandidatesForPaths,
  parseLocalEpisodeHints,
  parseMetadataPickBody,
  pinLibraryPathsAsMusicVideo,
  searchMetadataQuick,
} from "./library-metadata-override.js";
import { flushMetadataCacheForPaths } from "./library-metadata-flush.js";
import { syncCatalogPathsFromDisk } from "./library-path-disk-sync.js";
import {
  catalogApplyPatchJson,
  catalogItemsForRootPaths,
} from "./library-catalog-apply-response.js";
import { subscribeCatalogMeta } from "./catalog-events.js";
import { buildCatalogChangesResponse } from "./catalog-changelog.js";
import { pickCollageSamples } from "./catalog-collage-samples.js";
import {
  isCatalogBackgroundPaused,
  setCatalogBackgroundPaused,
} from "./catalog-background-pause.js";
import { formatUnknownError } from "./format-unknown-error.js";
import { logHttpDevExtra } from "./http-tracing.js";
import type { MusicScanMode } from "./music-library/music-scan-engine.js";
import { applyMusicArtistProfilePick } from "./music-library/music-artist-profiles-refresh.js";
import {
  getCatalogBuildStatus,
  getCatalogMutationQueueStats,
  getOrBuildCatalog,
  emptyCatalogPayload,
  persistCatalogHygieneIfDirty,
  preemptBackgroundCatalogMutationsForInteractive,
  preemptInteractiveReconcileForCategoryMetadataRefresh,
  preemptCatalogMutationsForUserMetadataApply,
  announceCategoryMetadataRefreshStarting,
  deriveRefreshUiFields,
  readCatalogMeta,
  readCatalogPayloadFromDisk,
  catalogMetaWithCounts,
  reconcileLibraryCatalog,
  refreshCatalogMetadataForCategory,
  refreshStaleCatalogMetadata,
  markCategoryMetadataRefreshFailed,
  runMusicLibraryScanInteractive,
  runMusicArtistProfilesRefreshInteractive,
  requestUserCatalogCancel,
  abortCatalogMutationsForUserCancel,
  resetUserCatalogCancelState,
  libraryDiscoveryPreview,
  type CatalogCategory,
} from "./library-catalog.js";
import {
  normalizeLibraryCatalogRelPath,
  libraryMetadataCacheKey,
} from "./library-catalog-path.js";
import { metadataCacheGet } from "./metadata-cache.js";
import { renameLibraryMediaFile } from "./library-rename-file.js";
import { deleteLibraryMediaFile } from "./library-delete-file.js";
import { buildTvSeasonPlaylistM3u } from "./library-playlist-m3u.js";
import { tmdbTvSeasonOverview } from "./tmdb-client.js";
import { readPosterBytes, ensurePosterCached } from "./poster-cache.js";
import {
  deleteCachedArtistMeta,
  getCachedArtistMeta,
} from "./artist-meta-cache.js";
import {
  hydrateArtistMetaPosterCache,
  resolveArtistMeta,
} from "./artist-meta-resolve.js";
import {
  readCachedMuxedSubtitleSrt,
  writeCachedMuxedSubtitleSrt,
} from "./subtitle-local-cache.js";
import { extractEmbeddedSubtitleSrt, subtitleExtractInputForFileRef } from "./subtitle-extract.js";
import { parseSubtitleSource } from "./subtitle-source.js";
import {
  listSiblingSubtitles,
  pickPreferredSibling,
  readSiblingSubtitleSrt,
} from "./subtitle-siblings.js";
import {
  clearAllPlaybackProgress,
  deletePlaybackProgress,
  getPlaybackProgress,
  listPlaybackProgress,
  putPlaybackProgress,
} from "./playback-progress.js";
import {
  endPlaybackSession,
  upsertPlaybackSession,
} from "./playback-sessions.js";
import {
  playbackProgressMismatchSample,
  playbackProgressOverlaySample,
  summarizePlaybackProgress,
} from "./playback-progress-diag.js";
import { loadJellyfinSyncMediaPathMapsFromEnv } from "./media-paths.js";
import {
  importJellyfinResumeProgressToStore,
  jellyfinImportEnvReady,
  jellyfinProgressPushConfigured,
  pushJellyfinPlaybackState,
  resolveJellyfinItemIdForCatalogItem,
} from "./jellyfin-watch-sync.js";
import { markCatalogItemsPlayed } from "./playback-mark-played.js";
import { markCatalogItemsUnplayed } from "./playback-mark-unplayed.js";
import {
  isMetadataExternalFetchPausedError,
  runWithMetadataExternalFetchAllowed,
} from "./metadata-external-fetch-gate.js";
import {
  CatalogPathNotFoundError,
  metadataTranslateCapabilities,
  translateTvScopeToEnglish,
  type MetadataTranslateScope,
  findTvShowEpisodesInCatalog,
  findTvSeasonEpisodesInCatalog,
} from "./metadata-translate.js";
import {
  getMetadataTranslateJobStatus,
  startMetadataTranslateJob,
} from "./metadata-translate-job.js";
import {
  beginMetadataApplyMutation,
  endMetadataApplyMutation,
  getMetadataApplyMutationDepth,
} from "./metadata-apply-active.js";
import { logCatalogTrace } from "./catalog-trace.js";

function parseTranslateScope(raw: string): MetadataTranslateScope | null {
  const s = raw.trim().toLowerCase();
  if (s === "episode" || s === "season" || s === "show") return s;
  if (!s || s === "default") return "episode";
  return null;
}

function parseTranslateQuery(c: Context): {
  scope: MetadataTranslateScope;
  path: string;
  tmdbTvId?: number;
  showTitle?: string;
  seasonNumber?: number;
  episodeNumber?: number;
} {
  const scope = parseTranslateScope(c.req.query("scope") ?? "episode") ?? "episode";
  const relRaw = c.req.query("path");
  const path = relRaw?.trim() ? normalizeLibraryCatalogRelPath(relRaw) : "";
  const tidRaw = c.req.query("tmdbTvId");
  const tid = tidRaw != null ? Math.floor(Number(tidRaw)) : NaN;
  const showTitle = c.req.query("showTitle")?.trim() || undefined;
  const seasonRaw = c.req.query("seasonNumber");
  const seasonNumber =
    seasonRaw != null && seasonRaw !== "" && Number.isFinite(Number(seasonRaw))
      ? Math.floor(Number(seasonRaw))
      : undefined;
  const episodeRaw = c.req.query("episodeNumber");
  const episodeNumber =
    episodeRaw != null && episodeRaw !== "" && Number.isFinite(Number(episodeRaw))
      ? Math.floor(Number(episodeRaw))
      : undefined;
  return {
    scope,
    path,
    ...(Number.isFinite(tid) && tid > 0 ? { tmdbTvId: tid } : {}),
    ...(showTitle ? { showTitle } : {}),
    ...(seasonNumber != null ? { seasonNumber } : {}),
    ...(episodeNumber != null ? { episodeNumber } : {}),
  };
}

function jsonTranslateError(c: Context, e: unknown) {
  if (isMetadataExternalFetchPausedError(e)) return jsonMetadataPaused(c);
  if (e instanceof CatalogPathNotFoundError) {
    return c.json(
      {
        ok: false,
        message: "Path not found in server catalog.",
        ...e.details,
      },
      404
    );
  }
  const msg = e instanceof Error ? e.message : String(e);
  if (msg === "show_not_in_catalog" || msg === "season_not_in_catalog") {
    const message =
      msg === "show_not_in_catalog"
        ? "No catalog episodes found for this TV show."
        : "No catalog episodes found for this season.";
    return c.json({ ok: false, error: "not_found", message }, 404);
  }
  if (
    msg === "path_required" ||
    msg === "missing_tmdb_tv_id" ||
    msg === "missing_season_number" ||
    msg === "bad_scope"
  ) {
    return c.json({ ok: false, error: msg }, 400);
  }
  if (msg === "deepl_not_configured" || msg === "machine_translate_not_configured") {
    return c.json(
      {
        ok: false,
        error: "machine_translate_not_configured",
        message:
          "Machine translation is required for fields TMDB does not provide. Set GOOGLE_TRANSLATE_API_KEY (preferred) or DEEPL_API_KEY in server .env.",
      },
      503
    );
  }
  return c.json(
    {
      ok: false,
      error: "metadata_translate_failed",
      message: formatUnknownError(e),
    },
    502
  );
}

function parseCatalogMetadataSiloQuery(
  raw: string
): CatalogCategory | "music_artist" | undefined {
  const s = raw.trim().toLowerCase();
  if (s === "music_artist") return "music_artist";
  if (
    s === "movie" ||
    s === "tv" ||
    s === "music" ||
    s === "music_video"
  ) {
    return s;
  }
  return undefined;
}

function jsonMetadataPaused(c: Context) {
  return c.json(
    {
      error: "metadata_paused",
      message:
        "Catalog background work is paused. Automatic TMDB/TVDB/IMVDb/MusicBrainz calls are stopped. Turn background work on again for scans, or use Fix metadata / Re-fetch / per-tab refresh from the library (those still resolve while paused).",
    },
    503
  );
}

async function libraryCatalogStatusPayload(): Promise<
  ReturnType<typeof getCatalogBuildStatus> & {
    savedCatalog: Awaited<ReturnType<typeof readCatalogMeta>> | null;
    backgroundPaused: boolean;
    mutationPumpRunning: boolean;
    mutationQueueLength: number;
    mutationPumpKind: string | null;
    deferredBackgroundKinds: string[];
    userApplyQueueDepth: number;
    userApplyRunning: boolean;
    userApplyActiveJobId: string | null;
    metadataApplyMutationDepth: number;
    catalogMutationSeq: number;
  }
> {
  const mutationStats = getCatalogMutationQueueStats();
  const userApplyStats = getUserMetadataApplyQueueStats();
  const mutationFields = {
    mutationPumpRunning: mutationStats.mutationPumpRunning,
    mutationQueueLength: mutationStats.mutationQueueLength,
    mutationPumpKind: mutationStats.mutationPumpKind,
    deferredBackgroundKinds: mutationStats.deferredBackgroundKinds,
    userApplyQueueDepth: userApplyStats.userApplyQueueDepth,
    userApplyRunning: userApplyStats.userApplyRunning,
    userApplyActiveJobId: userApplyStats.userApplyActiveJobId,
    metadataApplyMutationDepth: getMetadataApplyMutationDepth(),
    catalogMutationSeq: mutationStats.catalogMutationSeq,
  };
  const live = getCatalogBuildStatus();
  const refreshUi = deriveRefreshUiFields(live);
  const musicRefreshRunning =
    live.running === true && live.categoryRefresh === "music";
  if (musicRefreshRunning) {
    const rev = live.savedCatalogRevision;
    return {
      ...live,
      ...refreshUi,
      ...mutationFields,
      savedCatalog:
        rev != null
          ? ({
              catalogRevision: rev,
            } as Awaited<ReturnType<typeof readCatalogMeta>>)
          : null,
      backgroundPaused: isCatalogBackgroundPaused(),
    };
  }
  const savedCatalog = await readCatalogMeta();
  return {
    ...live,
    ...refreshUi,
    ...mutationFields,
    savedCatalog,
    backgroundPaused: isCatalogBackgroundPaused(),
  };
}

function subdlPickQuery(c: Context, k: string): string | undefined {
  const v = c.req.query(k);
  return v?.trim() || undefined;
}

function subdlNumMeta(
  m: Record<string, unknown>,
  keys: string[]
): number | undefined {
  for (const k of keys) {
    const v = m[k];
    if (typeof v === "number" && Number.isFinite(v)) return Math.floor(v);
    if (typeof v === "string") {
      const n = Math.floor(Number(v.trim()));
      if (Number.isFinite(n)) return n;
    }
  }
  return undefined;
}

function buildSubdlHintsFromRequest(
  c: Context,
  meta: Record<string, unknown>,
  basename: string
): SubdlSearchHints {
  const ignoreCatalogIds = c.req.query("ignore_catalog_ids") === "1";
  const stem = basename.replace(/\.[^.]+$/, "");
  const title =
    typeof meta.title === "string" && meta.title.trim()
      ? meta.title.trim()
      : typeof meta.name === "string" && meta.name.trim()
        ? meta.name.trim()
        : null;
  const tmdbFromQuery = subdlPickQuery(c, "tmdb_id");
  const tmdbFromQueryNum = (() => {
    if (tmdbFromQuery == null || tmdbFromQuery === "") return undefined;
    const n = Math.floor(Number(tmdbFromQuery));
    return Number.isFinite(n) && n > 0 ? n : undefined;
  })();
  const tmdbNum = ignoreCatalogIds
    ? tmdbFromQueryNum
    : tmdbFromQueryNum ?? subdlNumMeta(meta, ["tmdbId", "tmdb_id"]);
  const kindRaw = `${meta.kind ?? meta.category ?? ""}`.toLowerCase();
  const typeFromMeta: "movie" | "tv" = kindRaw === "tv" ? "tv" : "movie";
  const typeRaw = subdlPickQuery(c, "type")?.toLowerCase();
  const type: "movie" | "tv" =
    typeRaw === "tv" || typeRaw === "movie" ? typeRaw : typeFromMeta;
  const film =
    subdlPickQuery(c, "film_name") ??
    (ignoreCatalogIds ? null : title) ??
    stem.replace(/[._]/g, " ").replace(/\s+/g, " ").trim();
  const seasonQ = subdlPickQuery(c, "season_number");
  const episodeQ = subdlPickQuery(c, "episode_number");
  return {
    tmdbId:
      tmdbNum != null && Number.isFinite(tmdbNum) && tmdbNum > 0
        ? Math.floor(tmdbNum)
        : undefined,
    imdbId: subdlPickQuery(c, "imdb_id"),
    filmName: film || stem,
    fileName: basename,
    type,
    seasonNumber: (() => {
      if (seasonQ != null && seasonQ !== "") {
        return Math.floor(Number(seasonQ));
      }
      const fromMeta = subdlNumMeta(meta, ["seasonNumber", "season"]);
      if (fromMeta != null) return fromMeta;
      const fromFile = parseSeasonEpisodeFromZipSrtName(basename);
      return fromFile.season;
    })(),
    episodeNumber: (() => {
      if (episodeQ != null && episodeQ !== "") {
        return Math.floor(Number(episodeQ));
      }
      const fromMeta = subdlNumMeta(meta, ["episodeNumber", "episode"]);
      if (fromMeta != null) return fromMeta;
      const fromFile = parseSeasonEpisodeFromZipSrtName(basename);
      return fromFile.episode;
    })(),
    languages: subdlPickQuery(c, "languages") ?? "EN",
  };
}

function resolveRootEntry(
  c: Context,
  roots: LibraryRootEntry[]
): LibraryRootEntry | null {
  const raw = c.req.query("root") ?? "0";
  const idx = parseInt(raw, 10);
  if (!Number.isFinite(idx) || idx < 0 || idx >= roots.length) return null;
  return roots[idx]!;
}

export function registerLibraryRoutes(
  app: Hono,
  storage: LibraryStoragePool,
  roots: LibraryRootEntry[]
): void {
  // Legacy alias: /api/library/smb/* → /api/library/* (one release).
  app.all("/api/library/smb/*", async (c) => {
    c.header("Deprecation", "true");
    c.header(
      "Link",
      '</api/library/catalog>; rel="successor-version"'
    );
    const url = new URL(c.req.url);
    url.pathname = url.pathname.replace("/api/library/smb", "/api/library");
    return app.fetch(
      new Request(url, {
        method: c.req.method,
        headers: c.req.raw.headers,
        body: c.req.raw.body,
        duplex: "half",
      } as RequestInit)
    );
  });


  if (roots.length === 0) return;

  const jellyfinSyncPathMaps = loadJellyfinSyncMediaPathMapsFromEnv();

  app.get("/api/library/roots", (c) => {
    return c.json({
      roots: roots.map((r) => ({
        id: r.id,
        label: r.label,
        url: r.url,
        backend: r.backend,
        ...(r.backend === "local"
          ? { localBasePath: r.localBasePath }
          : { remoteBasePath: r.remoteBasePath }),
      })),
    });
  });

  app.get("/api/library/diag", async (c) => {
    const diag = await Promise.all(
      roots.map(async (entry) => {
        try {
          const target = libraryPathToTargetEntry(entry, "");
          const entries = await storage.listDirectory(target);
          const sample = entries.slice(0, 10).map((e) => ({
            name: e.name,
            type: e.isDirectory ? "dir" : "file",
          }));
          return {
            id: entry.id,
            label: entry.label,
            url: entry.url,
            ok: true,
            entryCount: entries.length,
            sample,
          };
        } catch (e) {
          return {
            id: entry.id,
            label: entry.label,
            url: entry.url,
            ok: false,
            entryCount: 0,
            sample: [] as { name: string; type: string }[],
            error: formatUnknownError(e),
          };
        }
      })
    );
    return c.json({ roots: diag });
  });

  /** Bounded recursive scan — verifies SMB + directory detection without full catalog/TMDB pass. */
  app.get("/api/library/discover-preview", async (c) => {
    const rootQ = c.req.query("root");
    const rid =
      rootQ != null && rootQ !== ""
        ? parseInt(rootQ, 10)
        : Number.NaN;
    const rootsFiltered =
      Number.isFinite(rid) && rid >= 0
        ? roots.filter((r) => r.id === rid)
        : roots;
    if (Number.isFinite(rid) && rootsFiltered.length === 0) {
      return c.json({ ok: false, error: "unknown_root", root: rid }, 400);
    }
    const maxDepth = Math.min(
      64,
      Math.max(1, parseInt(c.req.query("maxDepth") ?? "16", 10) || 16)
    );
    const maxFiles = Math.min(
      5000,
      Math.max(1, parseInt(c.req.query("maxFiles") ?? "100", 10) || 100)
    );
    const clearPathCache = c.req.query("clearCache") === "1";
    try {
      const preview = await libraryDiscoveryPreview(storage, rootsFiltered, {
        maxDepth,
        maxFiles,
        clearPathCache,
      });
      return c.json({
        ok: true,
        maxDepth,
        maxFiles,
        clearPathCache,
        ...preview,
      });
    } catch (e) {
      return c.json(
        { ok: false, message: formatUnknownError(e) },
        502
      );
    }
  });

  app.get("/api/library/catalog", async (c) => {
    if (c.req.query("diskOnly") === "1") {
      try {
        const payload = await readCatalogPayloadFromDisk();
        if (!payload) {
          return c.json(
            { error: "no_catalog", message: "No catalog snapshot on disk" },
            404
          );
        }
        return c.json(payload);
      } catch (e) {
        return c.json(
          {
            error: "catalog_read_failed",
            message: formatUnknownError(e),
          },
          502
        );
      }
    }
    const refresh = c.req.query("refresh") === "1";
    try {
      let payload: Awaited<ReturnType<typeof getOrBuildCatalog>>;
      if (refresh) {
        if (isUserMetadataApplyQueueBusy()) {
          return c.json(
            {
              error: "user_metadata_apply_busy",
              message:
                "Fix metadata jobs are queued or running. Wait for them to finish, or use GET …/catalog without refresh=1 for the on-disk catalog.",
            },
            409
          );
        }
        beginMetadataApplyMutation();
        try {
          payload = await runWithMetadataExternalFetchAllowed(() =>
            getOrBuildCatalog(storage, roots, { forceRefresh: true })
          );
        } finally {
          endMetadataApplyMutation();
        }
      } else {
        payload = await getOrBuildCatalog(storage, roots, { forceRefresh: false });
      }
      return c.json(payload);
    } catch (e) {
      if (isMetadataExternalFetchPausedError(e)) return jsonMetadataPaused(c);
      return c.json(
        {
          error: "catalog_failed",
          message: formatUnknownError(e),
        },
        502
      );
    }
  });

  /**
   * Cheap revision poll (sidecar meta). Compare to local `catalogRevision` to detect
   * background reconcile or another client updating the on-disk catalog.
   */
  app.get("/api/library/catalog/meta", async (c) => {
    const m = await readCatalogMeta();
    if (!m) {
      return c.json({ ok: false, error: "no_catalog" }, 404);
    }
    const enriched = await catalogMetaWithCounts(m);
    return c.json({
      ok: true,
      catalogRevision: enriched.catalogRevision,
      generatedAt: enriched.generatedAt,
      itemCount: enriched.itemCount,
      ...(enriched.categoryCounts ? { categoryCounts: enriched.categoryCounts } : {}),
    });
  });

  /**
   * Small poster-bearing sample for Home hub collages (Flutter + RN).
   * Recent by ingestedAt; TV → distinct shows; music → distinct albums.
   * Query: `category` (movie|tv|music|music_video|…), `limit` (default 4, max 12).
   */
  app.get("/api/library/catalog/collage-samples", async (c) => {
    const category = (c.req.query("category") ?? "").trim().toLowerCase();
    if (!category) {
      return c.json({ error: "missing_category" }, 400);
    }
    const lim = Math.min(
      12,
      Math.max(1, Math.floor(Number(c.req.query("limit") ?? "4") || 4))
    );
    try {
      const raw = await readCatalogPayloadFromDisk();
      if (!raw) {
        return c.json({
          ok: true,
          category,
          items: [],
          total: 0,
          itemCount: 0,
        });
      }
      const payload = await persistCatalogHygieneIfDirty(storage, roots, raw);
      const all = payload.items ?? [];
      const { items, matchingCount } = pickCollageSamples(all, category, lim);

      return c.json({
        ok: true,
        category,
        items,
        total: matchingCount,
        itemCount: matchingCount,
        catalogRevision: payload.catalogRevision ?? 0,
      });
    } catch (e) {
      return c.json(
        {
          error: "collage_samples_failed",
          message: formatUnknownError(e),
        },
        502
      );
    }
  });

  /**
   * Paged catalog items from the last persisted snapshot (no SMB walk).
   * Query: `offset` (default 0), `limit` (default 500, max 5000),
   * optional `category` (music|music_video|movie|tv|…) and `artist` (pathArtist /
   * folder artist key) so music artist screens need not page the whole library.
   */
  app.get("/api/library/catalog/page", async (c) => {
    const off = Math.max(0, Math.floor(Number(c.req.query("offset") ?? "0") || 0));
    const limRaw = c.req.query("limit");
    const lim = Math.min(
      5000,
      Math.max(1, Math.floor(Number(limRaw ?? "500") || 500))
    );
    const category = (c.req.query("category") ?? "").trim().toLowerCase();
    const artist = (c.req.query("artist") ?? "").trim();
    try {
      const raw = await readCatalogPayloadFromDisk();
      if (!raw) {
        return c.json(
          { error: "no_catalog", message: "No catalog snapshot on disk" },
          404
        );
      }
      const payload = await persistCatalogHygieneIfDirty(storage, roots, raw);
      let items = payload.items ?? [];
      if (category) {
        items = items.filter(
          (it) => String(it.category ?? "").toLowerCase() === category
        );
      }
      if (artist) {
        const want = musicArtistGroupingKey(artist).trim().toLowerCase();
        items = items.filter((it) => {
          const pa =
            typeof it.pathArtist === "string" ? it.pathArtist.trim() : "";
          if (pa && musicArtistGroupingKey(pa).toLowerCase() === want) {
            return true;
          }
          const rel = typeof it.path === "string" ? it.path : "";
          if (!rel) return false;
          const layout = parseStandardMusicLayout(rel);
          const key = layout.pathArtist
            ? musicArtistGroupingKey(layout.pathArtist)
            : "";
          return key.toLowerCase() === want;
        });
      }
      const slice = items.slice(off, off + lim);
      return c.json({
        ok: true,
        version: payload.version,
        catalogRevision: payload.catalogRevision ?? 0,
        generatedAt: payload.generatedAt,
        itemCount: payload.itemCount,
        offset: off,
        limit: lim,
        totalItems: items.length,
        hasMore: off + slice.length < items.length,
        items: slice,
        ...(category ? { category } : {}),
        ...(artist ? { artist } : {}),
        ...(off === 0 && payload.scanWarnings?.length
          ? { scanWarnings: payload.scanWarnings }
          : {}),
      });
    } catch (e) {
      return c.json(
        {
          error: "catalog_read_failed",
          message: formatUnknownError(e),
        },
        502
      );
    }
  });

  /**
   * Paged Movies/TV browse rows (grouped display rows, letter filter).
   * Query: `category=movie|tv`, `letter` (A–Z, `#`, omit = All), `offset`, `limit`.
   */
  app.get("/api/library/browse", async (c) => {
    const categoryRaw = (c.req.query("category") ?? "").trim().toLowerCase();
    if (categoryRaw !== "movie" && categoryRaw !== "tv") {
      return c.json(
        {
          error: "bad_category",
          message: "Query category must be movie or tv",
        },
        400
      );
    }
    const category = categoryRaw as LibraryBrowseCategory;
    const off = Math.max(0, Math.floor(Number(c.req.query("offset") ?? "0") || 0));
    const limRaw = c.req.query("limit");
    const lim =
      limRaw != null && limRaw.trim() !== ""
        ? resolveCatalogBrowseLimit(category, Number(limRaw))
        : catalogBrowsePageSize(category);
    const letterRaw = c.req.query("letter");
    const letter =
      letterRaw != null && letterRaw.trim() !== "" ? letterRaw.trim() : null;
    const slimRaw = (c.req.query("slim") ?? "1").trim().toLowerCase();
    const slim = slimRaw !== "0" && slimRaw !== "false";
    const searchQ = (c.req.query("q") ?? "").trim();
    try {
      if (isSqliteCatalogStoreEnabled()) {
        const store = getSqliteCatalogStoreSync();
        if (store) {
          const result = store.queryBrowse({
            category,
            letter,
            offset: off,
            limit: lim,
            q: searchQ.length >= 2 ? searchQ : null,
            slim,
          });
          const meta = store.readMeta();
          return c.json({
            ok: true,
            catalogRevision: meta?.catalogRevision ?? 0,
            ...result,
          });
        }
      }
      const raw = await readCatalogPayloadFromDisk();
      if (!raw) {
        return c.json(
          { error: "no_catalog", message: "No catalog snapshot on disk" },
          404
        );
      }
      const payload = await persistCatalogHygieneIfDirty(storage, roots, raw);
      const result = buildLibraryBrowsePage({
        items: payload.items ?? [],
        category,
        letter,
        offset: off,
        limit: lim,
        slim,
      });
      return c.json({
        ok: true,
        catalogRevision: payload.catalogRevision ?? 0,
        ...result,
      });
    } catch (e) {
      return c.json(
        {
          error: "browse_failed",
          message: formatUnknownError(e),
        },
        502
      );
    }
  });

  /**
   * Cheap full-catalog sync: if `sinceRevision` matches the on-disk catalog, returns
   * `{ unchanged: true }`; otherwise returns the same fields as a full disk read.
   */
  app.get("/api/library/catalog/delta", async (c) => {
    const sinceRaw = c.req.query("sinceRevision");
    const since = sinceRaw != null ? Math.floor(Number(sinceRaw)) : NaN;
    if (!Number.isFinite(since) || since < 0) {
      return c.json(
        {
          error: "bad_sinceRevision",
          message: "Query sinceRevision (non-negative int) is required",
        },
        400
      );
    }
    try {
      const raw = await readCatalogPayloadFromDisk();
      if (!raw) {
        return c.json({ error: "no_catalog" }, 404);
      }
      const payload = await persistCatalogHygieneIfDirty(storage, roots, raw);
      const rev = payload.catalogRevision ?? 0;
      if (rev === since) {
        return c.json({
          ok: true,
          unchanged: true,
          catalogRevision: rev,
          generatedAt: payload.generatedAt,
          itemCount: payload.itemCount,
        });
      }
      return c.json({
        ok: true,
        unchanged: false,
        catalogRevision: rev,
        version: payload.version,
        generatedAt: payload.generatedAt,
        itemCount: payload.itemCount,
        items: payload.items,
        ...(payload.scanWarnings?.length
          ? { scanWarnings: payload.scanWarnings }
          : {}),
      });
    } catch (e) {
      return c.json(
        {
          error: "catalog_read_failed",
          message: formatUnknownError(e),
        },
        502
      );
    }
  });

  /**
   * Item-level catalog delta: `added`, `updated`, `removed` since `sinceRevision`.
   * Returns `{ reset: true }` when the changelog window was pruned or is empty.
   */
  app.get("/api/library/catalog/changes", async (c) => {
    const sinceRaw = c.req.query("sinceRevision");
    const since = sinceRaw != null ? Math.floor(Number(sinceRaw)) : NaN;
    if (!Number.isFinite(since) || since < 0) {
      return c.json(
        {
          error: "bad_sinceRevision",
          message: "Query sinceRevision (non-negative int) is required",
        },
        400
      );
    }
    try {
      const raw = await readCatalogPayloadFromDisk();
      if (!raw) {
        return c.json({ error: "no_catalog" }, 404);
      }
      const payload = await persistCatalogHygieneIfDirty(storage, roots, raw);
      const rev = payload.catalogRevision ?? 0;
      const warnings = payload.scanWarnings?.length
        ? payload.scanWarnings.map((w) =>
            typeof w === "string" ? w : JSON.stringify(w)
          )
        : undefined;
      let body;
      if (isSqliteCatalogStoreEnabled()) {
        const store = getSqliteCatalogStoreSync();
        if (store) {
          body = buildSqlCatalogChangesResponse(
            store.getDb(),
            since,
            rev,
            payload.generatedAt,
            payload.itemCount,
            warnings
          );
        }
      }
      if (!body) {
        body = await buildCatalogChangesResponse(
          since,
          rev,
          payload.generatedAt,
          payload.itemCount,
          warnings
        );
      }
      return c.json(body);
    } catch (e) {
      return c.json(
        {
          error: "catalog_read_failed",
          message: formatUnknownError(e),
        },
        502
      );
    }
  });

  /**
   * Server-sent events: pushes catalog meta whenever `persistCatalogPayload` runs.
   * Clients still `GET /api/library/smb/catalog` to fetch the full JSON.
   */
  app.get("/api/library/catalog/events", async (c) => {
    const signal = c.req.raw.signal;
    const { readable, writable } = new TransformStream<Uint8Array, Uint8Array>();
    const writer = writable.getWriter();
    const enc = new TextEncoder();

    logHttpDevExtra("SSE /api/library/smb/catalog/events connected");

    const sseData = (obj: object) =>
      enc.encode(`data: ${JSON.stringify(obj)}\n\n`);
    const ssePing = () => enc.encode(": ping\n\n");

    let closed = false;
    const closeAll = () => {
      if (closed) return;
      closed = true;
      logHttpDevExtra("SSE /api/library/smb/catalog/events disconnected");
      clearInterval(pingIv);
      unsub();
      writer.close().catch(() => {});
    };

    const unsub = subscribeCatalogMeta((meta) => {
      if (closed || signal.aborted) return;
      void (async () => {
        const enriched = await catalogMetaWithCounts(meta);
        await writer
          .write(
            sseData({
              ok: true,
              catalogRevision: enriched.catalogRevision,
              generatedAt: enriched.generatedAt,
              itemCount: enriched.itemCount,
              ...(enriched.categoryCounts
                ? { categoryCounts: enriched.categoryCounts }
                : {}),
            })
          )
          .catch(() => closeAll());
      })();
    });

    const pingIv = setInterval(() => {
      if (closed || signal.aborted) return;
      void writer.write(ssePing()).catch(() => closeAll());
    }, 25_000);

    signal.addEventListener("abort", closeAll, { once: true });

    /* Do not await disk read before returning the stream — slow/locked meta read
     * was blocking new SSE connections and clients piled up pending sockets. */
    void (async () => {
      try {
        const m = await readCatalogMeta();
        if (m && !signal.aborted && !closed) {
          const enriched = await catalogMetaWithCounts(m);
          await writer
            .write(
              sseData({
                ok: true,
                catalogRevision: enriched.catalogRevision,
                generatedAt: enriched.generatedAt,
                itemCount: enriched.itemCount,
                ...(enriched.categoryCounts
                  ? { categoryCounts: enriched.categoryCounts }
                  : {}),
              })
            )
            .catch(() => closeAll());
        }
      } catch {
        /* no catalog file yet */
      }
    })();

    return new Response(readable, {
      headers: {
        "Content-Type": "text/event-stream; charset=utf-8",
        "Cache-Control": "no-cache, no-transform",
        Connection: "keep-alive",
        "X-Accel-Buffering": "no",
      },
    });
  });

  /**
   * Incremental reconcile: SMB walk + TMDB/TVDB/MB only for new/changed files.
   * Returns full `CatalogPayload` when the on-disk catalog changed; otherwise a small
   * `{ unchanged: true, stats, … }` object.
   */
  app.post("/api/library/catalog/incremental", async (c) => {
    const refreshMetadata = c.req.query("refreshMetadata") === "1";
    const lcRaw = (c.req.query("libraryCategory") ?? "").trim().toLowerCase();
    const allowedLc = new Set(["movie", "tv", "music", "music_video"]);
    const libraryCategory = allowedLc.has(lcRaw)
      ? (lcRaw as "movie" | "tv" | "music" | "music_video")
      : undefined;
    const scopeRootRaw = (c.req.query("scopeRoot") ?? "").trim();
    const scopePrefixRaw = (c.req.query("scopePrefix") ?? "").trim();
    const scopeRoot = scopeRootRaw.length > 0 ? Number(scopeRootRaw) : undefined;
    const scopePrefix =
      scopePrefixRaw.length > 0 ? scopePrefixRaw : undefined;
    if (scopeRootRaw.length > 0 && !Number.isFinite(scopeRoot)) {
      return c.json(
        { error: "invalid_scope_root", message: "scopeRoot must be a number" },
        400
      );
    }
    resetUserCatalogCancelState();
    try {
      const r = await reconcileLibraryCatalog(storage, roots, {
        refreshMetadata,
        mutationPriority: "interactive",
        ...(libraryCategory ? { libraryCategory } : {}),
        ...(scopeRoot != null && scopePrefix != null
            ? { scopeRoot, scopePrefix }
            : {}),
      });
      if (r.noop) {
        console.log(
          `[Home Cinema] catalog incremental noop: ` +
            `backgroundPause=${r.skippedForBackgroundPause ?? false}, ` +
            `applyQueue=${r.skippedForUserApplyQueue ?? false}, ` +
            `coalesced=${r.coalesced ?? false}, ` +
            `deferred=${r.deferredForUserSession ?? false}, ` +
            `scope=${scopePrefix ?? "full"}`
        );
        const payload =
          r.payload ??
          (await readCatalogPayloadFromDisk()) ??
          emptyCatalogPayload();
        if (!r.payload) {
          console.warn(
            "[Home Cinema] catalog incremental: noop reconcile without payload; using on-disk catalog"
          );
        }
        return c.json({
          unchanged: true,
          ...(r.skippedForBackgroundPause === true
            ? { backgroundPaused: true }
            : {}),
          ...(r.skippedForUserApplyQueue === true
            ? { skippedForUserApplyQueue: true }
            : {}),
          ...(r.deferredForUserSession === true
            ? { deferredForUserSession: true }
            : {}),
          ...(r.coalesced === true ? { coalesced: true } : {}),
          version: payload.version,
          catalogRevision: payload.catalogRevision ?? 0,
          generatedAt: payload.generatedAt,
          itemCount: payload.itemCount,
          stats: r.stats ?? {
            added: 0,
            removed: 0,
            updated: 0,
            unchanged: payload.items.length,
            stampMigrations: 0,
          },
        });
      }
      return c.json(r.payload);
    } catch (e) {
      const msg = formatUnknownError(e);
      if (msg.startsWith("no_roots_for_library_category:")) {
        const wanted = msg.split(":")[1] ?? lcRaw;
        return c.json(
          {
            error: "no_roots_for_library_category",
            wanted,
            message:
              "No Media library roots declare this `libraryCategory`. Set `libraryCategory` on each root in MEDIA_PATH_MAP_* (JSON / MOVIES / TV / MUSIC) or SMB_LIBRARY_ROOTS (e.g. movie, tv, music, music_video).",
          },
          400
        );
      }
      return c.json(
        {
          error: "catalog_incremental_failed",
          message: msg,
        },
        502
      );
    }
  });

  /** TMDB season overview text (for TV season detail UI). */
  app.get("/api/library/tv/season-info", async (c) => {
    const entry = resolveRootEntry(c, roots);
    if (!entry) return c.json({ error: "bad_root" }, 400);
    const tidRaw = c.req.query("tmdbId");
    const snRaw = c.req.query("season");
    const tid = tidRaw != null ? Math.floor(Number(tidRaw)) : NaN;
    const sn = snRaw != null ? Math.floor(Number(snRaw)) : NaN;
    if (!Number.isFinite(tid) || tid < 1 || !Number.isFinite(sn) || sn < 0) {
      return c.json({ error: "bad_tmdb_or_season" }, 400);
    }
    try {
      const overview = await runWithMetadataExternalFetchAllowed(() =>
        tmdbTvSeasonOverview(tid, sn)
      );
      return c.json({ ok: true, tmdbId: tid, season: sn, overview });
    } catch (e) {
      if (isMetadataExternalFetchPausedError(e)) {
        return c.json({ ok: false, error: "metadata_paused" }, 503);
      }
      return c.json(
        { ok: false, error: formatUnknownError(e) },
        502
      );
    }
  });

  /**
   * Music library scan with explicit modes:
   * - default / smart: Pass 1+2 first time; Pass 2 only when local pass complete
   * - `?mode=local` Pass 1 only (optional `paths` in JSON body)
   * - `?mode=remote` Pass 2 only
   * - `?mode=full` Pass 1+2 with optional purge (`forcePurge=1`)
   * `?async=1` returns 202 immediately; poll `/catalog/status`.
   */
  app.post("/api/library/music/scan", async (c) => {
    const asyncStart = c.req.query("async") === "1";
    const modeRaw = (c.req.query("mode") ?? "").trim().toLowerCase();
    const scanMode: MusicScanMode | undefined =
      modeRaw === "local" ||
      modeRaw === "remote" ||
      modeRaw === "full" ||
      modeRaw === "smart"
        ? (modeRaw as MusicScanMode)
        : undefined;
    const forcePurge = c.req.query("forcePurge") === "1";
    let scopePaths: string[] | undefined;
    try {
      const body = (await c.req.json().catch(() => null)) as {
        paths?: unknown;
      } | null;
      if (body && Array.isArray(body.paths)) {
        scopePaths = body.paths.filter(
          (p): p is string => typeof p === "string" && p.trim().length > 0
        );
      }
    } catch {
      /* no body */
    }
    const scanOpts: {
      mode?: MusicScanMode;
      scopePaths?: string[];
      forcePurge?: boolean;
    } = {
      mode: scanMode,
      scopePaths,
      forcePurge,
    };
    try {
      if (asyncStart) {
        preemptBackgroundCatalogMutationsForInteractive();
        beginMetadataApplyMutation();
        console.log(
          "[Home Cinema] async music scan accepted (poll /catalog/status)."
        );
        // Respond before catalog queue work so clients are not blocked when the
        // server is mid-write on a large catalog JSON payload.
        setImmediate(() => {
          void (async () => {
            try {
              await runMusicLibraryScanInteractive(storage, roots, scanOpts);
            } catch (e) {
              if (isMetadataExternalFetchPausedError(e)) return;
              console.warn(
                "[Home Cinema] async music scan failed:",
                formatUnknownError(e)
              );
            } finally {
              endMetadataApplyMutation();
            }
          })();
        });
        return c.json({ ok: true, started: true }, 202);
      }
      beginMetadataApplyMutation();
      try {
        const r = await runMusicLibraryScanInteractive(storage, roots, scanOpts);
        const snap = await readCatalogPayloadFromDisk();
        return c.json({ ok: true, result: r, catalog: snap });
      } finally {
        endMetadataApplyMutation();
      }
    } catch (e) {
      if (isMetadataExternalFetchPausedError(e)) {
        return jsonMetadataPaused(c);
      }
      return c.json(
        { error: "music_scan_failed", message: formatUnknownError(e) },
        502
      );
    }
  });

  app.post("/api/library/music/scan/cancel", async (c) => {
    cancelMetadataApplyJobs();
    requestUserCatalogCancel();
    return c.json({ ok: true, cancelled: true });
  });

  /**
   * Refresh Fanart.tv portraits + Wikidata bios for every folder artist in the music catalog.
   * `?async=1` returns 202 immediately; poll `/catalog/status` (`phase: portraits`).
   */
  app.post("/api/library/music/artist-profiles/refresh", async (c) => {
    const asyncStart = c.req.query("async") === "1";
    try {
      if (asyncStart) {
        preemptBackgroundCatalogMutationsForInteractive();
        beginMetadataApplyMutation();
        setImmediate(() => {
          void (async () => {
            try {
              await runMusicArtistProfilesRefreshInteractive(storage, roots);
            } catch (e) {
              if (isMetadataExternalFetchPausedError(e)) return;
              console.warn(
                "[Home Cinema] async artist profiles refresh failed:",
                formatUnknownError(e)
              );
            } finally {
              endMetadataApplyMutation();
            }
          })();
        });
        return c.json({ ok: true, started: true }, 202);
      }
      beginMetadataApplyMutation();
      try {
        const r = await runMusicArtistProfilesRefreshInteractive(storage, roots);
        return c.json({ ok: true, result: r });
      } finally {
        endMetadataApplyMutation();
      }
    } catch (e) {
      if (isMetadataExternalFetchPausedError(e)) {
        return jsonMetadataPaused(c);
      }
      return c.json(
        {
          error: "artist_profiles_refresh_failed",
          message: formatUnknownError(e),
        },
        502
      );
    }
  });

  /**
   * Apply a manual MusicBrainz artist pick: Fanart portrait + Wikidata bio cache,
   * stamp MBID + portrait on matching music catalog rows.
   * Body: `{ pathArtist, artistMbid, paths? }`
   */
  app.post("/api/library/music/artist-profile/apply", async (c) => {
    let body: unknown;
    try {
      body = await c.req.json();
    } catch {
      return c.json({ error: "invalid_json" }, 400);
    }
    if (!body || typeof body !== "object") {
      return c.json({ error: "invalid_body" }, 400);
    }
    const b = body as Record<string, unknown>;
    const pathArtist =
      typeof b.pathArtist === "string" ? b.pathArtist.trim() : "";
    const artistMbid =
      typeof b.artistMbid === "string" ? b.artistMbid.trim() : "";
    if (!pathArtist) return c.json({ error: "pathArtist_required" }, 400);
    if (!/^[0-9a-f-]{36}$/i.test(artistMbid)) {
      return c.json({ error: "bad_artist_mbid" }, 400);
    }
    const pathsRaw = b.paths;
    const paths =
      Array.isArray(pathsRaw) && pathsRaw.length > 0
        ? pathsRaw
            .filter((p): p is string => typeof p === "string")
            .map((p) => normalizeLibraryCatalogRelPath(p))
            .filter((p) => p.length > 0)
        : undefined;

    beginMetadataApplyMutation();
    try {
      const result = await runWithMetadataExternalFetchAllowed(() =>
        applyMusicArtistProfilePick(storage, {
          pathArtist,
          artistMbid,
          paths,
        })
      );
      if (!result) {
        return c.json({ error: "catalog_patch_failed" }, 500);
      }
      return c.json(
        catalogApplyPatchJson(result.payload, result.updatedItems)
      );
    } catch (e) {
      if (isMetadataExternalFetchPausedError(e)) return jsonMetadataPaused(c);
      const msg = formatUnknownError(e);
      if (msg.includes("no_matching_music_tracks")) {
        return c.json({ error: "no_matching_music_tracks", message: msg }, 404);
      }
      return c.json(
        { error: "artist_profile_apply_failed", message: msg },
        502
      );
    } finally {
      endMetadataApplyMutation();
    }
  });

  /**
   * Artist portrait for Music UI (Fanart.tv `artistthumb` by MusicBrainz artist MBID).
   * Cached on disk under `data/artist-meta-cache.d/`.
   */
  app.get("/api/library/music/artist-meta", async (c) => {
    const artistMbid = (c.req.query("artistMbid") ?? "").trim();
    if (!/^[0-9a-f-]{36}$/i.test(artistMbid)) {
      return c.json({ error: "bad_artist_mbid" }, 400);
    }
    const refresh = c.req.query("refresh") === "1";
    if (!refresh) {
      const cached = await getCachedArtistMeta(artistMbid);
      if (cached) {
        const meta = await runWithMetadataExternalFetchAllowed(() =>
          hydrateArtistMetaPosterCache(cached)
        );
        return c.json({ ok: true, cached: true, meta });
      }
    } else {
      await deleteCachedArtistMeta(artistMbid);
    }
    try {
      const meta = await runWithMetadataExternalFetchAllowed(() =>
        resolveArtistMeta(artistMbid, { refresh })
      );
      return c.json({ ok: true, cached: false, meta });
    } catch (e) {
      if (isMetadataExternalFetchPausedError(e)) {
        return c.json({ ok: false, error: "metadata_paused" }, 503);
      }
      return c.json(
        {
          ok: false,
          error: "artist_meta_failed",
          message: formatUnknownError(e),
        },
        502
      );
    }
  });

  /**
   * Batch prefetch artist portraits for faster UI warmup.
   * Body: `{ "artistMbids": string[] }`
   */
  app.post("/api/library/music/artist-meta/prefetch", async (c) => {
    let body: unknown;
    try {
      body = await c.req.json();
    } catch {
      return c.json({ error: "invalid_json" }, 400);
    }
    if (!body || typeof body !== "object" || Array.isArray(body)) {
      return c.json({ error: "invalid_body" }, 400);
    }
    const raw = (body as Record<string, unknown>).artistMbids;
    const arr = Array.isArray(raw) ? raw : [];
    const mbids = [...new Set(arr.map((x) => String(x ?? "").trim()))].filter(
      (s) => /^[0-9a-f-]{36}$/i.test(s)
    );
    if (mbids.length === 0) {
      return c.json({
        ok: true,
        requested: 0,
        cachedHits: 0,
        fetched: 0,
        failed: 0,
      });
    }

    let cachedHits = 0;
    let fetched = 0;
    let failed = 0;

    const concurrency = Math.max(
      1,
      Math.min(
        6,
        Math.floor(
          Number(process.env.MUSIC_ARTIST_META_PREFETCH_CONCURRENCY ?? "3")
        ) || 3
      )
    );
    let next = 0;

    const worker = async () => {
      for (;;) {
        const idx = next++;
        if (idx >= mbids.length) break;
        const artistMbid = mbids[idx]!;
        try {
          const cached = await getCachedArtistMeta(artistMbid);
          if (cached) {
            cachedHits++;
            continue;
          }
          await runWithMetadataExternalFetchAllowed(() =>
            resolveArtistMeta(artistMbid)
          );
          fetched++;
        } catch (e) {
          if (isMetadataExternalFetchPausedError(e)) throw e;
          failed++;
        }
      }
    };

    try {
      await Promise.all(
        Array.from({ length: Math.min(concurrency, mbids.length) }, () =>
          worker()
        )
      );
      return c.json({
        ok: true,
        requested: mbids.length,
        cachedHits,
        fetched,
        failed,
      });
    } catch (e) {
      if (isMetadataExternalFetchPausedError(e)) {
        return c.json({ ok: false, error: "metadata_paused" }, 503);
      }
      return c.json(
        {
          ok: false,
          error: "artist_meta_prefetch_failed",
          message: formatUnknownError(e),
        },
        502
      );
    }
  });

  /** M3U playlist of `smb://…` MRLs (direct NAS playback in VLC/mpv) for one TMDB season. */
  app.get("/api/library/playlist.m3u", async (c) => {
    const kind = (c.req.query("kind") ?? "").trim().toLowerCase();
    if (kind !== "tv_season") {
      return c.text("#EXTM3U\n#EXTINF:-1,Use kind=tv_season\n\n", 400, {
        "Content-Type": "audio/x-mpegurl; charset=utf-8",
      });
    }
    const tidRaw = c.req.query("tmdbId");
    const snRaw = c.req.query("season");
    const tid = tidRaw != null ? Math.floor(Number(tidRaw)) : NaN;
    const sn = snRaw != null ? Math.floor(Number(snRaw)) : NaN;
    if (!Number.isFinite(tid) || tid < 1 || !Number.isFinite(sn) || sn < 0) {
      return c.text("#EXTM3U\n#EXTINF:-1,Bad tmdbId or season\n\n", 400, {
        "Content-Type": "audio/x-mpegurl; charset=utf-8",
      });
    }
    const rootRaw = c.req.query("root");
    const root =
      rootRaw != null && rootRaw !== ""
        ? Math.floor(Number(rootRaw))
        : undefined;
    try {
      const body = await buildTvSeasonPlaylistM3u(
        c,
        {
          tmdbId: tid,
          season: sn,
          /* root=0 matched nothing in the catalog and produced an empty M3U. */
          ...(root != null && Number.isFinite(root) && root > 0 ? { root } : {}),
        },
        roots
      );
      return c.text(body, 200, {
        "Content-Type": "audio/x-mpegurl; charset=utf-8",
        "Cache-Control": "no-store",
      });
    } catch (e) {
      if (isMetadataExternalFetchPausedError(e)) {
        return c.text(
          "#EXTM3U\n#EXTINF:-1,Catalog background paused — unpause to build this playlist\n\n",
          200,
          {
            "Content-Type": "audio/x-mpegurl; charset=utf-8",
            "Cache-Control": "no-store",
          }
        );
      }
      return c.text(
        `#EXTM3U\n#EXTINF:-1,${formatUnknownError(e)}\n\n`,
        502,
        {
          "Content-Type": "audio/x-mpegurl; charset=utf-8",
          "Cache-Control": "no-store",
        }
      );
    }
  });

  /** Live scan status + last saved catalog meta (from disk cache; no SMB). */
  app.get("/api/library/catalog/status", async (c) => {
    return c.json(await libraryCatalogStatusPayload());
  });

  /** Best-effort cancel for the current catalog scan/enrich and metadata-apply jobs. */
  app.post("/api/library/catalog/cancel", async (c) => {
    cancelMetadataApplyJobs();
    requestUserCatalogCancel();
    abortCatalogMutationsForUserCancel();
    return c.json({ ok: true });
  });

  /**
   * User Fix metadata / apply: preempt category refresh and queued bulk catalog work
   * without marking in-flight metadata-apply jobs cancelled.
   */
  app.post("/api/library/catalog/preempt-user-priority", async (c) => {
    preemptCatalogMutationsForUserMetadataApply();
    return c.json({ ok: true });
  });

  /**
   * Read whether timer-driven reconciles and stale-metadata refresh are paused.
   */
  app.get("/api/library/catalog/background-pause", (c) => {
    return c.json({
      ok: true,
      paused: isCatalogBackgroundPaused(),
    });
  });

  /**
   * Pause or resume **automatic** Library catalog / metadata work (server timers, stale-metadata queue,
   * and TTL-triggered implicit full rebuilds on `GET …/catalog`). Explicit routes
   * (`POST …/catalog/incremental`, `GET …/catalog?refresh=1`, per-tab metadata refresh, apply /
   * apply-async) still run and temporarily hold the same pause slot via
   * [beginMetadataApplyMutation] so timers do not overlap them.
   */
  app.put("/api/library/catalog/background-pause", async (c) => {
    let body: unknown;
    try {
      body = await c.req.json();
    } catch {
      return c.json({ error: "invalid_json" }, 400);
    }
    if (!body || typeof body !== "object" || Array.isArray(body)) {
      return c.json({ error: "invalid_body" }, 400);
    }
    const p = body as Record<string, unknown>;
    const raw = p.paused;
    if (typeof raw !== "boolean") {
      return c.json({ error: "paused_boolean_required" }, 400);
    }
    setCatalogBackgroundPaused(raw);
    return c.json({ ok: true, paused: raw });
  });

  /**
   * - With JSON body `{ "catalogCategory": "movie"|"tv"|"music"|"music_video" }`: synchronously
   *   re-resolve metadata for every row in that tab; returns full catalog JSON or `{ unchanged: true, … }`.
   *   For `music`, re-resolves every audio row with MusicBrainz (batch prefetch + per-file MB),
   *   release track order / canonical album title / dates / durations (same enrichment as background
   *   catalog walks), bypasses `manualPick` locks so “Refresh” can replace prior Fix metadata rows,
   *   then post-save poster hydration (CAA/TMDB URLs → `posterLocalKey`).
   *   For `music_video`, also walks SMB to discover files under `Music Videos/` (etc.) so the tab
   *   can populate when there were no `music_video` rows yet; then **IMVDb** (no TMDB/TVDB).
   * - With empty / non-JSON body: legacy queue for stale-schema metadata refresh (returns
   *   immediately; poll `/catalog/status` or SSE).
   */
  app.post("/api/library/catalog/metadata-refresh", async (c) => {
    const asyncStart = c.req.query("async") === "1";
    const ct = (c.req.header("content-type") ?? "").toLowerCase();
    if (ct.includes("application/json")) {
      let body: unknown;
      try {
        body = await c.req.json();
      } catch {
        return c.json({ error: "invalid_json" }, 400);
      }
      if (body && typeof body === "object" && !Array.isArray(body)) {
        const catRaw = String(
          (body as Record<string, unknown>).catalogCategory ?? ""
        )
          .trim()
          .toLowerCase();
        if (catRaw.length > 0) {
          const allowed: CatalogCategory[] = [
            "movie",
            "tv",
            "music",
            "music_video",
          ];
          if (!allowed.includes(catRaw as CatalogCategory)) {
            return c.json({ error: "bad_catalog_category" }, 400);
          }
          const catalogCategory = catRaw as CatalogCategory;
          const performCategoryRefresh = async (): Promise<
            | { unchanged: true; catalogCategory: CatalogCategory; version: number; catalogRevision: number; generatedAt: string; itemCount: number }
            | Record<string, unknown>
          > => {
            const r = await runWithMetadataExternalFetchAllowed(() =>
              refreshCatalogMetadataForCategory(storage, roots, catalogCategory)
            );
            const snap = await readCatalogPayloadFromDisk();
            if (!snap) {
              throw new Error("no_catalog");
            }
            if (r.noop) {
              return {
                unchanged: true,
                catalogCategory,
                version: snap.version,
                catalogRevision: snap.catalogRevision ?? 0,
                generatedAt: snap.generatedAt,
                itemCount: snap.itemCount,
              };
            }
            return snap as unknown as Record<string, unknown>;
          };
          try {
            if (asyncStart) {
              resetUserCatalogCancelState();
              preemptBackgroundCatalogMutationsForInteractive();
              preemptInteractiveReconcileForCategoryMetadataRefresh();
              beginMetadataApplyMutation();
              announceCategoryMetadataRefreshStarting(catalogCategory);
              logCatalogTrace("refresh", `async ${catalogCategory} accepted`, {
                metadataApplyDepth: getMetadataApplyMutationDepth(),
              });
              console.log(
                `[Home Cinema] async ${catalogCategory} metadata refresh accepted (poll /catalog/status).`
              );
              setImmediate(() => {
                void (async () => {
                  try {
                    await performCategoryRefresh();
                  } catch (e) {
                    if (isMetadataExternalFetchPausedError(e)) return;
                    const msg = formatUnknownError(e);
                    if (
                      msg.includes("catalog_preempted") ||
                      msg.includes("catalog_cancelled")
                    ) {
                      markCategoryMetadataRefreshFailed(
                        "Refresh interrupted — try again"
                      );
                    } else {
                      markCategoryMetadataRefreshFailed(
                        `Metadata refresh failed: ${msg}`
                      );
                    }
                    console.warn(
                      "[Home Cinema] async category metadata refresh failed:",
                      msg
                    );
                  } finally {
                    endMetadataApplyMutation();
                  }
                })();
              });
              return c.json({ ok: true, started: true, catalogCategory }, 202);
            }
            const out = await performCategoryRefresh();
            return c.json(out);
          } catch (e) {
            if (isMetadataExternalFetchPausedError(e)) {
              return jsonMetadataPaused(c);
            }
            return c.json(
              {
                error: "metadata_refresh_failed",
                message: formatUnknownError(e),
              },
              502
            );
          }
        }
      }
    }

    if (isCatalogBackgroundPaused()) {
      return c.json({ ok: false, paused: true, queued: false });
    }
    resetUserCatalogCancelState();
    void refreshStaleCatalogMetadata(storage, roots, {
      mutationPriority: "background",
    }).catch((e) => {
      console.error(
        "[Home Cinema] Library catalog metadata-refresh failed:",
        formatUnknownError(e)
      );
    });
    return c.json({ ok: true, queued: true });
  });

  /** On-disk poster from catalog enrichment (TMDB/TVDB/MB URLs cached on the server). */
  app.get("/api/library/poster/:name", async (c) => {
    const name = c.req.param("name");
    const hit = await readPosterBytes(name);
    if (!hit) return c.body(null, 404);
    return new Response(new Uint8Array(hit.body), {
      status: 200,
      headers: {
        "Content-Type": hit.contentType,
        "Cache-Control": "public, max-age=31536000, immutable",
      },
    });
  });

  app.get("/api/library/fs/browse", async (c) => {
    const entry = resolveRootEntry(c, roots);
    if (!entry) return c.json({ error: "bad_root" }, 400);
    const rel = c.req.query("path") ?? "";
    try {
      const safe = safeRelativeLibraryPath(rel);
      const target = libraryPathToTargetEntry(entry, rel);
      const entries = await storage.listDirectory(target);
      const sorted = [...entries].sort((a, b) => {
        if (a.isDirectory !== b.isDirectory) return a.isDirectory ? -1 : 1;
        return a.name.localeCompare(b.name, undefined, { sensitivity: "base" });
      });
      return c.json({
        root: entry.id,
        path: safe,
        entries: sorted.map((e) => ({
          name: e.name,
          type: e.isDirectory ? "dir" : "file",
          size: e.size ?? null,
        })),
      });
    } catch (e) {
      return c.json(
        {
          error: "browse_failed",
          message: formatUnknownError(e),
        },
        502
      );
    }
  });

  /**
   * Cheap `smb://…` MRL for the file (no TMDB). Use for desktop players so they
   * read the share like VLC opened from the file manager, not via the HTTP proxy.
   */
  app.get("/api/library/media-streams", async (c) => {
    const entry = resolveRootEntry(c, roots);
    if (!entry) return c.json({ error: "bad_root" }, 400);
    const rel = c.req.query("path");
    if (!rel) return c.json({ error: "missing_path" }, 400);
    try {
      safeRelativeLibraryPath(rel);
      const base = path.basename(rel.replace(/[/\\]/g, "/"));
      if (!isVideoFile(base)) {
        return c.json(
          { error: "video_only", message: "Media streams are for video files." },
          400
        );
      }
      const norm = normalizeLibraryCatalogRelPath(rel);
      let siblings: Awaited<ReturnType<typeof listSiblingSubtitles>> = [];
      try {
        siblings = await listSiblingSubtitles(storage, entry, norm);
      } catch {
        siblings = [];
      }
      const result = await probeMediaStreamsForLibraryFile(entry.id, rel);
      if (!result.ok) {
        // Prefer 4xx/503 over 502: Cloudflare replaces origin 502 with a
        // CORS-less error page → browsers report "Failed to fetch".
        // Still return sibling .srt discovery so clients can sideload without
        // a successful ffprobe (e.g. transient probe auth/path issues).
        const status = result.error === "ffmpeg_missing" ? 503 : 422;
        return c.json(
          {
            error: result.error,
            message: result.message,
            siblingSubtitles: siblings,
          },
          status
        );
      }
      return c.json({
        ...result,
        siblingSubtitles: siblings,
      });
    } catch (e) {
      return c.json(
        {
          error: "bad_path",
          message: formatUnknownError(e),
        },
        400
      );
    }
  });

  /**
   * Soft Stack chapter tile still: ffmpeg seek → cached WebP.
   * Query: root, path, startSec.
   */
  app.get("/api/library/chapter-thumb", async (c) => {
    const entry = resolveRootEntry(c, roots);
    if (!entry) return c.json({ error: "bad_root" }, 400);
    const rel = c.req.query("path");
    if (!rel) return c.json({ error: "missing_path" }, 400);
    const startRaw = c.req.query("startSec");
    const startSec = startRaw != null && startRaw !== "" ? Number(startRaw) : NaN;
    if (!Number.isFinite(startSec) || startSec < 0) {
      return c.json(
        { error: "bad_start", message: "startSec must be a non-negative number." },
        400
      );
    }
    try {
      safeRelativeLibraryPath(rel);
      const base = path.basename(rel.replace(/[/\\]/g, "/"));
      if (!isVideoFile(base)) {
        return c.json(
          { error: "video_only", message: "Chapter thumbs are for video files." },
          400
        );
      }
      const target = libraryPathToTargetEntry(entry, rel);
      const result = await getChapterThumbForLibraryFile({
        rootId: entry.id,
        rel,
        startSec,
        localAbsolutePath:
          target.backend === "local" ? target.absolutePath : null,
      });
      if (!result.ok) {
        const status = result.error === "ffmpeg_missing" ? 503 : 422;
        return c.json(
          { error: result.error, message: result.message },
          status
        );
      }
      return new Response(new Uint8Array(result.bytes), {
        status: 200,
        headers: {
          "Content-Type": result.contentType,
          "Cache-Control": "public, max-age=86400",
          ...(result.cacheHit ? { "X-HomeCinema-Cache": "hit" } : {}),
        },
      });
    } catch (e) {
      return c.json(
        {
          error: "bad_path",
          message: formatUnknownError(e),
        },
        400
      );
    }
  });

  app.get("/api/library/direct-url", async (c) => {
    const entry = resolveRootEntry(c, roots);
    if (!entry) return c.json({ error: "bad_root" }, 400);
    const rel = c.req.query("path");
    if (!rel) return c.json({ error: "missing_path" }, 400);
    try {
      safeRelativeLibraryPath(rel);
      const target = libraryPathToTargetEntry(entry, rel);
      const directPlayUrl = libraryFileRefToDirectPlayUrlOrNull(target);
      return c.json({
        backend: entry.backend,
        directPlayUrl,
        ...(directPlayUrl != null ? { smbDirectPlayUrl: directPlayUrl } : {}),
      });
    } catch (e) {
      return c.json(
        {
          error: "bad_path",
          message: formatUnknownError(e),
        },
        400
      );
    }
  });

  app.get("/api/library/cast/hls/:sessionId/:asset{.+}", async (c) => {
    const sessionId = c.req.param("sessionId");
    if (!sessionId) return c.json({ error: "missing_session" }, 400);
    const wildcard = c.req.param("asset") ?? "master.m3u8";
    const asset = await readCastHlsAssetRangedAsync(
      sessionId,
      wildcard,
      c.req.header("Range")
    );
    if (!asset) return c.json({ error: "hls_not_found" }, 404);
    const headers: Record<string, string> = {
      ...castHlsCorsHeaders(),
      "Content-Type": asset.contentType,
      "Accept-Ranges": "bytes",
    };
    if (asset.contentRange) headers["Content-Range"] = asset.contentRange;
    if (asset.status === 206 || asset.status === 200) {
      headers["Content-Length"] = String(asset.body.length);
    }
    return new Response(new Uint8Array(asset.body), {
      status: asset.status,
      headers,
    });
  });

  /**
   * Kick off cast-remux spool in the background and return immediately.
   * Browsers (and Caddy) must not wait on `/api/library/file?cast=1&remux=1`
   * for the full encode — that hangs until first byte and looks like a CORS failure.
   */
  app.post("/api/library/remux/warm", async (c) => {
    const entry = resolveRootEntry(c, roots);
    if (!entry) return c.json({ error: "bad_root" }, 400);
    const rel =
      c.req.query("path") ||
      ((await c.req.json().catch(() => null)) as { path?: string } | null)?.path;
    if (!rel || typeof rel !== "string") {
      return c.json({ error: "missing_path" }, 400);
    }
    if (!isFfmpegAvailable()) {
      return c.json(
        {
          error: "ffmpeg_missing",
          hint: "Install ffmpeg (and ffprobe) on the server for remux playback.",
        },
        503
      );
    }
    try {
      safeRelativeLibraryPath(rel);
      const target = libraryPathToTargetEntry(entry, rel);
      const base = path.basename(rel.replace(/[/\\]/g, "/"));
      if (!isVideoFile(base)) {
        return c.json({ error: "remux_video_only", message: rel }, 400);
      }
      const startRaw = c.req.query("startSec");
      let startSec: number | undefined;
      if (startRaw != null && startRaw !== "") {
        const n = Number(startRaw);
        if (Number.isFinite(n) && n >= 0.05) startSec = n;
      }
      const remuxOpts: RemuxStreamOptions = {};
      if (startSec != null) remuxOpts.startSec = startSec;
      const label = `root=${entry.id} path=${rel}`;
      console.log(`[Home Cinema] remux warm requested ${label}`);
      void ensureCastRemuxFile({
        storage,
        fileRef: target,
        requestUrl: c.req.url,
        logicalFileName: base,
        root: entry.id,
        rel,
        streamOpts: Object.keys(remuxOpts).length > 0 ? remuxOpts : undefined,
        abortSignal: new AbortController().signal,
      })
        .then(() =>
          console.log(`[Home Cinema] remux warm ready ${label}`)
        )
        .catch((e) =>
          console.warn(
            `[Home Cinema] remux warm failed ${label}:`,
            formatUnknownError(e)
          )
        );
      return c.json({ ok: true, warming: true, root: entry.id, path: rel });
    } catch (e) {
      return c.json(
        {
          error: "remux_warm_failed",
          message: formatUnknownError(e),
        },
        400
      );
    }
  });

  app.get("/api/library/file", async (c) => {
    const entry = resolveRootEntry(c, roots);
    if (!entry) return c.json({ error: "bad_root" }, 400);
    const rel = c.req.query("path");
    if (!rel) return c.json({ error: "missing_path" }, 400);
    const wantRemux =
      c.req.query("remux") === "1" || c.req.query("remux") === "true";
    const wantCast =
      c.req.query("cast") === "1" || c.req.query("cast") === "true";
    try {
      const target = libraryPathToTargetEntry(entry, rel);
      const base = path.basename(rel.replace(/[/\\]/g, "/"));

      if (wantCast) {
        if (!isVideoFile(base)) {
          return c.json(
            { error: "remux_video_only", message: rel },
            400
          );
        }
        const needsRemux = wantRemux || castFileNeedsRemux(base);
        if (!needsRemux) {
          return respondWithLibraryRange(c, storage, target, base);
        }
        if (!isFfmpegAvailable()) {
          return c.json(
            {
              error: "ffmpeg_missing",
              hint: "Install ffmpeg (and ffprobe) on the server for cast remux playback.",
            },
            503
          );
        }
        const startRaw = c.req.query("startSec");
        let startSec: number | undefined;
        if (startRaw != null && startRaw !== "") {
          const n = Number(startRaw);
          if (Number.isFinite(n) && n >= 0.05) startSec = n;
        }
        const remuxOpts: RemuxStreamOptions = {};
        if (startSec != null) remuxOpts.startSec = startSec;
        const remuxLabel = `root=${entry.id} path=${rel}${startSec != null ? ` startSec=${startSec}` : ""}`;
        console.log(`[Home Cinema] cast remux request ${remuxLabel}`);
        const remuxT0 = Date.now();
        let spoolPath: string;
        try {
          spoolPath = await ensureCastRemuxFile({
            storage,
            fileRef: target,
            requestUrl: c.req.url,
            logicalFileName: base,
            root: entry.id,
            rel,
            streamOpts: Object.keys(remuxOpts).length > 0 ? remuxOpts : undefined,
            abortSignal: c.req.raw.signal,
          });
        } catch (e) {
          console.error(
            `[Home Cinema] cast remux failed ${remuxLabel} after ${Date.now() - remuxT0}ms:`,
            formatUnknownError(e)
          );
          return c.json(
            {
              error: "cast_remux_failed",
              message: formatUnknownError(e),
            },
            502
          );
        }
        console.log(
          `[Home Cinema] cast remux ready ${remuxLabel} in ${Date.now() - remuxT0}ms`
        );
        return respondWithLocalFileRange(c, spoolPath, "video/mp4");
      }

      if (wantRemux) {
        if (!isVideoFile(base)) {
          return c.json(
            { error: "remux_video_only", message: rel },
            400
          );
        }
        if (!isFfmpegAvailable()) {
          return c.json(
            {
              error: "ffmpeg_missing",
              hint: "Install ffmpeg (and ffprobe) on the server for remux playback.",
            },
            503
          );
        }
        const startRaw = c.req.query("startSec");
        let startSec: number | undefined;
        if (startRaw != null && startRaw !== "") {
          const n = Number(startRaw);
          if (Number.isFinite(n) && n >= 0.05) startSec = n;
        }
        // Prefer a finished cast spool when warm — Range seeks, no live encode hitch.
        const readySpool = peekReadyCastRemuxFile(
          entry.id,
          rel,
          startSec ?? 0
        );
        if (readySpool) {
          return respondWithLocalFileRange(c, readySpool, "video/mp4");
        }
        const audioIndex = parseOptionalFfprobeStreamIndex(
          c.req.query("audioIndex")
        );
        const subtitleIndex = parseOptionalFfprobeSubtitleIndex(
          c.req.query("subtitleIndex")
        );
        const remuxOpts: RemuxStreamOptions = {};
        if (startSec != null) remuxOpts.startSec = startSec;
        if (audioIndex != null) remuxOpts.audioIndex = audioIndex;
        if (subtitleIndex !== undefined) remuxOpts.subtitleIndex = subtitleIndex;
        const maxHRaw = c.req.query("maxHeight");
        if (maxHRaw != null && maxHRaw !== "") {
          const n = Number(maxHRaw);
          if (Number.isFinite(n) && n >= 240) remuxOpts.maxHeight = Math.round(n);
        }
        // startSec>0 → path/HTTP (seekable). Pipe+`-ss` on SSH reads from byte 0
        // and hangs continue-watching remux. startSec=0 still prefers storage pipe
        // to avoid HTTP loopback saturating the event loop.
        const input = resolveCastRemuxInput(
          storage,
          target,
          c.req.url,
          entry.id,
          rel,
          { startSec }
        );
        if (startSec != null && startSec > 0.05) {
          console.log(
            `[Home Cinema] live remux resume root=${entry.id} startSec=${startSec.toFixed(1)} via ${input.kind}`
          );
        }
        const stream = remuxLibraryInputToFmp4(
          input,
          base,
          c.req.raw.signal,
          Object.keys(remuxOpts).length > 0 ? remuxOpts : undefined
        );
        return new Response(stream, {
          status: 200,
          headers: {
            "Content-Type": "video/mp4",
            "Cache-Control": "no-store",
            "Access-Control-Allow-Origin": "*",
            "Access-Control-Allow-Headers":
              "Range, Content-Type, Authorization, Accept, Origin",
            "Access-Control-Expose-Headers":
              "Content-Length, Content-Range, Accept-Ranges",
            "Access-Control-Allow-Methods": "GET, HEAD, OPTIONS",
          },
        });
      }

      return respondWithLibraryRange(c, storage, target, base);
    } catch (e) {
      return c.json(
        {
          error: "bad_path",
          message: formatUnknownError(e),
        },
        400
      );
    }
  });

  /** On-demand ffmpeg cropdetect for playback preflight (session-scoped; not catalog-gated). */
  app.post("/api/library/picture-bounds/probe", async (c) => {
    const entry = resolveRootEntry(c, roots);
    if (!entry) return c.json({ error: "bad_root" }, 400);
    const rel = c.req.query("path");
    if (!rel?.trim()) return c.json({ error: "missing_path" }, 400);
    try {
      safeRelativeLibraryPath(rel);
      const base = path.basename(rel.replace(/[/\\]/g, "/"));
      if (!isVideoFile(base)) {
        return c.json({ error: "not_a_video_file", message: rel }, 400);
      }
      if (!isFfmpegAvailable()) {
        return c.json(
          {
            error: "ffmpeg_unavailable",
            message: "ffmpeg is required for picture bounds probing",
          },
          503
        );
      }
      const durationRaw = c.req.query("durationSec");
      const durationSec =
        durationRaw != null && durationRaw.trim() !== ""
          ? Number(durationRaw)
          : null;
      const bounds = await probePictureBoundsOnDemand(storage, entry, rel, {
        durationSec:
          durationSec != null && Number.isFinite(durationSec) && durationSec > 0
            ? durationSec
            : null,
      });
      if (!bounds) {
        return c.json(
          {
            error: "probe_failed",
            message: "Could not detect picture bounds for this file",
          },
          422
        );
      }
      return c.json({
        pictureCropLeft: bounds.pictureCropLeft,
        pictureCropRight: bounds.pictureCropRight,
        pictureCropTop: bounds.pictureCropTop,
        pictureCropBottom: bounds.pictureCropBottom,
        activePictureWidth: bounds.activePictureWidth,
        activePictureHeight: bounds.activePictureHeight,
        displayAspectRatio: bounds.displayAspectRatio,
        pictureBoundsConfidence: bounds.pictureBoundsConfidence,
        probedAt: bounds.pictureBoundsProbedAt,
      });
    } catch (e) {
      return c.json(
        {
          error: "bad_path",
          message: formatUnknownError(e),
        },
        400
      );
    }
  });

  /**
   * [SubDL](https://subdl.com/) — search subtitles using metadata cache + filename, plus
   * optional query overrides (`tmdb_id`, `film_name`, `type`, `season_number`, …).
   * Set **`ignore_catalog_ids=1`** to drop cached **TMDB id** (and default title) so SubDL
   * matches on `film_name` / filename only — use when library metadata points at the wrong release.
   * Requires `SUBDL_API_KEY` on the server.
   */
  app.get("/api/library/subdl/search", async (c) => {
    const entry = resolveRootEntry(c, roots);
    if (!entry) return c.json({ error: "bad_root" }, 400);
    const relRaw = c.req.query("path");
    if (!relRaw?.trim()) return c.json({ error: "missing_path" }, 400);
    if (!subdlApiKeyConfigured()) {
      return c.json(
        {
          ok: false,
          error: "subdl_not_configured",
          message:
            "Set SUBDL_API_KEY on the Home Cinema server (free API key from https://subdl.com/panel/api after sign-in).",
        },
        503
      );
    }
    try {
      safeRelativeLibraryPath(relRaw);
      const base = path.basename(relRaw.replace(/[/\\]/g, "/"));
      if (!isVideoFile(base)) {
        return c.json({ error: "not_a_video_file", message: relRaw }, 400);
      }
      const meta =
        (await metadataCacheGet<Record<string, unknown>>(
          libraryMetadataCacheKey(entry.id, relRaw)
        )) ?? {};
      const hints = buildSubdlHintsFromRequest(c, meta, base);
      const payload = await runWithMetadataExternalFetchAllowed(() =>
        subdlSearchSubtitles(hints)
      );
      return c.json({
        ok: true as const,
        provider: "subdl" as const,
        root: entry.id,
        path: normalizeLibraryCatalogRelPath(relRaw),
        totalCount: payload.totalCount,
        candidates: payload.candidates,
      });
    } catch (e) {
      if (isMetadataExternalFetchPausedError(e)) return jsonMetadataPaused(c);
      return c.json(
        {
          ok: false,
          error: "subdl_search_failed",
          message: formatUnknownError(e),
        },
        502
      );
    }
  });

  /**
   * Last-downloaded muxed SRT for this SMB file (no SubDL call). 404 if none.
   * Query: `root`, `path` (same as other Media library routes).
   */
  app.get("/api/library/subdl/local", async (c) => {
    const entry = resolveRootEntry(c, roots);
    if (!entry) return c.json({ error: "bad_root" }, 400);
    const relRaw = c.req.query("path");
    if (!relRaw?.trim()) return c.json({ error: "missing_path" }, 400);
    try {
      safeRelativeLibraryPath(relRaw);
      const norm = normalizeLibraryCatalogRelPath(relRaw);
      const base = path.basename(norm.replace(/[/\\]/g, "/"));
      if (!isVideoFile(base)) {
        return c.json({ error: "not_a_video_file", message: relRaw }, 400);
      }
      const text = await readCachedMuxedSubtitleSrt(entry.id, norm);
      if (text == null || text.trim().length === 0) {
        return c.json(
          { error: "subdl_local_miss", message: "No cached subtitle for this file." },
          404
        );
      }
      return new Response(text, {
        status: 200,
        headers: {
          "Content-Type": "application/x-subrip; charset=utf-8",
          "Cache-Control": "private, max-age=60",
        },
      });
    } catch (e) {
      return c.json(
        {
          error: "bad_path",
          message: formatUnknownError(e),
        },
        400
      );
    }
  });

  /**
   * Resolve SRT text for overlay/sideload.
   * Query: `root`, `path`, `source=embedded|subdl|sibling`, optional `subtitleIndex`
   * (required for embedded). Ensures cache is populated then returns UTF-8 SRT.
   */
  app.get("/api/library/subtitle/file", async (c) => {
    const entry = resolveRootEntry(c, roots);
    if (!entry) return c.json({ error: "bad_root" }, 400);
    const relRaw = c.req.query("path");
    if (!relRaw?.trim()) return c.json({ error: "missing_path" }, 400);
    const source = parseSubtitleSource(c.req.query("source") ?? "embedded");
    if (!source) {
      return c.json(
        {
          error: "bad_source",
          message: "source must be embedded, subdl, or sibling",
        },
        400
      );
    }
    try {
      safeRelativeLibraryPath(relRaw);
      const norm = normalizeLibraryCatalogRelPath(relRaw);
      const base = path.basename(norm.replace(/[/\\]/g, "/"));
      if (!isVideoFile(base)) {
        return c.json({ error: "not_a_video_file", message: relRaw }, 400);
      }

      let text: string | null = null;
      let cached = false;

      if (source === "embedded") {
        const subIdx = parseOptionalFfprobeStreamIndex(
          c.req.query("subtitleIndex")
        );
        if (subIdx == null) {
          return c.json({ error: "missing_subtitle_index" }, 400);
        }
        if (!isFfmpegAvailable()) {
          return c.json(
            {
              error: "ffmpeg_missing",
              hint: "Install ffmpeg on the server for subtitle extract.",
            },
            503
          );
        }
        const target = libraryPathToTargetEntry(entry, norm);
        const sourceUrl = subtitleExtractInputForFileRef(
          target,
          c.req.url,
          entry.id,
          norm
        );
        const langQ = (c.req.query("language") ?? "").trim() || undefined;
        const extracted = await extractEmbeddedSubtitleSrt(
          sourceUrl,
          entry.id,
          norm,
          subIdx,
          c.req.raw.signal,
          { language: langQ }
        );
        text = extracted.text;
        cached = extracted.cached;
      } else if (source === "subdl") {
        text = await readCachedMuxedSubtitleSrt(entry.id, norm, undefined, "subdl");
        if (text == null || text.trim().length === 0) {
          return c.json(
            {
              error: "subdl_local_miss",
              message: "No cached SubDL subtitle for this file.",
            },
            404
          );
        }
        cached = true;
      } else {
        // sibling — prefer cache, else read from library and cache
        text = await readCachedMuxedSubtitleSrt(
          entry.id,
          norm,
          undefined,
          "sibling"
        );
        if (text != null && text.trim().length > 0) {
          cached = true;
        } else {
          const siblings = await listSiblingSubtitles(storage, entry, norm);
          const pick = pickPreferredSibling(siblings, base);
          if (!pick) {
            return c.json(
              {
                error: "sibling_miss",
                message: "No sidecar .srt next to this video.",
              },
              404
            );
          }
          text = await readSiblingSubtitleSrt(storage, entry, pick.path);
          await writeCachedMuxedSubtitleSrt(
            entry.id,
            norm,
            text,
            undefined,
            "sibling"
          );
          cached = false;
        }
      }

      return new Response(text, {
        status: 200,
        headers: {
          "Content-Type": "application/x-subrip; charset=utf-8",
          "Cache-Control": "private, max-age=300",
          "X-HomeCinema-Subtitle-Cached": cached ? "1" : "0",
          "X-HomeCinema-Subtitle-Source": source,
        },
      });
    } catch (e) {
      const msg = formatUnknownError(e);
      if (/pgs_ocr_unavailable/i.test(msg)) {
        return c.json(
          {
            error: "subtitle_ocr_unavailable",
            message:
              "Bitmap/PGS tracks need OCR on the server (pgsrip). " +
              "Install with: pip install 'pgsrip[rapidocr]'.",
          },
          503
        );
      }
      if (/pgsrip|pgs_ocr|Bitmap|bitmap|hdmv_pgs/i.test(msg)) {
        return c.json(
          {
            error: "subtitle_ocr_failed",
            message: msg.slice(0, 500),
          },
          502
        );
      }
      return c.json(
        {
          error: "subtitle_file_failed",
          message: msg,
        },
        502
      );
    }
  });

  /**
   * Extract one embedded subtitle stream to SRT (cached per root/path/subtitleIndex).
   * Query: `root`, `path`, `subtitleIndex` (ffprobe absolute stream index).
   */
  app.get("/api/library/subtitle/extract", async (c) => {
    const entry = resolveRootEntry(c, roots);
    if (!entry) return c.json({ error: "bad_root" }, 400);
    const relRaw = c.req.query("path");
    if (!relRaw?.trim()) return c.json({ error: "missing_path" }, 400);
    const subRaw = c.req.query("subtitleIndex");
    const subIdx = parseOptionalFfprobeStreamIndex(subRaw);
    if (subIdx == null) {
      return c.json({ error: "missing_subtitle_index" }, 400);
    }
    if (!isFfmpegAvailable()) {
      return c.json(
        {
          error: "ffmpeg_missing",
          hint: "Install ffmpeg on the server for subtitle extract.",
        },
        503
      );
    }
    try {
      safeRelativeLibraryPath(relRaw);
      const norm = normalizeLibraryCatalogRelPath(relRaw);
      const base = path.basename(norm.replace(/[/\\]/g, "/"));
      if (!isVideoFile(base)) {
        return c.json({ error: "not_a_video_file", message: relRaw }, 400);
      }
      const target = libraryPathToTargetEntry(entry, norm);
      const sourceUrl = subtitleExtractInputForFileRef(
        target,
        c.req.url,
        entry.id,
        norm
      );
      const langQ = (c.req.query("language") ?? "").trim() || undefined;
      const { text, cached } = await extractEmbeddedSubtitleSrt(
        sourceUrl,
        entry.id,
        norm,
        subIdx,
        c.req.raw.signal,
        { language: langQ }
      );
      return new Response(text, {
        status: 200,
        headers: {
          "Content-Type": "application/x-subrip; charset=utf-8",
          "Cache-Control": "private, max-age=300",
          "X-HomeCinema-Subtitle-Cached": cached ? "1" : "0",
        },
      });
    } catch (e) {
      const msg = formatUnknownError(e);
      if (/pgs_ocr_unavailable/i.test(msg)) {
        return c.json(
          {
            error: "subtitle_ocr_unavailable",
            message:
              "Bitmap/PGS tracks need OCR on the server (pgsrip). " +
              "Install with: pip install 'pgsrip[rapidocr]'.",
          },
          503
        );
      }
      if (/pgsrip|pgs_ocr|Bitmap|bitmap|hdmv_pgs/i.test(msg)) {
        return c.json(
          {
            error: "subtitle_ocr_failed",
            message: msg.slice(0, 500),
          },
          502
        );
      }
      return c.json(
        {
          error: "subtitle_extract_failed",
          message: msg,
        },
        502
      );
    }
  });

  /**
   * Download one SubDL subtitle (ZIP on CDN → first `.srt` inside) as UTF-8 for the overlay.
   * Query: `subtitle_id` (or legacy `file_id`) = search `candidates[].fileId`
   * (zip slug like `123-456` or unpacked file id like `123/fileabc`).
   * Optional `root` + `path`: when set (same SMB file as playback), the SRT is stored on the
   * server for `GET …/subdl/local` after restart.
   */
  app.get("/api/library/subdl/download", async (c) => {
    if (!subdlApiKeyConfigured()) {
      return c.json(
        {
          error: "subdl_not_configured",
          message:
            "Set SUBDL_API_KEY on the server (https://subdl.com/panel/api).",
        },
        503
      );
    }
    const slug = (
      c.req.query("subtitle_id") ??
      c.req.query("file_id") ??
      ""
    ).trim();
    if (!slug) {
      return c.json({ error: "missing_subtitle_id" }, 400);
    }
    try {
      const cacheEntry = resolveRootEntry(c, roots);
      const relForCache = c.req.query("path")?.trim();
      let normForCache: string | null = null;
      let seasonNumber: number | undefined;
      let episodeNumber: number | undefined;
      let tmdbTvId: number | undefined;
      let showTitle: string | undefined;
      if (cacheEntry && relForCache) {
        try {
          safeRelativeLibraryPath(relForCache);
          const norm = normalizeLibraryCatalogRelPath(relForCache);
          const base = path.basename(norm.replace(/[/\\]/g, "/"));
          if (isVideoFile(base)) {
            normForCache = norm;
            const meta =
              (await metadataCacheGet<Record<string, unknown>>(
                libraryMetadataCacheKey(cacheEntry.id, relForCache)
              )) ?? {};
            const hints = buildSubdlHintsFromRequest(c, meta, base);
            seasonNumber = hints.seasonNumber;
            episodeNumber = hints.episodeNumber;
            if (hints.type === "tv") {
              tmdbTvId = hints.tmdbId;
              const tvShow =
                typeof meta.tvShowTitle === "string"
                  ? meta.tvShowTitle.trim()
                  : "";
              const title =
                typeof meta.title === "string" ? meta.title.trim() : "";
              showTitle = tvShow || title || undefined;
            }
          }
        } catch (err) {
          console.warn(
            "[Home Cinema] subdl: could not resolve subtitle cache hints:",
            formatUnknownError(err)
          );
        }
      }

      const isUnpackFile = slug.includes("/");
      let text: string;
      let episodesCached = 0;
      if (isUnpackFile) {
        text = await runWithMetadataExternalFetchAllowed(() =>
          subdlDownloadSubtitleSrt(slug, { seasonNumber, episodeNumber })
        );
        if (cacheEntry && normForCache) {
          try {
            await writeCachedMuxedSubtitleSrt(
              cacheEntry.id,
              normForCache,
              text,
              undefined,
              "subdl"
            );
          } catch (err) {
            console.warn(
              "[Home Cinema] subdl: could not persist unpack subtitle cache:",
              formatUnknownError(err)
            );
          }
        }
      } else {
        const archiveBuf = await runWithMetadataExternalFetchAllowed(() =>
          subdlDownloadZipBuffer(slug)
        );
        // SubDL often serves RAR bytes under a `.zip` URL — sniff magic, don't trust extension.
        const asRar = /\.rar$/i.test(slug) || bufferLooksLikeRar(archiveBuf);
        if (asRar) {
          if (cacheEntry && normForCache) {
            try {
              const persisted = await persistSubdlRarSubtitles({
                rarBuffer: archiveBuf,
                rootId: cacheEntry.id,
                triggerNormPath: normForCache,
                seasonNumber,
                episodeNumber,
                tmdbTvId,
                showTitle,
              });
              text = persisted.triggerText;
              episodesCached = persisted.episodesCached;
            } catch (err) {
              console.warn(
                "[Home Cinema] subdl: could not persist rar subtitle cache:",
                formatUnknownError(err)
              );
              text = extractBestSrtFromRarBuffer(archiveBuf, {
                seasonNumber,
                episodeNumber,
              });
              await writeCachedMuxedSubtitleSrt(
                cacheEntry.id,
                normForCache,
                text,
                undefined,
                "subdl"
              );
            }
          } else {
            text = extractBestSrtFromRarBuffer(archiveBuf, {
              seasonNumber,
              episodeNumber,
            });
          }
        } else if (cacheEntry && normForCache) {
          try {
            const persisted = await persistSubdlZipSubtitles({
              zipBuffer: archiveBuf,
              rootId: cacheEntry.id,
              triggerNormPath: normForCache,
              seasonNumber,
              episodeNumber,
              tmdbTvId,
              showTitle,
            });
            text = persisted.triggerText;
            episodesCached = persisted.episodesCached;
          } catch (err) {
            console.warn(
              "[Home Cinema] subdl: could not persist subtitle cache:",
              formatUnknownError(err)
            );
            text = extractBestSrtFromZipBuffer(archiveBuf, {
              seasonNumber,
              episodeNumber,
            });
            await writeCachedMuxedSubtitleSrt(
              cacheEntry.id,
              normForCache,
              text,
              undefined,
              "subdl"
            );
          }
        } else {
          text = extractBestSrtFromZipBuffer(archiveBuf, {
            seasonNumber,
            episodeNumber,
          });
        }
      }

      // Persist always writes via persistSubdl*; fallback extracts above also write.
      // Ensure single-file zip/rar without persist still lands in the shared cache.
      if (
        cacheEntry &&
        normForCache &&
        episodesCached === 0 &&
        !isUnpackFile
      ) {
        try {
          const existing = await readCachedMuxedSubtitleSrt(
            cacheEntry.id,
            normForCache,
            undefined,
            "subdl"
          );
          if (existing == null || existing.trim().length === 0) {
            await writeCachedMuxedSubtitleSrt(
              cacheEntry.id,
              normForCache,
              text,
              undefined,
              "subdl"
            );
          }
        } catch {
          /* best-effort */
        }
      }

      const headers: Record<string, string> = {
        "Content-Type": "application/x-subrip; charset=utf-8",
        "Cache-Control": "no-store",
      };
      if (episodesCached > 0) {
        headers["X-HomeCinema-Subtitle-Episodes-Cached"] =
          String(episodesCached);
      }
      return new Response(text, {
        status: 200,
        headers,
      });
    } catch (e) {
      if (isMetadataExternalFetchPausedError(e)) return jsonMetadataPaused(c);
      const msg = formatUnknownError(e);
      const code = /subdl_subtitle_not_found/i.test(msg)
        ? "subdl_subtitle_not_found"
        : "subdl_download_failed";
      const status = code === "subdl_subtitle_not_found" ? 404 : 502;
      return c.json(
        {
          error: code,
          message: msg,
        },
        status
      );
    }
  });

  app.get("/api/library/metadata", async (c) => {
    const entry = resolveRootEntry(c, roots);
    if (!entry) return c.json({ error: "bad_root" }, 400);
    const rel = c.req.query("path");
    if (!rel) return c.json({ error: "missing_path" }, 400);
    const refresh = c.req.query("refresh") === "1";
    try {
      const base = path.basename(rel.replace(/[/\\]/g, "/"));
      if (!isVideoFile(base) && !isAudioFile(base)) {
        return c.json(
          { error: "not_a_media_file", message: rel },
          400
        );
      }
      const meta = refresh
        ? await runWithMetadataExternalFetchAllowed(() =>
            buildLibraryFileMetadata(storage, entry, rel, { refresh: true })
          )
        : await buildLibraryFileMetadata(storage, entry, rel, { refresh: false });
      const target = libraryPathToTargetEntry(entry, rel);
      const directPlayUrl = libraryFileRefToDirectPlayUrlOrNull(target);
      return c.json({
        ...meta,
        ...(directPlayUrl != null
            ? { directPlayUrl, smbDirectPlayUrl: directPlayUrl }
            : {}),
      });
    } catch (e) {
      if (isMetadataExternalFetchPausedError(e)) return jsonMetadataPaused(c);
      return c.json(
        {
          error: "metadata_failed",
          message: formatUnknownError(e),
        },
        502
      );
    }
  });

  /**
   * Detail UI bundle: cached metadata + file duration (ffprobe) + season posters (TV).
   */
  app.get("/api/library/item-detail-bundle", async (c) => {
    const entry = resolveRootEntry(c, roots);
    if (!entry) return c.json({ error: "bad_root" }, 400);
    const rel = c.req.query("path");
    if (!rel) return c.json({ error: "missing_path" }, 400);
    try {
      const base = path.basename(rel.replace(/[/\\]/g, "/"));
      if (!isVideoFile(base) && !isAudioFile(base)) {
        return c.json({ error: "not_a_media_file", message: rel }, 400);
      }
      const refreshMeta =
        c.req.query("refreshMeta") === "1" ||
        c.req.query("refreshMeta") === "true";
      const bundle = refreshMeta
        ? await runWithMetadataExternalFetchAllowed(() =>
            buildLibraryItemDetailBundle(c, storage, entry, rel, {
              refreshMeta: true,
            })
          )
        : await buildLibraryItemDetailBundle(c, storage, entry, rel, {
            refreshMeta: false,
          });
      return c.json(bundle);
    } catch (e) {
      if (isMetadataExternalFetchPausedError(e)) return jsonMetadataPaused(c);
      return c.json(
        {
          error: "item_detail_bundle_failed",
          message: formatUnknownError(e),
        },
        502
      );
    }
  });

  /**
   * Search hits for manual metadata rematch. Optional `metadataSilo=movie|tv|music|music_video`
   * restricts the provider (TMDB, TheTVDB, MusicBrainz, IMVDb); legacy `musicVideo=1` = music_video.
   */
  app.get("/api/library/metadata/candidates", async (c) => {
    const entry = resolveRootEntry(c, roots);
    if (!entry) return c.json({ error: "bad_root" }, 400);
    const relRaw = c.req.query("path");
    const rawMulti = c.req.queries("path");
    const pathList =
      rawMulti && rawMulti.length > 0
        ? rawMulti
            .map((p) => normalizeLibraryCatalogRelPath(String(p)))
            .filter((p) => p.length > 0)
        : relRaw != null && String(relRaw).trim() !== ""
          ? [normalizeLibraryCatalogRelPath(String(relRaw))].filter(
              (p) => p.length > 0
            )
          : [];
    if (pathList.length === 0) {
      return c.json({ error: "missing_path" }, 400);
    }
    preemptCatalogMutationsForUserMetadataApply();
    const rel = pathList[0]!;
    const qRaw = (c.req.query("q") ?? "").trim();
    const titleOverride = qRaw.length >= 2 ? qRaw : null;
    const musicAlbumFlag =
      c.req.query("musicAlbum") === "1" ||
      c.req.query("musicAlbum") === "true";
    try {
      const base = path.basename(rel.replace(/[/\\]/g, "/"));
      const siloFromQuery = parseCatalogMetadataSiloQuery(
        c.req.query("metadataSilo") ?? ""
      );
      const musicVideoQuery =
        c.req.query("musicVideo") === "1" ||
        c.req.query("musicVideo") === "true";
      const metadataSilo: CatalogCategory | "music_artist" | undefined =
        siloFromQuery ?? (musicVideoQuery ? "music_video" : undefined);
      if (metadataSilo === "music" || metadataSilo === "music_artist") {
        for (const p of pathList) {
          const b = path.basename(p.replace(/[/\\]/g, "/"));
          if (!isAudioFile(b)) {
            return c.json({ error: "not_an_audio_file", message: p }, 400);
          }
        }
      } else if (!isVideoFile(base) || isAudioFile(base)) {
        return c.json({ error: "not_a_video_file", message: rel }, 400);
      }
      const useMusicReleaseAlbumCandidates =
        metadataSilo === "music" &&
        (pathList.length >= 2 || (musicAlbumFlag && pathList.length >= 1));
      const r = await runWithMetadataExternalFetchAllowed(() =>
        useMusicReleaseAlbumCandidates
          ? getMusicAlbumReleaseCandidatesForPaths(
              storage,
              entry,
              pathList,
              titleOverride
            )
          : getMetadataCandidatesForPath(storage, entry, rel, {
              titleOverride,
              ...(metadataSilo != null ? { metadataSilo } : {}),
            })
      );
      if (!r.ok) {
        return c.json({ ok: false, error: r.error }, 400);
      }
      return c.json({
        ok: true,
        kind: r.kind,
        candidates: r.candidates,
        fileName: r.fileName,
        searchHint: r.searchHint,
      });
    } catch (e) {
      if (isMetadataExternalFetchPausedError(e)) {
        return c.json(
          { ok: false, error: "metadata_paused", message: "metadata_paused" },
          503
        );
      }
      return c.json(
        {
          ok: false,
          error: "candidates_failed",
          message: formatUnknownError(e),
        },
        502
      );
    }
  });

  /**
   * TV show hub hero: first TVDB Background (type 3) from `/series/{id}/artworks`.
   * Used when catalog rows still have stale banner URLs in [backdropUrl].
   */
  app.get("/api/library/metadata/tv-series-backdrop", async (c) => {
    const tvdbId = (c.req.query("tvdbId") ?? "").trim();
    if (!/^\d{3,8}$/.test(tvdbId)) {
      return c.json({ ok: false, error: "bad_tvdbId" }, 400);
    }
    try {
      const resolved = await runWithMetadataExternalFetchAllowed(() =>
        resolveAndCacheTvSeriesHeroBackdrop(tvdbId)
      );
      if (!resolved.ok || !resolved.backdropUrl) {
        return c.json({ ok: false, error: "no_background" }, 404);
      }
      return c.json({
        ok: true,
        tvdbId,
        backdropUrl: resolved.backdropUrl,
        backdropLocalKey: resolved.backdropLocalKey,
        bytesCached: resolved.bytesCached,
        acquired: resolved.bytesCached >= 32,
      });
    } catch (e) {
      if (isMetadataExternalFetchPausedError(e)) {
        return c.json({ ok: false, error: "metadata_paused" }, 503);
      }
      return c.json(
        {
          ok: false,
          error: "tv_series_backdrop_failed",
          message: formatUnknownError(e),
        },
        502
      );
    }
  });

  /**
   * Text-only TMDB/TVDB/MusicBrainz/IMVDb search for rematch UI (no SMB).
   * `source`: `tvdb` | `tmdb_movie` | `tmdb_tv` | `imvdb` | `musicbrainz` | `musicbrainz_release`.
   */
  app.get("/api/library/metadata/search", async (c) => {
    const src = (c.req.query("source") ?? "").trim().toLowerCase();
    const q = (c.req.query("q") ?? "").trim();
    if (
      src !== "tvdb" &&
      src !== "tmdb_movie" &&
      src !== "tmdb_tv" &&
      src !== "imvdb" &&
      src !== "musicbrainz" &&
      src !== "musicbrainz_release" &&
      src !== "musicbrainz_artist"
    ) {
      return c.json(
        {
          error: "bad_source",
          allowed: [
            "tvdb",
            "tmdb_movie",
            "tmdb_tv",
            "imvdb",
            "musicbrainz",
            "musicbrainz_release",
            "musicbrainz_artist",
          ],
        },
        400
      );
    }
    if (q.length < 2) {
      return c.json({ ok: true, candidates: [] });
    }
    preemptCatalogMutationsForUserMetadataApply();
    try {
      const r = await runWithMetadataExternalFetchAllowed(() =>
        searchMetadataQuick(
          src as
            | "tvdb"
            | "tmdb_movie"
            | "tmdb_tv"
            | "imvdb"
            | "musicbrainz"
            | "musicbrainz_release"
            | "musicbrainz_artist",
          q
        )
      );
      if (!r.ok) {
        return c.json({ ok: false, error: r.error }, 502);
      }
      return c.json({ ok: true, candidates: r.candidates });
    } catch (e) {
      if (isMetadataExternalFetchPausedError(e)) {
        return c.json({ ok: false, error: "metadata_paused" }, 503);
      }
      return c.json(
        {
          ok: false,
          error: "metadata_search_failed",
          message: formatUnknownError(e),
        },
        502
      );
    }
  });

  /**
   * Apply a chosen candidate: updates metadata cache + on-disk catalog for `paths`
   * (one movie file, or every episode path for a TV show rematch).
   */
  app.post("/api/library/metadata/apply", async (c) => {
    const entry = resolveRootEntry(c, roots);
    if (!entry) return c.json({ error: "bad_root" }, 400);
    let body: unknown;
    try {
      body = await c.req.json();
    } catch {
      return c.json({ error: "invalid_json" }, 400);
    }
    if (!body || typeof body !== "object") {
      return c.json({ error: "invalid_body" }, 400);
    }
    const b = body as Record<string, unknown>;
    const pathsRaw = b.paths;
    if (!Array.isArray(pathsRaw) || pathsRaw.length === 0) {
      return c.json({ error: "paths_required" }, 400);
    }
    const paths = pathsRaw
      .filter((p): p is string => typeof p === "string")
      .map((p) => normalizeLibraryCatalogRelPath(p))
      .filter((p) => p.length > 0);
    if (paths.length === 0) return c.json({ error: "paths_required" }, 400);

    const pick = b.pick;
    if (!pick || typeof pick !== "object" || Array.isArray(pick)) {
      return c.json({ error: "pick_required" }, 400);
    }
    const p = pick as Record<string, unknown>;
    const parsed = parseMetadataPickBody(p);
    if (!parsed.ok) {
      const err = parsed.error;
      if (err === "bad_tmdbId") return c.json({ error: err }, 400);
      if (err === "bad_tvdbId") return c.json({ error: err }, 400);
      if (err === "bad_imvdbVideoId") return c.json({ error: err }, 400);
      if (err === "bad_recordingMbid") return c.json({ error: err }, 400);
      return c.json({ error: err }, 400);
    }
    const parsedPick = parsed.pick;

    try {
      const localEpisodeHints = parseLocalEpisodeHints(b.localEpisodeHints);
      const payload = await queueMetadataApplySync(
        storage,
        entry,
        paths,
        parsedPick,
        { ...(localEpisodeHints ? { localEpisodeHints } : {}) }
      );
      if (!payload) {
        return c.json({ error: "catalog_patch_failed" }, 500);
      }
      return c.json(
        catalogApplyPatchJson(
          payload,
          catalogItemsForRootPaths(payload, entry.id, paths)
        )
      );
    } catch (e) {
      if (isMetadataExternalFetchPausedError(e)) return jsonMetadataPaused(c);
      const msg = formatUnknownError(e);
      return c.json(
        {
          error: "metadata_apply_failed",
          message: msg,
        },
        400
      );
    }
  });

  /**
   * Re-run automatic filename/path resolution, update metadata cache and catalog.
   * Overwrites [manualPick] locks — use for explicit "re-fetch from filename".
   * Body `musicVideoOnly: true`: **IMVDb only** (legacy). Prefer `metadataSilo`:
   * `movie` (TMDB), `tv` (TheTVDB), `music` (MusicBrainz), `music_video` (IMVDb).
   */
  app.post("/api/library/metadata/auto-resolve", async (c) => {
    const entry = resolveRootEntry(c, roots);
    if (!entry) return c.json({ error: "bad_root" }, 400);
    let body: unknown;
    try {
      body = await c.req.json();
    } catch {
      return c.json({ error: "invalid_json" }, 400);
    }
    if (!body || typeof body !== "object") {
      return c.json({ error: "invalid_body" }, 400);
    }
    const b = body as Record<string, unknown>;
    const pathsRaw = b.paths;
    if (!Array.isArray(pathsRaw) || pathsRaw.length === 0) {
      return c.json({ error: "paths_required" }, 400);
    }
    const paths = pathsRaw
      .filter((p): p is string => typeof p === "string")
      .map((p) => normalizeLibraryCatalogRelPath(p))
      .filter((p) => p.length > 0);
    if (paths.length === 0) return c.json({ error: "paths_required" }, 400);
    const mvRaw = b.musicVideoOnly;
    const musicVideoOnly =
      mvRaw === true || mvRaw === "true" || mvRaw === 1;
    const siloParsed = parseCatalogMetadataSiloQuery(
      typeof b.metadataSilo === "string" ? b.metadataSilo : ""
    );
    const metadataSilo: CatalogCategory | "music_artist" | undefined =
      siloParsed ?? (musicVideoOnly ? "music_video" : undefined);
    try {
      const payload = await queueMetadataAutoResolveSync(
        storage,
        entry,
        paths,
        metadataSilo != null || musicVideoOnly
          ? {
              ...(musicVideoOnly ? { musicVideoOnly: true } : {}),
              ...(metadataSilo != null ? { metadataSilo } : {}),
            }
          : undefined
      );
      if (!payload) {
        return c.json({ error: "catalog_patch_failed" }, 500);
      }
      return c.json(
        catalogApplyPatchJson(
          payload,
          catalogItemsForRootPaths(payload, entry.id, paths)
        )
      );
    } catch (e) {
      if (isMetadataExternalFetchPausedError(e)) return jsonMetadataPaused(c);
      const msg = formatUnknownError(e);
      if (msg === "catalog_preempted" || msg === "catalog_cancelled") {
        return c.json(
          {
            error: "catalog_preempted",
            message:
              "Library scan is still finishing — wait a moment and try again.",
          },
          409
        );
      }
      return c.json(
        {
          error: "metadata_auto_resolve_failed",
          message: msg,
        },
        400
      );
    }
  });

  /**
   * Per-file disk sync: check whether catalog path(s) still exist on the share;
   * if renamed in the same folder (same size fingerprint), migrate path + metadata cache.
   * Does not walk the whole library.
   */
  app.post("/api/library/catalog/sync-path-from-disk", async (c) => {
    const entry = resolveRootEntry(c, roots);
    if (!entry) return c.json({ error: "bad_root" }, 400);
    let body: unknown;
    try {
      body = await c.req.json();
    } catch {
      return c.json({ error: "invalid_json" }, 400);
    }
    if (!body || typeof body !== "object") {
      return c.json({ error: "invalid_body" }, 400);
    }
    const b = body as Record<string, unknown>;
    const pathsRaw = b.paths;
    if (!Array.isArray(pathsRaw) || pathsRaw.length === 0) {
      return c.json({ error: "paths_required" }, 400);
    }
    const paths = pathsRaw
      .filter((p): p is string => typeof p === "string")
      .map((p) => normalizeLibraryCatalogRelPath(p))
      .filter((p) => p.length > 0);
    if (paths.length === 0) return c.json({ error: "paths_required" }, 400);
    const refreshRaw = b.refreshMetadata;
    const refreshMetadata =
      refreshRaw === false || refreshRaw === "false" || refreshRaw === 0
        ? false
        : true;
    try {
      preemptCatalogMutationsForUserMetadataApply();
      beginMetadataApplyMutation();
      const { payload, results } = await syncCatalogPathsFromDisk(
        storage,
        entry,
        paths,
        { refreshMetadata }
      );
      if (!payload) {
        return c.json({ error: "catalog_read_failed" }, 500);
      }
      const touchedPaths = new Set<string>();
      for (const r of results) {
        touchedPaths.add(r.path);
        if (r.newPath) touchedPaths.add(r.newPath);
      }
      const touchList = [...touchedPaths];
      return c.json({
        ok: true,
        results,
        ...catalogApplyPatchJson(
          payload,
          catalogItemsForRootPaths(payload, entry.id, touchList)
        ),
      });
    } catch (e) {
      const msg = formatUnknownError(e);
      return c.json(
        {
          error: "sync_path_from_disk_failed",
          message: msg,
        },
        400
      );
    } finally {
      endMetadataApplyMutation();
    }
  });

  /**
   * Delete metadata cache entries and reset catalog rows to unmatched/local state.
   * Does not walk SMB — use incremental reconcile for external renames (SFTP, etc.).
   */
  app.post("/api/library/metadata/flush-cache", async (c) => {
    const entry = resolveRootEntry(c, roots);
    if (!entry) return c.json({ error: "bad_root" }, 400);
    let body: unknown;
    try {
      body = await c.req.json();
    } catch {
      return c.json({ error: "invalid_json" }, 400);
    }
    if (!body || typeof body !== "object") {
      return c.json({ error: "invalid_body" }, 400);
    }
    const b = body as Record<string, unknown>;
    const pathsRaw = b.paths;
    if (!Array.isArray(pathsRaw) || pathsRaw.length === 0) {
      return c.json({ error: "paths_required" }, 400);
    }
    const paths = pathsRaw
      .filter((p): p is string => typeof p === "string")
      .map((p) => normalizeLibraryCatalogRelPath(p))
      .filter((p) => p.length > 0);
    if (paths.length === 0) return c.json({ error: "paths_required" }, 400);
    try {
      preemptCatalogMutationsForUserMetadataApply();
      beginMetadataApplyMutation();
      const payload = await flushMetadataCacheForPaths(entry, paths);
      if (!payload) {
        return c.json({ error: "catalog_patch_failed" }, 500);
      }
      return c.json(
        catalogApplyPatchJson(
          payload,
          catalogItemsForRootPaths(payload, entry.id, paths)
        )
      );
    } catch (e) {
      const msg = formatUnknownError(e);
      if (msg === "catalog_preempted") {
        return c.json(
          {
            error: "catalog_preempted",
            message:
              "Another library operation interrupted this request. Try again.",
          },
          409
        );
      }
      return c.json(
        {
          error: "metadata_flush_failed",
          message: msg,
        },
        400
      );
    } finally {
      endMetadataApplyMutation();
    }
  });

  /**
   * Pin video paths to the Music videos tab (`pinnedMusicVideo` + `music_video` metadata).
   * By default also **moves** each file on the share to a sibling `Music Videos/` folder (same
   * parent as the library root, e.g. next to `Movies/`) so TMDB movie-folder heuristics no longer
   * apply. Set JSON `moveToMusicVideosFolder: false` to pin in place only.
   */
  app.post("/api/library/catalog/pin-music-video", async (c) => {
    const entry = resolveRootEntry(c, roots);
    if (!entry) return c.json({ error: "bad_root" }, 400);
    let body: unknown;
    try {
      body = await c.req.json();
    } catch {
      return c.json({ error: "invalid_json" }, 400);
    }
    if (!body || typeof body !== "object") {
      return c.json({ error: "invalid_body" }, 400);
    }
    const b = body as Record<string, unknown>;
    const pathsRaw = b.paths;
    if (!Array.isArray(pathsRaw) || pathsRaw.length === 0) {
      return c.json({ error: "paths_required" }, 400);
    }
    const paths = pathsRaw
      .filter((p): p is string => typeof p === "string")
      .map((p) => normalizeLibraryCatalogRelPath(p))
      .filter((p) => p.length > 0);
    if (paths.length === 0) return c.json({ error: "paths_required" }, 400);
    const mvMoveRaw = (b as Record<string, unknown>).moveToMusicVideosFolder;
    const moveToMusicVideosFolder =
      mvMoveRaw === false || mvMoveRaw === "false" || mvMoveRaw === 0
        ? false
        : true;
    try {
      const payload = await runWithMetadataExternalFetchAllowed(() =>
        pinLibraryPathsAsMusicVideo(storage, entry, paths, {
          moveToMusicVideosFolder,
        })
      );
      if (!payload) {
        return c.json({ error: "catalog_patch_failed" }, 500);
      }
      return c.json(payload);
    } catch (e) {
      if (isMetadataExternalFetchPausedError(e)) return jsonMetadataPaused(c);
      return c.json(
        {
          error: "pin_music_video_failed",
          message: formatUnknownError(e),
        },
        400
      );
    }
  });

  /**
   * Same body as `POST …/metadata/apply`, but returns immediately with `jobId`.
   * Poll `GET …/metadata/apply/status?jobId=`; catalog SSE fires when the patch completes.
   */
  app.post("/api/library/metadata/apply-async", async (c) => {
    const entry = resolveRootEntry(c, roots);
    if (!entry) return c.json({ error: "bad_root" }, 400);
    let body: unknown;
    try {
      body = await c.req.json();
    } catch {
      return c.json({ error: "invalid_json" }, 400);
    }
    if (!body || typeof body !== "object") {
      return c.json({ error: "invalid_body" }, 400);
    }
    const b = body as Record<string, unknown>;
    const pathsRaw = b.paths;
    if (!Array.isArray(pathsRaw) || pathsRaw.length === 0) {
      return c.json({ error: "paths_required" }, 400);
    }
    const paths = pathsRaw
      .filter((p): p is string => typeof p === "string")
      .map((p) => normalizeLibraryCatalogRelPath(p))
      .filter((p) => p.length > 0);
    if (paths.length === 0) return c.json({ error: "paths_required" }, 400);

    const pick = b.pick;
    if (!pick || typeof pick !== "object" || Array.isArray(pick)) {
      return c.json({ error: "pick_required" }, 400);
    }
    const p = pick as Record<string, unknown>;
    const parsed = parseMetadataPickBody(p);
    if (!parsed.ok) {
      const err = parsed.error;
      if (err === "bad_tmdbId") return c.json({ error: err }, 400);
      if (err === "bad_tvdbId") return c.json({ error: err }, 400);
      if (err === "bad_imvdbVideoId") return c.json({ error: err }, 400);
      if (err === "bad_recordingMbid") return c.json({ error: err }, 400);
      return c.json({ error: err }, 400);
    }
    const parsedPick = parsed.pick;

    const localEpisodeHints = parseLocalEpisodeHints(b.localEpisodeHints);
    const started = startMetadataApplyJob(storage, entry, paths, parsedPick, {
      ...(localEpisodeHints ? { localEpisodeHints } : {}),
    });
    if ("error" in started) {
      return c.json({ ok: false, error: started.error }, 400);
    }
    return c.json(
      {
        ok: true,
        jobId: started.jobId,
        queuePosition: started.queuePosition,
      },
      202
    );
  });

  app.get("/api/library/metadata/apply/status", (c) => {
    const jobId = c.req.query("jobId")?.trim() ?? "";
    if (!jobId) return c.json({ ok: false, error: "jobId_required" }, 400);
    const st = getMetadataApplyJobStatus(jobId);
    // Always 200 so clients don't treat unknown/expired jobs as a missing API route.
    return c.json(st, 200);
  });

  /**
   * Translation API capabilities (scopes, version, provider config).
   */
  app.get("/api/library/metadata/translate/capabilities", (c) => {
    return c.json(metadataTranslateCapabilities());
  });

  /**
   * On-demand translation of movie/TV metadata fields to English (TMDB translations, then DeepL).
   * Sync: scope=episode only. For season/show use translate-to-english-async.
   */
  app.post("/api/library/metadata/translate-to-english", async (c) => {
    const entry = resolveRootEntry(c, roots);
    if (!entry) return c.json({ error: "bad_root" }, 400);
    const q = parseTranslateQuery(c);
    if (q.scope !== "episode") {
      return c.json(
        {
          ok: false,
          error: "use_async_for_batch",
          message:
            "Season and show translation must use POST …/translate-to-english-async.",
        },
        400
      );
    }
    if (!q.path) return c.json({ ok: false, error: "path_required" }, 400);
    try {
      preemptBackgroundCatalogMutationsForInteractive();
      beginMetadataApplyMutation();
      const result = await runWithMetadataExternalFetchAllowed(() =>
        translateTvScopeToEnglish(entry, "episode", {
          path: q.path,
          tmdbTvId: q.tmdbTvId,
          seasonNumber: q.seasonNumber,
          episodeNumber: q.episodeNumber,
        })
      );
      return c.json(result);
    } catch (e) {
      return jsonTranslateError(c, e);
    } finally {
      endMetadataApplyMutation();
    }
  });

  /**
   * Async batch translation for TV season or whole show. Poll GET …/translate/status?jobId=.
   */
  app.post("/api/library/metadata/translate-to-english-async", async (c) => {
    const entry = resolveRootEntry(c, roots);
    if (!entry) return c.json({ error: "bad_root" }, 400);
    const q = parseTranslateQuery(c);
    if (q.scope !== "season" && q.scope !== "show") {
      return c.json(
        {
          ok: false,
          error: "async_requires_season_or_show_scope",
        },
        400
      );
    }
    if (!q.tmdbTvId && !q.showTitle) {
      return c.json({ ok: false, error: "missing_tmdb_tv_id" }, 400);
    }
    if (q.scope === "season" && q.seasonNumber == null) {
      return c.json({ ok: false, error: "missing_season_number" }, 400);
    }

    let totalHint = 1;
    try {
      const payload = await readCatalogPayloadFromDisk();
      if (payload) {
        if (q.scope === "show") {
          totalHint = findTvShowEpisodesInCatalog(payload.items, {
            preferredRoot: entry.id,
            tmdbTvId: q.tmdbTvId,
            showTitle: q.showTitle,
          }).length;
        } else if (q.seasonNumber != null) {
          totalHint = findTvSeasonEpisodesInCatalog(payload.items, {
            preferredRoot: entry.id,
            tmdbTvId: q.tmdbTvId,
            showTitle: q.showTitle,
            seasonNumber: q.seasonNumber,
          }).length;
        }
      }
    } catch {
      /* hint optional */
    }

    preemptBackgroundCatalogMutationsForInteractive();
    beginMetadataApplyMutation();
    endMetadataApplyMutation();

    const started = startMetadataTranslateJob({
      entry,
      scope: q.scope,
      tmdbTvId: q.tmdbTvId,
      showTitle: q.showTitle,
      seasonNumber: q.seasonNumber,
      totalHint,
    });
    if ("error" in started) {
      return c.json({ ok: false, error: started.error }, 400);
    }
    return c.json({ ok: true, jobId: started.jobId }, 202);
  });

  app.get("/api/library/metadata/translate/status", (c) => {
    const jobId = c.req.query("jobId")?.trim() ?? "";
    if (!jobId) return c.json({ ok: false, error: "jobId_required" }, 400);
    const st = getMetadataTranslateJobStatus(jobId);
    return c.json(st, 200);
  });

  /**
   * Rename a single file on the SMB share (same folder). Returns full catalog JSON.
   */
  app.post("/api/library/file/rename", async (c) => {
    const entry = resolveRootEntry(c, roots);
    if (!entry) return c.json({ error: "bad_root" }, 400);
    let body: unknown;
    try {
      body = await c.req.json();
    } catch {
      return c.json({ error: "invalid_json" }, 400);
    }
    if (!body || typeof body !== "object") {
      return c.json({ error: "invalid_body" }, 400);
    }
    const b = body as Record<string, unknown>;
    const pathRaw = b.path;
    const nameRaw = b.newFileName;
    if (typeof pathRaw !== "string" || !pathRaw.trim()) {
      return c.json({ error: "path_required" }, 400);
    }
    if (typeof nameRaw !== "string" || !nameRaw.trim()) {
      return c.json({ error: "newFileName_required" }, 400);
    }
    try {
      const payload = await renameLibraryMediaFile(
        storage,
        entry,
        pathRaw,
        nameRaw
      );
      if (!payload) {
        return c.json({ error: "catalog_update_failed" }, 500);
      }
      return c.json(payload);
    } catch (e) {
      return c.json(
        {
          error: "rename_failed",
          message: formatUnknownError(e),
        },
        400
      );
    }
  });

  /**
   * Delete one media file on the SMB share (same share as root). Returns full catalog JSON.
   */
  app.post("/api/library/file/delete", async (c) => {
    const entry = resolveRootEntry(c, roots);
    if (!entry) return c.json({ error: "bad_root" }, 400);
    let body: unknown;
    try {
      body = await c.req.json();
    } catch {
      return c.json({ error: "invalid_json" }, 400);
    }
    if (!body || typeof body !== "object") {
      return c.json({ error: "invalid_body" }, 400);
    }
    const b = body as Record<string, unknown>;
    const pathRaw = b.path;
    if (typeof pathRaw !== "string" || !pathRaw.trim()) {
      return c.json({ error: "path_required" }, 400);
    }
    const catalogOnly =
      b.catalogOnly === true ||
      b.catalogOnly === "true" ||
      b.catalogOnly === 1;
    try {
      preemptCatalogMutationsForUserMetadataApply();
      beginMetadataApplyMutation();
      const payload = await deleteLibraryMediaFile(
        storage,
        entry,
        pathRaw,
        { catalogOnly }
      );
      if (!payload) {
        return c.json({ error: "catalog_update_failed" }, 500);
      }
      return c.json(payload);
    } catch (e) {
      return c.json(
        {
          error: "delete_failed",
          message: formatUnknownError(e),
        },
        400
      );
    } finally {
      endMetadataApplyMutation();
    }
  });

  app.get("/api/library/playback-progress", async (c) => {
    const pathQ = c.req.query("path");
    if (pathQ != null && pathQ.length > 0) {
      const entry = resolveRootEntry(c, roots);
      if (!entry) return c.json({ error: "bad_root" }, 400);
      try {
        const row = await getPlaybackProgress(entry.id, pathQ);
        return c.json({ entry: row });
      } catch (e) {
        return c.json(
          { error: "playback_progress_read_failed", message: formatUnknownError(e) },
          500
        );
      }
    }
    try {
      const limitQ = c.req.query("limit");
      const offsetQ = c.req.query("offset");
      const limit =
        limitQ != null && limitQ.length > 0 ? Number(limitQ) : undefined;
      const offset =
        offsetQ != null && offsetQ.length > 0 ? Number(offsetQ) : undefined;
      const entries = await listPlaybackProgress({
        limit: Number.isFinite(limit) ? limit : undefined,
        offset: Number.isFinite(offset) ? offset : undefined,
      });
      return c.json({ entries });
    } catch (e) {
      return c.json(
        { error: "playback_progress_list_failed", message: formatUnknownError(e) },
        500
      );
    }
  });

  app.get("/api/library/playback-progress/diag", async (c) => {
    try {
      const entries = await listPlaybackProgress();
      const catalogSnap = await readCatalogPayloadFromDisk();
      const catalogItems = catalogSnap?.items ?? [];
      const showQ = (c.req.query("show") ?? "").trim();
      const counts = summarizePlaybackProgress(entries, catalogItems);
      const mismatchSample = playbackProgressMismatchSample(
        entries,
        catalogItems
      );
      const overlaySample = showQ
        ? playbackProgressOverlaySample(entries, catalogItems, showQ)
        : [];
      return c.json({
        ok: true,
        counts,
        mismatchSample,
        overlaySample,
        catalogItemCount: catalogItems.length,
      });
    } catch (e) {
      return c.json(
        {
          error: "playback_progress_diag_failed",
          message: formatUnknownError(e),
        },
        500
      );
    }
  });

  app.put("/api/library/playback-progress", async (c) => {
    const entry = resolveRootEntry(c, roots);
    if (!entry) return c.json({ error: "bad_root" }, 400);
    let body: unknown;
    try {
      body = await c.req.json();
    } catch {
      return c.json({ error: "invalid_json" }, 400);
    }
    if (!body || typeof body !== "object") {
      return c.json({ error: "invalid_body" }, 400);
    }
    const b = body as Record<string, unknown>;
    const rel = typeof b.path === "string" ? b.path.trim() : "";
    if (!rel) {
      return c.json({ error: "missing_path" }, 400);
    }
    try {
      const hasBodyJellyfin = Object.prototype.hasOwnProperty.call(
        b,
        "jellyfinItemId"
      );
      let extraJellyfin: string | null | undefined;
      if (!hasBodyJellyfin && jellyfinProgressPushConfigured()) {
        extraJellyfin = await resolveJellyfinItemIdForCatalogItem(
          entry.id,
          rel,
          roots,
          jellyfinSyncPathMaps
        );
      }
      const row = await putPlaybackProgress({
        root: entry.id,
        path: rel,
        positionSec: Number(b.positionSec),
        durationSec:
          b.durationSec == null ? null : Number(b.durationSec as number),
        completed: b.completed === true,
        clearCompleted: b.clearCompleted === true,
        ...(hasBodyJellyfin
          ? {
              jellyfinItemId:
                  b.jellyfinItemId == null
                    ? null
                    : typeof b.jellyfinItemId === "string"
                      ? b.jellyfinItemId
                      : String(b.jellyfinItemId),
            }
          : extraJellyfin != null
            ? { jellyfinItemId: extraJellyfin }
            : {}),
      });
      const clientIdRaw =
        typeof b.clientId === "string" ? b.clientId.trim() : "";
      const clientId =
        clientIdRaw ||
        `native:${entry.id}:${rel.replace(/\\/g, "/").replace(/^\/+/, "").trim()}`;
      // `completed` only marks resume/CW — do not tear down Now Playing while the
      // player is still open past the ~92% watched threshold.
      let endSession = false;
      if (Object.prototype.hasOwnProperty.call(b, "active")) {
        endSession = b.active === false;
      } else if (Object.prototype.hasOwnProperty.call(b, "playing")) {
        // Legacy clients: playing:false meant idle. Prefer paused:true for pause.
        endSession = b.playing === false && b.paused !== true;
      }
      if (endSession) {
        endPlaybackSession(clientId);
      } else {
        upsertPlaybackSession({
          clientId,
          deviceName:
            typeof b.deviceName === "string" ? b.deviceName : null,
          client: "desktop",
          root: entry.id,
          path: rel,
          title: typeof b.title === "string" ? b.title : null,
          subtitle: typeof b.subtitle === "string" ? b.subtitle : null,
          posterUrl: typeof b.posterUrl === "string" ? b.posterUrl : null,
          positionSec: row.positionSec,
          durationSec: row.durationSec ?? null,
          paused: b.paused === true,
          playing: true,
        });
      }

      let jellyfinPushed = false;
      if (jellyfinProgressPushConfigured()) {
        try {
          jellyfinPushed = await pushJellyfinPlaybackState(row);
        } catch (e) {
          console.warn(
            "[Home Cinema] Jellyfin playback-state push failed:",
            e instanceof Error ? e.message : e
          );
        }
      }
      return c.json({ ok: true, entry: row, jellyfinPushed, plexPushed: jellyfinPushed });
    } catch (e) {
      const msg = formatUnknownError(e);
      if (e instanceof Error && /^invalid_/i.test(e.message)) {
        return c.json({ error: e.message }, 400);
      }
      return c.json({ error: "playback_progress_write_failed", message: msg }, 500);
    }
  });

  app.post("/api/library/playback-progress/mark-played", async (c) => {
    let body: unknown;
    try {
      body = await c.req.json();
    } catch {
      return c.json({ error: "invalid_json" }, 400);
    }
    if (!body || typeof body !== "object") {
      return c.json({ error: "invalid_body" }, 400);
    }
    const rawItems = (body as Record<string, unknown>).items;
    if (!Array.isArray(rawItems) || rawItems.length === 0) {
      return c.json({ error: "missing_items" }, 400);
    }
    if (rawItems.length > 500) {
      return c.json({ error: "too_many_items", max: 500 }, 400);
    }
    const items: { root: number; path: string; durationSec?: number | null }[] =
      [];
    for (const raw of rawItems) {
      if (!raw || typeof raw !== "object") continue;
      const o = raw as Record<string, unknown>;
      const path = typeof o.path === "string" ? o.path.trim() : "";
      if (!path) continue;
      const root = Number(o.root);
      if (!Number.isFinite(root) || root < 0) continue;
      const durRaw = o.durationSec;
      const durationSec =
        durRaw == null || durRaw === ""
          ? null
          : Number(durRaw);
      items.push({
        root: Math.floor(root),
        path,
        durationSec:
          durationSec != null && Number.isFinite(durationSec) && durationSec > 0
            ? durationSec
            : null,
      });
    }
    if (items.length === 0) {
      return c.json({ error: "no_valid_items" }, 400);
    }
    try {
      const result = await markCatalogItemsPlayed(
        items,
        roots,
        jellyfinSyncPathMaps
      );
      return c.json(result);
    } catch (e) {
      return c.json(
        {
          error: "mark_played_failed",
          message: formatUnknownError(e),
        },
        500
      );
    }
  });

  app.post("/api/library/playback-progress/mark-unplayed", async (c) => {
    let body: unknown;
    try {
      body = await c.req.json();
    } catch {
      return c.json({ error: "invalid_json" }, 400);
    }
    if (!body || typeof body !== "object") {
      return c.json({ error: "invalid_body" }, 400);
    }
    const rawItems = (body as Record<string, unknown>).items;
    if (!Array.isArray(rawItems) || rawItems.length === 0) {
      return c.json({ error: "missing_items" }, 400);
    }
    if (rawItems.length > 500) {
      return c.json({ error: "too_many_items", max: 500 }, 400);
    }
    const items: { root: number; path: string; durationSec?: number | null }[] =
      [];
    for (const raw of rawItems) {
      if (!raw || typeof raw !== "object") continue;
      const o = raw as Record<string, unknown>;
      const path = typeof o.path === "string" ? o.path.trim() : "";
      if (!path) continue;
      const root = Number(o.root);
      if (!Number.isFinite(root) || root < 0) continue;
      items.push({ root: Math.floor(root), path });
    }
    if (items.length === 0) {
      return c.json({ error: "no_valid_items" }, 400);
    }
    try {
      const result = await markCatalogItemsUnplayed(
        items,
        roots,
        jellyfinSyncPathMaps
      );
      return c.json(result);
    } catch (e) {
      return c.json(
        {
          error: "mark_unplayed_failed",
          message: formatUnknownError(e),
        },
        500
      );
    }
  });

  app.delete("/api/library/playback-progress", async (c) => {
    const entry = resolveRootEntry(c, roots);
    if (!entry) return c.json({ error: "bad_root" }, 400);
    const relRaw = c.req.query("path");
    if (!relRaw?.trim()) {
      return c.json({ error: "missing_path" }, 400);
    }
    try {
      const rel = normalizeLibraryCatalogRelPath(relRaw);
      if (!rel) return c.json({ error: "missing_path" }, 400);
      await deletePlaybackProgress(entry.id, rel);
      return c.json({ ok: true });
    } catch (e) {
      return c.json(
        {
          error: "playback_progress_delete_failed",
          message: formatUnknownError(e),
        },
        500
      );
    }
  });

  app.post("/api/library/playback-progress/clear", async (c) => {
    try {
      await clearAllPlaybackProgress();
      return c.json({ ok: true });
    } catch (e) {
      return c.json(
        {
          error: "playback_progress_clear_failed",
          message: formatUnknownError(e),
        },
        500
      );
    }
  });

  app.post("/api/library/playback-progress/jellyfin-import", async (c) => {
    if (!jellyfinImportEnvReady()) {
      return c.json(
        {
          error: "jellyfin_import_unconfigured",
          message:
            "Set JELLYFIN_SERVER_URL, JELLYFIN_API_KEY, JELLYFIN_USER_ID, and JELLYFIN_MEDIA_PATH_MAP_SYNC_JSON (or legacy PLEX_MEDIA_PATH_MAP_SYNC_JSON — JSON array of { localPath, pathPrefix } rows matching Jellyfin Item.Path values).",
        },
        400
      );
    }
    let replace = false;
    try {
      const body = await c.req.json();
      if (body && typeof body === "object" && (body as { replace?: unknown }).replace === true) {
        replace = true;
      }
    } catch {
      /* empty body */
    }
    try {
      const result = await importJellyfinResumeProgressToStore({
        replace,
        maps: jellyfinSyncPathMaps,
        roots,
      });
      return c.json({ ok: true, replace, ...result });
    } catch (e) {
      return c.json(
        {
          error: "jellyfin_import_failed",
          message: formatUnknownError(e),
        },
        502
      );
    }
  });
}
