import {
  ApiRequestQueue,
  apiDedupeKey,
  apiPriorityFor,
  type ApiRequestPriority,
} from './apiRequestQueue';
import { readHomeCinemaRuntimeConfig } from '../config/runtimeConfig';
import {
  authBearerHeaders,
  getStoredApiBaseUrl,
  notifyUnauthorized,
  withAccessToken,
} from '../auth/authSession';
import type { AuthUser } from '../auth/authSession';

/**
 * Home Cinema HTTP client — TypeScript port of desktop-flutter HomeCinemaClient
 * (core endpoint groups used by the RN shell).
 */

export class HomeCinemaHttpError extends Error {
  constructor(
    public readonly status: number,
    public readonly body: string
  ) {
    super(`HTTP ${status}: ${body.slice(0, 200)}`);
    this.name = 'HomeCinemaHttpError';
  }
}

export class HomeCinemaTimeoutError extends Error {
  constructor(
    public readonly method: string,
    public readonly path: string,
    public readonly timeoutMs: number
  ) {
    super(`Request timed out after ${timeoutMs}ms: ${method} ${path}`);
    this.name = 'HomeCinemaTimeoutError';
  }
}

function isAbortError(e: unknown): boolean {
  if (!e || typeof e !== 'object') return false;
  const err = e as { name?: string; message?: string };
  if (err.name === 'AbortError' || err.name === 'TimeoutError') return true;
  const msg = String(err.message ?? '');
  return (
    msg.includes('aborted without reason') ||
    msg.includes('The operation was aborted') ||
    msg.includes('signal is aborted')
  );
}

function trimBase(base: string): string {
  return base.replace(/\/+$/, '');
}

export function resolveHomeCinemaBaseUrl(): string {
  return readHomeCinemaRuntimeConfig().baseUrl;
}

/** Async resolve preferring Settings override, then runtime config. */
export async function resolveHomeCinemaBaseUrlAsync(): Promise<string> {
  const stored = await getStoredApiBaseUrl();
  if (stored) return stored;
  return resolveHomeCinemaBaseUrl();
}

export class HomeCinemaClient {
  readonly base: string;
  readonly timeoutMs: number;

  constructor(opts?: { base?: string; timeoutMs?: number }) {
    this.base = trimBase(opts?.base ?? resolveHomeCinemaBaseUrl());
    this.timeoutMs = opts?.timeoutMs ?? 120_000;
  }

  private uri(path: string, query?: Record<string, string | number | boolean | undefined>): string {
    const u = new URL(path.startsWith('http') ? path : `${this.base}${path}`);
    if (query) {
      for (const [k, v] of Object.entries(query)) {
        if (v === undefined) continue;
        u.searchParams.set(k, String(v));
      }
    }
    return u.toString();
  }

