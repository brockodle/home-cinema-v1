import type { Hono } from "hono";
import type {
  GameInstalledRow,
  GameLibraryItem,
  GamesRefreshStatus,
} from "./games-library-types.js";
import {
  getGameLibraryItem,
  listGameLibraryItems,
  recordGameLaunch,
  setGameFavorite,
  syncInstalledGames,
  listGameLibraryEntries,
} from "./games-library-store.js";
import { scanSteamLibraries, steamLibraryPathsFromEnv } from "./steam-scanner.js";
import { igdbConfigured } from "./igdb-client.js";
import { steamWebApiConfigured } from "./steam-web-client.js";
import {
  enrichGameMetadata,
  enrichAllGamesMetadata,
  gameNeedsIgdbEnrichment,
  searchIgdbGames,
  applyGameMetadataFromIgdbId,
} from "./igdb-game-metadata.js";
import { gamesMetadataDelete } from "./games-metadata-cache.js";
import { castPlaybackBaseUrl } from "../cast-playback.js";
import {
  endPlaybackSession,
  upsertPlaybackSession,
} from "../playback-sessions.js";
function formatUnknownError(e: unknown): string {
  return e instanceof Error ? e.message : String(e);
}

async function upsertGameNowPlayingSession(
  appId: string,
  fallbackName: string,
  item: GameLibraryItem | null | undefined
): Promise<void> {
  const base = castPlaybackBaseUrl();
  const cover =
    (item?.coverUrl ?? "").trim() ||
    ((item?.posterLocalKey ?? "").trim()
      ? `${base}/api/library/poster/${encodeURIComponent(item!.posterLocalKey!.trim())}`
      : null);
  const hero =
    (item?.heroUrl ?? "").trim() ||
    ((item?.heroLocalKey ?? "").trim()
      ? `${base}/api/library/poster/${encodeURIComponent(item!.heroLocalKey!.trim())}`
      : null);
  const platforms = (item?.platforms ?? []).filter(Boolean);
  const genres = (item?.genres ?? []).map((g) => String(g).trim()).filter(Boolean);
  const companies = (item?.companies ?? []).map((c) => String(c).trim()).filter(Boolean);
  const release = (item?.releaseDate ?? "").trim();
  const yearMatch = release.match(/^(\d{4})/);
  const year = yearMatch ? Number(yearMatch[1]) : null;
  const overview = (item?.summary ?? "").trim() || null;
  upsertPlaybackSession({
    clientId: `game:${appId}`,
    deviceName: "Home Cinema Games",
    client: "desktop",
    root: 0,
    path: `steam:${appId}`,
    title: (item?.title || fallbackName || `Steam ${appId}`).trim(),
    subtitle: platforms.length ? platforms.slice(0, 3).join(" · ") : "Steam",
    posterUrl: cover,
    playing: true,
    paused: false,
    contentType: "game",
    overview,
    genres: genres.length ? genres : null,
    year: year != null && Number.isFinite(year) ? year : null,
    backdropUrl: hero || cover,
    tagline: companies.length ? companies.slice(0, 4).join(", ") : null,
  });
}

let refreshStatus: GamesRefreshStatus = { busy: false };

type GamesBackgroundEnrichStatus = {
  busy: boolean;
  done?: number;
  total?: number;
  finishedAt?: string | null;
};

let backgroundEnrichStatus: GamesBackgroundEnrichStatus = { busy: false };

function setRefreshStatus(patch: Partial<GamesRefreshStatus>): void {
  refreshStatus = { ...refreshStatus, ...patch };
}

function setBackgroundEnrichStatus(
  patch: Partial<GamesBackgroundEnrichStatus>
): void {
  backgroundEnrichStatus = { ...backgroundEnrichStatus, ...patch };
}

