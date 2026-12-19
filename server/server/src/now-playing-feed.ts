/**
 * Jellyfin-shaped Now Playing feed for touchscreen / Smart Home.
 * Catalog metadata (show / season / episode / movie / music) plus transport:
 * playing, paused, position, duration, and ending-soon.
 */
import { type PlaybackProgressEntry } from "./playback-progress.js";
import {
  enrichFromCatalog,
  getBestPlaybackSession,
  withLivePosition,
  seasonEpisodeFromPath,
  type PlaybackSession,
  type PlaybackSessionContentType,
} from "./playback-sessions.js";

export const ENDING_REMAINING_SEC = 120;
export const LIVE_PROGRESS_MS = 90_000;
const MIN_OPEN_POSITION_SEC = 8;

export type HomeCinemaNowPlayingItemType =
  | "Episode"
  | "Movie"
  | "Audio"
  | "Video"
  | "Game";

export type HomeCinemaNowPlayingItem = {
  Id: string;
  Type: HomeCinemaNowPlayingItemType;
  Name: string;
  SeriesName?: string | null;
  Album?: string | null;
  AlbumArtist?: string | null;
  ParentIndexNumber?: number | null;
  IndexNumber?: number | null;
  ProductionYear?: number | null;
  Overview?: string | null;
  RunTimeTicks?: number | null;
  ImageUrl?: string | null;
  BackdropUrl?: string | null;
  LogoUrl?: string | null;
  EpisodeStillUrl?: string | null;
  Genres?: string[] | null;
  CommunityRating?: number | null;
  Tagline?: string | null;
  ProviderIds?: { Tmdb?: string; Tvdb?: string; Imdb?: string };
};

export type HomeCinemaNowPlayingFeed = {
  active: boolean;
  state: "playing" | "paused" | "ending" | "idle";
  deviceName: string;
  client?: string;
  sessionId?: string | null;
  path?: string | null;
  root?: number | null;
  remainingSec?: number | null;
  PlayState: {
    IsPaused: boolean;
    PositionTicks: number | null;
  };
  NowPlayingItem: HomeCinemaNowPlayingItem | null;
};

function secToTicks(sec: number | null | undefined): number | null {
  if (sec == null || !Number.isFinite(sec) || sec < 0) return null;
  return Math.round(sec * 10_000_000);
}

function itemType(ct: PlaybackSessionContentType | string | undefined): HomeCinemaNowPlayingItemType {
  if (ct === "tv") return "Episode";
  if (ct === "movie") return "Movie";
  if (ct === "music") return "Audio";
  if (ct === "game") return "Game";
  return "Video";
}

function remainingSec(session: PlaybackSession): number | null {
  const dur = session.durationSec;
  const pos = session.positionSec;
  if (dur == null || pos == null || !Number.isFinite(dur) || dur <= 0) return null;
  return Math.max(0, dur - pos);
}

export function transportState(session: PlaybackSession): HomeCinemaNowPlayingFeed["state"] {
  if (!session.playing) return "idle";
  if (session.paused) return "paused";
  const left = remainingSec(session);
  if (left != null && left <= ENDING_REMAINING_SEC) return "ending";
  return "playing";
}

export function nowPlayingItemFromSession(session: PlaybackSession): HomeCinemaNowPlayingItem {
  const type = itemType(session.contentType);
  const se = seasonEpisodeFromPath(session.path || "");
  const mismatch =
    se != null &&
    session.episodeNumber != null &&
    se.episode !== session.episodeNumber;
  const season = se?.season ?? session.seasonNumber ?? null;
  const episode = se?.episode ?? session.episodeNumber ?? null;
  const series =
    (session.seriesTitle || "").trim() ||
    (type === "Episode" ? (session.title || "").trim() : "") ||
    null;
  const fromSubtitle =
    type === "Episode"
      ? (session.subtitle || "").replace(/^s\d{1,2}e\d{1,3}\s*·\s*/i, "").trim()
      : "";
  const episodeName = mismatch
    ? fromSubtitle || null
    : (session.episodeTitle || "").trim() || fromSubtitle || null;
  const name =
    type === "Episode"
      ? episodeName || session.title || "Episode"
      : (session.title || "").trim() || "Home Cinema";

  let album: string | null = null;
  let albumArtist: string | null = null;
  if (type === "Audio" && session.subtitle) {
    const parts = session.subtitle.split(" · ").map((s) => s.trim()).filter(Boolean);
    albumArtist = parts[0] || null;
    album = parts[1] || null;
  }

  const overview = mismatch
    ? null
    : (type === "Episode" ? session.episodeOverview || session.overview : session.overview) ||
      null;

  const id =
    (session.tmdbId != null ? `tmdb:${session.tmdbId}` : "") ||
    session.imdbId ||
    session.path ||
    session.sessionId;

  return {
    Id: String(id),
    Type: type,
    Name: name,
    SeriesName: series,
    Album: album,
    AlbumArtist: albumArtist,
    ParentIndexNumber: season,
    IndexNumber: episode,
    ProductionYear: session.year ?? null,
    Overview: overview,
    RunTimeTicks: secToTicks(session.durationSec),
    ImageUrl: session.posterUrl,
    BackdropUrl: session.backdropUrl,
    LogoUrl: session.logoUrl,
    EpisodeStillUrl: mismatch ? null : session.episodeStillUrl,
    Genres: session.genres,
    CommunityRating: session.rating,
    Tagline: session.tagline,
    ProviderIds: {
      Tmdb: mismatch ? undefined : session.tmdbId != null ? String(session.tmdbId) : undefined,
      Tvdb: mismatch ? undefined : session.tvdbId || undefined,
      Imdb: mismatch ? undefined : session.imdbId || undefined,
    },
  };
}