  private async requestJson(
    method: string,
    path: string,
    opts?: {
      query?: Record<string, string | number | boolean | undefined>;
      body?: unknown;
      timeoutMs?: number;
      priority?: ApiRequestPriority;
      /** Skip the global queue (rare — prefer priority tags). */
      bypassQueue?: boolean;
      /**
       * On timeout / network failure return `null` instead of throwing.
       * Use for idle polls so Expo never surfaces background timeouts.
       */
      softFail?: boolean;
    }
  ): Promise<unknown> {
    const timeoutMs = opts?.timeoutMs ?? this.timeoutMs;
    const priority =
      opts?.priority ?? apiPriorityFor(method, path);
    const dedupe =
      method.toUpperCase() === 'GET'
        ? apiDedupeKey(method, path, opts?.query)
        : undefined;

    const run = async (): Promise<unknown> => {
      const ctrl = new AbortController();
      const t = setTimeout(() => {
        try {
          ctrl.abort(
            new DOMException(
              `Home Cinema request timed out after ${timeoutMs}ms`,
              'TimeoutError'
            )
          );
        } catch {
          ctrl.abort();
        }
      }, timeoutMs);
      try {
        const res = await fetch(this.uri(path, opts?.query), {
          method,
          signal: ctrl.signal,
          headers: authBearerHeaders(
            opts?.body !== undefined
              ? {
                  'Content-Type': 'application/json',
                  Accept: 'application/json',
                }
              : { Accept: 'application/json' }
          ),
          body:
            opts?.body !== undefined ? JSON.stringify(opts.body) : undefined,
        });
        const text = await res.text();
        if (!res.ok) {
          if (res.status === 401 || res.status === 403) {
            if (!path.startsWith('/api/auth/')) notifyUnauthorized();
          }
          if (opts?.softFail) return null;
          throw new HomeCinemaHttpError(res.status, text);
        }
        if (!text) return {};
        return JSON.parse(text) as unknown;
      } catch (e) {
        if (opts?.softFail) return null;
        if (isAbortError(e) || ctrl.signal.aborted) {
          throw new HomeCinemaTimeoutError(method, path, timeoutMs);
        }
        // Browser CORS / tunnel / offline → TypeError "Failed to fetch"
        if (e instanceof TypeError) {
          throw new Error(
            `Failed to reach ${this.base}${path} (${e.message}). Check API URL, login, and network.`
          );
        }
        throw e;
      } finally {
        clearTimeout(t);
      }
    };

    if (opts?.bypassQueue) return run();
    return ApiRequestQueue.enqueue(priority, run, { dedupeKey: dedupe });
  }

  private async requestText(
    method: string,
    path: string,
    opts?: {
      query?: Record<string, string | number | boolean | undefined>;
      timeoutMs?: number;
      priority?: ApiRequestPriority;
    }
  ): Promise<string> {
    const timeoutMs = opts?.timeoutMs ?? this.timeoutMs;
    const priority = opts?.priority ?? apiPriorityFor(method, path);
    return ApiRequestQueue.enqueue(priority, async () => {
      const ctrl = new AbortController();
      const t = setTimeout(() => {
        try {
          ctrl.abort(
            new DOMException(
              `Home Cinema request timed out after ${timeoutMs}ms`,
              'TimeoutError'
            )
          );
        } catch {
          ctrl.abort();
        }
      }, timeoutMs);
      try {
        const res = await fetch(this.uri(path, opts?.query), {
          method,
          signal: ctrl.signal,
          headers: authBearerHeaders({ Accept: 'text/plain, */*' }),
        });
        const text = await res.text();
        if (!res.ok) {
          if (res.status === 401 || res.status === 403) {
            if (!path.startsWith('/api/auth/')) notifyUnauthorized();
          }
          throw new HomeCinemaHttpError(res.status, text);
        }
        return text;
      } catch (e) {
        if (isAbortError(e) || ctrl.signal.aborted) {
          throw new HomeCinemaTimeoutError(method, path, timeoutMs);
        }
        throw e;
      } finally {
        clearTimeout(t);
      }
    });
  }

  async libraryMediaStreams(opts: {
    root?: number;
    path: string;
  }): Promise<Record<string, unknown>> {
    const out = await this.requestJson('GET', '/api/library/media-streams', {
      query: { root: opts.root ?? 0, path: opts.path },
      timeoutMs: 45_000,
      priority: 'interactive',
      // Optional for subtitle chrome — never fail the player on probe/CORS/tunnel.
      softFail: true,
    });
    return (out ?? {}) as Record<string, unknown>;
  }

  async librarySubtitleExtract(opts: {
    root?: number;
    path: string;
    subtitleIndex: number;
  }): Promise<string> {
    return this.librarySubtitleFile({
      root: opts.root,
      path: opts.path,
      source: 'embedded',
      subtitleIndex: opts.subtitleIndex,
    });
  }

