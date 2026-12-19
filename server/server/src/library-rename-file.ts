import path from "node:path";
import type { LibraryStoragePool } from "./library-storage-pool.js";
import type { LibraryRootEntry } from "./library-config.js";
import { libraryPathToTargetEntry } from "./library-entry-path.js";
import {
  readCatalogPayloadFromDisk,
  type CatalogPayload,
} from "./library-catalog.js";
import {
  normalizeLibraryCatalogRelPath,
} from "./library-catalog-path.js";
import { migrateCatalogPathWithoutStorageRename } from "./library-external-rename.js";
import { formatUnknownError } from "./format-unknown-error.js";

const INVALID_NAME_RE = /[/\\:\*\?"<>\|]/;

function validateNewBasename(name: string): string {
  const t = name.trim();
  if (!t || t === "." || t === "..") {
    throw new Error("invalid_new_file_name");
  }
  if (INVALID_NAME_RE.test(t) || t.includes("..")) {
    throw new Error("invalid_new_file_name_chars");
  }
  return t;
}

/**
 * Rename one media file on the share; migrate metadata cache + playback row + catalog row.
 */
export async function renameLibraryMediaFile(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  oldRelRaw: string,
  newFileNameRaw: string
): Promise<CatalogPayload | null> {
  const oldRel = normalizeLibraryCatalogRelPath(oldRelRaw);
  if (!oldRel) {
    throw new Error("missing_path");
  }
  const newBase = validateNewBasename(newFileNameRaw);
  const parent = path.posix.dirname(oldRel);
  const newRel =
    parent === "." || parent === ""
      ? normalizeLibraryCatalogRelPath(newBase)
      : normalizeLibraryCatalogRelPath(`${parent}/${newBase}`);

  if (newRel === oldRel) {
    const snap = await readCatalogPayloadFromDisk();
    if (snap) return snap;
    throw new Error("rename_noop");
  }

  const oldTarget = libraryPathToTargetEntry(entry, oldRel);
  const newTarget = libraryPathToTargetEntry(entry, newRel);

  try {
    await storage.renameEntry(oldTarget, newTarget);
  } catch (e) {
    throw new Error(`smb_rename_failed: ${formatUnknownError(e)}`);
  }

  return migrateCatalogPathWithoutStorageRename(
    entry.id,
    oldRel,
    newRel,
    newBase
  );
}
