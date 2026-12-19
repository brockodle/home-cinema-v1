import type { CatalogItem } from "./library-catalog.js";
import { applyMultipartFields } from "./movie-multipart.js";
import { applyReplicaFields } from "./movie-replica-groups.js";

const COLLAGE_CATEGORIES = ["movie", "tv", "music_video", "music"] as const;

function catalogItemHasPoster(it: CatalogItem): boolean {
  return Boolean(
    (it.posterLocalKey ?? "").trim() || (it.posterUrl ?? "").trim()
  );
}

/**
 * Idempotent demo backfill: stamp up to 4 poster-bearing rows per category that
 * lack [ingestedAt], so home collage shelves have sortable recent entries.
 */
export function backfillIngestedAtForCollagePreview(
  items: CatalogItem[]
): CatalogItem[] {
  const stampByKey = new Map<string, string>();
  const now = Date.now();

  for (const category of COLLAGE_CATEGORIES) {
    const candidates = items
      .filter((it) => it.category === category && catalogItemHasPoster(it))
      .filter((it) => !(it.ingestedAt ?? "").trim())
      .sort((a, b) =>
        a.path.localeCompare(b.path, undefined, { sensitivity: "base" })
      )
      .slice(0, 4);

    candidates.forEach((it, index) => {
      stampByKey.set(
        `${it.root}:${it.path}`,
        new Date(now - (index + 1) * 3_600_000).toISOString()
      );
    });
  }

  if (stampByKey.size === 0) return items;

  return items.map((it) => {
    const stamp = stampByKey.get(`${it.root}:${it.path}`);
    if (!stamp) return it;
    return { ...it, ingestedAt: stamp };
  });
}

/** Replica + multipart annotations (filename rules only; no library-specific hardcoding). */
export function applyCatalogDerivedFields(items: CatalogItem[]): CatalogItem[] {
  return backfillIngestedAtForCollagePreview(
    applyMultipartFields(applyReplicaFields(items))
  );
}