  /** Unified SRT fetch: `source` = embedded | subdl | sibling. */
  async librarySubtitleFile(opts: {
    root?: number;
    path: string;
    source: 'embedded' | 'subdl' | 'sibling';
    subtitleIndex?: number;
  }): Promise<string> {
    return this.requestText('GET', '/api/library/subtitle/file', {
      query: {
        root: opts.root ?? 0,
        path: opts.path,
        source: opts.source,
        subtitleIndex: opts.subtitleIndex,
      },
      timeoutMs: 90_000,
      priority: 'interactive',
    });
  }

  async subdlSubtitleSearch(opts: {
    root?: number;
    path: string;
    query?: string;
  }): Promise<Record<string, unknown>> {
    return (await this.requestJson('GET', '/api/library/subdl/search', {
      query: {
        root: opts.root ?? 0,
        path: opts.path,
        q: opts.query,
      },
      timeoutMs: 45_000,
      priority: 'interactive',
    })) as Record<string, unknown>;
  }

  async subdlSubtitleTryLocal(opts: {
    root?: number;
    path: string;
  }): Promise<string | null> {
    try {
      return await this.requestText('GET', '/api/library/subdl/local', {
        query: { root: opts.root ?? 0, path: opts.path },
        timeoutMs: 15_000,
        priority: 'background',
      });
    } catch (e) {
      if (e instanceof HomeCinemaHttpError && e.status === 404) return null;
      return null;
    }
  }

  async subdlSubtitleDownload(opts: {
    subtitleId: string;
    root?: number;
    path?: string;
  }): Promise<string> {
    return this.requestText('GET', '/api/library/subdl/download', {
      query: {
        subtitle_id: opts.subtitleId,
        root: opts.root,
        path: opts.path,
      },
      timeoutMs: 60_000,
      priority: 'interactive',
    });
  }

  async health(): Promise<Record<string, unknown>> {
    // Liveness must not sit behind the API queue or playback background-pause.
    // Browser connection pressure can still delay fetch; keep timeout modest and
    // let callers soft-handle failures (boot banner / recover).
    return (await this.requestJson('GET', '/api/health', {
      timeoutMs: 8_000,
      priority: 'critical',
      bypassQueue: true,
    })) as Record<string, unknown>;
  }

  /** Soft probe — never throws (boot recover / idle checks). */
  async healthSoft(): Promise<{ ok: boolean; raw?: Record<string, unknown> }> {
    try {
      const raw = await this.health();
      return { ok: raw.ok === true || raw.configured === true || raw.ok !== false, raw };
    } catch {
      return { ok: false };
    }
  }

  async authLogin(
    email: string,
    password: string
  ): Promise<{ user: AuthUser; token: string }> {
    return (await this.requestJson('POST', '/api/auth/login', {
      body: { email, password },
      timeoutMs: 30_000,
      bypassQueue: true,
      priority: 'interactive',
    })) as { user: AuthUser; token: string };
  }

  async authRegister(
    email: string,
    password: string
  ): Promise<{ user: AuthUser; token: string }> {
    return (await this.requestJson('POST', '/api/auth/register', {
      body: { email, password },
      timeoutMs: 30_000,
      bypassQueue: true,
      priority: 'interactive',
    })) as { user: AuthUser; token: string };
  }

  async authMe(): Promise<AuthUser> {
    const j = (await this.requestJson('GET', '/api/auth/me', {
      timeoutMs: 15_000,
      bypassQueue: true,
      priority: 'interactive',
    })) as { user: AuthUser };
    return j.user;
  }

  async authLogout(): Promise<void> {
    await this.requestJson('POST', '/api/auth/logout', {
      timeoutMs: 10_000,
      bypassQueue: true,
      priority: 'interactive',
      softFail: true,
    });
  }

  /**
   * Disk catalog page. Optional `category` + `artist` (pathArtist / folder key) so
   * music artist screens can load one artist without paging the whole library.
   */
  async libraryCatalogPage(opts?: {
    offset?: number;
    limit?: number;
    category?: string;
    artist?: string;
  }): Promise<Record<string, unknown>> {
    return (await this.requestJson('GET', '/api/library/catalog/page', {
      query: {
        offset: opts?.offset ?? 0,
        limit: opts?.limit ?? 500,
        category: opts?.category,
        artist: opts?.artist,
      },
      timeoutMs: 60_000,
    })) as Record<string, unknown>;
  }

