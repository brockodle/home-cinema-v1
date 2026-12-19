import path from "node:path";
import { formatUnknownError } from "./format-unknown-error.js";
import { runWithMetadataExternalFetchAllowed } from "./metadata-external-fetch-gate.js";
import type { LibraryStoragePool } from "./library-storage-pool.js";
import type { LibraryRootEntry } from "./library-config.js";
import { libraryPathToTargetEntry } from "./library-entry-path.js";
import { isVideoFile } from "./parse-media-name.js";
import {
  migrateCatalogPathWithoutStorageRename,
} from "./library-external-rename.js";
import {
  catalogItemKey,
  patchCatalogItemsByPath,
  readCatalogPayloadFromDisk,
  repairTvCatalogPathFields,
  catalogItemFromVideoMeta,
  type CatalogCategory,
  type CatalogItem,
  type CatalogPayload,
} from "./library-catalog.js";
import { normalizeLibraryCatalogRelPath } from "./library-catalog-path.js";
import {
  forceAutoResolveSmbPathsAndPatchCatalog,
} from "./library-metadata-override.js";
import { buildLibraryTvMetadataTvdbOnly } from "./library-metadata-resolve.js";
import { catalogPhysicalPath } from "./catalog-physical-path.js";
import { isStorageMissingError } from "./storage-missing-error.js";
import {
  parseStandardTvShowLayout,
  isTvEpisodeFolderName,
  tvShowFolderRelFromCatalogPath,
} from "./library-path-hints.js";
import { parseTvEpisodeFileName } from "./parse-media-name.js";
import {
  buildUnmatchedTvCatalogStubItem,
  isNewTvPathEligibleForBackgroundMetadata,
  isRowEligibleForBackgroundFilenameMetadata,
  listTvShowFoldersInCatalog,
} from "./catalog-automation-eligibility.js";

const SXE_IN_PATH = /[Ss](\d{1,2})[Ee](\d{1,4})\b/;

function contentStampFromSize(fileSize: number | undefined): string {
  return typeof fileSize === "number" &&
    Number.isFinite(fileSize) &&
    fileSize >= 0
    ? `s${Math.floor(fileSize)}`
    : "na";
}

function pathHasSxe(rel: string): boolean {
  return SXE_IN_PATH.test(rel.replace(/\\/g, "/"));
}

function sxeFromPath(rel: string): { season: number; episode: number } | null {
  const m = SXE_IN_PATH.exec(rel.replace(/\\/g, "/"));
  if (!m) return null;
  const season = Number(m[1]);
  const episode = Number(m[2]);
  if (!Number.isFinite(season) || !Number.isFinite(episode)) return null;
  return { season: Math.floor(season), episode: Math.floor(episode) };
}

export type PathDiskSyncAction =
  | "unchanged"
  | "renamed"
  | "not_on_disk"
  | "ambiguous"
  | "missing_catalog_row"
  | "added";

export type PathDiskSyncResult = {
  path: string;
  action: PathDiskSyncAction;
  newPath?: string;
  message?: string;
  physicalPath?: string;
};

export type ParentRenameCandidate = { rel: string; fileName: string };

async function fileExistsAtPath(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  rel: string
): Promise<{ exists: true; size: number } | { exists: false }> {
  try {
    const target = libraryPathToTargetEntry(entry, rel);
    const st = await storage.stat(target);
    return { exists: true, size: st.size };
  } catch {
    return { exists: false };
  }
}

/** Parent folder rel path for a catalog row (empty string = library root). */
export function parentFolderRel(catalogRel: string): string {
  const norm = normalizeLibraryCatalogRelPath(catalogRel);
  const parent = path.posix.dirname(norm.replace(/\\/g, "/"));
  return parent === "." || parent === ""
    ? ""
    : normalizeLibraryCatalogRelPath(parent);
}

/**
 * Expand requested paths to every catalog row in the same parent folder(s).
 * Sync is folder-scoped so a season sync checks all episodes in that folder.
 */
export function expandSyncPathsToParentFolderScope(
  entryId: number,
  payload: CatalogPayload,
  pathsRaw: string[]
): string[] {
  const parents = new Set<string>();
  const expanded = new Set<string>();
  for (const p of pathsRaw) {
    const norm = normalizeLibraryCatalogRelPath(p);
    if (!norm) continue;
    expanded.add(norm);
    parents.add(parentFolderRel(norm));
  }
  for (const it of payload.items) {
    if (it.root !== entryId) continue;
    const norm = normalizeLibraryCatalogRelPath(it.path);
    if (!norm) continue;
    if (parents.has(parentFolderRel(norm))) {
      expanded.add(norm);
    }
  }
  return [...expanded].sort((a, b) => a.localeCompare(b));
}

