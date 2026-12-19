import type { LibraryRootEntry } from "./library-root.js";
import { libraryRootBasePath } from "./library-root-path.js";
import { normalizeLibraryCatalogRelPath } from "./library-catalog-path.js";

/** Absolute NAS path for a catalog row (SSH/local base + relative path). */
export function catalogPhysicalPath(
  entry: LibraryRootEntry,
  relPath: string
): string {
  const base = libraryRootBasePath(entry).replace(/\\/g, "/").replace(/\/+$/, "");
  const rel = normalizeLibraryCatalogRelPath(relPath).replace(/^\/+/, "");
  if (!base) return rel;
  return rel ? `${base}/${rel}` : base;
}