  async libraryCatalogMeta(): Promise<Record<string, unknown>> {
    return (await this.requestJson('GET', '/api/library/catalog/meta', {
      timeoutMs: 30_000,
    })) as Record<string, unknown>;
  }

  /** Movies/TV only — server-grouped browse rows (`category` must be movie|tv). */
  async libraryBrowse(opts: {
    category: 'movie' | 'tv';
    offset?: number;
    limit?: number;
    letter?: string | null;
    searchQuery?: string;
    slim?: boolean;
  }): Promise<Record<string, unknown>> {
    const letter =
      opts.letter != null && String(opts.letter).trim() !== ''
        ? String(opts.letter).trim()
        : 'all';
    return (await this.requestJson('GET', '/api/library/browse', {
      query: {
        category: opts.category,
        offset: opts.offset ?? 0,
        limit: opts.limit,
        letter,
        slim: opts.slim === false ? '0' : '1',
        q:
          opts.searchQuery && opts.searchQuery.trim().length >= 2
            ? opts.searchQuery.trim()
            : undefined,
      },
      timeoutMs: 60_000,
      priority: 'interactive',
    })) as Record<string, unknown>;
  }

  async libraryCatalogCollageSamples(opts: {
    category: string;
    limit?: number;
  }): Promise<Record<string, unknown>> {
    try {
      return (await this.requestJson(
        'GET',
        '/api/library/catalog/collage-samples',
        {
          query: {
            category: opts.category,
            limit: opts.limit ?? 4,
          },
          timeoutMs: 20_000,
          priority: 'background',
        }
      )) as Record<string, unknown>;
    } catch (e) {
      // Older servers lack this route — return empty so Home hubs soft-fallback
      // without Expo ERROR overlays.
      if (e instanceof HomeCinemaHttpError && e.status === 404) {
        return { ok: false, items: [], total: 0, itemCount: 0 };
      }
      throw e;
    }
  }

  async libraryCatalogMetadataRefreshForCategoryAsync(
    catalogCategory: string
  ): Promise<void> {
    await this.requestJson('POST', '/api/library/catalog/metadata-refresh', {
      query: { async: '1' },
      body: { catalogCategory },
      timeoutMs: 30_000,
    });
  }

  async libraryMusicScanAsync(opts?: {
    mode?: string;
    paths?: string[];
  }): Promise<void> {
    // `async=1` → 202 immediately; poll /catalog/status (Flutter handshake).
    await this.requestJson('POST', '/api/library/music/scan', {
      query: {
        async: '1',
        ...(opts?.mode ? { mode: opts.mode } : {}),
      },
      body:
        opts?.paths && opts.paths.length > 0 ? { paths: opts.paths } : undefined,
      timeoutMs: 120_000,
      priority: 'interactive',
    });
  }

  async libraryCatalogStatus(): Promise<Record<string, unknown>> {
    return (await this.requestJson('GET', '/api/library/catalog/status', {
      timeoutMs: 15_000,
      priority: 'background',
    })) as Record<string, unknown>;
  }

  /**
   * Idle SyncPanel poll — never throws (timeouts / queue pressure are normal).
   * Avoids Expo ERROR overlays from background status GETs.
   */
  async libraryCatalogStatusSoft(): Promise<Record<string, unknown> | null> {
    const j = await this.requestJson('GET', '/api/library/catalog/status', {
      timeoutMs: 12_000,
      priority: 'background',
      softFail: true,
    });
    return j && typeof j === 'object'
      ? (j as Record<string, unknown>)
      : null;
  }

  async libraryCatalogCancel(): Promise<void> {
    await this.requestJson('POST', '/api/library/catalog/cancel', {
      timeoutMs: 15_000,
    });
  }

