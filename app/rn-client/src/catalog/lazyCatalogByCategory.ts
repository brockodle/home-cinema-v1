/**
 * Flutter music/videos path: page catalog from disk, filter client-side when needed.
 * `/api/library/browse` only supports movie|tv — never use it for music / music_video.
 *
 * Artist screens pass `artist` so the server filters before paging (Artist > Album > track).
 */

import { getHomeCinemaClient } from '../api/homeCinemaClient';
import { musicArtistKeyFromItem } from './musicLibraryPath';

export type CatalogItem = Record<string, unknown>;

export function isImvdbMusicVideoRow(e: CatalogItem): boolean {
  if (e.pinnedMusicVideo === true) return true;
  const src = String(e.source ?? '').toLowerCase();
  const k = String(e.kind ?? '').toLowerCase();
  return src === 'imvdb' || k === 'music_video';
}

export function catalogItemMatchesCategory(
  e: CatalogItem,
  cat: 'music' | 'music_video'
): boolean {
  const c = String(e.category ?? '').toLowerCase();
  if (cat === 'music_video') {
    return c === 'music_video' || isImvdbMusicVideoRow(e);
  }
  if (isImvdbMusicVideoRow(e)) return false;
  return c === 'music';
}

type CacheEntry = {
  items: CatalogItem[];
  loadedAt: number;
};

const categoryCache = new Map<string, CacheEntry>();
const CACHE_TTL_MS = 60_000;

/** Drop in-memory music/video pages (call after catalog refresh). */
export function invalidateCatalogCategoryCache(
  cat?: 'music' | 'music_video'
): void {
  if (cat) categoryCache.delete(cat);
  else categoryCache.clear();
}

/**
 * Lazy-load catalog pages until category rows are collected (or catalog exhausted).
 * Results are cached briefly so returning to Music / Videos does not re-walk every page.
 */
export async function loadCatalogItemsByCategory(
  cat: 'music' | 'music_video',
  opts?: { pageSize?: number; maxPages?: number; alsoKeep?: 'music' | 'music_video'; force?: boolean }
): Promise<CatalogItem[]> {
  const cacheKey = cat;
  if (!opts?.force) {
    const hit = categoryCache.get(cacheKey);
    if (hit && Date.now() - hit.loadedAt < CACHE_TTL_MS) {
      return hit.items;
    }
  }

  const client = getHomeCinemaClient();
  const pageSize = opts?.pageSize ?? 500;
  const maxPages = opts?.maxPages ?? 40;
  const out: CatalogItem[] = [];
  let offset = 0;

  for (let page = 0; page < maxPages; page++) {
    const raw = await client.libraryCatalogPage({
      offset,
      limit: pageSize,
      category: cat,
    });
    const items = Array.isArray(raw.items) ? (raw.items as CatalogItem[]) : [];
    for (const it of items) {
      if (catalogItemMatchesCategory(it, cat)) out.push(it);
      else if (opts?.alsoKeep && catalogItemMatchesCategory(it, opts.alsoKeep)) {
        out.push(it);
      }
    }
    const hasMore = raw.hasMore === true;
    offset += items.length;
    if (!hasMore || items.length === 0) break;
  }

  categoryCache.set(cacheKey, { items: out, loadedAt: Date.now() });
  return out;
}

/**
 * Tracks for one folder artist (Artist > Albums > tracks). Server filters by pathArtist
 * when supported; we always re-check the artist key so older servers stay correct.
 */
export async function loadMusicTracksForArtist(
  artistName: string,
  opts?: { pageSize?: number; maxPages?: number }
): Promise<CatalogItem[]> {
  const client = getHomeCinemaClient();
  const pageSize = opts?.pageSize ?? 500;
  const maxPages = opts?.maxPages ?? 40;
  const out: CatalogItem[] = [];
  let offset = 0;
  const artist = artistName.trim();
  if (!artist) return out;

  for (let page = 0; page < maxPages; page++) {
    const raw = await client.libraryCatalogPage({
      offset,
      limit: pageSize,
      category: 'music',
      artist,
    });
    const items = Array.isArray(raw.items) ? (raw.items as CatalogItem[]) : [];
    for (const it of items) {
      if (!catalogItemMatchesCategory(it, 'music')) continue;
      if (musicArtistKeyFromItem(it) !== artist) continue;
      out.push(it);
    }
    const hasMore = raw.hasMore === true;
    offset += items.length;
    if (!hasMore || items.length === 0) break;
  }
  return out;
}
