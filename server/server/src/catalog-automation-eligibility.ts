import path from "node:path";
import type { CatalogItem, CatalogPayload } from "./library-catalog.js";
import { catalogItemKey } from "./library-catalog.js";
import { normalizeLibraryCatalogRelPath } from "./library-catalog-path.js";
import {
  parseStandardTvShowLayout,
  tvShowFolderRelFromCatalogPath,
} from "./library-path-hints.js";
import { parseTvEpisodeFileName } from "./parse-media-name.js";
import { isSmbMetadataUserLocked } from "./library-metadata-resolve.js";

/** True when cache or catalog row carries TMDB/TVDB (or similar) provider metadata. */
export function hasProviderMetadata(
  item: Pick<CatalogItem, "tmdbId" | "unmatched" | "source">,
  cacheRow?: Record<string, unknown> | null
): boolean {
  if (item.tmdbId != null && Number.isFinite(Number(item.tmdbId))) return true;
  if (cacheRow) {
    const src = String(cacheRow["source"] ?? "").toLowerCase();
    if (src === "tvdb" || src === "tmdb") return true;
    const tvdbId = cacheRow["tvdbId"];
    if (tvdbId != null && String(tvdbId).trim().length > 0) return true;
    const tmdbId = cacheRow["tmdbId"];
    if (tmdbId != null && Number.isFinite(Number(tmdbId))) return true;
  }
  if (item.unmatched === false && item.source != null) {
    const src = String(item.source).toLowerCase();
    if (src === "tvdb" || src === "tmdb") return true;
  }
  return false;
}

/**
 * Row matches flush-cache / never-synced state: local stub with no provider ids and
 * blank catalog season/episode (path layout may still imply a season folder).
 */
export function catalogRowLooksFlushed(
  item: CatalogItem,
  cacheRow?: Record<string, unknown> | null
): boolean {
  if (hasProviderMetadata(item, cacheRow)) return false;
  if (item.unmatched !== true) return false;
  const src = String(item.source ?? "local").toLowerCase();
  if (src !== "local") return false;

  if (item.seasonNumber != null || item.episodeNumber != null) return false;

  const fileName =
    item.fileName ?? path.basename(item.path.replace(/\\/g, "/"));
  const ep = parseTvEpisodeFileName(fileName);
  if (ep.episode != null) return false;

  return true;
}

export function tvPathHasClearSeasonEpisode(
  relPath: string,
  fileName: string
): boolean {
  const layout = parseStandardTvShowLayout(relPath);
  const ep = parseTvEpisodeFileName(fileName);
  const season = layout.seasonNumber ?? null;
  return season != null && ep.episode != null;
}

/** At least one episode under the show folder has confirmed API metadata. */
export function isShowFolderMetadataSynced(
  payload: CatalogPayload,
  rootId: number,
  showRel: string,
  cacheByPathKey?: ReadonlyMap<string, Record<string, unknown> | null>
): boolean {
  const showNorm = normalizeLibraryCatalogRelPath(showRel);
  for (const it of payload.items) {
    if (it.root !== rootId) continue;
    const itemShow = tvShowFolderRelFromCatalogPath(it.path);
    if (itemShow !== showNorm) continue;
    const cache = cacheByPathKey?.get(
      catalogItemKey(it.root, it.path)
    );
    if (catalogRowHasSyncedTvMetadata(it, cache)) return true;
  }
  return false;
}

export function catalogRowHasSyncedTvMetadata(
  item: CatalogItem,
  cacheRow?: Record<string, unknown> | null
): boolean {
  if (hasProviderMetadata(item, cacheRow)) return true;
  if (item.unmatched === false) {
    const show = (item.tvShowTitle ?? "").trim();
    if (
      show.length >= 2 &&
      item.seasonNumber != null &&
      item.episodeNumber != null
    ) {
      return true;
    }
  }
  return false;
}