  async libraryCatalogBackgroundPauseGet(): Promise<Record<string, unknown>> {
    return (await this.requestJson('GET', '/api/library/catalog/background-pause', {
      timeoutMs: 10_000,
    })) as Record<string, unknown>;
  }

  async libraryCatalogBackgroundPauseSet(paused: boolean): Promise<void> {
    await this.requestJson('PUT', '/api/library/catalog/background-pause', {
      body: { paused },
      timeoutMs: 15_000,
    });
  }

  async libraryCatalogIncremental(opts?: {
    libraryCategory?: string;
    scopeRoot?: number;
    scopePrefix?: string;
    refreshMetadata?: boolean;
  }): Promise<Record<string, unknown>> {
    // Server reads scope from query params (Flutter HomeCinemaClient), not JSON body.
    return (await this.requestJson('POST', '/api/library/catalog/incremental', {
      query: {
        refreshMetadata: opts?.refreshMetadata ? '1' : undefined,
        libraryCategory: opts?.libraryCategory?.trim() || undefined,
        scopeRoot: opts?.scopeRoot,
        scopePrefix: opts?.scopePrefix?.trim() || undefined,
      },
      body: {},
      timeoutMs: 180_000,
      priority: 'interactive',
    })) as Record<string, unknown>;
  }

  async libraryMusicArtistProfilesRefreshAsync(): Promise<void> {
    await this.requestJson('POST', '/api/library/music/artist-profiles/refresh', {
      query: { async: '1' },
      timeoutMs: 30_000,
    });
  }

  async libraryMusicScanCancel(): Promise<void> {
    await this.requestJson('POST', '/api/library/music/scan/cancel', {
      timeoutMs: 15_000,
    });
  }

  logoUrl(localKey: string): string {
    return `${this.base}/api/library/poster/${encodeURIComponent(localKey.trim())}`;
  }

  backdropUrl(localKey: string): string {
    return `${this.base}/api/library/poster/${encodeURIComponent(localKey.trim())}`;
  }

  async libraryMusicArtistMeta(opts: {
    artistMbid: string;
    refresh?: boolean;
  }): Promise<Record<string, unknown>> {
    return (await this.requestJson('GET', '/api/library/music/artist-meta', {
      query: {
        artistMbid: opts.artistMbid,
        refresh: opts.refresh ? '1' : undefined,
      },
      timeoutMs: 45_000,
    })) as Record<string, unknown>;
  }

  async libraryMusicArtistMetaPrefetch(artistMbids: string[]): Promise<Record<string, unknown>> {
    return (await this.requestJson('POST', '/api/library/music/artist-meta/prefetch', {
      body: { artistMbids },
      timeoutMs: 60_000,
    })) as Record<string, unknown>;
  }

  async pinMusicVideoPaths(opts: {
    root?: number;
    paths: string[];
  }): Promise<Record<string, unknown>> {
    return (await this.requestJson('POST', '/api/library/catalog/pin-music-video', {
      query: { root: opts.root ?? 0 },
      body: { paths: opts.paths },
      timeoutMs: 60_000,
    })) as Record<string, unknown>;
  }

  async tvSeasonInfo(opts: {
    root?: number;
    tmdbId: string | number;
    season: number;
  }): Promise<Record<string, unknown>> {
    return (await this.requestJson('GET', '/api/library/tv/season-info', {
      query: {
        root: opts.root ?? 0,
        tmdbId: opts.tmdbId,
        season: opts.season,
      },
      timeoutMs: 30_000,
    })) as Record<string, unknown>;
  }

  async libraryPlaybackProgressMarkPlayed(
    items: { root: number; path: string; durationSec?: number | null }[]
  ): Promise<Record<string, unknown>> {
    return (await this.requestJson(
      'POST',
      '/api/library/playback-progress/mark-played',
      {
        body: { items },
        timeoutMs: 60_000,
      }
    )) as Record<string, unknown>;
  }