export type SyncPathScope = {
  catalogPaths: string[];
  diskScanFolders: string[];
  showFolders: string[];
};

/**
 * TV sync scans every season/specials folder under the show, not only the folder of the
 * requested path (so `Harmonquest/Season 1/…` also picks up `Harmonquest/Specials/…`).
 */
export function expandSyncPathScope(
  entryId: number,
  payload: CatalogPayload,
  pathsRaw: string[]
): SyncPathScope {
  const catalogPaths = new Set(
    expandSyncPathsToParentFolderScope(entryId, payload, pathsRaw)
  );
  const diskScanFolders = new Set<string>();
  const showFolders = new Set<string>();

  for (const p of pathsRaw) {
    const norm = normalizeLibraryCatalogRelPath(p);
    if (!norm) continue;
    diskScanFolders.add(parentFolderRel(norm));
    const showRel = tvShowFolderRelFromCatalogPath(norm);
    if (showRel) showFolders.add(showRel);
  }

  for (const it of payload.items) {
    if (it.root !== entryId) continue;
    const norm = normalizeLibraryCatalogRelPath(it.path);
    if (!norm) continue;
    const showRel = tvShowFolderRelFromCatalogPath(norm);
    if (!showRel) continue;
    if (!showFolders.has(showRel)) continue;
    catalogPaths.add(norm);
    diskScanFolders.add(parentFolderRel(norm));
  }

  return {
    catalogPaths: [...catalogPaths].sort((a, b) => a.localeCompare(b)),
    diskScanFolders: [...diskScanFolders],
    showFolders: [...showFolders],
  };
}

async function listTvEpisodeFoldersUnderShow(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  showRel: string
): Promise<string[]> {
  const showNorm = normalizeLibraryCatalogRelPath(showRel);
  if (!showNorm) return [];
  const showTarget = libraryPathToTargetEntry(entry, showNorm);
  let entries: Awaited<ReturnType<LibraryStoragePool["listDirectory"]>>;
  try {
    entries = await storage.listDirectory(showTarget);
  } catch (e) {
    if (isStorageMissingError(e)) return [];
    throw e;
  }
  const out: string[] = [];
  for (const ent of entries) {
    if (!ent.isDirectory) continue;
    if (!isTvEpisodeFolderName(ent.name)) continue;
    out.push(normalizeLibraryCatalogRelPath(`${showNorm}/${ent.name}`));
  }
  return out;
}

export function buildUnmatchedTvCatalogStub(
  entry: LibraryRootEntry,
  normRel: string,
  fileSize?: number
): CatalogItem {
  let item = buildUnmatchedTvCatalogStubItem(entry.id, normRel, fileSize);
  const repaired = repairTvCatalogPathFields(item);
  return repaired ?? item;
}

async function ensureDiscoveredPathsInCatalog(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  paths: string[],
  payload: CatalogPayload,
  itemByKey: Map<string, CatalogItem>
): Promise<CatalogPayload> {
  const missing = paths.filter(
    (p) => !itemByKey.has(catalogItemKey(entry.id, p))
  );
  if (missing.length === 0) return payload;

  const updates: Array<{ root: number; path: string; item: CatalogItem }> = [];
  for (const normRel of missing) {
    const st = await fileExistsAtPath(storage, entry, normRel);
    if (!st.exists) continue;
    updates.push({
      root: entry.id,
      path: normRel,
      item: buildUnmatchedTvCatalogStub(entry, normRel, st.size),
    });
  }
  if (updates.length === 0) return payload;

  const patched = await patchCatalogItemsByPath(updates);
  if (!patched) return payload;
  for (const it of patched.items) {
    itemByKey.set(catalogItemKey(it.root, it.path), it);
  }
  return patched;
}

