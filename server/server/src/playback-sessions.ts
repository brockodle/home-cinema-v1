/**
 * In-memory active playback sessions (native desktop players + cast + games).
 * Mirrors Jellyfin /Sessions for touchscreen Now Playing.
 *
 * `GET /api/now-playing/sessions` returns `{ active, sessions }` where `active`
 * is the authoritative "something is playing / no activity" flag for NP.
 */
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import path from "node:path";
import { getSqliteCatalogStoreSync } from "./catalog-store/index.js";
import { castPlaybackBaseUrl } from "./cast-playback.js";
import type { CastSession } from "./cast-session.js";
import type { CatalogItem } from "./library-catalog.js";
import { normalizeLibraryCatalogRelPath } from "./library-catalog-path.js";

export type PlaybackSessionClient = "desktop" | "cast" | "unknown";

export type PlaybackSessionContentType =
  | "movie"
  | "tv"
  | "video"
  | "music"
  | "game";

export type PlaybackSession = {
  sessionId: string;
  clientId: string;
  deviceName: string;
  client: PlaybackSessionClient;
  root: number;
  path: string;
  title: string | null;
  subtitle: string | null;
  posterUrl: string | null;
  positionSec: number | null;
  durationSec: number | null;
  paused: boolean;
  playing: boolean;
  /** Last activity (TTL). */
  updatedAt: string;
  /** When `positionSec` was last measured by a client (for live extrapolation). */
  measuredAt: string;
  /** ISO wall clock for the (possibly live) positionSec returned to NP clients. */
  positionMeasuredAt?: string;
  contentType: PlaybackSessionContentType;
  /** Catalog-derived fields for touchscreen Now Playing enrichment. */
  seriesTitle?: string | null;
  episodeTitle?: string | null;
  seasonNumber?: number | null;
  episodeNumber?: number | null;
  overview?: string | null;
  episodeOverview?: string | null;
  year?: number | null;
  tmdbId?: number | null;
  tvdbId?: string | null;
  imdbId?: string | null;
  backdropUrl?: string | null;
  logoUrl?: string | null;
  episodeStillUrl?: string | null;
  genres?: string[] | null;
  rating?: number | null;
  tagline?: string | null;
};

export type UpsertPlaybackSessionInput = {
  clientId?: string | null;
  deviceName?: string | null;
  client?: PlaybackSessionClient | null;
  root?: number | null;
  path: string;
  title?: string | null;
  subtitle?: string | null;
  posterUrl?: string | null;
  positionSec?: number | null;
  durationSec?: number | null;
  paused?: boolean;
  /** When false, remove the session. Defaults to true. */
  playing?: boolean;
  contentType?: PlaybackSessionContentType | null;
  /** Optional catalog overrides (e.g. Steam games — no video catalog row). */
  overview?: string | null;
  genres?: string[] | null;
  year?: number | null;
  backdropUrl?: string | null;
  tagline?: string | null;
};

/** Headroom for pause / brief network gaps; progress upserts every ~2s. */
const MEDIA_TTL_MS = 3 * 60_000;
/** Games rely on Flutter heartbeat (~60s); orphaned sessions clear in 3 min. */
const GAME_TTL_MS = 3 * 60_000;
/**
 * Media clients heartbeat every ~2–4s while playing. When upserts stop but the
 * session TTL still holds the row (common on pause without `paused:true`), treat
 * as paused so we stop extrapolating and expose IsPaused correctly.
 */
const MEDIA_HEARTBEAT_GRACE_MS = 6_000;
/** Games heartbeat ~60s — do not infer pause from a short media grace. */
const GAME_HEARTBEAT_GRACE_MS = 90_000;
const CAST_CLIENT_ID = "cast:active";

const sessions = new Map<string, PlaybackSession>();
const subscribers = new Set<(sessions: PlaybackSession[]) => void>();
let pruneTimer: ReturnType<typeof setInterval> | null = null;
let persistTimer: ReturnType<typeof setTimeout> | null = null;
let restored = false;