  async libraryPlaybackProgressMarkUnplayed(
    items: { root: number; path: string }[]
  ): Promise<Record<string, unknown>> {
    return (await this.requestJson(
      'POST',
      '/api/library/playback-progress/mark-unplayed',
      {
        body: { items },
        timeoutMs: 60_000,
      }
    )) as Record<string, unknown>;
  }

  async libraryPlaybackProgressClear(): Promise<Record<string, unknown>> {
    return (await this.requestJson(
      'POST',
      '/api/library/playback-progress/clear',
      { body: {}, timeoutMs: 60_000 }
    )) as Record<string, unknown>;
  }

  async libraryPlaybackProgressJellyfinImport(opts?: {
    replace?: boolean;
  }): Promise<Record<string, unknown>> {
    return (await this.requestJson(
      'POST',
      '/api/library/playback-progress/jellyfin-import',
      {
        body: { replace: opts?.replace === true },
        timeoutMs: 120_000,
      }
    )) as Record<string, unknown>;
  }

  async libraryCatalogBrowse(opts: {
    root?: number;
    category?: string;
    offset?: number;
    limit?: number;
  }): Promise<Record<string, unknown>> {
    return (await this.requestJson('GET', '/api/library/catalog/browse', {
      query: {
        root: opts.root ?? 0,
        category: opts.category,
        offset: opts.offset ?? 0,
        limit: opts.limit ?? 48,
      },
      timeoutMs: 60_000,
    })) as Record<string, unknown>;
  }

  posterUrl(localKey: string): string {
    const key = localKey.trim();
    return withAccessToken(
      `${this.base}/api/library/poster/${encodeURIComponent(key)}`
    );
  }

  async libraryPlaybackProgressPut(body: {
    path: string;
    root?: number;
    positionSec: number;
    durationSec?: number | null;
    completed?: boolean;
    clientId?: string;
    deviceName?: string;
    paused?: boolean;
    active?: boolean;
    playing?: boolean;
    title?: string;
    subtitle?: string;
    posterUrl?: string;
  }): Promise<Record<string, unknown>> {
    return (await this.requestJson('PUT', '/api/library/playback-progress', {
      query: { root: body.root ?? 0 },
      body,
      timeoutMs: 20_000,
    })) as Record<string, unknown>;
  }

  async libraryPlaybackProgressList(
    root = 0,
    opts?: { limit?: number; offset?: number }
  ): Promise<Record<string, unknown>> {
    return (await this.requestJson('GET', '/api/library/playback-progress', {
      query: {
        root,
        ...(opts?.limit != null ? { limit: opts.limit } : {}),
        ...(opts?.offset != null ? { offset: opts.offset } : {}),
      },
      timeoutMs: 30_000,
    })) as Record<string, unknown>;
  }

  /** Single-item progress (Flutter resume). Query `path` + `root`. */
  async libraryPlaybackProgressGetOne(opts: {
    path: string;
    root?: number;
  }): Promise<Record<string, unknown> | null> {
    const raw = (await this.requestJson('GET', '/api/library/playback-progress', {
      query: { root: opts.root ?? 0, path: opts.path },
      timeoutMs: 20_000,
    })) as Record<string, unknown>;
    const entry = raw.entry;
    if (entry && typeof entry === 'object') {
      return entry as Record<string, unknown>;
    }
    return null;
  }

  async nowPlayingSessionPut(body: {
    path: string;
    root?: number;
    active?: boolean;
    playing?: boolean;
    paused?: boolean;
    clientId?: string;
    deviceName?: string;
    title?: string;
    subtitle?: string;
    posterUrl?: string;
    positionSec?: number;
    durationSec?: number;
    contentType?: string;
  }): Promise<Record<string, unknown>> {
    return (await this.requestJson('PUT', '/api/now-playing/session', {
      body,
      timeoutMs: 15_000,
    })) as Record<string, unknown>;
  }

