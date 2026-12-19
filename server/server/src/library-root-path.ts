import type { LibraryRootEntry } from "./library-root.js";

/** Base path for a local or SSH (remote POSIX) library root. */
export function libraryRootBasePath(entry: LibraryRootEntry): string {
  if (entry.backend === "local") return entry.localBasePath;
  return entry.remoteBasePath;
}

export function libraryRootIsFilesystem(
  entry: LibraryRootEntry
): entry is Extract<LibraryRootEntry, { backend: "local" | "ssh" }> {
  return entry.backend === "local" || entry.backend === "ssh";
}

export function libraryRootIsSsh(
  entry: LibraryRootEntry
): entry is Extract<LibraryRootEntry, { backend: "ssh" }> {
  return entry.backend === "ssh";
}
