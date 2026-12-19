/** Shared TV/movie field picks for player + item detail (Flutter theater parity). */

import {
  resolveEpisodeStillUri,
  resolvePosterUri,
} from './catalogImages';
import {
  episodeOverviewSnippet,
  seasonEpisodeSubhead,
  tvEpisodePrimaryTitleForMap,
} from './tvEpisodeDisplay';
import {
  tvEpisodeNumberFromItem,
  tvSeasonSortKeyFromItem,
} from './tvSeasonEpisode';

export function catalogItemLooksLikeTv(
  meta: Record<string, unknown>,
  fallbackPath?: string
): boolean {
  const cat = String(meta.category ?? meta.silo ?? '').toLowerCase();
  if (cat === 'tv' || cat === 'episode' || cat === 'show') return true;
  if (typeof meta.episodeTitle === 'string' && meta.episodeTitle.trim()) {
    return true;
  }
  if (typeof meta.tvShowTitle === 'string' && meta.tvShowTitle.trim()) {
    return true;
  }
  if (meta.season != null || meta.seasonNumber != null) return true;
  if (meta.episode != null || meta.episodeNumber != null) return true;
  const p = String(meta.path ?? meta.relPath ?? fallbackPath ?? '');
  return /s\d{1,2}e\d{1,4}/i.test(p) || /\/season\s*\d+/i.test(p);
}

export type TheaterDetailFields = {
  isTv: boolean;
  /** Primary headline (episode title for TV). */
  title: string;
  /** Series name when headline is an episode title. */
  showEyebrow: string | null;
  /** "Season N, Episode M" */
  seasonEpisodeLine: string | null;
  /** Episode plot preferred; else series overview. */
  overview: string | null;
  /** Series overview when distinct from episode plot. */
  seriesOverview: string | null;
  posterUri: string | null;
  stillOrPosterUri: string | null;
  year: string | null;
};

/**
 * Map item-detail-bundle / catalog meta into Flutter theater panel fields.
 * Always pass `fallbackPath` so S/E can be inferred when meta uses `relPath`.
 */
export function theaterDetailFieldsFromMeta(
  meta: Record<string, unknown>,
  fallbackPath: string
): TheaterDetailFields {
  const withPath = {
    ...meta,
    path: meta.path ?? meta.relPath ?? fallbackPath,
  };
  const isTv = catalogItemLooksLikeTv(withPath, fallbackPath);
  const yearRaw = meta.year;
  const year =
    typeof yearRaw === 'number'
      ? String(yearRaw)
      : typeof yearRaw === 'string'
        ? yearRaw
        : null;

  if (!isTv) {
    const title = String(
      meta.title ?? fallbackPath.split('/').pop() ?? fallbackPath
    ).trim();
    const overview =
      typeof meta.overview === 'string' && meta.overview.trim()
        ? meta.overview.trim()
        : null;
    const poster = resolvePosterUri(meta);
    return {
      isTv: false,
      title,
      showEyebrow: null,
      seasonEpisodeLine: null,
      overview,
      seriesOverview: null,
      posterUri: poster,
      stillOrPosterUri: poster,
      year,
    };
  }

  const epTitle = tvEpisodePrimaryTitleForMap(withPath);
  const showName = String(meta.tvShowTitle ?? meta.title ?? '').trim();
  const title =
    epTitle && epTitle !== '?'
      ? epTitle
      : showName ||
        fallbackPath.split('/').pop() ||
        fallbackPath;
  const showEyebrow =
    showName &&
    title !== showName &&
    String(meta.episodeTitle ?? '').trim()
      ? showName
      : null;
  const sk = tvSeasonSortKeyFromItem(withPath);
  const en = tvEpisodeNumberFromItem(withPath);
  const seasonEpisodeLine =
    sk >= 0 || en != null ? seasonEpisodeSubhead(withPath) : null;

  const epOverview =
    typeof meta.episodeOverview === 'string'
      ? meta.episodeOverview.trim()
      : '';
  const showOverview =
    typeof meta.overview === 'string' ? meta.overview.trim() : '';
  const overview =
    epOverview.length >= 8
      ? epOverview
      : showOverview || episodeOverviewSnippet(withPath, 2000);
  const seriesOverview =
    showOverview &&
    epOverview &&
    showOverview.replace(/\s+/g, ' ') !== epOverview.replace(/\s+/g, ' ')
      ? showOverview
      : null;

  const still = resolveEpisodeStillUri(withPath);
  const poster = resolvePosterUri(withPath);

  return {
    isTv: true,
    title,
    showEyebrow,
    seasonEpisodeLine,
    overview,
    seriesOverview,
    posterUri: poster,
    stillOrPosterUri: still || poster,
    year,
  };
}