async function enqueueMetadataForNewAppIds(
  rows: GameInstalledRow[]
): Promise<void> {
  if (!igdbConfigured()) return;
  const pending: GameInstalledRow[] = [];
  for (const row of rows) {
    if (await gameNeedsIgdbEnrichment(row.steamAppId)) {
      pending.push(row);
    }
  }
  if (pending.length === 0) return;
  console.log(
    `[Home Cinema] games IGDB: enqueue ${pending.length} title(s) for metadata`
  );
  setBackgroundEnrichStatus({
    busy: true,
    done: 0,
    total: pending.length,
    finishedAt: null,
  });
  void (async () => {
    try {
      for (let i = 0; i < pending.length; i++) {
        const row = pending[i]!;
        try {
          await enrichGameMetadata(row.steamAppId, row.name);
        } catch (e) {
          console.warn(
            `[Home Cinema] background IGDB ${row.steamAppId}:`,
            formatUnknownError(e)
          );
        }
        setBackgroundEnrichStatus({
          busy: true,
          done: i + 1,
          total: pending.length,
        });
      }
    } finally {
      setBackgroundEnrichStatus({
        busy: false,
        done: pending.length,
        total: pending.length,
        finishedAt: new Date().toISOString(),
      });
    }
  })();
}

export function registerGamesRoutes(app: Hono): void {
  app.get("/api/games", async (c) => {
    const items = await listGameLibraryItems();
    return c.json({ games: items, count: items.length });
  });

  app.get("/api/games/status", (c) => {
    return c.json({
      refresh: refreshStatus,
      backgroundEnrich: backgroundEnrichStatus,
      igdbConfigured: igdbConfigured(),
      steamWebApiConfigured: steamWebApiConfigured(),
      steamLibraryPathsConfigured: steamLibraryPathsFromEnv().length > 0,
    });
  });

  app.get("/api/games/:appId", async (c) => {
    const appId = c.req.param("appId");
    const item = await getGameLibraryItem(appId);
    if (!item) {
      return c.json({ error: "not_found" }, 404);
    }
    if (igdbConfigured() && (await gameNeedsIgdbEnrichment(appId))) {
      try {
        await enrichGameMetadata(appId, item.name);
      } catch {
        /* return best-effort row below */
      }
    }
    const refreshed = await getGameLibraryItem(appId);
    return c.json(refreshed ?? item);
  });

  app.post("/api/games/sync", async (c) => {
    try {
      const body = (await c.req.json()) as { games?: GameInstalledRow[] };
      const rows = Array.isArray(body.games) ? body.games : [];
      const result = await syncInstalledGames(rows);
      console.log(
        `[Home Cinema] games sync: upserted=${result.upserted} removed=${result.removed}`
      );
      void enqueueMetadataForNewAppIds(rows);
      const items = await listGameLibraryItems();
      return c.json({ ...result, games: items, count: items.length });
    } catch (e) {
      return c.json(
        { error: "games_sync_failed", message: formatUnknownError(e) },
        500
      );
    }
  });

  app.post("/api/games/scan", async (c) => {
    try {
      const { rows, summary } = await scanSteamLibraries();
      const result = await syncInstalledGames(rows);
      void enqueueMetadataForNewAppIds(rows);
      const items = await listGameLibraryItems();
      return c.json({
        ...result,
        summary,
        games: items,
        count: items.length,
      });
    } catch (e) {
      return c.json(
        { error: "games_scan_failed", message: formatUnknownError(e) },
        500
      );
    }
  });

  app.post("/api/games/:appId/metadata/refresh", async (c) => {
    const appId = c.req.param("appId");
    const item = await getGameLibraryItem(appId);
    if (!item) return c.json({ error: "not_found" }, 404);
    try {
      await gamesMetadataDelete(appId);
      const meta = await enrichGameMetadata(appId, item.name);
      const refreshed = await getGameLibraryItem(appId);
      return c.json({ metadata: meta, game: refreshed });
    } catch (e) {
      return c.json(
        { error: "metadata_refresh_failed", message: formatUnknownError(e) },
        500
      );
    }
  });

  app.post("/api/games/:appId/metadata/flush-cache", async (c) => {
    const appId = c.req.param("appId");
    const item = await getGameLibraryItem(appId);
    if (!item) return c.json({ error: "not_found" }, 404);
    try {
      await gamesMetadataDelete(appId);
      const refreshed = await getGameLibraryItem(appId);
      return c.json({ game: refreshed });
    } catch (e) {
      return c.json(
        { error: "metadata_flush_failed", message: formatUnknownError(e) },
        500
      );
    }
  });

  app.get("/api/games/metadata/search", async (c) => {
    const q = (c.req.query("q") ?? "").trim();
    if (!igdbConfigured()) {
      return c.json({ configured: false, results: [] });
    }
    try {
      const results = q ? await searchIgdbGames(q) : [];
      return c.json({ configured: true, results });
    } catch (e) {
      return c.json(
        {
          configured: true,
          results: [],
          error: formatUnknownError(e),
        },
        500
      );
    }
  });

  app.post("/api/games/:appId/metadata/apply", async (c) => {
    const appId = c.req.param("appId");
    const item = await getGameLibraryItem(appId);
    if (!item) return c.json({ error: "not_found" }, 404);
    if (!igdbConfigured()) {
      return c.json({ error: "igdb_not_configured" }, 503);
    }
    let igdbId = NaN;
    try {
      const body = (await c.req.json()) as { igdbId?: unknown };
      igdbId = Number(body.igdbId);
    } catch {
      return c.json({ error: "invalid_body" }, 400);
    }
    if (!Number.isFinite(igdbId) || igdbId <= 0) {
      return c.json({ error: "invalid_igdb_id" }, 400);
    }
    try {
      const meta = await applyGameMetadataFromIgdbId(appId, igdbId);
      const game = await getGameLibraryItem(appId);
      return c.json({ metadata: meta, game });
    } catch (e) {
      return c.json(
        { error: "metadata_apply_failed", message: formatUnknownError(e) },
        500
      );
    }
  });

  app.post("/api/games/metadata/refresh-all", async (c) => {
    if (refreshStatus.busy) {
      return c.json({ accepted: false, refresh: refreshStatus }, 409);
    }
    const entries = await listGameLibraryEntries();
    const total = entries.length;
    setRefreshStatus({
      busy: true,
      phase: "igdb",
      done: 0,
      total,
      lastError: null,
      finishedAt: null,
    });
    void (async () => {
      try {
        await enrichAllGamesMetadata(entries, (done, t) => {
          setRefreshStatus({ done, total: t });
        });
        setRefreshStatus({
          busy: false,
          phase: "done",
          finishedAt: new Date().toISOString(),
        });
      } catch (e) {
        setRefreshStatus({
          busy: false,
          lastError: formatUnknownError(e),
          finishedAt: new Date().toISOString(),
        });
      }
    })();
    return c.json({ accepted: true, refresh: refreshStatus });
  });

  app.post("/api/games/:appId/launch", async (c) => {
    const appId = c.req.param("appId");
    const entry = await recordGameLaunch(appId);
    if (!entry) return c.json({ error: "not_found" }, 404);
    const item = await getGameLibraryItem(appId);
    await upsertGameNowPlayingSession(appId, entry.name, item);
    return c.json(entry);
  });

  /** Refresh NP TTL without bumping playCount (Flutter process watcher). */
  app.post("/api/games/:appId/heartbeat", async (c) => {
    const appId = c.req.param("appId");
    const item = await getGameLibraryItem(appId);
    if (!item) return c.json({ error: "not_found" }, 404);
    await upsertGameNowPlayingSession(appId, item.title, item);
    return c.json({ ok: true });
  });

  app.post("/api/games/:appId/stop", async (c) => {
    const appId = c.req.param("appId");
    endPlaybackSession(`game:${appId}`);
    return c.json({ ok: true });
  });

  app.put("/api/games/:appId/favorite", async (c) => {
    const appId = c.req.param("appId");
    let favorite = true;
    try {
      const body = (await c.req.json()) as { favorite?: boolean };
      if (typeof body.favorite === "boolean") favorite = body.favorite;
    } catch {
      /* toggle default true */
    }
    const entry = await setGameFavorite(appId, favorite);
    if (!entry) return c.json({ error: "not_found" }, 404);
    const item = await getGameLibraryItem(appId);
    return c.json(item);
  });
}

export function gamesEnvFlags(): {
  igdb: boolean;
  steamWebApi: boolean;
  steamLibraryPaths: boolean;
} {
  return {
    igdb: igdbConfigured(),
    steamWebApi: steamWebApiConfigured(),
    steamLibraryPaths: steamLibraryPathsFromEnv().length > 0,
  };
}