function sessionsFile(): string {
  const fromEnv = (process.env.PLAYBACK_SESSIONS_FILE ?? "").trim();
  if (fromEnv) {
    return path.isAbsolute(fromEnv) ? fromEnv : path.join(process.cwd(), fromEnv);
  }
  const cwd = process.cwd();
  const isServerCwd = path.basename(cwd) === "server";
  return isServerCwd
    ? path.join(cwd, "data", "playback-sessions.json")
    : path.join(cwd, "server", "data", "playback-sessions.json");
}

function persistEnabled(): boolean {
  return !process.env.NODE_TEST_CONTEXT;
}

function persistSessionsSoon(): void {
  if (!persistEnabled()) return;
  if (persistTimer) clearTimeout(persistTimer);
  persistTimer = setTimeout(() => {
    persistTimer = null;
    try {
      const fp = sessionsFile();
      mkdirSync(path.dirname(fp), { recursive: true });
      writeFileSync(
        fp,
        JSON.stringify({ sessions: [...sessions.values()] }, null, 2)
      );
    } catch (e) {
      console.warn(
        "[Home Cinema] playback session persist failed:",
        e instanceof Error ? e.message : e
      );
    }
  }, 250);
}

function restoreSessions(): void {
  if (restored || !persistEnabled()) return;
  restored = true;
  try {
    const fp = sessionsFile();
    if (!existsSync(fp)) return;
    const raw = JSON.parse(readFileSync(fp, "utf8")) as {
      sessions?: PlaybackSession[];
    };
    const now = Date.now();
    for (const s of raw.sessions || []) {
      if (!s?.clientId || !s.path) continue;
      const at = Date.parse(s.updatedAt);
      if (!Number.isFinite(at) || now - at > ttlFor(s.contentType || "video")) {
        continue;
      }
      sessions.set(s.clientId, s);
    }
  } catch (e) {
    console.warn(
      "[Home Cinema] playback session restore failed:",
      e instanceof Error ? e.message : e
    );
  }
}

function ttlFor(contentType: PlaybackSessionContentType): number {
  return contentType === "game" ? GAME_TTL_MS : MEDIA_TTL_MS;
}

function emit(): void {
  persistSessionsSoon();
  const snap = listActivePlaybackSessions();
  for (const cb of [...subscribers]) {
    try {
      cb(snap);
    } catch (e) {
      console.warn("[Home Cinema] playback session subscriber error:", e);
    }
  }
}

function pruneExpired(now = Date.now()): boolean {
  let removed = false;
  for (const [id, s] of sessions) {
    const at = Date.parse(s.updatedAt);
    if (!Number.isFinite(at) || now - at > ttlFor(s.contentType)) {
      sessions.delete(id);
      removed = true;
    }
  }
  return removed;
}

/** Periodic prune so TTL expiry emits and NP can clear (playing → no activity). */
export function startPlaybackSessionPruneTimer(): () => void {
  restoreSessions();
  if (pruneTimer) return () => undefined;
  pruneTimer = setInterval(() => {
    if (pruneExpired()) emit();
  }, 5_000);
  return () => {
    if (pruneTimer) clearInterval(pruneTimer);
    pruneTimer = null;
  };
}

function newSessionId(prefix: string): string {
  return `${prefix}_${Date.now().toString(36)}_${Math.random().toString(36).slice(2, 8)}`;
}

export function seasonEpisodeFromPath(
  pathStr: string
): { season: number; episode: number } | null {
  const m = (pathStr || "").match(/s(\d{1,2})e(\d{1,3})/i);
  if (!m) return null;
  return { season: Number(m[1]), episode: Number(m[2]) };
}

