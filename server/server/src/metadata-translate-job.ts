import { randomUUID } from "node:crypto";
import { formatUnknownError } from "./format-unknown-error.js";
import {
  isMetadataApplyCancelRequested,
  resetMetadataApplyCancel,
  throwIfMetadataApplyCancelled,
} from "./metadata-apply-cancel.js";
import { runWithMetadataExternalFetchAllowed } from "./metadata-external-fetch-gate.js";
import type { LibraryRootEntry } from "./library-config.js";
import {
  translateTvScopeToEnglish,
  type MetadataTranslateScope,
  type MetadataTranslateSuccess,
} from "./metadata-translate.js";

export type MetadataTranslateJobState = "queued" | "running" | "done" | "error";

export type MetadataTranslateJobStatus = {
  ok: true;
  jobId: string;
  state: MetadataTranslateJobState;
  done: number;
  total: number;
  message?: string;
  error?: string;
  catalogRevision?: number;
  pathsUpdated?: string[];
  episodesUpdated?: number;
  translated?: boolean;
  source?: string;
};

type JobRecord = {
  state: MetadataTranslateJobState;
  done: number;
  total: number;
  message?: string;
  error?: string;
  catalogRevision?: number;
  pathsUpdated?: string[];
  episodesUpdated?: number;
  translated?: boolean;
  source?: string;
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

export function cancelMetadataTranslateJobs(): void {
  markAllJobsCancelled();
}

export function getMetadataTranslateJobStatus(
  jobId: string
): MetadataTranslateJobStatus | { ok: false; error: string } {
  const rec = jobs.get(jobId);
  if (!rec) {
    return { ok: false, error: "unknown_job" };
  }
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
    ...(rec.pathsUpdated ? { pathsUpdated: rec.pathsUpdated } : {}),
    ...(rec.episodesUpdated != null
      ? { episodesUpdated: rec.episodesUpdated }
      : {}),
    ...(rec.translated != null ? { translated: rec.translated } : {}),
    ...(rec.source ? { source: rec.source } : {}),
  };
}

export type StartMetadataTranslateJobInput = {
  entry: LibraryRootEntry;
  scope: MetadataTranslateScope;
  path?: string;
  tmdbTvId?: number;
  showTitle?: string;
  seasonNumber?: number;
  /** Estimated total episodes (optional hint before job starts). */
  totalHint?: number;
};

export function startMetadataTranslateJob(
  input: StartMetadataTranslateJobInput
): { jobId: string } | { error: string } {
  if (input.scope !== "season" && input.scope !== "show") {
    return { error: "async_requires_season_or_show_scope" };
  }

  resetMetadataApplyCancel();

  const jobId = randomUUID();
  const rec: JobRecord = {
    state: "queued",
    done: 0,
    total: Math.max(1, input.totalHint ?? 1),
  };
  jobs.set(jobId, rec);
  pruneJobs();

  void (async () => {
    rec.state = "running";
    try {
      throwIfMetadataApplyCancelled();
      const result = await runWithMetadataExternalFetchAllowed(() =>
        translateTvScopeToEnglish(input.entry, input.scope, {
          path: input.path,
          tmdbTvId: input.tmdbTvId,
          showTitle: input.showTitle,
          seasonNumber: input.seasonNumber,
          onProgress: (done, total, message) => {
            if (isMetadataApplyCancelRequested()) return;
            rec.done = done;
            rec.total = total;
            if (message !== undefined) {
              rec.message = message.trim() ? message : undefined;
            }
          },
        })
      );
      throwIfMetadataApplyCancelled();
      applyResultToJob(rec, result);
      rec.state = "done";
      rec.done = rec.total;
      rec.message = undefined;
    } catch (e) {
      rec.state = "error";
      rec.error = formatUnknownError(e);
      rec.message = undefined;
    }
  })();

  return { jobId };
}

function applyResultToJob(
  rec: JobRecord,
  result: MetadataTranslateSuccess
): void {
  rec.catalogRevision = result.catalogRevision;
  rec.pathsUpdated = result.pathsUpdated;
  rec.episodesUpdated = result.episodesUpdated;
  rec.translated = result.translated;
  rec.source = result.source;
  if (result.episodesUpdated != null && result.episodesUpdated > 0) {
    rec.total = result.episodesUpdated;
    rec.done = result.episodesUpdated;
  }
}
