import type { LibraryCategoryHint } from "./media-paths.js";

/** One configured library root (local directory or SSH/SFTP remote path). */
export type LibraryRootEntry =
  | {
      id: number;
      label: string;
      /** `file://…` for display / API roots list. */
      url: string;
      libraryCategory?: LibraryCategoryHint;
      backend: "local";
      /** Absolute directory on disk (no trailing slash). */
      localBasePath: string;
    }
  | {
      id: number;
      label: string;
      /** `ssh://host/path` for display / API roots list. */
      url: string;
      libraryCategory?: LibraryCategoryHint;
      backend: "ssh";
      /** Absolute path on the remote NAS (POSIX, no trailing slash). */
      remoteBasePath: string;
    };

export function libraryRootIsLocal(
  entry: LibraryRootEntry
): entry is Extract<LibraryRootEntry, { backend: "local" }> {
  return entry.backend === "local";
}

export function libraryRootIsSsh(
  entry: LibraryRootEntry
): entry is Extract<LibraryRootEntry, { backend: "ssh" }> {
  return entry.backend === "ssh";
}
