import "./env-bootstrap.js";
import {
  httpTraceMiddleware,
  installGlobalFetchInterceptor,
  isHttpRequestTraceEnabled,
  isOutboundFetchTraceEnabled,
} from "./http-tracing.js";
import { isCatalogTraceVerbose } from "./catalog-trace.js";
import { serve } from "@hono/node-server";
import { Hono } from "hono";
import { cors } from "hono/cors";
import type { Server as NodeHttpServer } from "node:http";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { publicAppUrl } from "./public-app-url.js";
import { registerLibraryRoutes } from "./library-routes.js";
import { registerCastRoutes } from "./cast-routes.js";
import { gamesEnvFlags, registerGamesRoutes } from "./games-library/games-routes.js";
import { igdbProbeSteamApp } from "./games-library/igdb-game-metadata.js";
import { loadLibraryRoots } from "./library-config.js";
import { createLibraryStoragePool } from "./library-storage-pool.js";
import {
  libraryCatalogAutoReconcileHours,
  libraryCatalogFsPollSeconds,
  libraryCatalogStartupReconcileSeconds,
  libraryMetadataPeriodicRefreshHours,
  libraryPathDiskSyncHours,
  readLibraryEnvTrimmed,
} from "./library-env.js";
import { isCatalogBackgroundPaused } from "./catalog-background-pause.js";
import { isMetadataApplyMutationActive } from "./metadata-apply-active.js";
import { isUserMetadataApplyQueueBusy } from "./user-metadata-apply-queue.js";
import {
  primeLibraryPathCacheIfNeeded,
  reconcileLibraryCatalog,
  refreshStaleCatalogMetadata,
  catalogMutationBusy,
  getCatalogMutationQueueStats,
  queueBackgroundReconcileCatchUp,
  isBackgroundReconcilePending,
} from "./library-catalog.js";
import { getUserMetadataApplyQueueStats } from "./user-metadata-apply-queue.js";
import { runScheduledPathDiskSync } from "./library-path-disk-sync.js";
import { respondWithLibraryRange } from "./library-range-response.js";
import {
  loadJellyfinSyncMediaPathMapsFromEnv,
  loadMediaPathMapsFromEnv,
  mediaPathMapsFromEnvRoleStats,
  resolveLibraryPathForMappedFile,
} from "./media-paths.js";
import {
  loadSshLibraryConfig,
  sshLibraryConfigured,
} from "./ssh-library-env.js";
import { tmdbSearchMovie, tmdbSearchTv } from "./tmdb-client.js";
import { tvdbProbeSeriesSearch } from "./tvdb-client.js";
import { isFfmpegAvailable } from "./remux.js";
import { isPgsOcrAvailable } from "./subtitle-pgs-ocr.js";
import { setMediaProbeOriginFromPort } from "./media-probe-origin.js";
import { subdlApiKeyConfigured } from "./subdl-client.js";
import { deeplApiKeyConfigured } from "./deepl-client.js";
import { metadataTranslateCapabilities } from "./metadata-translate.js";
import {
  jellyfinImportEnvReady,
  jellyfinProgressPushConfigured,
  startJellyfinWatchPoll,
} from "./jellyfin-watch-sync.js";
import { jellyfinConfigured } from "./jellyfin-client.js";
import { registerImmichProxy } from "./immich-proxy.js";
import {
  getSqliteCatalogStore,
  resolveLibraryCatalogStoreMode,
  setResolvedCatalogStoreMode,
} from "./catalog-store/index.js";
import { startTouchscreenNpNotify } from "./touchscreen-np-notify.js";
import { listActivePlaybackSessions, hasActivePlayback, upsertPlaybackSession, endPlaybackSession, type PlaybackSessionContentType } from "./playback-sessions.js";
import { getHomeCinemaNowPlayingFeed } from "./now-playing-feed.js";
import {
  corsOriginResolver,
  createApiAuthGate,
  maybeBootstrapAuthUser,
  registerAuthRoutes,
} from "./auth/index.js";

const __dirname = path.dirname(fileURLToPath(import.meta.url));