async function listVideoFilesInParent(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  parentRel: string,
  opts?: { excludeRel?: string }
): Promise<ParentRenameCandidate[]> {
  const parentNorm = parentRel
    ? normalizeLibraryCatalogRelPath(parentRel)
    : "";
  const parentTarget = libraryPathToTargetEntry(entry, parentNorm || "");
  let entries: Awaited<ReturnType<LibraryStoragePool["listDirectory"]>>;
  try {
    entries = await storage.listDirectory(parentTarget);
  } catch (e) {
    if (isStorageMissingError(e)) {
      return [];
    }
    throw e;
  }
  const exclude = opts?.excludeRel
    ? normalizeLibraryCatalogRelPath(opts.excludeRel)
    : null;
  const out: ParentRenameCandidate[] = [];
  for (const ent of entries) {
    if (ent.isDirectory) continue;
    if (!isVideoFile(ent.name)) continue;
    const childRel = parentNorm
      ? normalizeLibraryCatalogRelPath(`${parentNorm}/${ent.name}`)
      : normalizeLibraryCatalogRelPath(ent.name);
    if (exclude != null && childRel === exclude) continue;
    out.push({ rel: childRel, fileName: ent.name });
  }
  return out;
}

async function listVideoSiblingsInParent(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  catalogRel: string
): Promise<ParentRenameCandidate[]> {
  const norm = normalizeLibraryCatalogRelPath(catalogRel);
  return listVideoFilesInParent(storage, entry, parentFolderRel(norm), {
    excludeRel: norm,
  });
}

function preferTvLayoutAlignedCandidate(
  catalogRel: string,
  candidates: ParentRenameCandidate[],
  oldItem: CatalogItem
): ParentRenameCandidate[] {
  if (candidates.length <= 1 || oldItem.category !== "tv") {
    return candidates;
  }
  const layout = parseStandardTvShowLayout(catalogRel);
  const wantSeason = layout.seasonNumber;
  if (wantSeason == null) return candidates;
  const aligned = candidates.filter((c) => {
    const sxe = sxeFromPath(c.rel);
    return sxe != null && sxe.season === wantSeason;
  });
  return aligned.length > 0 ? aligned : candidates;
}

/**
 * Shared parent-folder rename inference (size stamp + TV filename upgrade).
 * Used by sync-path-from-disk and reconcile safety.
 */
export async function findParentFolderRenameCandidates(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  catalogRel: string,
  oldItem: CatalogItem
): Promise<ParentRenameCandidate[]> {
  const onDisk = await fileExistsAtPath(storage, entry, catalogRel);
  if (onDisk.exists) return [];

  const siblings = await listVideoSiblingsInParent(storage, entry, catalogRel);
  if (siblings.length === 0) return [];

  const wantStamp =
    typeof oldItem.contentStamp === "string" &&
    oldItem.contentStamp.length > 0 &&
    oldItem.contentStamp !== "na"
      ? oldItem.contentStamp
      : null;

  let sizeMatches: ParentRenameCandidate[] = [];
  if (wantStamp) {
    for (const s of siblings) {
      const st = await fileExistsAtPath(storage, entry, s.rel);
      if (!st.exists) continue;
      if (contentStampFromSize(st.size) === wantStamp) {
        sizeMatches.push(s);
      }
    }
    sizeMatches = preferTvLayoutAlignedCandidate(
      catalogRel,
      sizeMatches,
      oldItem
    );
    if (sizeMatches.length === 1) return sizeMatches;
    if (sizeMatches.length > 1) return sizeMatches;
  }

  if (!pathHasSxe(catalogRel)) {
    const upgrades = siblings.filter((s) => pathHasSxe(s.rel));
    const ranked = preferTvLayoutAlignedCandidate(
      catalogRel,
      upgrades,
      oldItem
    );
    if (ranked.length === 1) return ranked;
    if (ranked.length > 1) return ranked;
  }

  return sizeMatches;
}

export type PathDiskSyncMetadataRefresh = "none" | "force" | "guarded";

function resolvePathDiskMetadataRefresh(opts?: {
  refreshMetadata?: boolean;
  backgroundAutomation?: boolean;
}): PathDiskSyncMetadataRefresh {
  if (opts?.backgroundAutomation === true) return "guarded";
  if (opts?.refreshMetadata === false) return "none";
  return "force";
}

