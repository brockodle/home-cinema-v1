import { getHomeCinemaClient } from '../api/homeCinemaClient';
import { tvSeasonSortKeyFromItem } from './tvSeasonEpisode';

/** Resolve poster / logo / backdrop URIs the way Flutter catalog_poster_uri does. */
export function resolvePosterUri(
  item: Record<string, unknown> | null | undefined
): string | null {
  if (!item) return null;
  const client = getHomeCinemaClient();
  const lk =
    typeof item.posterLocalKey === 'string' && item.posterLocalKey.trim()
      ? item.posterLocalKey.trim()
      : null;
  if (lk) return client.posterUrl(lk);
  const u = item.posterUrl;
  if (typeof u === 'string' && u.trim()) return u.trim();
  return null;
}

export function resolveLogoUri(
  item: Record<string, unknown> | null | undefined
): string | null {
  if (!item) return null;
  const client = getHomeCinemaClient();
  const lk =
    typeof item.logoLocalKey === 'string' && item.logoLocalKey.trim()
      ? item.logoLocalKey.trim()
      : null;
  if (lk) return client.logoUrl(lk);
  const u = item.logoUrl;
  if (typeof u === 'string' && u.trim()) return u.trim();
  return null;
}

export function resolveBackdropUri(
  item: Record<string, unknown> | null | undefined
): string | null {
  if (!item) return null;
  const client = getHomeCinemaClient();
  const lk =
    typeof item.backdropLocalKey === 'string' && item.backdropLocalKey.trim()
      ? item.backdropLocalKey.trim()
      : null;
  if (lk) return client.backdropUrl(lk);
  const u = item.backdropUrl;
  if (typeof u === 'string' && u.trim()) return u.trim();
  return null;
}

export function musicArtistPortraitUri(
  tracks: Record<string, unknown>[],
  meta?: Record<string, unknown> | null
): string | null {
  const client = getHomeCinemaClient();
  if (meta) {
    const pk =
      typeof meta.posterLocalKey === 'string' && meta.posterLocalKey.trim()
        ? meta.posterLocalKey.trim()
        : null;
    if (pk) return client.posterUrl(pk);
  }
  for (const t of tracks) {
    const pk =
      typeof t.artistPortraitLocalKey === 'string' &&
      t.artistPortraitLocalKey.trim()
        ? t.artistPortraitLocalKey.trim()
        : null;
    if (pk) return client.posterUrl(pk);
  }
  return resolvePosterUri(tracks[0]);
}

export function musicArtistMbidForTracks(
  tracks: Record<string, unknown>[]
): string | null {
  const counts = new Map<string, number>();
  for (const t of tracks) {
    const id = String(t.musicArtistMbid ?? t.artistMbid ?? '')
      .trim()
      .toLowerCase();
    if (!/^[0-9a-f-]{36}$/.test(id)) continue;
    counts.set(id, (counts.get(id) ?? 0) + 1);
  }
  let best: string | null = null;
  let n = 0;
  for (const [id, c] of counts) {
    if (c > n) {
      best = id;
      n = c;
    }
  }
  return best;
}

export function richestPosterSample(
  tracks: Record<string, unknown>[]
): Record<string, unknown> | null {
  let best: Record<string, unknown> | null = null;
  let score = -1;
  for (const t of tracks) {
    let s = 0;
    if (typeof t.posterLocalKey === 'string' && t.posterLocalKey.trim()) s += 2;
    if (typeof t.posterUrl === 'string' && t.posterUrl.trim()) s += 1;
    if (typeof t.overview === 'string' && t.overview.trim()) s += 1;
    if (s > score) {
      score = s;
      best = t;
    }
  }
  return best;
}

export function musicAlbumDisplayYear(
  tracks: Record<string, unknown>[]
): string | null {
  for (const t of tracks) {
    const y = t.year ?? t.musicReleaseDate;
    if (typeof y === 'number' && y >= 1870) return String(y);
    if (typeof y === 'string' && y.trim()) {
      const m = y.match(/(\d{4})/);
      if (m) return m[1]!;
    }
  }
  return null;
}

/** TV episode still: cached local key first, then remote URL. */
export function resolveEpisodeStillUri(
  episode: Record<string, unknown> | null | undefined
): string | null {
  if (!episode) return null;
  const client = getHomeCinemaClient();
  const lk =
    typeof episode.episodeStillLocalKey === 'string' &&
    episode.episodeStillLocalKey.trim()
      ? episode.episodeStillLocalKey.trim()
      : null;
  if (lk) return client.posterUrl(lk);
  const u = episode.episodeStillUrl;
  if (typeof u === 'string' && /^https?:\/\//i.test(u.trim())) {
    return u.trim();
  }
  return null;
}

/**
 * Episode thumb for hub tiles: still → row poster → series poster sample.
 */
export function episodeThumbUri(
  episode: Record<string, unknown>,
  seriesPosterItem?: Record<string, unknown> | null
): string | null {
  return (
    resolveEpisodeStillUri(episode) ||
    resolvePosterUri(episode) ||
    resolvePosterUri(seriesPosterItem) ||
    null
  );
}

export function seasonPosterUriForSeason(
  episodes: Record<string, unknown>[],
  season: number
): string | null {
  for (const ep of episodes) {
    const rows = ep.seasonPosters;
    if (!Array.isArray(rows)) continue;
    for (const row of rows) {
      if (!row || typeof row !== 'object') continue;
      const r = row as Record<string, unknown>;
      const s =
        typeof r.season === 'number'
          ? r.season
          : Number.parseInt(String(r.season ?? ''), 10);
      if (s !== season) continue;
      const lk =
        typeof r.posterLocalKey === 'string' && r.posterLocalKey.trim()
          ? r.posterLocalKey.trim()
          : null;
      if (lk) return getHomeCinemaClient().posterUrl(lk);
      if (typeof r.posterUrl === 'string' && r.posterUrl.trim()) {
        return r.posterUrl.trim();
      }
    }
  }
  // Fall back to first episode poster in that season
  for (const ep of episodes) {
    if (tvSeasonSortKeyFromItem(ep) !== season) continue;
    const u = resolvePosterUri(ep);
    if (u) return u;
  }
  return null;
}