const catalogStoreMode = await resolveLibraryCatalogStoreMode();
if (catalogStoreMode === "sqlite") {
  await getSqliteCatalogStore();
}
setResolvedCatalogStoreMode(catalogStoreMode);

installGlobalFetchInterceptor();

const mediaPathMaps = loadMediaPathMapsFromEnv();
const mediaPathMapRoleStats = mediaPathMapsFromEnvRoleStats();
const libraryRoots = loadLibraryRoots(mediaPathMaps);
if (sshLibraryConfigured()) {
  const sshCfg = loadSshLibraryConfig();
  console.log(
    `[Home Cinema] Library: SSH/SFTP to ${sshCfg?.host}:${sshCfg?.port} as ${sshCfg?.username} — localPath rows are remote paths on that host.`
  );
}
const libraryStorage = createLibraryStoragePool();

await maybeBootstrapAuthUser();

console.log(
  `[Home Cinema] Startup: roots=${libraryRoots.length} catalogStore=${catalogStoreMode} catalogTrace=${isCatalogTraceVerbose() ? "verbose" : "off"} httpTrace=${isHttpRequestTraceEnabled() ? "verbose" : "off"} outboundFetchTrace=${isOutboundFetchTraceEnabled() ? "on" : "off"}`
);

const app = new Hono({ strict: false });

app.use("/*", httpTraceMiddleware());
app.use(
  "/*",
  cors({
    origin: (origin) => corsOriginResolver(origin) ?? undefined,
    allowHeaders: [
      "Range",
      "Content-Type",
      "Authorization",
      "Accept",
      "Origin",
      "Cache-Control",
    ],
    exposeHeaders: [
      "Content-Length",
      "Content-Range",
      "Accept-Ranges",
    ],
    allowMethods: ["GET", "HEAD", "PUT", "POST", "DELETE", "PATCH", "OPTIONS"],
    credentials: true,
  })
);
app.use("/*", createApiAuthGate());