async function applyGuardedTvPathsMetadata(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  paths: string[],
  payload: CatalogPayload
): Promise<CatalogPayload> {
  const updates: Array<{ root: number; path: string; item: CatalogItem }> = [];
  for (const raw of paths) {
    const normRel = normalizeLibraryCatalogRelPath(raw);
    if (!normRel) continue;
    const base = path.basename(normRel.replace(/\\/g, "/"));
    if (!isVideoFile(base)) continue;
    if (
      !isNewTvPathEligibleForBackgroundMetadata(
        entry.id,
        normRel,
        base,
        payload
      )
    ) {
      continue;
    }
    const meta = await buildLibraryTvMetadataTvdbOnly(storage, entry, normRel);
    const sz = meta["size"];
    const fileSize =
      typeof sz === "number" && Number.isFinite(sz) ? sz : undefined;
    updates.push({
      root: entry.id,
      path: normRel,
      item: catalogItemFromVideoMeta(
        entry.id,
        normRel,
        base,
        "tv",
        meta,
        fileSize
      ),
    });
  }
  if (updates.length === 0) return payload;
  const patched = await patchCatalogItemsByPath(updates);
  return patched ?? payload;
}

async function applyMigratedPathRefresh(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  oldItem: CatalogItem,
  normRel: string,
  match: ParentRenameCandidate,
  payload: CatalogPayload,
  itemByKey: Map<string, CatalogItem>,
  metadataRefresh: PathDiskSyncMetadataRefresh
): Promise<CatalogPayload> {
  const nextPayload = await migrateCatalogPathWithoutStorageRename(
    entry.id,
    normRel,
    match.rel,
    match.fileName
  );
  let working = nextPayload ?? payload;
  if (nextPayload) {
    for (const it of working.items) {
      itemByKey.set(catalogItemKey(it.root, it.path), it);
    }
  }

  if (metadataRefresh !== "none") {
    if (metadataRefresh === "force") {
      const silo: CatalogCategory | undefined =
        oldItem.category === "tv"
          ? "tv"
          : oldItem.category === "movie"
            ? "movie"
            : oldItem.category === "music"
              ? "music"
              : oldItem.category === "music_video"
                ? "music_video"
                : undefined;
      const resolved = await runWithMetadataExternalFetchAllowed(() =>
        forceAutoResolveSmbPathsAndPatchCatalog(
          storage,
          entry,
          [match.rel],
          silo != null ? { metadataSilo: silo } : undefined
        )
      );
      if (resolved) {
        working = resolved;
        for (const it of working.items) {
          itemByKey.set(catalogItemKey(it.root, it.path), it);
        }
      } else if (oldItem.category === "tv") {
        const migrated = working.items.find(
          (it) =>
            it.root === entry.id &&
            normalizeLibraryCatalogRelPath(it.path) ===
              normalizeLibraryCatalogRelPath(match.rel)
        );
        if (migrated) {
          const repaired = repairTvCatalogPathFields(migrated);
          if (repaired) {
            const patched = await patchCatalogItemsByPath([
              { root: entry.id, path: match.rel, item: repaired },
            ]);
            if (patched) {
              working = patched;
              for (const it of working.items) {
                itemByKey.set(catalogItemKey(it.root, it.path), it);
              }
            }
          }
        }
      }
    } else if (
      oldItem.category === "tv" &&
      isRowEligibleForBackgroundFilenameMetadata(
        {
          ...oldItem,
          path: match.rel,
          fileName: match.fileName,
        },
        working,
        null,
        { carryForwardFrom: oldItem }
      )
    ) {
      working = await runWithMetadataExternalFetchAllowed(() =>
        applyGuardedTvPathsMetadata(storage, entry, [match.rel], working)
      );
      for (const it of working.items) {
        itemByKey.set(catalogItemKey(it.root, it.path), it);
      }
    } else if (oldItem.category === "tv") {
      const migrated = working.items.find(
        (it) =>
          it.root === entry.id &&
          normalizeLibraryCatalogRelPath(it.path) ===
            normalizeLibraryCatalogRelPath(match.rel)
      );
      if (migrated) {
        const repaired = repairTvCatalogPathFields(migrated);
        if (repaired) {
          const patched = await patchCatalogItemsByPath([
            { root: entry.id, path: match.rel, item: repaired },
          ]);
          if (patched) {
            working = patched;
            for (const it of working.items) {
              itemByKey.set(catalogItemKey(it.root, it.path), it);
            }
          }
        }
      }
    }
  }

  return working;
}

/**
 * Per-file disk check: if the catalog path is missing on the share, look in the
 * parent folder for a renamed file with the same [contentStamp], migrate the row,
 * and optionally re-resolve metadata from the new filename.
 */
