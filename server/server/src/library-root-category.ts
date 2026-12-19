import type { LibraryRootEntry } from "./library-root.js";
import type { SmbLibraryCategoryHint } from "./media-paths.js";
import { libraryRootBasePath } from "./library-root-path.js";
import {
  pathSegmentIsMovieSilo,
  pathSegmentIsMusicSilo,
  pathSegmentIsMusicVideoSilo,
  pathSegmentIsTvShowsSilo,
} from "./library-path-hints.js";

/**
 * Resolved silo for reconcile root filtering when `libraryCategory` is unset on the entry
 * but the mount path clearly opens inside Movies/, TV Shows/, etc.
 */
export function effectiveLibraryCategory(
  entry: LibraryRootEntry
): SmbLibraryCategoryHint | undefined {
  if (entry.libraryCategory) return entry.libraryCategory;
  const base = libraryRootBasePath(entry).replace(/\\/g, "/").replace(/\/+$/, "");
  const segs = base.split("/").filter(Boolean);
  const last = segs[segs.length - 1] ?? "";
  if (pathSegmentIsMovieSilo(last)) return "movie";
  if (pathSegmentIsTvShowsSilo(last)) return "tv";
  if (pathSegmentIsMusicVideoSilo(last)) return "music_video";
  if (pathSegmentIsMusicSilo(last)) return "music";
  const lower = base.toLowerCase();
  if (/(^|\/)movies(\/|$)/.test(lower)) return "movie";
  if (/(^|\/)tv(\s|-)?shows?(\/|$)/.test(lower)) return "tv";
  if (lower.includes("music videos")) return "music_video";
  if (/(^|\/)music(\/|$)/.test(lower)) return "music";
  return undefined;
}