/**
 * Whether background automation may call TMDB/TVDB for this TV catalog row.
 * Rename migrations pass [oldItem] via opts when the pre-migration row was eligible.
 */
export function isRowEligibleForBackgroundFilenameMetadata(
  item: CatalogItem,
  payload: CatalogPayload,
  cacheRow?: Record<string, unknown> | null,
  opts?: { carryForwardFrom?: CatalogItem; carryForwardCache?: Record<string, unknown> | null }
): boolean {
  if (item.category !== "tv") return false;
  if (cacheRow != null && isSmbMetadataUserLocked(cacheRow)) return false;

  if (opts?.carryForwardFrom != null) {
    if (
      isRowEligibleForBackgroundFilenameMetadata(
        opts.carryForwardFrom,
        payload,
        opts.carryForwardCache
      )
    ) {
      return tvPathHasClearSeasonEpisode(
        item.path,
        item.fileName ?? path.basename(item.path.replace(/\\/g, "/"))
      );
    }
    return false;
  }

  if (catalogRowLooksFlushed(item, cacheRow)) return false;

  const fileName =
    item.fileName ?? path.basename(item.path.replace(/\\/g, "/"));
  if (!tvPathHasClearSeasonEpisode(item.path, fileName)) return false;

  const showRel = tvShowFolderRelFromCatalogPath(item.path);
  if (!showRel) return false;
  return isShowFolderMetadataSynced(payload, item.root, showRel);
}

/** New on-disk TV path (not yet in catalog) — eligible when show folder is synced. */
export function isNewTvPathEligibleForBackgroundMetadata(
  rootId: number,
  relPath: string,
  fileName: string,
  payload: CatalogPayload,
  cacheByPathKey?: ReadonlyMap<string, Record<string, unknown> | null>
): boolean {
  if (!tvPathHasClearSeasonEpisode(relPath, fileName)) return false;
  const showRel = tvShowFolderRelFromCatalogPath(relPath);
  if (!showRel) return false;
  return isShowFolderMetadataSynced(payload, rootId, showRel, cacheByPathKey);
}

/** Collect distinct TV show folder rel paths from catalog rows for a root. */
export function listTvShowFoldersInCatalog(
  payload: CatalogPayload,
  rootId: number
): string[] {
  const out = new Set<string>();
  for (const it of payload.items) {
    if (it.root !== rootId) continue;
    if (it.category !== "tv") continue;
    const showRel = tvShowFolderRelFromCatalogPath(it.path);
    if (showRel) out.add(showRel);
  }
  return [...out].sort((a, b) => a.localeCompare(b));
}

function stemFileName(fileName: string): string {
  const base = fileName.replace(/\\/g, "/").split("/").pop() ?? fileName;
  return base.replace(/\.[^.]+$/, "").trim();
}

function contentStampFromSize(fileSize: number | undefined): string {
  return typeof fileSize === "number" &&
    Number.isFinite(fileSize) &&
    fileSize >= 0
    ? `s${Math.floor(fileSize)}`
    : "na";
}

/** Filename/path-only TV catalog row — no TMDB/TVDB (background discovery stub). */
export function buildUnmatchedTvCatalogStubItem(
  rootId: number,
  normRel: string,
  fileSize?: number
): CatalogItem {
  const fileName = path.basename(normRel.replace(/\\/g, "/"));
  const layout = parseStandardTvShowLayout(normRel);
  const epParse = parseTvEpisodeFileName(fileName);
  const title =
    epParse.episodeTitle?.trim() || stemFileName(fileName) || fileName;
  return {
    root: rootId,
    path: normRel,
    fileName,
    category: "tv",
    title,
    tvShowTitle: layout.showTitle ?? undefined,
    seasonNumber: layout.seasonNumber,
    episodeNumber: epParse.episode,
    posterUrl: null,
    overview: null,
    kind: "tv",
    unmatched: true,
    source: "local",
    contentStamp: contentStampFromSize(fileSize),
  };
}
