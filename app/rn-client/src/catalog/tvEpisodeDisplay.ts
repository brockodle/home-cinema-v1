/** Flutter `tv_episode_display.dart` — episode headlines for hub grids. */

import { tvEpisodeNumberFromItem, tvSeasonSortKeyFromItem, seasonHeading } from './tvSeasonEpisode';

export function tvEpisodeTitleLooksLikeSeasonEpisodeCodeOnly(
  raw: string
): boolean {
  const t = raw.replace(/[\s._-]+/g, '').toLowerCase();
  return (
    /^s\d{1,2}e\d{1,4}$/.test(t) ||
    /^e\d{1,4}$/.test(t) ||
    /^\d{1,2}x\d{1,4}$/.test(t)
  );
}

export function tvEpisodeTextEmbedsSeasonEpisodeFilenameCode(
  raw: string
): boolean {
  const squashed = raw.replace(/[\s._-]+/g, '').toLowerCase();
  return /s\d{1,2}e\d{1,4}/.test(squashed);
}

export function tvEpisodeTitleLooksLikeReleaseNoise(raw: string): boolean {
  const t = raw
    .trim()
    .toLowerCase()
    .replace(/[\s._-]+/g, ' ');
  if (!t || t.length > 72) return false;
  return /^(?:x264|x265|h264|h265|hevc|avc|vc-?1|mpeg-2|10bit|8bit|720p|1080p|2160p|4320p|480p|576p|web-?dl|bluray|bdrip|dvdrip|remux|dv|hdr10|hdr|sdr|aac|ac3|eac3|dts|truehd|atmos|repack|proper|internal|nf|amzn|hulu|dsnp|atvp)(?:[ .]+(?:x264|x265|720p|1080p|2160p))*$/.test(
    t
  );
}

export function tvEpisodeHeadlineLooksLikeFilenameJunk(raw: string): boolean {
  const t = raw.trim();
  if (!t) return true;
  if (tvEpisodeTitleLooksLikeReleaseNoise(t)) return true;
  if (tvEpisodeTitleLooksLikeSeasonEpisodeCodeOnly(t)) return true;
  if (tvEpisodeTextEmbedsSeasonEpisodeFilenameCode(t)) return true;
  return false;
}

/** Prefer API `episodeTitle`; never use codec-only or SxxEyy stems as the headline. */
export function tvEpisodePrimaryTitleForMap(
  ep: Record<string, unknown>
): string {
  const etRaw = ep.episodeTitle ?? ep.episode_title;
  const et = String(etRaw ?? '').trim();
  if (et && !tvEpisodeHeadlineLooksLikeFilenameJunk(et)) return et;

  const show = String(ep.tvShowTitle ?? '').trim();
  const rowTitle = String(ep.title ?? '').trim();
  if (
    rowTitle &&
    rowTitle !== show &&
    !tvEpisodeHeadlineLooksLikeFilenameJunk(rowTitle)
  ) {
    return rowTitle;
  }

  const fn = String(ep.fileName ?? '').trim();
  if (fn) {
    const stem = fn
      .replace(/\.[^.]+$/, '')
      .replace(/[._]+/g, ' ')
      .trim();
    if (
      stem &&
      !tvEpisodeHeadlineLooksLikeFilenameJunk(stem) &&
      stem.toLowerCase() !== show.toLowerCase()
    ) {
      return stem;
    }
  }

  const en = tvEpisodeNumberFromItem(ep);
  if (en != null) return `Episode ${en}`;
  return '?';
}

export function seasonEpisodeSubhead(ep: Record<string, unknown>): string {
  const sk = tvSeasonSortKeyFromItem(ep);
  const en = tvEpisodeNumberFromItem(ep);
  const sLabel = sk < 0 ? 'Specials' : seasonHeading(sk);
  if (en != null) return `${sLabel}, Episode ${en}`;
  return sLabel;
}

/** Hub snippet — Flutter uses `episodeOverview` only (min 8 chars). */
export function episodeOverviewSnippet(
  ep: Record<string, unknown>,
  max = 160
): string | null {
  const raw = String(ep.episodeOverview ?? '').trim();
  if (raw.length < 8) return null;
  if (raw.length <= max) return raw;
  return `${raw.slice(0, max - 1).trim()}…`;
}

export function bestTvShowOverviewFromEpisodes(
  episodes: Record<string, unknown>[]
): string | null {
  let best: string | null = null;
  let score = 0;
  for (const ep of episodes) {
    const o = String(ep.overview ?? '').trim();
    if (o.length > score) {
      score = o.length;
      best = o;
    }
  }
  return best;
}
