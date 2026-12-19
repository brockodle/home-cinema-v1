import path from "node:path";
import {
  pathHasMusicVideosFolder,
  pathSegmentIsMusicVideoSilo,
} from "./library-path-hints.js";
import {
  normalizeLibraryCatalogRelPath,
  libraryMetadataCacheKey,
} from "./library-catalog-path.js";
import type { LibraryRootEntry } from "./library-config.js";
import { libraryRootBasePath } from "./library-root-path.js";
import { localLibraryPathToAbsolute } from "./local-library-path.js";
import { posixJoinWithinShare } from "./library-path-utils.js";
import type { LibraryStoragePool } from "./library-storage-pool.js";
import {
  libraryPathToTargetEntry,
  type LibraryFileRef,
} from "./library-entry-path.js";
import { metadataCacheDelete, metadataCacheGet, metadataCacheSet } from "./metadata-cache.js";
import { renamePlaybackProgressPath } from "./playback-progress.js";
import { formatUnknownError } from "./format-unknown-error.js";
import { patchCatalogItemRename } from "./library-catalog.js";

/** SMB folder created beside the library root’s parent (e.g. next to `Movies/`). */
export const MUSIC_VIDEOS_LIBRARY_FOLDER_NAME = "Music Videos";

function normalizedLibraryBase(entry: LibraryRootEntry): string {
  return libraryRootBasePath(entry).replace(/\/+$/, "") || "/";
}

function sourceAbsolutePathOnShare(
  entry: LibraryRootEntry,
  normRel: string
): string {
  if (entry.backend === "local") {
    return localLibraryPathToAbsolute(entry.localBasePath, normRel);
  }
  const bp = normalizedLibraryBase(entry);
  const rel = normalizeLibraryCatalogRelPath(normRel);
  return path.posix.normalize(posixJoinWithinShare(bp, rel));
}

function absolutePathToFileRef(
  entry: LibraryRootEntry,
  absolutePath: string
): LibraryFileRef {
  if (entry.backend === "local") {
    return { backend: "local", absolutePath: path.resolve(absolutePath) };
  }
  return {
    backend: "ssh",
    remotePath: absolutePath.replace(/\\/g, "/"),
  };
}

/**
 * Catalog-relative path and absolute share path for `Music Videos/<fileBaseName>`.
 *
 * - **Dedicated silo root** (e.g. `…/Movies`, `…/TV Shows`, or `libraryCategory` movie/tv/music):
 *   `Music Videos/` is created **next to** that folder (same parent), e.g. `/Video/Music Videos`
 *   beside `/Video/Movies`.
 * - **Container root** (e.g. whole `…/Video` with no silo hint): `Music Videos/` is **inside**
 *   the configured root so moves stay under the same tree (`/Video/Music Videos/…`), avoiding
 *   share-root paths like `/Music Videos/…` that do not exist next to `…/Video/Queen's…/file`.
 */
export function computeMusicVideoSiloDestination(
  entry: LibraryRootEntry,
  _normRel: string,
  fileBaseName: string
): { newCatalogRel: string; destAbsolutePath: string } {
  const bp = normalizedLibraryBase(entry);
  const trimmed = bp.replace(/\/+$/, "") || "/";
  const leaf = trimmed === "/" ? "" : path.posix.basename(trimmed);
  const leafLc = leaf.toLowerCase();
  const isNamedSiloFolder =
    leafLc === "movies" ||
    leafLc === "tv shows" ||
    leafLc === "music";
  const lc = entry.libraryCategory;
  const isDedicatedSiloRoot =
    lc === "movie" ||
    lc === "tv" ||
    lc === "music" ||
    lc === "music_video" ||
    isNamedSiloFolder;

  const parentForMusicVideos = isDedicatedSiloRoot
    ? trimmed === "/" || trimmed === ""
      ? "/"
      : path.posix.dirname(trimmed)
    : trimmed === "/" || trimmed === ""
      ? "/"
      : trimmed;

  const destAbsolutePath = path.posix.normalize(
    path.posix.join(
      parentForMusicVideos,
      MUSIC_VIDEOS_LIBRARY_FOLDER_NAME,
      fileBaseName
    )
  );
  const newCatalogRel = normalizeLibraryCatalogRelPath(
    path.posix.relative(bp, destAbsolutePath)
  );
  return { newCatalogRel, destAbsolutePath };
}

