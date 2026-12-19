/**
 * Push Home Cinema playback sessions (native / music / games / cast) to touchscreen NP.
 *
 * Env:
 *   TOUCHSCREEN_NP_URL   — e.g. http://kiosk.example:3000/api/internal/now-playing
 *   TOUCHSCREEN_NP_SECRET — Bearer token (same as NP_NOTIFY_SECRET / DATA_SYNC_SECRET)
 */
import {
  getCastSession,
  subscribeCastSession,
} from "./cast-session.js";
import {
  getBestPlaybackSession,
  hasActivePlayback,
  listActivePlaybackSessions,
  startPlaybackSessionPruneTimer,
  subscribePlaybackSessions,
  syncCastIntoPlaybackSessions,
  type PlaybackSession,
} from "./playback-sessions.js";

function notifyUrl(): string {
  return (process.env.TOUCHSCREEN_NP_URL ?? "").trim().replace(/\/+$/, "");
}

function notifySecret(): string {
  return (
    process.env.TOUCHSCREEN_NP_SECRET ??
    process.env.NP_NOTIFY_SECRET ??
    process.env.DATA_SYNC_SECRET ??
    ""
  ).trim();
}

export function touchscreenNpNotifyConfigured(): boolean {
  return Boolean(notifyUrl() && notifySecret());
}

function payloadFromSession(
  session: PlaybackSession | null
): Record<string, unknown> {
  const active = Boolean(session?.playing);
  if (!active || !session) {
    return {
      source: "home_cinema",
      playing: false,
      active: false,
      sessionId: session?.sessionId ?? null,
    };
  }
  return {
    source: "home_cinema",
    playing: true,
    active: true,
    paused: session.paused,
    title: session.title || null,
    subtitle: session.subtitle || null,
    posterUrl: session.posterUrl || null,
    positionSec: session.positionSec ?? null,
    durationSec: session.durationSec ?? null,
    positionMeasuredAt:
      session.positionMeasuredAt || session.measuredAt || session.updatedAt,
    updatedAt: session.updatedAt,
    sessionId: session.sessionId,
    path: session.path,
    root: session.root,
    deviceName: session.deviceName || "Home Cinema",
    contentType: session.contentType,
    seriesTitle: session.seriesTitle ?? null,
    episodeTitle: session.episodeTitle ?? null,
    seasonNumber: session.seasonNumber ?? null,
    episodeNumber: session.episodeNumber ?? null,
    overview: session.overview ?? null,
    episodeOverview: session.episodeOverview ?? null,
    year: session.year ?? null,
    tmdbId: session.tmdbId ?? null,
    tvdbId: session.tvdbId ?? null,
    imdbId: session.imdbId ?? null,
    backdropUrl: session.backdropUrl ?? null,
    logoUrl: session.logoUrl ?? null,
    episodeStillUrl: session.episodeStillUrl ?? null,
    genres: session.genres ?? null,
    rating: session.rating ?? null,
    tagline: session.tagline ?? null,
  };
}

let lastBody = "";
let lastActive = false;
let pushTimer: ReturnType<typeof setTimeout> | null = null;
let started = false;

async function pushNow(session: PlaybackSession | null): Promise<void> {
  const url = notifyUrl();
  const secret = notifySecret();
  if (!url || !secret) return;
  const body = payloadFromSession(session);
  const serialized = JSON.stringify(body);
  if (serialized === lastBody) return;
  lastBody = serialized;
  lastActive = Boolean(body.active);
  try {
    const res = await fetch(url, {
      method: "POST",
      headers: {
        Authorization: `Bearer ${secret}`,
        "Content-Type": "application/json",
        Accept: "application/json",
      },
      body: serialized,
      signal: AbortSignal.timeout(5000),
    });
    if (!res.ok) {
      const text = await res.text().catch(() => "");
      console.warn(
        `[Home Cinema] touchscreen NP notify failed: ${res.status} ${text.slice(0, 200)}`
      );
      lastBody = "";
    }
  } catch (e) {
    console.warn(
      "[Home Cinema] touchscreen NP notify error:",
      e instanceof Error ? e.message : e
    );
    lastBody = "";
  }
}

function schedulePushBest(): void {
  if (pushTimer) clearTimeout(pushTimer);
  pushTimer = setTimeout(() => {
    pushTimer = null;
    void pushNow(getBestPlaybackSession());
  }, 250);
}

/** Subscribe to playback sessions and POST to touchscreen-home. */
export function startTouchscreenNpNotify(): () => void {
  if (started) return () => undefined;
  if (!touchscreenNpNotifyConfigured()) {
    console.log(
      "[Home Cinema] touchscreen NP notify: disabled (set TOUCHSCREEN_NP_URL + TOUCHSCREEN_NP_SECRET)"
    );
    // Still prune so GET /sessions stays accurate even without notify.
    const stopPrune = startPlaybackSessionPruneTimer();
    return () => {
      stopPrune();
    };
  }
  started = true;
  console.log(`[Home Cinema] touchscreen NP notify → ${notifyUrl()}`);

  const stopPrune = startPlaybackSessionPruneTimer();

  const unsubCast = subscribeCastSession((session) => {
    syncCastIntoPlaybackSessions(session);
  });
  syncCastIntoPlaybackSessions(getCastSession());

  const unsubSessions = subscribePlaybackSessions(() => schedulePushBest());
  schedulePushBest();

  // Heartbeat while active; also push idle once after sessions expire.
  const heartbeat = setInterval(() => {
    const active = hasActivePlayback() || listActivePlaybackSessions().length > 0;
    if (active || lastActive) {
      lastBody = "";
      schedulePushBest();
    }
  }, 5_000);

  return () => {
    unsubCast();
    unsubSessions();
    stopPrune();
    clearInterval(heartbeat);
    if (pushTimer) clearTimeout(pushTimer);
    started = false;
  };
}