try {
  registerAuthRoutes(app);
  registerLibraryRoutes(app, libraryStorage, libraryRoots);
  registerCastRoutes(app, libraryStorage, libraryRoots);
  registerGamesRoutes(app);
  if (libraryRoots.length > 0) {
    console.log(
      `[Home Cinema] Library: ${libraryRoots.length} root(s) — ${libraryRoots.map((r) => r.label).join(" · ")}`
    );
    void primeLibraryPathCacheIfNeeded(libraryStorage, libraryRoots).catch((e) =>
      console.warn("[Home Cinema] Library path verification:", e)
    );

    if (jellyfinProgressPushConfigured()) {
      const pollSec = Number(
        (process.env.JELLYFIN_WATCH_POLL_SECONDS ?? "120").trim()
      );
      const intervalMs = Number.isFinite(pollSec) && pollSec > 0 ? pollSec * 1000 : 0;
      if (intervalMs > 0) {
        startJellyfinWatchPoll(intervalMs, {
          maps: loadJellyfinSyncMediaPathMapsFromEnv(),
          roots: libraryRoots,
        });
        console.log(
          `[Home Cinema] Jellyfin: watch-state poll every ${pollSec}s`
        );
      }
    }

    const autoHours = libraryCatalogAutoReconcileHours();
    const allLocalRoots = libraryRoots.every((r) => r.backend === "local");
    const fsPollSeconds = libraryCatalogFsPollSeconds(allLocalRoots);
    const startupSec = libraryCatalogStartupReconcileSeconds();

    const runPathDiskSyncIfIdle = () => {
      if (isCatalogBackgroundPaused()) return;
      if (isMetadataApplyMutationActive()) return;
      if (isUserMetadataApplyQueueBusy()) return;
      if (catalogMutationBusy()) return;
      void runScheduledPathDiskSync(libraryStorage, libraryRoots).catch((e) =>
        console.warn("[Home Cinema] Library scheduled path disk sync:", e)
      );
    };

    const scheduledReconcile = () => {
      const queueCatchUp = (reason: string) => {
        queueBackgroundReconcileCatchUp(libraryStorage, libraryRoots, reason);
      };
      if (isBackgroundReconcilePending()) {
        return;
      }
      if (isCatalogBackgroundPaused()) {
        if (isMetadataApplyMutationActive()) {
          queueCatchUp("background paused during user catalog session");
        } else {
          console.log(
            "[Home Cinema] catalog: scheduled reconcile skipped (operator background pause)"
          );
        }
        return;
      }
      if (isMetadataApplyMutationActive()) {
        queueCatchUp("metadata apply session active");
        return;
      }
      if (isUserMetadataApplyQueueBusy()) {
        queueCatchUp("user metadata apply queue busy");
        return;
      }
      if (catalogMutationBusy()) {
        const q = getCatalogMutationQueueStats();
        queueCatchUp(
          `catalog pump busy (kind=${q.mutationPumpKind ?? "none"}, queue=${q.mutationQueueLength})`
        );
        return;
      }
      console.log(
        "[Home Cinema] catalog: scheduled incremental reconcile starting"
      );
      reconcileLibraryCatalog(libraryStorage, libraryRoots, {})
        .then((r) => {
          if (r.noop) {
            if (r.skippedForUserApplyQueue) {
              queueCatchUp("reconcile skipped for apply queue");
              return;
            }
          } else {
            const { added, removed } = r.stats;
            console.log(
              `[Home Cinema] catalog: scheduled reconcile done (+${added} −${removed} unchanged=${r.stats.unchanged})`
            );
          }
          runPathDiskSyncIfIdle();
        })
        .catch((e) => {
        if (
          e instanceof Error &&
          (e.message === "catalog_preempted" ||
            e.message === "catalog_cancelled")
        ) {
          queueCatchUp("reconcile preempted or cancelled");
          return;
        }
        console.warn("[Home Cinema] Library catalog scheduled reconcile:", e);
      });
    };

    const reconcileAutoHours =
      fsPollSeconds > 0 ? 0 : autoHours;

    if (reconcileAutoHours > 0) {
      setInterval(
        scheduledReconcile,
        reconcileAutoHours * 3600 * 1000
      );
    }
    if (fsPollSeconds > 0) {
      setInterval(scheduledReconcile, fsPollSeconds * 1000);
    }
    if (
      startupSec > 0 &&
      (reconcileAutoHours > 0 || fsPollSeconds > 0)
    ) {
      setTimeout(() => {
        if (isCatalogBackgroundPaused() && !isMetadataApplyMutationActive()) {
          console.log(
            "[Home Cinema] catalog: startup reconcile skipped (operator background pause)"
          );
          return;
        }
        if (
          isCatalogBackgroundPaused() ||
          isMetadataApplyMutationActive() ||
          isUserMetadataApplyQueueBusy()
        ) {
          queueBackgroundReconcileCatchUp(
            libraryStorage,
            libraryRoots,
            "startup reconcile blocked"
          );
          return;
        }
        void scheduledReconcile();
      }, startupSec * 1000);
      console.log(
        `[Home Cinema] Library catalog: startup incremental reconcile in ${startupSec}s`
      );
    }

    const metaHours = libraryMetadataPeriodicRefreshHours();
    const scheduledMetadataRefresh = () => {
      if (isCatalogBackgroundPaused()) return;
      if (isMetadataApplyMutationActive()) return;
      if (isUserMetadataApplyQueueBusy()) return;
      if (catalogMutationBusy()) {
        const q = getCatalogMutationQueueStats();
        console.log(
          `[Home Cinema] catalog: scheduled stale-metadata refresh while pump busy (queue=${q.mutationQueueLength}) — will coalesce/defer`
        );
      }
      refreshStaleCatalogMetadata(libraryStorage, libraryRoots).catch((e) =>
        console.warn("[Home Cinema] Library metadata periodic refresh:", e)
      );
    };
    if (metaHours > 0) {
      setInterval(scheduledMetadataRefresh, metaHours * 3600 * 1000);
    }
    const pathSyncHours = libraryPathDiskSyncHours();
    if (pathSyncHours > 0) {
      setInterval(runPathDiskSyncIfIdle, pathSyncHours * 3600 * 1000);
      console.log(
        `[Home Cinema] Library catalog: scheduled path disk sync every ${pathSyncHours}h`
      );
    }
    if (reconcileAutoHours > 0 || fsPollSeconds > 0) {
      const parts: string[] = [];
      if (reconcileAutoHours > 0) parts.push(`every ${reconcileAutoHours}h`);
      if (fsPollSeconds > 0) {
        if (fsPollSeconds % 3600 === 0) {
          parts.push(`library scan every ${fsPollSeconds / 3600}h`);
        } else if (fsPollSeconds % 60 === 0) {
          parts.push(`library scan every ${fsPollSeconds / 60}m`);
        } else {
          parts.push(`library scan every ${fsPollSeconds}s`);
        }
      }
      console.log(
        `[Home Cinema] Library catalog: scheduled incremental reconcile (${parts.join("; ")})`
      );
    }
  }
} catch (e) {
  console.warn("[Home Cinema] Library routes failed:", e);
}

