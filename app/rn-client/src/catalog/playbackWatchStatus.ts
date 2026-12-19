/** Port of Flutter `playback_watch_status.dart` for TV/movie poster overlays. */

export type WatchDisplayKind = 'none' | 'inProgress' | 'watched';

export type WatchDisplayState = {
  kind: WatchDisplayKind;
  /** 0–1 scrub / season fraction */
  progress: number;
  completedCount?: number;
  totalCount?: number;
};

export const WATCH_NONE: WatchDisplayState = {
  kind: 'none',
  progress: 0,
};

export function watchCountLabel(state: WatchDisplayState): string | null {
  const c = state.completedCount;
  const t = state.totalCount;
  if (c == null || t == null || t <= 0) return null;
  return `${c} / ${t}`;
}

export function watchShowsOverlay(state: WatchDisplayState): boolean {
  return state.kind !== 'none' || watchCountLabel(state) != null;
}

function normalizePath(path: string): string {
  return path.replace(/\\/g, '/').replace(/^\/+/, '').trim();
}

function rootOf(v: unknown): number {
  if (typeof v === 'number' && Number.isFinite(v)) return v;
  if (typeof v === 'string') return Number(v) || 0;
  return 0;
}

function entryCompleted(e: Record<string, unknown>): boolean {
  if (e.completed === true) return true;
  const pos = typeof e.positionSec === 'number' ? e.positionSec : 0;
  const dur = typeof e.durationSec === 'number' ? e.durationSec : 0;
  return dur > 10 && pos / dur > 0.92;
}

function entryInProgress(e: Record<string, unknown>): boolean {
  if (entryCompleted(e)) return false;
  const pos = typeof e.positionSec === 'number' ? e.positionSec : 0;
  return pos >= 5;
}

function entryProgress(e: Record<string, unknown>): number {
  const pos = typeof e.positionSec === 'number' ? e.positionSec : 0;
  const dur = typeof e.durationSec === 'number' ? e.durationSec : 0;
  if (dur > 0) return Math.min(1, Math.max(0, pos / dur));
  return 0;
}

export class PlaybackProgressIndex {
  private readonly byKey: Map<string, Record<string, unknown>>;

  private constructor(byKey: Map<string, Record<string, unknown>>) {
    this.byKey = byKey;
  }

  static fromEntries(
    entries: Iterable<Record<string, unknown>>
  ): PlaybackProgressIndex {
    const map = new Map<string, Record<string, unknown>>();
    for (const e of entries) {
      const root = rootOf(e.root);
      const path = normalizePath(String(e.path ?? ''));
      if (!path) continue;
      map.set(`${root}:${path}`, e);
    }
    return new PlaybackProgressIndex(map);
  }

  entryFor(root: number, path: string): Record<string, unknown> | null {
    const p = normalizePath(path);
    if (!p) return null;
    const direct = this.byKey.get(`${root}:${p}`);
    if (direct) return direct;
    for (const e of this.byKey.values()) {
      if (normalizePath(String(e.path ?? '')) === p) return e;
    }
    return null;
  }

  entryForEpisode(
    episode: Record<string, unknown>,
    fallbackRoot = 0
  ): Record<string, unknown> | null {
    const root = rootOf(episode.root) || rootOf(episode.smbRoot) || fallbackRoot;
    return this.entryFor(root, String(episode.path ?? ''));
  }

  displayForEpisode(
    episode: Record<string, unknown>,
    fallbackRoot = 0
  ): WatchDisplayState {
    const e = this.entryForEpisode(episode, fallbackRoot);
    if (!e) return WATCH_NONE;
    if (entryCompleted(e)) return { kind: 'watched', progress: 1 };
    if (entryInProgress(e)) {
      return { kind: 'inProgress', progress: entryProgress(e) };
    }
    return WATCH_NONE;
  }

  displayForSeason(
    episodes: Record<string, unknown>[],
    fallbackRoot = 0
  ): WatchDisplayState {
    if (!episodes.length) return WATCH_NONE;
    let watched = 0;
    let active: Record<string, unknown> | null = null;
    for (const ep of episodes) {
      const e = this.entryForEpisode(ep, fallbackRoot);
      if (!e) continue;
      if (entryCompleted(e)) {
        watched++;
        continue;
      }
      if (entryInProgress(e)) active = e;
    }
    const total = episodes.length;
    if (watched >= total) {
      return { kind: 'watched', progress: 1, completedCount: watched, totalCount: total };
    }
    if (active) {
      return {
        kind: 'inProgress',
        progress: entryProgress(active),
        completedCount: watched,
        totalCount: total,
      };
    }
    if (watched > 0) {
      return {
        kind: 'inProgress',
        progress: watched / total,
        completedCount: watched,
        totalCount: total,
      };
    }
    return WATCH_NONE;
  }

  displayForShow(
    episodes: Record<string, unknown>[],
    fallbackRoot = 0
  ): WatchDisplayState {
    if (!episodes.length) return WATCH_NONE;
    let watched = 0;
    let inProgress = 0;
    for (const ep of episodes) {
      const e = this.entryForEpisode(ep, fallbackRoot);
      if (!e) continue;
      if (entryCompleted(e)) watched++;
      else if (entryInProgress(e)) inProgress++;
    }
    const total = episodes.length;
    if (watched >= total) {
      return {
        kind: 'watched',
        progress: 1,
        completedCount: watched,
        totalCount: total,
      };
    }
    if (watched > 0 || inProgress > 0) {
      return {
        kind: 'inProgress',
        progress: watched / total,
        completedCount: watched,
        totalCount: total,
      };
    }
    return WATCH_NONE;
  }

  displayForMovie(item: Record<string, unknown>): WatchDisplayState {
    const e = this.entryForEpisode(item);
    if (!e) return WATCH_NONE;
    if (entryCompleted(e)) return { kind: 'watched', progress: 1 };
    if (entryInProgress(e)) {
      return { kind: 'inProgress', progress: entryProgress(e) };
    }
    return WATCH_NONE;
  }
}

/** Episodes list from a TV hub browse row (slim or fat). */
export function hubEpisodesFromRow(
  row: Record<string, unknown>
): Record<string, unknown>[] {
  const raw = row._tvHubEpisodes;
  if (!Array.isArray(raw)) return [];
  const out: Record<string, unknown>[] = [];
  for (const e of raw) {
    if (e && typeof e === 'object' && !Array.isArray(e)) {
      out.push(e as Record<string, unknown>);
    }
  }
  if (out.length) return out;
  const paths = row._tvHubPaths;
  const root = rootOf(row._tvHubRoot) || rootOf(row.root);
  if (!Array.isArray(paths)) return [];
  return paths
    .map((p) => ({ path: String(p ?? ''), root }))
    .filter((x) => x.path);
}
