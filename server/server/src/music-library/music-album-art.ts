import path from "node:path";
import { buildLibraryFileProbeHttpUrl } from "../audio-tags-ffprobe.js";
import { ensurePosterCachedFromLibraryFile } from "../poster-cache.js";
import type { LibraryStoragePool } from "../library-storage-pool.js";
import type { LibraryRootEntry } from "../library-config.js";
import { libraryPathToTargetEntry } from "../library-entry-path.js";

function looksLikeImageFileName(name: string): boolean {
  const n = name.trim().toLowerCase();
  return (
    n.endsWith(".jpg") ||
    n.endsWith(".jpeg") ||
    n.endsWith(".png") ||
    n.endsWith(".webp")
  );
}

function albumArtScore(name: string): number {
  const n = name.trim().toLowerCase();
  const base = n.replace(/\.[^.]+$/, "");
  if (!base) return 0;
  if (base === "cover" || base === "folder" || base === "front") return 100;
  if (base.startsWith("cover")) return 95;
  if (base.includes("folder")) return 92;
  if (base.includes("front")) return 90;
  if (base.includes("artwork") || base.includes("album")) return 80;
  return 50;
}

export type AlbumFolderArt = { url: string; artRel: string };

export async function tryFindAlbumFolderArt(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  rel: string
): Promise<AlbumFolderArt | null> {
  const dirRel = path.dirname(rel.replace(/\\/g, "/")).replace(/\\/g, "/");
  if (!dirRel || dirRel === "." || dirRel === "/") return null;
  let list: { name: string; isFile?: boolean }[];
  try {
    list = await storage.listDirectory(libraryPathToTargetEntry(entry, dirRel));
  } catch {
    return null;
  }
  const images = list
    .map((e) => String((e as { name?: string }).name ?? "").trim())
    .filter((n) => n.length >= 3 && looksLikeImageFileName(n));
  if (!images.length) return null;
  images.sort((a, b) => albumArtScore(b) - albumArtScore(a));
  const pick = images[0]!;
  const artRel = `${dirRel.replace(/\/+$/, "")}/${pick}`.replace(/\/{2,}/g, "/");
  const url = buildLibraryFileProbeHttpUrl(entry.id, artRel);
  if (!url) return null;
  return { url, artRel };
}

export async function cacheAlbumFolderArtLocalKey(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  folderArt: AlbumFolderArt | null
): Promise<string | null> {
  if (!folderArt) return null;
  return ensurePosterCachedFromLibraryFile(storage, entry, folderArt.artRel);
}