export function feedFromSession(
  session: PlaybackSession,
  opts?: { idle?: boolean }
): HomeCinemaNowPlayingFeed {
  const live = withLivePosition(session);
  const idle = Boolean(opts?.idle) || !live.playing;
  const state = idle ? "idle" : transportState(live);
  const left = remainingSec(live);
  return {
    active: !idle && (state === "playing" || state === "paused" || state === "ending"),
    state,
    deviceName: live.deviceName || "Home Cinema",
    client: live.client,
    sessionId: live.sessionId,
    path: live.path,
    root: live.root,
    remainingSec: left,
    PlayState: {
      IsPaused: idle ? true : Boolean(live.paused),
      PositionTicks: secToTicks(live.positionSec),
    },
    NowPlayingItem: nowPlayingItemFromSession(live),
  };
}

function progressOpen(e: PlaybackProgressEntry): boolean {
  if (e.completed === true) return false;
  if (!(e.path || "").trim()) return false;
  return (e.positionSec ?? 0) >= MIN_OPEN_POSITION_SEC;
}

export function pickLiveProgress(
  entries: PlaybackProgressEntry[],
  nowMs = Date.now()
): PlaybackProgressEntry | null {
  const open = entries.filter((e) => {
    if (!progressOpen(e)) return false;
    const at = Date.parse(e.updatedAt || "");
    return Number.isFinite(at) && nowMs - at <= LIVE_PROGRESS_MS;
  });
  if (!open.length) return null;
  const byTs = new Map<string, number>();
  for (const e of open) {
    const key = e.updatedAt || "";
    byTs.set(key, (byTs.get(key) || 0) + 1);
  }
  const unique = open.filter((e) => (byTs.get(e.updatedAt || "") || 0) === 1);
  unique.sort((a, b) => String(b.updatedAt || "").localeCompare(String(a.updatedAt || "")));
  return unique[0] ?? null;
}

export function sessionFromProgress(
  entry: PlaybackProgressEntry,
  live: boolean
): PlaybackSession {
  const enriched = enrichFromCatalog(entry.root, entry.path);
  const nowIso = entry.updatedAt || new Date().toISOString();
  const durationSec =
    (typeof entry.durationSec === "number" && entry.durationSec > 0
      ? entry.durationSec
      : null) ?? enriched.durationSec;
  return {
    sessionId: `progress:${entry.root}:${entry.path}`,
    clientId: `progress:${entry.root}`,
    deviceName: "Home Cinema",
    client: "desktop",
    root: entry.root,
    path: entry.path,
    title: enriched.title,
    subtitle: enriched.subtitle,
    posterUrl: enriched.posterUrl,
    positionSec: entry.positionSec,
    durationSec,
    paused: !live,
    playing: live,
    updatedAt: nowIso,
    measuredAt: nowIso,
    contentType: enriched.contentType,
    seriesTitle: enriched.seriesTitle,
    episodeTitle: enriched.episodeTitle,
    seasonNumber: enriched.seasonNumber,
    episodeNumber: enriched.episodeNumber,
    overview: enriched.overview,
    episodeOverview: enriched.episodeOverview,
    year: enriched.year,
    tmdbId: enriched.tmdbId,
    tvdbId: enriched.tvdbId,
    imdbId: enriched.imdbId,
    backdropUrl: enriched.backdropUrl,
    logoUrl: enriched.logoUrl,
    episodeStillUrl: enriched.episodeStillUrl,
    genres: enriched.genres,
    rating: enriched.rating,
    tagline: enriched.tagline,
  };
}

export function emptyNowPlayingFeed(): HomeCinemaNowPlayingFeed {
  return {
    active: false,
    state: "idle",
    deviceName: "Home Cinema",
    remainingSec: null,
    PlayState: { IsPaused: true, PositionTicks: null },
    NowPlayingItem: null,
  };
}

/** Authoritative Home Cinema feed — live player session only. Resume/CW is not a playhead. */
export async function getHomeCinemaNowPlayingFeed(): Promise<HomeCinemaNowPlayingFeed> {
  const best = getBestPlaybackSession();
  if (best) return feedFromSession(best);
  return emptyNowPlayingFeed();
}
