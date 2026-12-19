import type { LibraryRootEntry } from "./library-config.js";
import type { CatalogItem } from "./library-catalog.js";
import type { LibraryStoragePool } from "./library-storage-pool.js";
import {
  backfillCategoryPictureBounds,
  pictureBoundsEnabled,
} from "./library-video-picture-bounds.js";

export function isIdlePictureBoundsEnabled(): boolean {
  return (process.env.PICTURE_BOUNDS_ON_IDLE ?? "").trim() === "1";
}

export function idlePictureBoundsMaxPerPass(): number {
  const raw = (process.env.PICTURE_BOUNDS_IDLE_MAX_PER_PASS ?? "5").trim();
  const n = Math.floor(Number(raw));
  if (!Number.isFinite(n) || n <= 0) return 5;
  return Math.min(n, 50);
}

/** Background reconcile hook: probe picture bounds for up to N widescreen video rows. */
export async function runIdlePictureBoundsPass(
  storage: LibraryStoragePool,
  roots: LibraryRootEntry[],
  candidates: CatalogItem[]
): Promise<number> {
  if (!pictureBoundsEnabled() || !isIdlePictureBoundsEnabled()) return 0;

  const videoRows = candidates.filter(
    (it) =>
      (it.category === "movie" || it.category === "tv") &&
      !it.pictureBoundsProbedAt
  );
  if (videoRows.length === 0) return 0;

  const max = idlePictureBoundsMaxPerPass();
  const slice = videoRows.slice(0, max);
  let probed = 0;

  for (const cat of ["movie", "tv"] as const) {
    const catRows = slice.filter((it) => it.category === cat);
    if (catRows.length === 0) continue;
    probed += await backfillCategoryPictureBounds(
      storage,
      roots,
      cat,
      catRows
    );
  }

  if (probed > 0) {
    console.log(
      `[Home Cinema] idle picture bounds: ${probed} video row(s) updated.`
    );
  }
  return probed;
}
