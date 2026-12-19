import { pathToFileURL } from "node:url";
import type { LibraryFileRef } from "./library-file-ref.js";

export function localPathToDirectPlayUrl(absolutePath: string): string {
  return pathToFileURL(absolutePath).href;
}

/**
 * Direct-play MRL when the client can open the file without the HTTP proxy.
 * Returns **null** for SSH-backed files (stream via `GET …/library/file` or SFTP).
 */
export function libraryFileRefToDirectPlayUrlOrNull(
  ref: LibraryFileRef
): string | null {
  if (ref.backend === "ssh") return null;
  return localPathToDirectPlayUrl(ref.absolutePath);
}

export function libraryFileRefToDirectPlayUrl(ref: LibraryFileRef): string {
  const url = libraryFileRefToDirectPlayUrlOrNull(ref);
  if (url == null) {
    throw new Error("SSH library files must be streamed via the Home Cinema server");
  }
  return url;
}