app.get("/api/health", (c) => {
  const tmdbOk =
    Boolean((process.env.TMDB_API_KEY ?? "").trim()) ||
    Boolean(
      (
        process.env.TMDB_READ_ACCESS_TOKEN ??
        process.env.TMDB_ACCESS_TOKEN ??
        ""
      ).trim()
    );
  const tvdbOk = Boolean((process.env.TVDB_API_KEY ?? "").trim());
  const sshCfg = sshLibraryConfigured() ? loadSshLibraryConfig() : null;
  const libraryEnabled = libraryRoots.length > 0;
  const libraryDisabled = libraryEnabled
    ? null
    : {
        hint:
          mediaPathMapRoleStats.jsonConfigured &&
                mediaPathMapRoleStats.objectRowCount === 0
              ? "media_path_map_has_no_object_rows"
              : !mediaPathMapRoleStats.jsonConfigured &&
                  !readLibraryEnvTrimmed("LIBRARY_ROOTS", "SMB_LIBRARY_ROOTS") &&
                  !readLibraryEnvTrimmed("LIBRARY_URL", "SMB_LIBRARY_URL")
                ? "set_MEDIA_PATH_MAP_*_with_localPath"
                : "no_library_roots",
        mediaPathMapRows: mediaPathMapRoleStats.jsonConfigured
          ? {
              objectRows: mediaPathMapRoleStats.objectRowCount,
              withSmb: mediaPathMapRoleStats.rowsWithSmbUrl,
              withLocalPath: mediaPathMapRoleStats.rowsLocalPathOnly,
            }
          : undefined,
      };
  return c.json({
    ok: libraryEnabled,
    configured: libraryEnabled,
    publicAppUrl: publicAppUrl(),
    ffmpeg: isFfmpegAvailable(),
    libraryAuth: sshCfg
      ? {
          transport: "ssh",
          host: sshCfg.host,
          port: sshCfg.port,
          usernameSet: Boolean(sshCfg.username),
          passwordSet: Boolean(sshCfg.password),
        }
      : {
          transport: "local",
          usernameSet: false,
          passwordSet: false,
        },
    library: libraryEnabled
      ? {
          enabled: true,
          rootCount: libraryRoots.length,
          roots: libraryRoots.map((r) => ({
            id: r.id,
            label: r.label,
            backend: r.backend,
          })),
        }
      : {
          enabled: false,
          rootCount: 0,
          roots: [],
          ...libraryDisabled,
        },
    /** @deprecated Use [library]. */
    smbLibrary: libraryEnabled
      ? {
          enabled: true,
          rootCount: libraryRoots.length,
          roots: libraryRoots.map((r) => ({
            id: r.id,
            label: r.label,
            backend: r.backend,
          })),
        }
      : {
          enabled: false,
          rootCount: 0,
          roots: [],
          ...libraryDisabled,
        },
    metadata: {
      tmdb: tmdbOk,
      tvdb: tvdbOk,
      musicbrainz:
        (process.env.MUSICBRAINZ_DISABLED ?? "").trim() !== "1",
      imvdbMusicVideosOnRefetch: Boolean(
        (process.env.IMVDB_APP_KEY ?? "").trim()
      ),
      subdl: {
        apiKeySet: subdlApiKeyConfigured(),
      },
      subtitleOcr: {
        pgsOcrAvailable: isPgsOcrAvailable(),
      },
      deeplConfigured: deeplApiKeyConfigured(),
      translate: metadataTranslateCapabilities(),
      catalogMutation: getCatalogMutationQueueStats(),
      userMetadataApplyQueue: getUserMetadataApplyQueueStats(),
      jellyfin: {
        configured: jellyfinConfigured(),
        importReady: libraryEnabled && jellyfinImportEnvReady(),
        progressPushConfigured: libraryEnabled && jellyfinProgressPushConfigured(),
        watchedImportSupported: libraryEnabled && jellyfinImportEnvReady(),
      },
      games: gamesEnvFlags(),
    },
    message: libraryEnabled
      ? `Library (${libraryRoots.length} location(s); TMDB/TVDB + MusicBrainz for audio)`
      : "Set MEDIA_PATH_MAP_* with localPath rows, or LIBRARY_ROOTS",
    cors: {
      note: "Server uses Access-Control-Allow-Origin: * (see app.use cors). Flutter desktop uses dart:io HTTP — no browser CORS.",
    },
  });
});

