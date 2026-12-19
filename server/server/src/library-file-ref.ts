import type { LibraryRootEntry } from "./library-root.js";
import { localLibraryPathToAbsolute } from "./local-library-path.js";

export type LibraryFileRef =
  | { backend: "local"; absolutePath: string }
  | { backend: "ssh"; remotePath: string };

export function libraryPathToFileRef(
  entry: LibraryRootEntry,
  rel: string
): LibraryFileRef {
  if (entry.backend === "local") {
    return {
      backend: "local",
      absolutePath: localLibraryPathToAbsolute(entry.localBasePath, rel),
    };
  }
  return {
    backend: "ssh",
    remotePath: localLibraryPathToAbsolute(entry.remoteBasePath, rel),
  };
}

/** Directory to list for catalog walk at [relDir] (trailing rel segments, not necessarily existing). */
export function libraryPathToListRef(
  entry: LibraryRootEntry,
  relDir: string
): LibraryFileRef {
  return libraryPathToFileRef(entry, relDir);
}
