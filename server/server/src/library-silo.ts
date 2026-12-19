/**
 * Plex-style media silos: optional strict routing so Movies / TV Shows / Music
 * tabs only contain files from matching folder segments. Orchestrates with the Library catalog scan.
 */

import type { LibraryRootEntry } from "./library-config.js";
import { libraryRootBasePath } from "./library-root-path.js";
import {
  pathHasMoviesFolder,
  pathHasMusicFolder,
  pathHasMusicVideosFolder,
  pathHasMusicVideosFolderInLibraryBase,
  pathHasTvShowsFolder,
  pathLikelyTvLibraryRoot,
} from "./library-path-hints.js";
import {
  isAudioFile,
  isVideoFile,
  parseMovieFolderOrFileName,
} from "./parse-media-name.js";
import {
  configuredMusicVideoLibraryScanEnabled,
  configuredMusicVideoLibrarySmbScanEnabled,
} from "./library-music-video-env.js";

function libraryBasePathForHints(entry: LibraryRootEntry): string {
  return libraryRootBasePath(entry);
}

export type CatalogSilo = "movie" | "tv" | "music" | "music_video" | "skip";

/** `smb://host/share/Music` (no trailing slash) still counts as the music library root. */
function smbUrlDeclaresMusicPath(urlDecodedLower: string): boolean {
  const u = urlDecodedLower.trim();
  if (u.includes("/music/")) return true;
  return /\/music\/?(?:$|[?#])/i.test(u);
}

/** When true: video only if under `Movies` or `TV Shows`; audio only under `Music` (or `/music/` in path). */
export function strictMediaSilosEnabled(): boolean {
  return (process.env.SMB_STRICT_MEDIA_SILOS ?? "").trim() === "1";
}

/**
 * Classify a file for the catalog. `skip` drops it from all tabs (strict silo, or non-media).
 */
export function assignSiloCategory(
  entry: LibraryRootEntry,
  relPath: string,
  fileName: string
): CatalogSilo {
  const r = relPath.toLowerCase().replace(/\\/g, "/");
  const u = decodeURIComponent(entry.url).toLowerCase();

  if (isAudioFile(fileName)) {
    /**
     * Music tab must only index audio under a music library path (`Music/`, `Music(FLAC)/`, …),
     * SMB URLs that end in `/music`, paths containing `/music/`, or a root explicitly tagged
     * `libraryCategory: "music"`. Otherwise audio next to TV (theme rips, `.m4a` in season
     * folders) was misclassified as music and grouped by show-folder names.
     */
    const underMusicTree =
      pathHasMusicFolder(relPath) ||
      smbUrlDeclaresMusicPath(u) ||
      r.includes("/music/");
    if (strictMediaSilosEnabled()) {
      if (underMusicTree) {
        return "music";
      }
      /* Root is already the music library (no `Music/` segment under this mount). */
      if (entry.libraryCategory === "music") return "music";
      return "skip";
    }
    if (underMusicTree || entry.libraryCategory === "music") {
      return "music";
    }
    return "skip";
  }

  if (!isVideoFile(fileName)) return "skip";

  if (strictMediaSilosEnabled()) {
    if (entry.libraryCategory === "music_video") return "music_video";
    if (!configuredMusicVideoLibraryScanEnabled()) {
      if (pathHasMusicVideosFolder(relPath)) return "music_video";
      if (pathHasMusicVideosFolderInLibraryBase(libraryBasePathForHints(entry))) {
        return "music_video";
      }
    }
    if (pathHasTvShowsFolder(relPath)) return "tv";
    if (pathHasMoviesFolder(relPath)) return "movie";
    /**
     * Many installs point each root at a share or mount that **is** the silo
     * (`/mnt/nas/tv/Show/…` with no `TV Shows/` segment). Honor `libraryCategory`
     * from `SMB_LIBRARY_ROOTS` / `MEDIA_PATH_MAP_JSON` the same way non-strict mode does.
     */
    if (entry.libraryCategory === "tv") return "tv";
    if (entry.libraryCategory === "movie") {
      const hint = parseMovieFolderOrFileName(fileName);
      if (hint.kind === "tv") return "tv";
      return "movie";
    }
    return "skip";
  }

  if (pathHasTvShowsFolder(relPath) || pathLikelyTvLibraryRoot(relPath)) {
    return "tv";
  }
  if (!configuredMusicVideoLibraryScanEnabled()) {
    if (pathHasMusicVideosFolder(relPath)) return "music_video";
    if (pathHasMusicVideosFolderInLibraryBase(libraryBasePathForHints(entry))) {
      return "music_video";
    }
  }
  if (pathHasMoviesFolder(relPath)) return "movie";
  if (pathHasMusicFolder(relPath) || smbUrlDeclaresMusicPath(u) || r.includes("/music/")) {
    return "skip";
  }

  if (entry.libraryCategory === "music_video") return "music_video";

  // Filename / folder pattern beats root `libraryCategory`: mixed trees often
  // share one smb:// root tagged `movie` while still holding TV episode files.
  const hint = parseMovieFolderOrFileName(fileName);
  if (hint.kind === "tv") return "tv";

  if (entry.libraryCategory === "tv") return "tv";
  if (entry.libraryCategory === "movie") return "movie";
  return "movie";
}

/** TV filename/folder heuristics in metadata (matches silo when strict). */
export function isTvMetadataContext(
  entry: LibraryRootEntry,
  relPath: string
): boolean {
  if (strictMediaSilosEnabled()) {
    return (
      pathHasTvShowsFolder(relPath) || entry.libraryCategory === "tv"
    );
  }
  return (
    pathHasTvShowsFolder(relPath) ||
    pathLikelyTvLibraryRoot(relPath) ||
    entry.libraryCategory === "tv"
  );
}