  async nowPlayingSessionEnd(clientId: string): Promise<void> {
    await this.requestJson('DELETE', '/api/now-playing/session', {
      query: { clientId },
      timeoutMs: 10_000,
    });
  }

  async nowPlayingSessions(): Promise<Record<string, unknown>> {
    return (await this.requestJson('GET', '/api/now-playing/sessions', {
      timeoutMs: 10_000,
    })) as Record<string, unknown>;
  }

  async libraryDirectUrl(opts: {
    root?: number;
    path: string;
  }): Promise<Record<string, unknown>> {
    return (await this.requestJson('GET', '/api/library/direct-url', {
      query: { root: opts.root ?? 0, path: opts.path },
      timeoutMs: 30_000,
    })) as Record<string, unknown>;
  }

  libraryFileUrl(opts: {
    root?: number;
    path: string;
    remux?: boolean;
    cast?: boolean;
    startSec?: number;
    audioIndex?: number;
    subtitleIndex?: number | null;
    /** Cap remux height for cellular / data-saver (forces H.264 scale). */
    maxHeight?: number;
  }): string {
    const u = new URL(`${this.base}/api/library/file`);
    u.searchParams.set('root', String(opts.root ?? 0));
    u.searchParams.set('path', opts.path);
    if (opts.remux) u.searchParams.set('remux', '1');
    if (opts.cast) u.searchParams.set('cast', '1');
    if (opts.startSec != null && opts.startSec > 0.05) {
      u.searchParams.set('startSec', String(opts.startSec));
    }
    if (opts.audioIndex != null) {
      u.searchParams.set('audioIndex', String(opts.audioIndex));
    }
    if (opts.subtitleIndex === null) {
      u.searchParams.set('subtitleIndex', '-1');
    } else if (opts.subtitleIndex != null) {
      u.searchParams.set('subtitleIndex', String(opts.subtitleIndex));
    }
    if (opts.maxHeight != null && opts.maxHeight >= 240) {
      u.searchParams.set('maxHeight', String(Math.round(opts.maxHeight)));
    }
    return withAccessToken(u.toString());
  }

  async libraryRemuxWarm(opts: {
    root?: number;
    path: string;
    startSec?: number;
  }): Promise<Record<string, unknown>> {
    return (await this.requestJson('POST', '/api/library/remux/warm', {
      query: {
        root: opts.root ?? 0,
        path: opts.path,
        startSec: opts.startSec,
      },
      body: { path: opts.path },
      timeoutMs: 15_000,
    })) as Record<string, unknown>;
  }

  async castDevices(): Promise<Record<string, unknown>> {
    return (await this.requestJson('GET', '/api/cast/devices', {
      timeoutMs: 20_000,
    })) as Record<string, unknown>;
  }

  async castPlay(body: Record<string, unknown>): Promise<Record<string, unknown>> {
    return (await this.requestJson('POST', '/api/cast/play', {
      body,
      timeoutMs: 30_000,
    })) as Record<string, unknown>;
  }

  async castSession(): Promise<Record<string, unknown>> {
    return (await this.requestJson('GET', '/api/cast/session', {
      timeoutMs: 15_000,
    })) as Record<string, unknown>;
  }

  async libraryItemDetailBundle(opts: {
    root?: number;
    path: string;
    timeoutMs?: number;
    priority?: ApiRequestPriority;
  }): Promise<Record<string, unknown>> {
    return (await this.requestJson('GET', '/api/library/item-detail-bundle', {
      query: { root: opts.root ?? 0, path: opts.path },
      timeoutMs: opts.timeoutMs ?? 45_000,
      priority: opts.priority ?? 'interactive',
    })) as Record<string, unknown>;
  }