app.get("/api/diag/metadata", async (c) => {
  const tmdbBearerSet = Boolean(
    (
      process.env.TMDB_READ_ACCESS_TOKEN ??
      process.env.TMDB_ACCESS_TOKEN ??
      ""
    ).trim()
  );
  const tmdbKeySet = Boolean((process.env.TMDB_API_KEY ?? "").trim());
  const tvdb: Record<string, unknown> = await tvdbProbeSeriesSearch("Breaking Bad");
  const igdb = await igdbProbeSteamApp("730");
  let tmdb: Record<string, unknown>;
  try {
    const movies = await tmdbSearchMovie("The Matrix", 1999);
    const tv = await tmdbSearchTv("Breaking Bad");
    tmdb = {
      ok: true,
      auth: tmdbBearerSet ? "bearer" : tmdbKeySet ? "api_key" : "none",
      movieSample: movies[0]
        ? { title: movies[0].title, id: movies[0].id }
        : null,
      tvSample: tv[0] ? { name: tv[0].name, id: tv[0].id } : null,
    };
  } catch (e) {
    tmdb = {
      ok: false,
      auth: tmdbBearerSet ? "bearer" : tmdbKeySet ? "api_key" : "none",
      error: e instanceof Error ? e.message : String(e),
    };
  }
  return c.json({
    ok: Boolean(
      tmdb.ok !== false &&
        (tvdb as { ok?: boolean }).ok !== false &&
        (igdb as { ok?: boolean }).ok !== false
    ),
    tmdb,
    tvdb,
    igdb,
    games: gamesEnvFlags(),
    hint:
      !(tvdb as { ok?: boolean }).ok &&
      /401|403|400|Bad Request/i.test(
        String((tvdb as { error?: string }).error ?? "")
      )
        ? "TVDB v4 may require TVDB_PIN from your TheTVDB account (same page as the API key)."
        : undefined,
  });
});

app.get("/api/config", (c) => {
  return c.json({
    publicAppUrl: publicAppUrl(),
    libraryRootCount: libraryRoots.length,
    /** @deprecated Use [libraryRootCount]. */
    smbLibraryRootCount: libraryRoots.length,
  });
});

