import { normalizeLibraryCatalogRelPath } from "./library-catalog-path.js";
import type { CatalogItem } from "./library-catalog.js";
import {
  playbackProgressKey,
  type PlaybackProgressEntry,
} from "./playback-progress.js";

export type PlaybackProgressDiagCounts = {
  total: number;
  completed: number;
  inProgress: number;
  tvCompleted: number;
};

export type PlaybackProgressMismatchSample = {
  root: number;
  path: string;
  completed: boolean | null;
};

export type PlaybackProgressOverlaySampleRow = {
  catalogPath: string;
  root: number;
  progressRow: PlaybackProgressEntry | null;
  completed: boolean;
  matchReason: string;
};

function catalogKeySet(items: CatalogItem[]): Set<string> {
  const keys = new Set<string>();
  for (const item of items) {
    const rel = normalizeLibraryCatalogRelPath(item.path) || item.path;
    keys.add(playbackProgressKey(item.root, rel));
  }
  return keys;
}

function progressByKey(
  entries: PlaybackProgressEntry[]
): Map<string, PlaybackProgressEntry> {
  const map = new Map<string, PlaybackProgressEntry>();
  for (const e of entries) {
    map.set(playbackProgressKey(e.root, e.path), e);
  }
  return map;
}

function tvCatalogItems(items: CatalogItem[]): CatalogItem[] {
  return items.filter((i) => i.category === "tv");
}

function titleMatchesQuery(title: string | null, query: string): boolean {
  const t = (title ?? "").trim().toLowerCase();
  const q = query.trim().toLowerCase();
  if (!q) return false;
  return t.includes(q);
}

export function summarizePlaybackProgress(
  entries: PlaybackProgressEntry[],
  catalogItems: CatalogItem[]
): PlaybackProgressDiagCounts {
  const tvPaths = new Set(
    tvCatalogItems(catalogItems).map((i) =>
      playbackProgressKey(
        i.root,
        normalizeLibraryCatalogRelPath(i.path) || i.path
      )
    )
  );
  let completed = 0;
  let inProgress = 0;
  let tvCompleted = 0;
  for (const e of entries) {
    const k = playbackProgressKey(e.root, e.path);
    if (e.completed === true) {
      completed++;
      if (tvPaths.has(k)) tvCompleted++;
    } else if (e.positionSec > 0) {
      inProgress++;
    }
  }
  return {
    total: entries.length,
    completed,
    inProgress,
    tvCompleted,
  };
}

export function playbackProgressMismatchSample(
  entries: PlaybackProgressEntry[],
  catalogItems: CatalogItem[],
  limit = 20
): PlaybackProgressMismatchSample[] {
  const catalogKeys = catalogKeySet(catalogItems);
  const out: PlaybackProgressMismatchSample[] = [];
  for (const e of entries) {
    const k = playbackProgressKey(e.root, e.path);
    if (catalogKeys.has(k)) continue;
    out.push({
      root: e.root,
      path: e.path,
      completed: e.completed === true ? true : e.completed === false ? false : null,
    });
    if (out.length >= limit) break;
  }
  return out;
}

export function playbackProgressOverlaySample(
  entries: PlaybackProgressEntry[],
  catalogItems: CatalogItem[],
  showTitleQuery: string,
  limit = 40
): PlaybackProgressOverlaySampleRow[] {
  const byKey = progressByKey(entries);
  const q = showTitleQuery.trim();
  const episodes = tvCatalogItems(catalogItems).filter((i) =>
    titleMatchesQuery(i.title, q)
  );
  episodes.sort((a, b) => a.path.localeCompare(b.path));
  const out: PlaybackProgressOverlaySampleRow[] = [];
  for (const ep of episodes) {
    if (out.length >= limit) break;
    const rel = normalizeLibraryCatalogRelPath(ep.path) || ep.path;
    const k = playbackProgressKey(ep.root, rel);
    const row = byKey.get(k) ?? null;
    const completed = row?.completed === true;
    out.push({
      catalogPath: rel,
      root: ep.root,
      progressRow: row,
      completed,
      matchReason: row ? "catalog_key" : "missing_progress_row",
    });
  }
  return out;
}
