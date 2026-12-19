import { randomUUID } from "node:crypto";
import { formatUnknownError } from "./format-unknown-error.js";
import {
  isMetadataApplyCancelRequested,
  requestMetadataApplyCancel,
  resetMetadataApplyCancel,
  throwIfMetadataApplyCancelled,
} from "./metadata-apply-cancel.js";
import { runWithMetadataExternalFetchAllowed } from "./metadata-external-fetch-gate.js";
import { getMetadataApplyMutationDepth } from "./metadata-apply-active.js";
import {
  applyMetadataPickToPaths,
  forceAutoResolveSmbPathsAndPatchCatalog,
  type ApplyMetadataOptions,
  type ApplyMetadataProgress,
  type MetadataPick,
} from "./library-metadata-override.js";
import {
  catalogItemKey,
  preemptCatalogMutationsForUserMetadataApply,
  type CatalogItem,
  type CatalogPayload,
} from "./library-catalog.js";
import { normalizeLibraryCatalogRelPath } from "./library-catalog-path.js";
import type { LibraryStoragePool } from "./library-storage-pool.js";
import type { LibraryRootEntry } from "./library-config.js";
import {
  enqueueUserMetadataApply,
  getUserMetadataApplyQueueStats,
  userMetadataApplyQueuePosition,
} from "./user-metadata-apply-queue.js";

export type MetadataApplyJobState = "queued" | "running" | "done" | "error";

export type MetadataApplyJobStatus = {
  ok: true;
  jobId: string;
  state: MetadataApplyJobState;
  done: number;
  total: number;
  /** Long-running step hint (TMDB prefetch, catalog write, etc.). */
  message?: string;
  error?: string;
  catalogRevision?: number;
  queuePosition?: number;
  updatedItems?: CatalogItem[];
};

type JobRecord = {
  state: MetadataApplyJobState;
  done: number;
  total: number;
  message?: string;
  error?: string;
  catalogRevision?: number;
  updatedItems?: CatalogItem[];
  rootId: number;
  paths: string[];
};

const jobs = new Map<string, JobRecord>();
const MAX_JOBS = 64;

function pruneJobs(): void {
  if (jobs.size <= MAX_JOBS) return;
  const keys = [...jobs.keys()];
  const drop = keys.length - MAX_JOBS;
  for (let i = 0; i < drop; i++) {
    jobs.delete(keys[i]!);
  }
}

function markAllJobsCancelled(): void {
  for (const rec of jobs.values()) {
    if (rec.state === "queued" || rec.state === "running") {
      rec.state = "error";
      rec.error = "catalog_cancelled";
      rec.message = undefined;
    }
  }
}

export function cancelMetadataApplyJobs(): void {
  requestMetadataApplyCancel();
  markAllJobsCancelled();
}

function itemsForPaths(
  payload: CatalogPayload,
  rootId: number,
  paths: string[]
): CatalogItem[] {
  const want = new Set(
    paths.map((p) => catalogItemKey(rootId, normalizeLibraryCatalogRelPath(p)))
  );
  return payload.items.filter((it) =>
    want.has(catalogItemKey(it.root, it.path))
  );
}

export function getMetadataApplyJobStatus(
  jobId: string
): MetadataApplyJobStatus | { ok: false; error: string } {
  const rec = jobs.get(jobId);
  if (!rec) {
    return { ok: false, error: "unknown_job" };
  }
  const queuePosition =
    rec.state === "queued"
      ? userMetadataApplyQueuePosition(jobId)
      : rec.state === "running"
        ? 0
        : undefined;
  return {
    ok: true,
    jobId,
    state: rec.state,
    done: rec.done,
    total: rec.total,
    ...(rec.message ? { message: rec.message } : {}),
    ...(rec.error ? { error: rec.error } : {}),
    ...(rec.catalogRevision != null
      ? { catalogRevision: rec.catalogRevision }
      : {}),
    ...(queuePosition != null && queuePosition >= 0
      ? { queuePosition }
      : {}),
    ...(rec.updatedItems && rec.updatedItems.length > 0
      ? { updatedItems: rec.updatedItems }
      : {}),
  };
}

export { getUserMetadataApplyQueueStats };

async function runApplyJob(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  norm: string[],
  pick: MetadataPick,
  rec: JobRecord,
  extra?: Pick<ApplyMetadataOptions, "localEpisodeHints">
): Promise<CatalogPayload | null> {
  const onProgress: ApplyMetadataProgress = (done, total, message) => {
    if (isMetadataApplyCancelRequested()) return;
    rec.done = done;
    rec.total = total;
    if (message !== undefined) {
      rec.message = message.trim() ? message : undefined;
    }
  };

  throwIfMetadataApplyCancelled();
  const payload = await runWithMetadataExternalFetchAllowed(() =>
    applyMetadataPickToPaths(storage, entry, norm, pick, {
      onProgress,
      ...(extra?.localEpisodeHints
        ? { localEpisodeHints: extra.localEpisodeHints }
        : {}),
    })
  );
  throwIfMetadataApplyCancelled();
  return payload;
}