export async function syncCatalogPathsFromDisk(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  pathsRaw: string[],
  opts?: {
    refreshMetadata?: boolean;
    /** Background timer pass — TV metadata only when show is synced + clear S/E paths. */
    backgroundAutomation?: boolean;
  }
): Promise<{ payload: CatalogPayload | null; results: PathDiskSyncResult[] }> {
  const inputNorms = [
    ...new Set(
      pathsRaw.map((p) => normalizeLibraryCatalogRelPath(p)).filter(Boolean)
    ),
  ];
  const results: PathDiskSyncResult[] = [];
  if (inputNorms.length === 0) {
    return { payload: null, results };
  }

  let payload = await readCatalogPayloadFromDisk();
  if (!payload) {
    return { payload: null, results };
  }

  const scope = expandSyncPathScope(entry.id, payload, inputNorms);
  const norms = scope.catalogPaths;

  const itemByKey = new Map(
    payload.items.map((it) => [catalogItemKey(it.root, it.path), it])
  );
  const metadataRefresh = resolvePathDiskMetadataRefresh(opts);
  const claimedDiskPaths = new Set<string>();
  const diskScanFolders = new Set(scope.diskScanFolders);
  for (const showRel of scope.showFolders) {
    const episodeFolders = await listTvEpisodeFoldersUnderShow(
      storage,
      entry,
      showRel
    );
    for (const folder of episodeFolders) {
      diskScanFolders.add(folder);
    }
  }

  const inferMetadataSilo = (): CatalogCategory | undefined => {
    for (const normRel of [...inputNorms, ...norms]) {
      const it = itemByKey.get(catalogItemKey(entry.id, normRel));
      if (!it) {
        if (tvShowFolderRelFromCatalogPath(normRel)) return "tv";
        continue;
      }
      if (
        it.category === "tv" ||
        it.category === "movie" ||
        it.category === "music" ||
        it.category === "music_video"
      ) {
        return it.category;
      }
    }
    return undefined;
  };
  const metadataSilo = inferMetadataSilo();

  for (const normRel of norms) {
    const physicalPath = catalogPhysicalPath(entry, normRel);
    try {
      const key = catalogItemKey(entry.id, normRel);
      const oldItem = itemByKey.get(key);
      if (!oldItem) {
        results.push({
          path: normRel,
          action: "missing_catalog_row",
          message: "No catalog row for this path.",
          physicalPath,
        });
        continue;
      }

      const onDisk = await fileExistsAtPath(storage, entry, normRel);
      if (onDisk.exists) {
        claimedDiskPaths.add(normRel);
        results.push({ path: normRel, action: "unchanged", physicalPath });
        continue;
      }

      const matches = await findParentFolderRenameCandidates(
        storage,
        entry,
        normRel,
        oldItem
      );
      if (matches.length === 0) {
        results.push({
          path: normRel,
          action: "not_on_disk",
          message: "File not found at catalog path or in the same folder.",
          physicalPath,
        });
        continue;
      }
      if (matches.length > 1) {
        results.push({
          path: normRel,
          action: "ambiguous",
          message: `Multiple files in the folder match this rename (${matches.length}).`,
          physicalPath,
        });
        continue;
      }

      const match = matches[0]!;
      try {
        payload = await applyMigratedPathRefresh(
          storage,
          entry,
          oldItem,
          normRel,
          match,
          payload,
          itemByKey,
          metadataRefresh
        );
        claimedDiskPaths.add(normalizeLibraryCatalogRelPath(match.rel));
        results.push({
          path: normRel,
          action: "renamed",
          newPath: match.rel,
          message: `Renamed on disk → ${match.fileName}`,
          physicalPath: catalogPhysicalPath(entry, match.rel),
        });
      } catch (e) {
        results.push({
          path: normRel,
          action: "not_on_disk",
          message: formatUnknownError(e),
          physicalPath,
        });
      }
    } catch (e) {
      results.push({
        path: normRel,
        action: "not_on_disk",
        message: formatUnknownError(e),
        physicalPath,
      });
    }
  }

  const newOnDisk: string[] = [];
  for (const parent of diskScanFolders) {
    const diskFiles = await listVideoFilesInParent(storage, entry, parent);
    for (const f of diskFiles) {
      const norm = normalizeLibraryCatalogRelPath(f.rel);
      if (!norm || claimedDiskPaths.has(norm)) continue;
      const key = catalogItemKey(entry.id, norm);
      if (itemByKey.has(key)) continue;
      newOnDisk.push(norm);
    }
  }

  if (newOnDisk.length > 0) {
    const uniqueNew = [...new Set(newOnDisk)].sort((a, b) =>
      a.localeCompare(b)
    );
    if (metadataRefresh === "force") {
      try {
        const resolved = await runWithMetadataExternalFetchAllowed(() =>
          forceAutoResolveSmbPathsAndPatchCatalog(
            storage,
            entry,
            uniqueNew,
            metadataSilo != null ? { metadataSilo } : undefined
          )
        );
        if (resolved) {
          payload = resolved;
          for (const it of payload.items) {
            itemByKey.set(catalogItemKey(it.root, it.path), it);
          }
        }
      } catch (e) {
        for (const norm of uniqueNew) {
          results.push({
            path: norm,
            action: "not_on_disk",
            message: formatUnknownError(e),
            physicalPath: catalogPhysicalPath(entry, norm),
          });
        }
        return { payload, results };
      }
    } else if (metadataRefresh === "guarded" && payload) {
      try {
        payload = await runWithMetadataExternalFetchAllowed(() =>
          applyGuardedTvPathsMetadata(storage, entry, uniqueNew, payload!)
        );
        for (const it of payload.items) {
          itemByKey.set(catalogItemKey(it.root, it.path), it);
        }
      } catch (e) {
        for (const norm of uniqueNew) {
          results.push({
            path: norm,
            action: "not_on_disk",
            message: formatUnknownError(e),
            physicalPath: catalogPhysicalPath(entry, norm),
          });
        }
        return { payload, results };
      }
    }
    const afterResolve = await ensureDiscoveredPathsInCatalog(
      storage,
      entry,
      uniqueNew,
      payload,
      itemByKey
    );
    payload = afterResolve;
    for (const norm of uniqueNew) {
      if (!itemByKey.has(catalogItemKey(entry.id, norm))) continue;
      results.push({
        path: norm,
        action: "added",
        message: "New file on disk — added to catalog.",
        physicalPath: catalogPhysicalPath(entry, norm),
      });
    }
  }

  return { payload, results };
}

