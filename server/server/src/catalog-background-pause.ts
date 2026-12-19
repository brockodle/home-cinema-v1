/**
 * When true, the server skips **automatic** catalog / metadata work:
 * - Timer incremental reconciles (`SMB_CATALOG_*` intervals in `index.ts`)
 * - **`POST /api/library/smb/catalog/incremental`** when no caller holds
 *   [beginMetadataApplyMutation] (otherwise a user-triggered incremental runs; the route sets
 *   that scope) — otherwise returns `{ unchanged: true, backgroundPaused: true, … }`
 * - **TMDB / TheTVDB / IMVDb / MusicBrainz HTTP** from paths that are not wrapped in
 *   [runWithMetadataExternalFetchAllowed] on the request handler (includes metadata cache misses
 *   on `GET …/metadata` and `GET …/item-detail-bundle`, catalog enrich).
 * - **`POST …/metadata/apply-async` jobs** still run in [runWithMetadataExternalFetchAllowed] so
 *   provider calls succeed while paused; automatic timers remain gated.
 * - Periodic stale-metadata refresh (`SMB_METADATA_PERIODIC_REFRESH_HOURS`)
 * - `POST /catalog/metadata-refresh` with an empty body (queued stale refresh)
 * - `refreshStaleCatalogMetadata()` (entry guard)
 * - **TTL-based implicit full rebuild** inside `getOrBuildCatalog` when the snapshot is old
 *   (unless [isMetadataApplyMutationActive])
 * - **Deferred metadata hydrate** (non-apply paths) may still be gated elsewhere.
 *
 * Still allowed while paused (explicit user paths): `GET …/catalog?refresh=1`,
 * `POST …/catalog/incremental`, per-category `POST …/catalog/metadata-refresh` with JSON body,
 * `GET …/metadata/candidates`, `GET …/metadata/search`, `POST …/metadata/apply` and
 * **`POST …/metadata/apply-async`**, pin / auto-resolve / rename, and **`GET /api/library/smb/file`**
 * (SMB bytes only). User routes use [runWithMetadataExternalFetchAllowed] and/or
 * [beginMetadataApplyMutation] so they supersede automatic background work.
 */
let catalogBackgroundPaused = false;

export function isCatalogBackgroundPaused(): boolean {
  return catalogBackgroundPaused;
}

export function setCatalogBackgroundPaused(paused: boolean): boolean {
  catalogBackgroundPaused = paused;
  console.log(
    `[Home Cinema] Library catalog background work ${paused ? "paused" : "resumed"}`
  );
  return catalogBackgroundPaused;
}