/**
 * Sync Fix metadata: FIFO queue, await full catalog payload.
 */
export async function queueMetadataApplySync(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  paths: string[],
  pick: MetadataPick,
  extra?: Pick<ApplyMetadataOptions, "localEpisodeHints">
): Promise<CatalogPayload | null> {
  const norm = dedupePaths(paths);
  if (norm.length === 0) {
    throw new Error("paths_required");
  }
  if (pick.source === "musicbrainz" && norm.length > 1) {
    throw new Error("MusicBrainz metadata apply supports one audio file at a time");
  }
  if (getMetadataApplyMutationDepth() === 0) {
    resetMetadataApplyCancel();
  }
  preemptCatalogMutationsForUserMetadataApply();
  if (getUserMetadataApplyQueueStats().userApplyRunning) {
    requestMetadataApplyCancel();
  }
  const jobId = randomUUID();
  return enqueueUserMetadataApply(jobId, () =>
    runApplyJob(storage, entry, norm, pick, {
      state: "running",
      done: 0,
      total: norm.length,
      rootId: entry.id,
      paths: norm,
    }, extra),
    { priority: true }
  );
}

type AutoResolveSilo = import("./library-catalog.js").CatalogCategory | "music_artist";

/**
 * Sync re-fetch from filename: FIFO queue, same as Fix metadata apply.
 */
export async function queueMetadataAutoResolveSync(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  paths: string[],
  opts?: {
    musicVideoOnly?: boolean;
    metadataSilo?: AutoResolveSilo;
  }
): Promise<CatalogPayload | null> {
  const norm = dedupePaths(paths);
  if (norm.length === 0) {
    throw new Error("paths_required");
  }
  if (getMetadataApplyMutationDepth() === 0) {
    resetMetadataApplyCancel();
  }
  preemptCatalogMutationsForUserMetadataApply();
  if (getUserMetadataApplyQueueStats().userApplyRunning) {
    requestMetadataApplyCancel();
  }
  const jobId = randomUUID();
  return enqueueUserMetadataApply(jobId, () =>
    runWithMetadataExternalFetchAllowed(() =>
      forceAutoResolveSmbPathsAndPatchCatalog(
        storage,
        entry,
        norm,
        opts?.metadataSilo != null || opts?.musicVideoOnly
          ? {
              ...(opts.musicVideoOnly ? { musicVideoOnly: true } : {}),
              ...(opts.metadataSilo != null
                ? { metadataSilo: opts.metadataSilo }
                : {}),
            }
          : undefined
      )
    ),
    { priority: true }
  );
}

/**
 * Async Fix metadata: return jobId immediately; poll [getMetadataApplyJobStatus].
 */
export function startMetadataApplyJob(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  paths: string[],
  pick: MetadataPick,
  extra?: Pick<ApplyMetadataOptions, "localEpisodeHints">
): { jobId: string; queuePosition: number } | { error: string } {
  const norm = dedupePaths(paths);
  if (norm.length === 0) {
    return { error: "paths_required" };
  }
  if (pick.source === "musicbrainz" && norm.length > 1) {
    return { error: "musicbrainz_single_file_only" };
  }

  if (getMetadataApplyMutationDepth() === 0) {
    resetMetadataApplyCancel();
  }
  preemptCatalogMutationsForUserMetadataApply();
  if (getUserMetadataApplyQueueStats().userApplyRunning) {
    requestMetadataApplyCancel();
  }

  const jobId = randomUUID();
  const rec: JobRecord = {
    state: "queued",
    done: 0,
    total: norm.length,
    rootId: entry.id,
    paths: norm,
  };
  jobs.set(jobId, rec);
  pruneJobs();

  const queuePosition = getUserMetadataApplyQueueStats().userApplyQueueDepth;

  void enqueueUserMetadataApply(
    jobId,
    async () => {
      rec.state = "running";
      rec.message = undefined;
      try {
        const payload = await runApplyJob(
          storage,
          entry,
          norm,
          pick,
          rec,
          extra
        );
        if (!payload) {
          rec.state = "error";
          rec.error = "catalog_patch_failed";
          rec.message = undefined;
          return null;
        }
        rec.state = "done";
        rec.done = rec.total;
        rec.message = undefined;
        rec.catalogRevision = payload.catalogRevision;
        rec.updatedItems = itemsForPaths(payload, entry.id, norm);
        return payload;
      } catch (e) {
        rec.state = "error";
        rec.error = formatUnknownError(e);
        rec.message = undefined;
        throw e;
      }
    },
    {
      onDequeued: () => {
        if (rec.state === "queued") {
          rec.state = "running";
        }
      },
      priority: true,
    }
  ).catch(() => {
    /* status recorded on rec */
  });

  return { jobId, queuePosition };
}

function dedupePaths(paths: string[]): string[] {
  return [
    ...new Set(paths.map((p) => normalizeLibraryCatalogRelPath(p)).filter(Boolean)),
  ];
}

/** Test-only: clear job map. */
export function resetMetadataApplyJobsForTests(): void {
  jobs.clear();
}