async function ensureMusicVideosDirectory(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  musicVideosDirAbs: string
): Promise<void> {
  const parentAbs =
    entry.backend === "local"
      ? path.dirname(musicVideosDirAbs)
      : path.posix.dirname(musicVideosDirAbs);
  const parentRef = absolutePathToFileRef(entry, parentAbs);
  let entries: { name: string; isDirectory: boolean }[];
  try {
    entries = await storage.listDirectory(parentRef);
  } catch (e) {
    throw new Error(
      `music_videos_parent_list_failed:${formatUnknownError(e)}`
    );
  }
  const found = entries.some(
    (e) => e.isDirectory && pathSegmentIsMusicVideoSilo(e.name)
  );
  if (found) return;
  try {
    await storage.mkdirDirectory(
      absolutePathToFileRef(entry, musicVideosDirAbs)
    );
  } catch (e) {
    throw new Error(`music_videos_mkdir_failed:${formatUnknownError(e)}`);
  }
}

async function migrateMetadataCacheAndPlayback(
  rootId: number,
  oldRel: string,
  newRel: string
): Promise<void> {
  const oldKey = libraryMetadataCacheKey(rootId, oldRel);
  const newKey = libraryMetadataCacheKey(rootId, newRel);
  const meta = await metadataCacheGet<Record<string, unknown>>(oldKey);
  if (meta) {
    const next = {
      ...meta,
      smbPath: newRel,
      relPath: newRel,
    };
    await metadataCacheSet(newKey, next);
    await metadataCacheDelete(oldKey);
  }
  await renamePlaybackProgressPath(rootId, oldRel, newRel);
}

/**
 * Moves a video file to `Music Videos/<basename>` next to the library root’s parent
 * when it is not already under a music-video silo path segment. Creates `Music Videos` when missing.
 * @returns the new catalog-relative path (unchanged [normRel] when already under `Music Videos/`).
 */
export async function moveVideoIntoMusicVideosSiblingFolder(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  normRel: string
): Promise<string> {
  const baseName = path.basename(normRel.replace(/\\/g, "/"));
  if (!baseName || baseName === "." || baseName === "..") {
    throw new Error("music_videos_move_invalid_basename");
  }
  if (pathHasMusicVideosFolder(normRel)) {
    return normalizeLibraryCatalogRelPath(normRel);
  }

  const sourceAbs = sourceAbsolutePathOnShare(entry, normRel);
  const oldTarget = libraryPathToTargetEntry(entry, normRel);
  if (oldTarget.backend === "local") {
    if (path.normalize(oldTarget.absolutePath) !== path.normalize(sourceAbs)) {
      throw new Error("music_videos_move_path_mismatch");
    }
  } else if (oldTarget.backend === "ssh") {
    if (path.posix.normalize(oldTarget.remotePath) !== sourceAbs) {
      throw new Error("music_videos_move_path_mismatch");
    }
  } else {
    throw new Error("music_videos_move_path_mismatch");
  }

  const ext = baseName.includes(".") ? baseName.slice(baseName.lastIndexOf(".")) : "";
  const stem = ext ? baseName.slice(0, baseName.length - ext.length) : baseName;

  let finalDestBase = baseName;
  let destAbsolutePath: string;
  let newCatalogRel: string;
  for (let i = 0; ; i++) {
    finalDestBase = i === 0 ? baseName : `${stem} (${i})${ext}`;
    ({ newCatalogRel, destAbsolutePath } = computeMusicVideoSiloDestination(
      entry,
      normRel,
      finalDestBase
    ));
    const probe = absolutePathToFileRef(entry, destAbsolutePath);
    try {
      await storage.stat(probe);
    } catch {
      break;
    }
    if (i >= 99) {
      throw new Error("music_videos_move_unique_name_failed");
    }
  }

  if (path.posix.normalize(destAbsolutePath) === sourceAbs) {
    return normalizeLibraryCatalogRelPath(normRel);
  }

  const mvDirAbs = path.posix.dirname(destAbsolutePath);
  await ensureMusicVideosDirectory(storage, entry, mvDirAbs);

  const newTarget = absolutePathToFileRef(entry, destAbsolutePath);
  try {
    await storage.renameEntry(oldTarget, newTarget);
  } catch (e) {
    throw new Error(`music_videos_rename_failed:${formatUnknownError(e)}`);
  }

  await migrateMetadataCacheAndPlayback(entry.id, normRel, newCatalogRel);
  await patchCatalogItemRename(
    entry.id,
    normRel,
    newCatalogRel,
    finalDestBase
  );
  return newCatalogRel;
}