  /**
   * Background enrich helper — never throws (Home CW tiles stay path-only on miss).
   * Uses softFail so timeouts never surface as uncaught HomeCinemaTimeoutError noise.
   */
  async libraryItemDetailBundleSoft(opts: {
    root?: number;
    path: string;
    timeoutMs?: number;
  }): Promise<Record<string, unknown> | null> {
    const j = await this.requestJson('GET', '/api/library/item-detail-bundle', {
      query: { root: opts.root ?? 0, path: opts.path },
      timeoutMs: opts.timeoutMs ?? 12_000,
      priority: 'background',
      softFail: true,
    });
    return j && typeof j === 'object'
      ? (j as Record<string, unknown>)
      : null;
  }

  async libraryMetadataCandidates(opts: {
    root?: number;
    path: string;
    q?: string;
    metadataSilo?: string;
  }): Promise<Record<string, unknown>> {
    return (await this.requestJson('GET', '/api/library/metadata/candidates', {
      query: {
        root: opts.root ?? 0,
        path: opts.path,
        q: opts.q,
        metadataSilo: opts.metadataSilo,
      },
      timeoutMs: 60_000,
    })) as Record<string, unknown>;
  }

  async libraryMetadataSearch(opts: {
    source:
      | 'tvdb'
      | 'tmdb_movie'
      | 'tmdb_tv'
      | 'imvdb'
      | 'musicbrainz'
      | 'musicbrainz_release'
      | 'musicbrainz_artist';
    q: string;
  }): Promise<Record<string, unknown>> {
    return (await this.requestJson('GET', '/api/library/metadata/search', {
      query: { source: opts.source, q: opts.q },
      timeoutMs: 60_000,
    })) as Record<string, unknown>;
  }

  async libraryMetadataApply(body: {
    root?: number;
    paths: string[];
    pick: Record<string, unknown>;
    localEpisodeHints?: unknown;
  }): Promise<Record<string, unknown>> {
    return (await this.requestJson('POST', '/api/library/metadata/apply', {
      query: { root: body.root ?? 0 },
      body: {
        paths: body.paths,
        pick: body.pick,
        ...(body.localEpisodeHints
          ? { localEpisodeHints: body.localEpisodeHints }
          : {}),
      },
      timeoutMs: 180_000,
    })) as Record<string, unknown>;
  }

  async libraryMetadataApplyAsync(body: {
    root?: number;
    paths: string[];
    pick: Record<string, unknown>;
  }): Promise<Record<string, unknown>> {
    return (await this.requestJson('POST', '/api/library/metadata/apply-async', {
      query: { root: body.root ?? 0 },
      body: { paths: body.paths, pick: body.pick },
      timeoutMs: 30_000,
    })) as Record<string, unknown>;
  }

  async libraryMetadataApplyStatus(jobId: string): Promise<Record<string, unknown>> {
    return (await this.requestJson('GET', '/api/library/metadata/apply/status', {
      query: { jobId },
      timeoutMs: 15_000,
    })) as Record<string, unknown>;
  }

  async libraryMetadataTranslateCapabilities(): Promise<Record<string, unknown>> {
    return (await this.requestJson(
      'GET',
      '/api/library/metadata/translate/capabilities',
      { timeoutMs: 10_000 }
    )) as Record<string, unknown>;
  }
}

let singleton: HomeCinemaClient | null = null;

export function getHomeCinemaClient(): HomeCinemaClient {
  if (!singleton) singleton = new HomeCinemaClient();
  return singleton;
}

export function resetHomeCinemaClient(base?: string): HomeCinemaClient {
  singleton = new HomeCinemaClient(
    base != null ? { base } : undefined
  );
  return singleton;
}

/** Ensure singleton picks up Settings override after boot. */
export async function ensureHomeCinemaClientBase(): Promise<HomeCinemaClient> {
  const base = await resolveHomeCinemaBaseUrlAsync();
  if (!singleton || singleton.base !== base) {
    return resetHomeCinemaClient(base);
  }
  return singleton;
}

export { getAuthTokenSync, authBearerHeaders, withAccessToken } from '../auth/authSession';
export type { AuthUser } from '../auth/authSession';