function inferContentTypeFromPath(
  pathStr: string,
  subtitle?: string | null
): PlaybackSessionContentType {
  const blob = `${pathStr} ${subtitle || ""}`.toLowerCase();
  if (/^steam:|\/games?\//.test(blob)) return "game";
  if (/\/music\/|\/music videos?\//.test(blob)) return "music";
  if (/s\d{1,2}e\d{1,3}|\/tv\/|\/tv shows?\//.test(blob)) return "tv";
  if (/\/movies?\//.test(blob)) return "movie";
  return subtitle ? "tv" : "video";
}

function cachedImageUrl(localKey: string | null | undefined, remote: string | null | undefined): string | null {
  const key = (localKey ?? "").trim();
  if (key) {
    try {
      return `${castPlaybackBaseUrl()}/api/library/smb/poster/${encodeURIComponent(key)}`;
    } catch {
      /* fall through */
    }
  }
  const r = (remote ?? "").trim();
  return r || null;
}

function posterUrlForCatalogItem(item: CatalogItem): string | null {
  return cachedImageUrl(item.posterLocalKey, item.posterUrl);
}

export type CatalogEnrichment = {
  title: string | null;
  subtitle: string | null;
  posterUrl: string | null;
  contentType: PlaybackSessionContentType;
  durationSec: number | null;
  seriesTitle: string | null;
  episodeTitle: string | null;
  seasonNumber: number | null;
  episodeNumber: number | null;
  overview: string | null;
  episodeOverview: string | null;
  year: number | null;
  tmdbId: number | null;
  tvdbId: string | null;
  imdbId: string | null;
  backdropUrl: string | null;
  logoUrl: string | null;
  episodeStillUrl: string | null;
  genres: string[] | null;
  rating: number | null;
  tagline: string | null;
};

function emptyEnrichment(
  partial: Partial<CatalogEnrichment> & {
    contentType: PlaybackSessionContentType;
  }
): CatalogEnrichment {
  return {
    title: null,
    subtitle: null,
    posterUrl: null,
    durationSec: null,
    seriesTitle: null,
    episodeTitle: null,
    seasonNumber: null,
    episodeNumber: null,
    overview: null,
    episodeOverview: null,
    year: null,
    tmdbId: null,
    tvdbId: null,
    imdbId: null,
    backdropUrl: null,
    logoUrl: null,
    episodeStillUrl: null,
    genres: null,
    rating: null,
    tagline: null,
    ...partial,
  };
}

export function enrichFromCatalog(root: number, rel: string): CatalogEnrichment {
  const norm = normalizeLibraryCatalogRelPath(rel);
  if (/^steam:/i.test(norm)) {
    return emptyEnrichment({ contentType: "game" });
  }
  let item: CatalogItem | null = null;
  try {
    const store = getSqliteCatalogStoreSync();
    item = store?.getItem(root, norm) ?? null;
  } catch (e) {
    console.warn(
      "[Home Cinema] catalog enrich skipped:",
      e instanceof Error ? e.message : e
    );
    item = null;
  }
  if (!item) {
    const base = norm.split("/").pop() || norm;
    return emptyEnrichment({
      title: base || null,
      contentType: inferContentTypeFromPath(norm),
    });
  }

  const category = String(item.category || item.kind || "").toLowerCase();
  let contentType: PlaybackSessionContentType = "video";
  if (category === "music" || category.includes("music")) {
    contentType = "music";
  } else if (
    category === "tv" ||
    item.seasonNumber != null ||
    item.episodeNumber != null ||
    (item.tvShowTitle ?? "").trim()
  ) {
    contentType = "tv";
  } else if (category === "movie" || category.includes("movie")) {
    contentType = "movie";
  } else {
    contentType = inferContentTypeFromPath(norm);
  }

  let title: string | null = null;
  let subtitle: string | null = null;
  let seriesTitle: string | null = null;
  let episodeTitle: string | null = null;
  if (contentType === "tv") {
    seriesTitle =
      (item.tvShowTitle ?? "").trim() ||
      (item.title ?? "").trim() ||
      null;
    title = seriesTitle;
    const sn = item.seasonNumber;
    const en = item.episodeNumber;
    episodeTitle =
      (item.episodeTitle ?? "").trim() ||
      (item.title && item.tvShowTitle ? String(item.title).trim() : "") ||
      null;
    if (sn != null && en != null) {
      const se = `S${String(sn).padStart(2, "0")}E${String(en).padStart(2, "0")}`;
      subtitle = episodeTitle ? `${se} · ${episodeTitle}` : se;
    } else if (episodeTitle) {
      subtitle = episodeTitle;
    }
  } else if (contentType === "music") {
    title = (item.title ?? "").trim() || null;
    const artist = (item.artist ?? "").trim();
    const album = (item.album ?? "").trim();
    if (artist && album) subtitle = `${artist} · ${album}`;
    else if (artist) subtitle = artist;
    else if (album) subtitle = album;
  } else {
    title = (item.title ?? "").trim() || null;
  }

  const dur =
    item.durationSec != null &&
    Number.isFinite(Number(item.durationSec)) &&
    Number(item.durationSec) > 0
      ? Number(item.durationSec)
      : null;

  const genres =
    Array.isArray(item.genreNames) && item.genreNames.length
      ? item.genreNames.map((g) => String(g).trim()).filter(Boolean)
      : (item.genre ?? "").trim()
        ? [(item.genre ?? "").trim()]
        : null;

  const overview =
    contentType === "tv"
      ? (item.episodeOverview ?? "").trim() || (item.overview ?? "").trim() || null
      : (item.overview ?? "").trim() || null;

  return {
    title,
    subtitle,
    posterUrl: posterUrlForCatalogItem(item),
    contentType,
    durationSec: dur,
    seriesTitle,
    episodeTitle,
    seasonNumber:
      typeof item.seasonNumber === "number" && Number.isFinite(item.seasonNumber)
        ? item.seasonNumber
        : null,
    episodeNumber:
      typeof item.episodeNumber === "number" && Number.isFinite(item.episodeNumber)
        ? item.episodeNumber
        : null,
    overview,
    episodeOverview: (item.episodeOverview ?? "").trim() || null,
    year:
      typeof item.year === "number" && Number.isFinite(item.year) ? item.year : null,
    tmdbId:
      typeof item.tmdbId === "number" && Number.isFinite(item.tmdbId)
        ? Math.floor(item.tmdbId)
        : null,
    tvdbId: (item.tvdbId ?? "").trim() || null,
    imdbId: (item.imdbId ?? "").trim() || null,
    backdropUrl: cachedImageUrl(item.backdropLocalKey, item.backdropUrl),
    logoUrl: cachedImageUrl(item.logoLocalKey, item.logoUrl),
    episodeStillUrl: cachedImageUrl(item.episodeStillLocalKey, item.episodeStillUrl),
    genres,
    rating:
      typeof item.voteAverage === "number" && Number.isFinite(item.voteAverage)
        ? item.voteAverage
        : null,
    tagline: (item.tagline ?? "").trim() || null,
  };
}

function isVideoLike(s: PlaybackSession): boolean {
  return (
    s.contentType === "movie" ||
    s.contentType === "tv" ||
    s.contentType === "video"
  );
}

function pickFromPool(pool: PlaybackSession[]): PlaybackSession | null {
  if (!pool.length) return null;
  const playing = pool.find((s) => s.playing && !s.paused);
  if (playing) return playing;
  const paused = pool.find((s) => s.playing && s.paused);
  if (paused) return paused;
  return pool[0] ?? null;
}

/**
 * Now Playing playhead must be the player's live clock, not the continue-watching
 * row. Resume storage may snap to duration when `completed`, which is not the
 * in-app transport bar.
 */
export function livePlayheadForNowPlaying(
  clientPositionSec: unknown,
  clientDurationSec: unknown,
  stored?: { positionSec?: number | null; durationSec?: number | null } | null
): { positionSec: number | null; durationSec: number | null } {
  const pos = Number(clientPositionSec);
  const positionSec =
    clientPositionSec != null && Number.isFinite(pos) && pos >= 0
      ? pos
      : stored?.positionSec != null && Number.isFinite(stored.positionSec)
        ? stored.positionSec
        : null;
  const dur = Number(clientDurationSec);
  const durationSec =
    clientDurationSec != null && Number.isFinite(dur) && dur > 0
      ? dur
      : stored?.durationSec != null && stored.durationSec > 0
        ? stored.durationSec
        : null;
  return { positionSec, durationSec };
}

function heartbeatGraceMs(session: PlaybackSession): number {
  return session.contentType === "game" ? GAME_HEARTBEAT_GRACE_MS : MEDIA_HEARTBEAT_GRACE_MS;
}

/**
 * Extrapolate position while playing so NP consumers see a live clock without
 * waiting for the next client heartbeat. Stale `updatedAt` ⇒ paused (clients
 * often stop heartbeats on pause without flipping `paused`).
 */
export function withLivePosition(
  session: PlaybackSession,
  now = Date.now()
): PlaybackSession {
  const stored = session.positionSec;
  /* Client sample clock — not a prior live extrapolation timestamp. */
  const clientMeasuredAt = session.measuredAt || session.updatedAt;
  let paused = Boolean(session.paused);
  if (!paused && session.playing) {
    const updatedMs = Date.parse(session.updatedAt);
    if (Number.isFinite(updatedMs) && now - updatedMs >= heartbeatGraceMs(session)) {
      paused = true;
    }
  }
  /* Prefer positionMeasuredAt so a second pass (list → feed) does not add
   * elapsed time twice — but only while still live-playing. */
  const measuredAt = paused
    ? clientMeasuredAt
    : session.positionMeasuredAt || clientMeasuredAt;
  if (
    stored == null ||
    !Number.isFinite(stored) ||
    paused ||
    !session.playing
  ) {
    return {
      ...session,
      paused,
      positionSec: stored,
      positionMeasuredAt: measuredAt,
    };
  }
  const measuredMs = Date.parse(measuredAt);
  if (!Number.isFinite(measuredMs)) {
    return { ...session, paused, positionMeasuredAt: measuredAt };
  }
  const elapsed = Math.max(0, (now - measuredMs) / 1000);
  let live = stored + elapsed;
  const dur = session.durationSec;
  if (typeof dur === "number" && Number.isFinite(dur) && dur > 0) {
    live = Math.min(live, dur);
  }
  return {
    ...session,
    paused,
    positionSec: live,
    positionMeasuredAt: new Date(now).toISOString(),
  };
}

export function subscribePlaybackSessions(
  cb: (sessions: PlaybackSession[]) => void
): () => boolean {
  subscribers.add(cb);
  return () => subscribers.delete(cb);
}

export function listActivePlaybackSessions(): PlaybackSession[] {
  pruneExpired();
  const now = Date.now();
  const list = [...sessions.values()].map((s) => withLivePosition(s, now));
  list.sort((a, b) => b.updatedAt.localeCompare(a.updatedAt));
  return list;
}

/** Authoritative NP activity flag — true when any non-expired session exists. */
export function hasActivePlayback(): boolean {
  return listActivePlaybackSessions().length > 0;
}

/**
 * Prefer video (movie/tv), then music, then games.
 * Within a tier: playing over paused, then most recently updated.
 */
export function getBestPlaybackSession(): PlaybackSession | null {
  const all = listActivePlaybackSessions();
  if (!all.length) return null;
  return (
    pickFromPool(all.filter(isVideoLike)) ||
    pickFromPool(all.filter((s) => s.contentType === "music")) ||
    pickFromPool(all.filter((s) => s.contentType === "game")) ||
    pickFromPool(all)
  );
}

export function endPlaybackSession(clientId: string): void {
  const id = String(clientId || "").trim();
  if (!id) return;
  if (!sessions.has(id)) return;
  sessions.delete(id);
  emit();
}

export function upsertPlaybackSession(
  input: UpsertPlaybackSessionInput
): PlaybackSession | null {
  const pathStr = normalizeLibraryCatalogRelPath(String(input.path ?? ""));
  if (!pathStr) return null;
  const rootRaw = Number(input.root ?? 0);
  const root = Number.isFinite(rootRaw) && rootRaw >= 0 ? Math.floor(rootRaw) : 0;

  const clientId =
    (input.clientId ?? "").trim() ||
    `native:${root}:${pathStr}`;
  const playing = input.playing !== false;
  if (!playing) {
    endPlaybackSession(clientId);
    return null;
  }

  const prev = sessions.get(clientId);
  const pathChanged = Boolean(prev?.path && prev.path !== pathStr);
  const pathSe = seasonEpisodeFromPath(pathStr);
  const prevEpisodeMismatch = Boolean(
    prev &&
      pathSe &&
      prev.episodeNumber != null &&
      prev.episodeNumber !== pathSe.episode
  );
  const keep = pathChanged || prevEpisodeMismatch ? null : prev;
  const fileGuess = pathStr.split("/").filter(Boolean).pop() || pathStr;
  const contentType =
    input.contentType ??
    keep?.contentType ??
    inferContentTypeFromPath(pathStr, input.subtitle);
  const deviceName =
    (input.deviceName ?? "").trim() ||
    prev?.deviceName ||
    "Home Cinema";
  const client: PlaybackSessionClient =
    input.client ?? prev?.client ?? "unknown";
  const title =
    (input.title ?? "").trim() ||
    keep?.title ||
    fileGuess ||
    null;
  const subtitle =
    (input.subtitle ?? "").trim() ||
    keep?.subtitle ||
    null;
  const posterUrl =
    (input.posterUrl ?? "").trim() ||
    keep?.posterUrl ||
    null;
  const overview =
    (input.overview ?? "").trim() ||
    keep?.overview ||
    null;
  const genres =
    Array.isArray(input.genres) && input.genres.length
      ? input.genres.map((g) => String(g).trim()).filter(Boolean)
      : keep?.genres || null;
  const year =
    typeof input.year === "number" && Number.isFinite(input.year)
      ? Math.floor(input.year)
      : (keep?.year ?? null);
  const backdropUrl =
    (input.backdropUrl ?? "").trim() ||
    keep?.backdropUrl ||
    null;
  const tagline =
    (input.tagline ?? "").trim() ||
    keep?.tagline ||
    null;
  const positionProvided =
    typeof input.positionSec === "number" && Number.isFinite(input.positionSec);
  const incomingPos = positionProvided
    ? Math.max(0, input.positionSec as number)
    : null;
  let positionSec =
    incomingPos != null ? incomingPos : (keep?.positionSec ?? null);
  const collapsedZero =
    !pathChanged &&
    incomingPos != null &&
    incomingPos < 1 &&
    prev?.positionSec != null &&
    prev.positionSec >= 1;
  if (collapsedZero) {
    positionSec = prev!.positionSec;
  }
  const durationSec =
    typeof input.durationSec === "number" &&
    Number.isFinite(input.durationSec) &&
    input.durationSec > 0
      ? input.durationSec
      : (keep?.durationSec ?? null);

  const nowIso = new Date().toISOString();
  const measuredAt =
    positionProvided && !collapsedZero
      ? nowIso
      : (prev?.measuredAt || prev?.updatedAt || nowIso);

  const session: PlaybackSession = {
    sessionId:
      prev?.sessionId ??
      newSessionId(
        client === "cast"
          ? "cast"
          : contentType === "game"
            ? "game"
            : contentType === "music"
              ? "music"
              : "np"
      ),
    clientId,
    deviceName,
    client,
    root,
    path: pathStr,
    title,
    subtitle,
    posterUrl,
    positionSec,
    durationSec,
    paused: Boolean(input.paused),
    playing: true,
    updatedAt: nowIso,
    measuredAt,
    contentType,
    seriesTitle: keep?.seriesTitle || (contentType === "tv" ? title : null),
    episodeTitle: keep?.episodeTitle || null,
    seasonNumber: pathSe?.season ?? keep?.seasonNumber ?? null,
    episodeNumber: pathSe?.episode ?? keep?.episodeNumber ?? null,
    overview,
    episodeOverview: keep?.episodeOverview || null,
    year,
    tmdbId: keep?.tmdbId ?? null,
    tvdbId: keep?.tvdbId || null,
    imdbId: keep?.imdbId || null,
    backdropUrl,
    logoUrl: keep?.logoUrl || null,
    episodeStillUrl: keep?.episodeStillUrl || null,
    genres,
    rating: keep?.rating ?? null,
    tagline,
  };
  sessions.set(clientId, session);
  pruneExpired();
  emit();
  scheduleCatalogMerge(clientId, root, pathStr);
  return session;
}

function scheduleCatalogMerge(clientId: string, root: number, pathStr: string): void {
  if (process.env.NODE_TEST_CONTEXT) return;
  setImmediate(() => {
    try {
      const cur = sessions.get(clientId);
      if (!cur || cur.path !== pathStr) return;
      const enriched = enrichFromCatalog(root, pathStr);
      const pathSe = seasonEpisodeFromPath(pathStr);
      const catalogMismatch = Boolean(
        pathSe &&
          enriched.episodeNumber != null &&
          enriched.episodeNumber !== pathSe.episode
      );
      const next: PlaybackSession = {
        ...cur,
        title: cur.title || enriched.title,
        subtitle: cur.subtitle || enriched.subtitle,
        posterUrl: cur.posterUrl || enriched.posterUrl,
        durationSec: cur.durationSec ?? enriched.durationSec,
        contentType: cur.contentType || enriched.contentType,
        seriesTitle: cur.seriesTitle || enriched.seriesTitle,
        episodeTitle: catalogMismatch ? cur.episodeTitle : cur.episodeTitle || enriched.episodeTitle,
        seasonNumber: pathSe?.season ?? cur.seasonNumber ?? enriched.seasonNumber,
        episodeNumber: pathSe?.episode ?? cur.episodeNumber ?? enriched.episodeNumber,
        overview: catalogMismatch ? cur.overview : cur.overview || enriched.overview,
        episodeOverview: catalogMismatch
          ? cur.episodeOverview
          : cur.episodeOverview || enriched.episodeOverview,
        year: cur.year ?? enriched.year,
        tmdbId: catalogMismatch ? cur.tmdbId : cur.tmdbId ?? enriched.tmdbId,
        tvdbId: catalogMismatch ? cur.tvdbId : cur.tvdbId || enriched.tvdbId,
        imdbId: catalogMismatch ? cur.imdbId : cur.imdbId || enriched.imdbId,
        backdropUrl: cur.backdropUrl || enriched.backdropUrl,
        logoUrl: cur.logoUrl || enriched.logoUrl,
        episodeStillUrl: catalogMismatch
          ? cur.episodeStillUrl
          : cur.episodeStillUrl || enriched.episodeStillUrl,
        genres: cur.genres || enriched.genres,
        rating: cur.rating ?? enriched.rating,
        tagline: cur.tagline || enriched.tagline,
      };
      if (
        next.title === cur.title &&
        next.subtitle === cur.subtitle &&
        next.posterUrl === cur.posterUrl &&
        next.seriesTitle === cur.seriesTitle &&
        next.episodeTitle === cur.episodeTitle &&
        next.seasonNumber === cur.seasonNumber &&
        next.episodeNumber === cur.episodeNumber &&
        next.durationSec === cur.durationSec
      ) {
        return;
      }
      sessions.set(clientId, next);
      emit();
    } catch (e) {
      console.warn(
        "[Home Cinema] deferred catalog merge skipped:",
        e instanceof Error ? e.message : e
      );
    }
  });
}

/** Mirror cast session into the shared session map (cast key is singleton). */
export function syncCastIntoPlaybackSessions(cast: CastSession | null): void {
  if (!cast) {
    endPlaybackSession(CAST_CLIENT_ID);
    return;
  }
  const state = (cast.state || "").toLowerCase();
  const active =
    state === "playing" ||
    state === "paused" ||
    state === "buffering" ||
    state === "preparing" ||
    state === "ready";
  if (!active) {
    endPlaybackSession(CAST_CLIENT_ID);
    return;
  }
  upsertPlaybackSession({
    clientId: CAST_CLIENT_ID,
    deviceName: "Home Cinema Cast",
    client: "cast",
    root: cast.root,
    path: cast.path,
    title: cast.title || null,
    subtitle: cast.subtitle || null,
    posterUrl: cast.posterUrl || null,
    positionSec: cast.positionSec,
    durationSec: cast.fileDurationSec ?? cast.durationSec,
    paused: state === "paused",
    playing: true,
    contentType: inferContentTypeFromPath(cast.path, cast.subtitle),
  });
}

/** Test helper */
export function _resetPlaybackSessionsForTest(): void {
  sessions.clear();
}