app.get("/api/file", async (c) => {
  if (mediaPathMaps.length === 0) {
    return c.json(
      {
        error: "not_configured",
        message: "MEDIA_PATH_MAP_* with localPath rows is required for mapped file playback",
      },
      503
    );
  }
  const mappedFile = c.req.query("file");
  if (!mappedFile) return c.json({ error: "missing_file" }, 400);

  let resolved;
  try {
    resolved = resolveLibraryPathForMappedFile(mappedFile, mediaPathMaps);
  } catch (e) {
    return c.json(
      { error: "path_map_failed", message: e instanceof Error ? e.message : String(e) },
      400
    );
  }

  const ref =
    resolved.backend === "local"
      ? { backend: "local" as const, absolutePath: resolved.absolutePath }
      : { backend: "ssh" as const, remotePath: resolved.remotePath };

  return respondWithLibraryRange(c, libraryStorage, ref, mappedFile);
});

registerImmichProxy(app);

app.get("/api/now-playing", async (c) => {
  const feed = await getHomeCinemaNowPlayingFeed();
  return c.json(feed);
});

app.get("/api/now-playing/sessions", async (c) => {
  const sessions = listActivePlaybackSessions();
  const feed = await getHomeCinemaNowPlayingFeed();
  return c.json({
    active: hasActivePlayback() || feed.active,
    sessions,
    feed,
  });
});

/** Heartbeat / register a live player session without writing resume progress. */
app.put("/api/now-playing/session", async (c) => {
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
  const pathStr = typeof b.path === "string" ? b.path.trim() : "";
  if (!pathStr) return c.json({ error: "missing_path" }, 400);
  // Match playback-progress: paused keeps the session; only explicit idle ends it.
  let endSession = false;
  if (Object.prototype.hasOwnProperty.call(b, "active")) {
    endSession = b.active === false;
  } else if (Object.prototype.hasOwnProperty.call(b, "playing")) {
    endSession = b.playing === false && b.paused !== true;
  }
  if (endSession) {
    const clientId =
      typeof b.clientId === "string" && b.clientId.trim()
        ? b.clientId.trim()
        : "";
    if (clientId) endPlaybackSession(clientId);
    return c.json({
      ok: true,
      active: hasActivePlayback(),
      session: null,
    });
  }
  const ctRaw = typeof b.contentType === "string" ? b.contentType.trim() : "";
  const contentType = (
    ["movie", "tv", "video", "music", "game"].includes(ctRaw)
      ? ctRaw
      : null
  ) as PlaybackSessionContentType | null;
  const session = upsertPlaybackSession({
    clientId: typeof b.clientId === "string" ? b.clientId : null,
    deviceName: typeof b.deviceName === "string" ? b.deviceName : null,
    client: "desktop",
    root: b.root == null ? 0 : Number(b.root),
    path: pathStr,
    title: typeof b.title === "string" ? b.title : null,
    subtitle: typeof b.subtitle === "string" ? b.subtitle : null,
    posterUrl: typeof b.posterUrl === "string" ? b.posterUrl : null,
    positionSec:
      b.positionSec == null ? null : Number(b.positionSec as number),
    durationSec:
      b.durationSec == null ? null : Number(b.durationSec as number),
    paused: b.paused === true,
    playing: true,
    contentType,
  });
  return c.json({
    ok: true,
    active: hasActivePlayback(),
    session,
  });
});

app.delete("/api/now-playing/session", (c) => {
  const clientId = (c.req.query("clientId") ?? "").trim();
  if (!clientId) return c.json({ error: "missing_clientId" }, 400);
  endPlaybackSession(clientId);
  return c.json({ ok: true, active: hasActivePlayback() });
});

process.on("unhandledRejection", (reason) => {
  console.error("[Home Cinema] unhandledRejection:", reason);
});
process.on("uncaughtException", (err) => {
  console.error("[Home Cinema] uncaughtException:", err);
});

const port = Number(process.env.PORT ?? 8787);
setMediaProbeOriginFromPort(port);
console.info(`Home Cinema server http://0.0.0.0:${port}`);
const httpServer = serve({
  fetch: app.fetch,
  port,
  hostname: "0.0.0.0",
}) as NodeHttpServer;
httpServer.headersTimeout = 0;
httpServer.requestTimeout = 0;
httpServer.keepAliveTimeout = 120_000;
startTouchscreenNpNotify();
