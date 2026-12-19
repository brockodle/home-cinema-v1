import { metadataCacheDelete } from "./metadata-cache.js";
import { deletePlaybackProgress } from "./playback-progress.js";
import type { LibraryStoragePool } from "./library-storage-pool.js";
import type { LibraryRootEntry } from "./library-config.js";
import { libraryPathToTargetEntry } from "./library-entry-path.js";
import {
  readCatalogPayloadFromDisk,
  removeCatalogItemsByPaths,
  type CatalogPayload,
} from "./library-catalog.js";
import {
  normalizeLibraryCatalogRelPath,
  libraryMetadataCacheKey,
} from "./library-catalog-path.js";
import { formatUnknownError } from "./format-unknown-error.js";
import { isStorageMissingError } from "./storage-missing-error.js";

async function storageFileExists(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  rel: string
): Promise<boolean> {
  try {
    await storage.stat(libraryPathToTargetEntry(entry, rel));
    return true;
  } catch {
    return false;
  }
}

/**
 * Deletes one media file on the SMB share and removes its metadata cache,
 * playback progress row, and catalog entry.
 *
 * When the file is already missing on disk (orphan catalog row), NAS delete is
 * skipped and catalog/metadata cleanup still succeeds.
 */
export async function deleteLibraryMediaFile(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  relRaw: string,
  opts?: { catalogOnly?: boolean }
): Promise<CatalogPayload | null> {
  const oldRel = normalizeLibraryCatalogRelPath(relRaw);
  if (!oldRel) {
    throw new Error("missing_path");
  }
  const snap = await readCatalogPayloadFromDisk();
  const exists = snap?.items.some(
    (it) => it.root === entry.id && normalizeLibraryCatalogRelPath(it.path) === oldRel
  );
  if (!exists) {
    throw new Error("catalog_delete_no_matching_row");
  }

  const skipStorageDelete = opts?.catalogOnly === true;
  let fileOnDisk = false;
  if (!skipStorageDelete) {
    fileOnDisk = await storageFileExists(storage, entry, oldRel);
  }
  if (fileOnDisk) {
    const oldTarget = libraryPathToTargetEntry(entry, oldRel);
    try {
      await storage.removeFile(oldTarget);
    } catch (e) {
      if (!isStorageMissingError(e)) {
        throw new Error(`storage_delete_failed: ${formatUnknownError(e)}`);
      }
    }
  }

  const oldKey = libraryMetadataCacheKey(entry.id, oldRel);
  await metadataCacheDelete(oldKey);
  await deletePlaybackProgress(entry.id, oldRel);

  return removeCatalogItemsByPaths([{ root: entry.id, path: oldRel }]);
}
