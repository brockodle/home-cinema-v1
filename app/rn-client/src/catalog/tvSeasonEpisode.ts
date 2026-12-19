/** Flutter `tv_season_episode_from_path.dart` — season/episode sort keys. */

function pathNorm(rel: string): string {
  return rel.replace(/\\/g, '/');
}

export function seasonNumberFromTvPath(relPath: string): number | null {
  const segs = pathNorm(relPath)
    .split('/')
    .filter((s) => s.trim());
  for (const seg of segs) {
    const m = seg.match(/^(?:season|series|s)\s*([0-9]{1,2})$/i);
    if (m) return Number(m[1]);
    const m2 = seg.match(/^s([0-9]{1,2})$/i);
    if (m2) return Number(m2[1]);
    if (/^specials?/i.test(seg) || /^extras?/i.test(seg)) return 0;
  }
  const base = segs[segs.length - 1] ?? '';
  const code = base.match(/s([0-9]{1,2})e([0-9]{1,4})/i);
  if (code) return Number(code[1]);
  const x = base.match(/([0-9]{1,2})x([0-9]{1,4})/i);
  if (x) return Number(x[1]);
  return null;
}

export function episodeNumberFromTvPath(relPath: string): number | null {
  const base = pathNorm(relPath).split('/').pop() ?? '';
  const code = base.match(/s([0-9]{1,2})e([0-9]{1,4})/i);
  if (code) return Number(code[2]);
  const x = base.match(/([0-9]{1,2})x([0-9]{1,4})/i);
  if (x) return Number(x[2]);
  const ep = base.match(/episode\s*([0-9]{1,4})/i);
  if (ep) return Number(ep[1]);
  return null;
}

/** Season grouping key: path wins when it disagrees with stale catalog metadata. */
export function tvSeasonSortKeyFromItem(
  item: Record<string, unknown>
): number {
  const fromPath = seasonNumberFromTvPath(
    String(item.path ?? item.relPath ?? '')
  );
  const s = item.seasonNumber ?? item.season;
  const catalog =
    typeof s === 'number'
      ? Math.floor(s)
      : typeof s === 'string'
        ? Number.parseInt(s, 10)
        : NaN;
  if (
    fromPath != null &&
    Number.isFinite(catalog) &&
    catalog !== fromPath
  ) {
    return fromPath;
  }
  if (Number.isFinite(catalog)) return catalog;
  if (fromPath != null) return fromPath;
  return -1;
}

export function tvEpisodeNumberFromItem(
  item: Record<string, unknown>
): number | null {
  const fromPath = episodeNumberFromTvPath(
    String(item.path ?? item.relPath ?? '')
  );
  const e = item.episodeNumber ?? item.episode;
  const fromCatalog =
    typeof e === 'number'
      ? Math.floor(e)
      : typeof e === 'string'
        ? Number.parseInt(e, 10)
        : NaN;
  if (
    fromPath != null &&
    Number.isFinite(fromCatalog) &&
    fromCatalog !== fromPath
  ) {
    return fromPath;
  }
  if (Number.isFinite(fromCatalog)) return fromCatalog;
  return fromPath;
}

export function seasonHeading(sk: number): string {
  if (sk < 0) return 'Unknown season';
  if (sk === 0) return 'Specials & extras';
  return `Season ${sk}`;
}
