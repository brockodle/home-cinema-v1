import type { LibraryRootEntry } from "./library-root.js";
import {
  libraryPathToFileRef,
  type LibraryFileRef,
} from "./library-file-ref.js";

export type { LibraryFileRef };

/** Catalog / streaming file reference for [entry] + relative [rel]. */
export function libraryPathToTargetEntry(
  entry: LibraryRootEntry,
  rel: string
): LibraryFileRef {
  return libraryPathToFileRef(entry, rel);
}
