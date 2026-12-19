import { metadataCacheDelete } from "./metadata-cache.js";
import {
  mergeCatalogItemPatch,
  patchCatalogItemsByPath,
  readCatalogPayloadFromDisk,
  yieldCatalogPumpForUserPatch,
  type CatalogItem,
  type CatalogPayload,
} from "./library-catalog.js";
import {
  normalizeLibraryCatalogRelPath,
  libraryMetadataCacheKey,
} from "./library-catalog-path.js";
import type { LibraryRootEntry } from "./library-config.js";

function stemFileName(fileName: string): string {
  return fileName
    .replace(/\.[^.]+$/, "")
    .replace(/[._]+/g, " ")
    .trim();
}

/** Patch that clears resolver metadata while keeping path, category, and content stamp. */
export function buildMetadataFlushPatch(existing: CatalogItem): CatalogItem {
  const title = stemFileName(existing.fileName) || existing.fileName;
  const patch: CatalogItem = {
    root: existing.root,
    path: existing.path,
    category: existing.category,
    fileName: existing.fileName,
    title,
    posterUrl: null,
    overview: null,
    kind: existing.category,
    unmatched: true,
    source: "local",
    contentStamp: existing.contentStamp ?? null,
    posterLocalKey: null,
    backdropLocalKey: null,
    durationSec: null,
    trackNumber: null,
    seasonPosters: null,
    tvShowTitle: null,
    seasonNumber: null,
    episodeNumber: null,
    episodeTitle: null,
    artist: null,
    album: null,
    musicArtistMbid: null,
    artistPortraitLocalKey: null,
    musicRecordingMbid: null,
    musicReleaseMbid: null,
    musicReleaseDate: null,
    imvdbVideoId: null,
    pathArtist: null,
    pathAlbum: null,
    genre: null,
    tmdbId: null,
    tmdbCollectionId: null,
    tmdbCollectionName: null,
    year: null,
    releaseDate: null,
    backdropUrl: null,
    logoUrl: null,
    logoLocalKey: null,
    runtime: null,
    voteAverage: null,
    voteCount: null,
    contentRating: null,
    tagline: null,
    genreNames: null,
    topCast: null,
    directors: null,
    writers: null,
    studios: null,
    keywords: null,
    imdbId: null,
    firstAirDate: null,
    episodeOverview: null,
    episodeStillUrl: null,
    episodeStillLocalKey: null,
    episodeAirDate: null,
    musicEnrichment: null,
  };
  if (existing.pinnedMusicVideo != null) {
    patch.pinnedMusicVideo = existing.pinnedMusicVideo;
  }
  if (existing.fileExtension != null) {
    patch.fileExtension = existing.fileExtension;
  }
  return mergeCatalogItemPatch(existing, patch);
}

/**
 * Delete on-disk metadata cache entries and reset catalog rows to unmatched/local state.
 * Does not walk SMB — use incremental reconcile to pick up external renames.
 */
export async function flushMetadataCacheForPaths(
  entry: LibraryRootEntry,
  pathsRaw: string[]
): Promise<CatalogPayload | null> {
  const norms = [
    ...new Set(
      pathsRaw.map((p) => normalizeLibraryCatalogRelPath(p)).filter(Boolean)
    ),
  ];
  if (norms.length === 0) return null;

  const payload = await readCatalogPayloadFromDisk();
  if (!payload) return null;

  const updates: Array<{ root: number; path: string; item: CatalogItem }> = [];
  for (const normRel of norms) {
    await metadataCacheDelete(libraryMetadataCacheKey(entry.id, normRel));
    const existing = payload.items.find(
      (it) =>
        it.root === entry.id &&
        normalizeLibraryCatalogRelPath(it.path) === normRel
    );
    if (!existing) continue;
    updates.push({
      root: entry.id,
      path: normRel,
      item: buildMetadataFlushPatch(existing),
    });
  }
  if (updates.length === 0) return null;

  await yieldCatalogPumpForUserPatch();
  return patchCatalogItemsByPath(updates);
}
