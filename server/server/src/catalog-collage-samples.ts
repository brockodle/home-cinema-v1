import type { CatalogItem } from "./library-catalog.js";
import { catalogTvShowGroupingKey } from "./library-path-hints.js";

export type CollageSampleItem = {
  root: number;
  path: string;
  category: string;
  title: string | null;
  posterLocalKey: string | null;
  posterUrl: string | null;
  backdropLocalKey: string | null;
  ingestedAt: string | null;
  /** Music: album display name when grouped. */
  album?: string | null;
  /** TV: show title when grouped. */
  tvShowTitle?: string | null;
};

function catalogItemHasPoster(item: CatalogItem): boolean {
  const local = (item.posterLocalKey ?? "").trim();
  const remote = (item.posterUrl ?? "").trim();
  return (
    local.length > 0 ||
    /^https?:\/\//i.test(remote)
  );
}

export function compareCatalogIngested(a: CatalogItem, b: CatalogItem): number {
  const aAt = (a.ingestedAt ?? "").trim();
  const bAt = (b.ingestedAt ?? "").trim();
  if (aAt && bAt) return bAt.localeCompare(aAt);
  if (aAt) return -1;
  if (bAt) return 1;
  const aPath = (a.path ?? "").replace(/\\/g, "/");
  const bPath = (b.path ?? "").replace(/\\/g, "/");
  return bPath.localeCompare(aPath);
}

function newestIngestedItem(items: CatalogItem[]): CatalogItem | null {
  if (items.length === 0) return null;
  const sorted = [...items].sort(compareCatalogIngested);
  return sorted[0] ?? null;
}

function bestPosterItem(items: CatalogItem[]): CatalogItem | null {
  const withPoster = items.filter(catalogItemHasPoster);
  if (withPoster.length === 0) return null;
  withPoster.sort(compareCatalogIngested);
  return withPoster[0] ?? null;
}

function musicAlbumGroupingKey(item: CatalogItem): string {
  const artist =
    (item.pathArtist ?? "").trim() ||
    (typeof item.artist === "string" ? item.artist.trim() : "") ||
    "Unknown artist";
  const album =
    (item.pathAlbum ?? "").trim() ||
    (typeof item.album === "string" ? item.album.trim() : "") ||
    "Unknown album";
  return `${artist.toLowerCase()}::${album.toLowerCase()}`;
}

function toSample(it: CatalogItem, extras?: Partial<CollageSampleItem>): CollageSampleItem {
  return {
    root: it.root,
    path: it.path,
    category: String(it.category ?? ""),
    title: (it.title ?? it.tvShowTitle ?? null) as string | null,
    posterLocalKey: it.posterLocalKey ?? null,
    posterUrl: it.posterUrl ?? null,
    backdropLocalKey: it.backdropLocalKey ?? null,
    ingestedAt: it.ingestedAt ?? null,
    ...extras,
  };
}

/** Poster-bearing rows for a category, newest ingestedAt first. */
export function recentPosterItemsForCategory(
  items: Iterable<CatalogItem>,
  category: string,
  limit = 4
): CatalogItem[] {
  const cat = category.toLowerCase();
  const rows = [...items]
    .filter((it) => String(it.category ?? "").toLowerCase() === cat)
    .filter(catalogItemHasPoster)
    .sort(compareCatalogIngested);
  return rows.length <= limit ? rows : rows.slice(0, limit);
}

/** One poster per distinct TV show, ordered by newest episode ingestedAt. */
export function recentTvShowCollageItems(
  items: Iterable<CatalogItem>,
  limit = 4
): CatalogItem[] {
  const byShow = new Map<string, CatalogItem[]>();
  for (const row of items) {
    if (String(row.category ?? "").toLowerCase() !== "tv") continue;
    const key = catalogTvShowGroupingKey(row);
    const list = byShow.get(key);
    if (list) list.push(row);
    else byShow.set(key, [row]);
  }

  const groups = [...byShow.entries()].sort((a, b) => {
    const aNew = newestIngestedItem(a[1]);
    const bNew = newestIngestedItem(b[1]);
    if (!aNew && !bNew) return a[0].localeCompare(b[0]);
    if (!aNew) return 1;
    if (!bNew) return -1;
    return compareCatalogIngested(aNew, bNew);
  });

  const out: CatalogItem[] = [];
  for (const [, tracks] of groups) {
    const rep = bestPosterItem(tracks);
    if (rep) out.push(rep);
    if (out.length >= limit) break;
  }
  return out;
}

/**
 * One cover per distinct album (artist+album), newest ingestedAt first.
 * Uses track posterLocalKey / posterUrl as the album cover.
 */
export function recentMusicAlbumCollageItems(
  items: Iterable<CatalogItem>,
  limit = 4
): CatalogItem[] {
  const byAlbum = new Map<string, CatalogItem[]>();
  for (const row of items) {
    if (String(row.category ?? "").toLowerCase() !== "music") continue;
    const key = musicAlbumGroupingKey(row);
    const list = byAlbum.get(key);
    if (list) list.push(row);
    else byAlbum.set(key, [row]);
  }

  const groups = [...byAlbum.entries()].sort((a, b) => {
    const aNew = newestIngestedItem(a[1]);
    const bNew = newestIngestedItem(b[1]);
    if (!aNew && !bNew) return a[0].localeCompare(b[0]);
    if (!aNew) return 1;
    if (!bNew) return -1;
    return compareCatalogIngested(aNew, bNew);
  });

  const out: CatalogItem[] = [];
  for (const [, tracks] of groups) {
    const rep = bestPosterItem(tracks) ?? newestIngestedItem(tracks);
    if (rep && catalogItemHasPoster(rep)) out.push(rep);
    if (out.length >= limit) break;
  }
  return out;
}

/**
 * Home collection mosaics: recent + category-aware grouping
 * (TV shows, music albums; movies / music videos by ingestedAt).
 */
export function pickCollageSamples(
  allItems: CatalogItem[],
  category: string,
  limit = 4
): { items: CollageSampleItem[]; matchingCount: number } {
  const cat = category.trim().toLowerCase();
  const matching = allItems.filter(
    (it) => String(it.category ?? "").toLowerCase() === cat
  );

  let picked: CatalogItem[] = [];
  switch (cat) {
    case "tv":
      picked = recentTvShowCollageItems(matching, limit);
      break;
    case "music":
      picked = recentMusicAlbumCollageItems(matching, limit);
      break;
    default:
      picked = recentPosterItemsForCategory(matching, cat, limit);
      break;
  }

  // Pad with non-poster rows only for simple categories (not grouped).
  if (picked.length < limit && cat !== "tv" && cat !== "music") {
    const have = new Set(picked.map((p) => `${p.root}:${p.path}`));
    const sorted = [...matching].sort(compareCatalogIngested);
    for (const it of sorted) {
      const k = `${it.root}:${it.path}`;
      if (have.has(k)) continue;
      picked.push(it);
      have.add(k);
      if (picked.length >= limit) break;
    }
  }

  const items = picked.map((it) => {
    if (cat === "tv") {
      return toSample(it, {
        title: catalogTvShowGroupingKey(it),
        tvShowTitle: catalogTvShowGroupingKey(it),
      });
    }
    if (cat === "music") {
      const album =
        (it.pathAlbum ?? "").trim() ||
        (typeof it.album === "string" ? it.album.trim() : "") ||
        null;
      return toSample(it, {
        title: album ?? it.title ?? null,
        album,
      });
    }
    return toSample(it);
  });

  return { items, matchingCount: matching.length };
}
