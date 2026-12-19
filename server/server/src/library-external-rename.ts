import path from "node:path";
import {
  metadataCacheDelete,
  metadataCacheGet,
  metadataCacheSet,
} from "./metadata-cache.js";
import { renamePlaybackProgressPath } from "./playback-progress.js";
import {
  patchCatalogItemRename,
  tvEpisodeIdentityChangedByRename,
  type CatalogItem,
  type CatalogPayload,
} from "./library-catalog.js";
import {
  normalizeLibraryCatalogRelPath,
  libraryMetadataCacheKey,
} from "./library-catalog-path.js";
import { parseSeasonEpisodeFromZipSrtName } from "./subdl-client.js";

function seasonEpisodeFromRel(rel: string): {
  season?: number;
  episode?: number;
} {
  const base = path.basename(rel.replace(/\\/g, "/"));
  return parseSeasonEpisodeFromZipSrtName(base);
}

function stripTvEpisodeIdentityMeta(
  meta: Record<string, unknown>,
  newRel: string
): Record<string, unknown> {
  const next = { ...meta };
  for (const k of [
    "episodeTitle",
    "episodeOverview",
    "episodeStillUrl",
    "episodeStillLocalKey",
    "episodeAirDate",
  ]) {
    delete next[k];
  }
  const se = seasonEpisodeFromRel(newRel);
  if (se.season != null) {
    next.seasonNumber = se.season;
    next.season = se.season;
  }
  if (se.episode != null) {
    next.episodeNumber = se.episode;
    next.episode = se.episode;
  }
  return next;
}

/**
 * External rename detected during reconcile (SFTP/SMB rename on disk): migrate
 * metadata cache + playback without calling storage.renameEntry.
 */
export async function migrateCatalogPathWithoutStorageRename(
  rootId: number,
  oldRelRaw: string,
  newRelRaw: string,
  newFileName: string
): Promise<CatalogPayload | null> {
  const oldRel = normalizeLibraryCatalogRelPath(oldRelRaw);
  const newRel = normalizeLibraryCatalogRelPath(newRelRaw);
  if (!oldRel || !newRel || oldRel === newRel) {
    return null;
  }

  const oldKey = libraryMetadataCacheKey(rootId, oldRel);
  const newKey = libraryMetadataCacheKey(rootId, newRel);
  const meta = await metadataCacheGet<Record<string, unknown>>(oldKey);
  const identityChanged = tvEpisodeIdentityChangedByRename(
    oldRel,
    newRel,
    newFileName
  );
  if (meta) {
    const migrated = identityChanged
      ? stripTvEpisodeIdentityMeta(meta, newRel)
      : { ...meta };
    const next = {
      ...migrated,
      smbPath: newRel,
      relPath: newRel,
    };
    await metadataCacheSet(newKey, next);
    await metadataCacheDelete(oldKey);
  }

  await renamePlaybackProgressPath(rootId, oldRel, newRel);

  return patchCatalogItemRename(
    rootId,
    oldRel,
    newRel,
    newFileName.trim() || path.posix.basename(newRel)
  );
}

/**
 * Migrate metadata cache + playback progress for a rename WITHOUT writing the
 * catalog to disk. Use during reconcile (which already holds the mutation pump
 * and will write the catalog at the end) to avoid a deadlock from nested
 * [runCatalogMutation] calls.
 */
export async function migrateRenameSideEffectsOnly(
  rootId: number,
  oldRelRaw: string,
  newRelRaw: string,
  newFileName: string
): Promise<void> {
  const oldRel = normalizeLibraryCatalogRelPath(oldRelRaw);
  const newRel = normalizeLibraryCatalogRelPath(newRelRaw);
  if (!oldRel || !newRel || oldRel === newRel) return;

  const oldKey = libraryMetadataCacheKey(rootId, oldRel);
  const newKey = libraryMetadataCacheKey(rootId, newRel);
  const meta = await metadataCacheGet<Record<string, unknown>>(oldKey);
  const identityChanged = tvEpisodeIdentityChangedByRename(
    oldRel,
    newRel,
    newFileName
  );
  if (meta) {
    const migrated = identityChanged
      ? stripTvEpisodeIdentityMeta(meta, newRel)
      : { ...meta };
    const next = {
      ...migrated,
      smbPath: newRel,
      relPath: newRel,
    };
    await metadataCacheSet(newKey, next);
    await metadataCacheDelete(oldKey);
  }

  await renamePlaybackProgressPath(rootId, oldRel, newRel);
}

export type InferredExternalRename = {
  oldItem: CatalogItem;
  newPath: string;
  newFileName: string;
  contentStamp: string;
};

/**
 * Pair removed catalog rows with newly discovered paths on the same root when
 * file size fingerprint matches (external rename heuristic).
 */
export function inferExternalRenamesFromReconcileDiff(
  oldMap: Map<string, CatalogItem>,
  newByKey: Map<
    string,
    { root: number; path: string; fileName: string; fileSize?: number }
  >,
  walkedRootIds: Set<number>,
  stampFromSize: (fileSize: number | undefined) => string
): InferredExternalRename[] {
  const removed: CatalogItem[] = [];
  for (const [key, oldIt] of oldMap) {
    if (newByKey.has(key)) continue;
    if (!walkedRootIds.has(oldIt.root)) continue;
    removed.push(oldIt);
  }

  const added: Array<{
    root: number;
    path: string;
    fileName: string;
    fileSize?: number;
    stamp: string;
  }> = [];
  for (const [key, d] of newByKey) {
    if (oldMap.has(key)) continue;
    added.push({
      root: d.root,
      path: d.path,
      fileName: d.fileName,
      fileSize: d.fileSize,
      stamp: stampFromSize(d.fileSize),
    });
  }

  const out: InferredExternalRename[] = [];
  const usedAdded = new Set<number>();

  for (const oldItem of removed) {
    const oldStamp =
      typeof oldItem.contentStamp === "string" && oldItem.contentStamp.length > 0
        ? oldItem.contentStamp
        : stampFromSize(undefined);
    let bestIdx = -1;
    for (let i = 0; i < added.length; i++) {
      if (usedAdded.has(i)) continue;
      const a = added[i]!;
      if (a.root !== oldItem.root) continue;
      if (a.stamp !== oldStamp) continue;
      bestIdx = i;
      break;
    }
    if (bestIdx < 0) continue;
    usedAdded.add(bestIdx);
    const a = added[bestIdx]!;
    out.push({
      oldItem,
      newPath: a.path,
      newFileName: a.fileName,
      contentStamp: a.stamp,
    });
  }

  return out;
}