export type ScheduledPathDiskSyncStats = {
  showsScanned: number;
  renamed: number;
  added: number;
  unchanged: number;
  errors: number;
};

/**
 * Library-wide TV show folder pass: renames, sibling discovery, guarded metadata.
 * Piggybacks on scheduled reconcile when [LIBRARY_PATH_DISK_SYNC_HOURS] is 0.
 */
export async function runScheduledPathDiskSync(
  storage: LibraryStoragePool,
  roots: LibraryRootEntry[]
): Promise<{ noop: boolean; stats: ScheduledPathDiskSyncStats }> {
  const stats: ScheduledPathDiskSyncStats = {
    showsScanned: 0,
    renamed: 0,
    added: 0,
    unchanged: 0,
    errors: 0,
  };
  let payload = await readCatalogPayloadFromDisk();
  if (!payload?.items?.length || roots.length === 0) {
    return { noop: true, stats };
  }

  for (const entry of roots) {
    const showFolders = listTvShowFoldersInCatalog(payload, entry.id);
    for (const showRel of showFolders) {
      const seed = payload.items.find(
        (it) =>
          it.root === entry.id &&
          tvShowFolderRelFromCatalogPath(it.path) === showRel
      );
      if (!seed) continue;
      stats.showsScanned++;
      try {
        const { payload: next, results } = await syncCatalogPathsFromDisk(
          storage,
          entry,
          [seed.path],
          { backgroundAutomation: true, refreshMetadata: false }
        );
        if (next) payload = next;
        for (const r of results) {
          if (r.action === "renamed") stats.renamed++;
          else if (r.action === "added") stats.added++;
          else if (r.action === "unchanged") stats.unchanged++;
          else if (r.action === "not_on_disk" || r.action === "ambiguous") {
            stats.errors++;
          }
        }
      } catch {
        stats.errors++;
      }
    }
  }

  const noop =
    stats.showsScanned === 0 ||
    (stats.renamed === 0 && stats.added === 0 && stats.errors === 0);
  if (!noop) {
    console.log(
      `[Home Cinema] catalog: scheduled path disk sync (${stats.showsScanned} show(s); +${stats.added} renamed=${stats.renamed} unchanged=${stats.unchanged} errors=${stats.errors})`
    );
  }
  return { noop, stats };
}
