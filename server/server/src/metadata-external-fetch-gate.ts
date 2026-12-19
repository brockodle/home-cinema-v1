import { AsyncLocalStorage } from "node:async_hooks";
import { isCatalogBackgroundPaused } from "./catalog-background-pause.js";

/**
 * When [isCatalogBackgroundPaused] is true, TMDB/TVDB/IMVDb/MusicBrainz HTTP is blocked
 * unless the current async stack was started inside [runWithMetadataExternalFetchAllowed]
 * (library routes for explicit Fix / Re-fetch / candidates / per-tab refresh, etc.).
 */
const allowExternalMetadata = new AsyncLocalStorage<{ ok: true }>();

export class MetadataExternalFetchPausedError extends Error {
  readonly code = "metadata_external_fetch_paused";
  constructor() {
    super("metadata_external_fetch_paused");
    this.name = "MetadataExternalFetchPausedError";
  }
}

export function isMetadataExternalFetchPausedError(e: unknown): boolean {
  return e instanceof MetadataExternalFetchPausedError;
}

export function isMetadataExternalFetchBlocked(): boolean {
  if (!isCatalogBackgroundPaused()) return false;
  return allowExternalMetadata.getStore()?.ok !== true;
}

export function runWithMetadataExternalFetchAllowed<T>(
  fn: () => Promise<T>
): Promise<T> {
  return allowExternalMetadata.run({ ok: true }, fn);
}
