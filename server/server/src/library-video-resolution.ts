import { spawn, spawnSync } from "node:child_process";
import type { Readable } from "node:stream";
import path from "node:path";
import { isFfmpegAvailable } from "./remux.js";
import { getMediaProbeOrigin } from "./media-probe-origin.js";
import type { LibraryRootEntry } from "./library-config.js";
import { libraryPathToTargetEntry } from "./library-entry-path.js";
import type { LibraryFileRef } from "./library-file-ref.js";
import type { LibraryStoragePool } from "./library-storage-pool.js";
import { isAudioFile, isVideoFile } from "./parse-media-name.js";
import { readLibraryEnvNumber } from "./library-env.js";
import type { CatalogCategory, CatalogItem } from "./library-catalog.js";
import { normalizeLibraryCatalogRelPath } from "./library-catalog-path.js";

/** Light ffprobe budget for resolution-only probes (not full media analysis). */
const RESOLUTION_FFPROBE_ANALYZE_ARGS = [
  "-analyzeduration",
  "2000000",
  "-probesize",
  "2000000",
] as const;

const DEFAULT_RESOLUTION_PROBE_MAX_READ_BYTES = 12 * 1024 * 1024;

function readPositiveInt(v: unknown): number | null {
  const n = Number(v);
  if (!Number.isFinite(n) || n <= 0) return null;
  return Math.floor(n);
}

export function resolutionBackfillMaxItems(): number {
  return readLibraryEnvNumber(["RESOLUTION_BACKFILL_MAX_ITEMS"], 25, {
    min: 1,
    max: 10_000,
  });
}

/** Hard cap on items probed per backfill invocation (across all batches). */
export function resolutionBackfillMaxTotalPerRun(): number {
  return readLibraryEnvNumber(["RESOLUTION_BACKFILL_MAX_TOTAL_PER_RUN"], 25, {
    min: 1,
    max: 10_000,
  });
}

export function resolutionBackfillConcurrency(): number {
  return readLibraryEnvNumber(["RESOLUTION_BACKFILL_CONCURRENCY"], 1, {
    min: 1,
    max: 8,
  });
}

function resolutionBackfillMaxDurationMs(): number {
  return readLibraryEnvNumber(["RESOLUTION_BACKFILL_MAX_MS"], 300_000, {
    min: 5_000,
    max: 3_600_000,
  });
}

function resolutionProbeMaxReadBytes(): number {
  return readLibraryEnvNumber(
    ["RESOLUTION_PROBE_MAX_READ_BYTES"],
    DEFAULT_RESOLUTION_PROBE_MAX_READ_BYTES,
    { min: 256 * 1024, max: 128 * 1024 * 1024 }
  );
}

/** Human-readable resolution tier from video height in pixels. */
export function resolutionLabelFromHeight(height: number): string | null {
  const h = Math.floor(Number(height));
  if (!Number.isFinite(h) || h <= 0) return null;
  if (h <= 576) return "480p";
  if (h <= 720) return "720p";
  if (h <= 1080) return "1080p";
  if (h <= 1440) return "1440p";
  if (h <= 2160) return "4K";
  return "4K+";
}

function buildLibraryFileProbeHttpUrl(
  entry: LibraryRootEntry,
  rel: string
): string | null {
  const origin = getMediaProbeOrigin();
  if (!origin || !isFfmpegAvailable()) return null;
  const qs = new URLSearchParams();
  qs.set("root", String(entry.id));
  qs.set("path", rel);
  qs.set("probe", "1");
  return `${origin}/api/library/file?${qs.toString()}`;
}

function parseStreamDimensionsFromFfprobeJson(stdout: string): {
  videoWidth: number | null;
  videoHeight: number | null;
} {
  const empty = { videoWidth: null, videoHeight: null };
  let j: unknown;
  try {
    j = JSON.parse(stdout);
  } catch {
    return empty;
  }
  const streams = (j as Record<string, unknown>)?.["streams"];
  if (!Array.isArray(streams) || streams.length === 0) return empty;
  const st = streams[0] as Record<string, unknown>;
  const w = readPositiveInt(st["width"]);
  const h = readPositiveInt(st["height"]);
  if (w == null || h == null) return empty;
  return { videoWidth: w, videoHeight: h };
}

function inputFormatFromVideoFileName(fileName: string): string | undefined {
  const ext = path.extname(fileName).toLowerCase();
  if (ext === ".mkv") return "matroska";
  if (ext === ".webm") return "webm";
  if (ext === ".avi") return "avi";
  if (ext === ".ts" || ext === ".m2ts") return "mpegts";
  return undefined;
}

function resolutionProbeTimeoutMs(kind: "local" | "http" | "pipe"): number {
  const raw = (process.env.RESOLUTION_PROBE_TIMEOUT_MS ?? "").trim();
  if (/^\d+$/.test(raw)) return Number(raw);
  if (kind === "local") return 30_000;
  if (kind === "http") return 45_000;
  return 30_000;
}

function httpProbeTimeoutMs(httpUrl: string): number {
  const raw = (process.env.RESOLUTION_PROBE_TIMEOUT_MS_HTTP ?? "").trim();
  if (/^\d+$/.test(raw)) return Number(raw);
  try {
    const h = new URL(httpUrl).hostname.toLowerCase();
    if (h === "127.0.0.1" || h === "localhost" || h === "::1") {
      return resolutionProbeTimeoutMs("http");
    }
  } catch {
    /* ignore */
  }
  return 15_000;
}

type ProbeLogContext = { root?: number; rel?: string };

function logResolutionProbeFailure(
  ctx: ProbeLogContext | undefined,
  reason: string
): void {
  const root = ctx?.root != null ? ` root=${ctx.root}` : "";
  const rel = ctx?.rel ? ` path=${ctx.rel}` : "";
  console.warn(`[Home Cinema] resolution probe failed${root}${rel}: ${reason}`);
}

function ffprobeDimensionArgs(inputArg: string): string[] {
  return [
    "-v",
    "error",
    ...RESOLUTION_FFPROBE_ANALYZE_ARGS,
    "-select_streams",
    "v:0",
    "-show_entries",
    "stream=width,height",
    "-of",
    "json",
    inputArg,
  ];
}

function pipeReadableWithByteLimit(
  source: Readable,
  dest: NodeJS.WritableStream,
  maxBytes: number,
  onFinished: (reason: "limit" | "end" | "error") => void
): void {
  let sent = 0;
  let finished = false;

  const finish = (reason: "limit" | "end" | "error"): void => {
    if (finished) return;
    finished = true;
    source.removeAllListeners("data");
    source.removeAllListeners("end");
    source.removeAllListeners("error");
    try {
      source.destroy();
    } catch {
      /* ignore */
    }
    try {
      dest.end();
    } catch {
      /* ignore */
    }
    onFinished(reason);
  };

  source.on("data", (chunk: Buffer | string) => {
    if (finished) return;
    const buf = Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk);
    const remaining = maxBytes - sent;
    if (remaining <= 0) {
      finish("limit");
      return;
    }
    const take = Math.min(buf.length, remaining);
    sent += take;
    const piece = take === buf.length ? buf : buf.subarray(0, take);
    try {
      dest.write(piece);
    } catch {
      finish("error");
      return;
    }
    if (sent >= maxBytes) {
      finish("limit");
    }
  });
  source.on("end", () => finish("end"));
  source.on("error", () => finish("error"));
}

async function ffprobeHttpVideoDimensionsAsync(
  httpUrl: string,
  logContext?: ProbeLogContext
): Promise<{ videoWidth: number | null; videoHeight: number | null }> {
  const empty = { videoWidth: null, videoHeight: null };
  if (!isFfmpegAvailable()) return empty;
  return await new Promise((resolve) => {
    try {
      const child = spawn("ffprobe", ffprobeDimensionArgs(httpUrl), {
        stdio: ["ignore", "pipe", "pipe"],
      });
      let out = "";
      let err = "";
      const killTimer = setTimeout(() => {
        try {
          child.kill("SIGKILL");
        } catch {
          /* ignore */
        }
        logResolutionProbeFailure(logContext, "timeout");
        resolve(empty);
      }, httpProbeTimeoutMs(httpUrl));
      child.stdout?.setEncoding("utf8");
      child.stderr?.setEncoding("utf8");
      child.stdout?.on("data", (chunk) => {
        out += String(chunk);
      });
      child.stderr?.on("data", (chunk) => {
        err += String(chunk);
        if (err.length > 400) err = err.slice(-400);
      });
      child.on("error", () => {
        clearTimeout(killTimer);
        logResolutionProbeFailure(logContext, "spawn error");
        resolve(empty);
      });
      child.on("close", (code) => {
        clearTimeout(killTimer);
        if (code !== 0) {
          logResolutionProbeFailure(
            logContext,
            `exit ${code}${err ? `: ${err.trim()}` : ""}`
          );
          return resolve(empty);
        }
        resolve(parseStreamDimensionsFromFfprobeJson(out));
      });
    } catch {
      resolve(empty);
    }
  });
}

function ffprobeLocalFileDimensions(
  filePath: string,
  logContext?: ProbeLogContext
): { videoWidth: number | null; videoHeight: number | null } {
  const empty = { videoWidth: null, videoHeight: null };
  if (!isFfmpegAvailable()) return empty;
  try {
    const r = spawnSync("ffprobe", ffprobeDimensionArgs(filePath), {
      encoding: "utf8",
      timeout: resolutionProbeTimeoutMs("local"),
      maxBuffer: 256 * 1024,
    });
    if (r.status !== 0) {
      logResolutionProbeFailure(
        logContext,
        `local exit ${r.status}${r.stderr ? `: ${String(r.stderr).trim().slice(0, 200)}` : ""}`
      );
      return empty;
    }
    return parseStreamDimensionsFromFfprobeJson(r.stdout ?? "");
  } catch {
    return empty;
  }
}

async function ffprobeStoragePipeDimensions(
  storage: LibraryStoragePool,
  ref: LibraryFileRef,
  fileName: string,
  logContext?: ProbeLogContext
): Promise<{ videoWidth: number | null; videoHeight: number | null }> {
  const empty = { videoWidth: null, videoHeight: null };
  if (!isFfmpegAvailable() || ref.backend !== "ssh") return empty;

  const args = [
    "-v",
    "error",
    ...RESOLUTION_FFPROBE_ANALYZE_ARGS,
    "-select_streams",
    "v:0",
    "-show_entries",
    "stream=width,height",
    "-of",
    "json",
  ];
  const fmt = inputFormatFromVideoFileName(fileName);
  if (fmt) args.push("-f", fmt);
  args.push("-i", "pipe:0");

  return await new Promise((resolve) => {
    try {
      const child = spawn("ffprobe", args, {
        stdio: ["pipe", "pipe", "pipe"],
      });
      let out = "";
      let err = "";
      let settled = false;
      let readStream: Readable | null = null;
      let readStreamClosed = false;

      const closeReadStream = (): void => {
        if (readStreamClosed) return;
        readStreamClosed = true;
        const rs = readStream;
        const stdin = child.stdin;
        if (rs != null) {
          try {
            rs.unpipe(stdin ?? undefined);
          } catch {
            /* ignore */
          }
          try {
            rs.destroy();
          } catch {
            /* ignore */
          }
        }
        if (stdin != null) {
          try {
            stdin.destroy();
          } catch {
            /* ignore */
          }
        }
      };

      const finish = (dims: {
        videoWidth: number | null;
        videoHeight: number | null;
      }) => {
        if (settled) return;
        settled = true;
        clearTimeout(killTimer);
        closeReadStream();
        resolve(dims);
      };

      const killTimer = setTimeout(() => {
        closeReadStream();
        try {
          child.kill("SIGKILL");
        } catch {
          /* ignore */
        }
        logResolutionProbeFailure(logContext, "storage pipe timeout");
        finish(empty);
      }, resolutionProbeTimeoutMs("pipe"));

      child.stdout?.setEncoding("utf8");
      child.stderr?.setEncoding("utf8");
      child.stdout?.on("data", (chunk) => {
        out += String(chunk);
      });
      child.stderr?.on("data", (chunk) => {
        err += String(chunk);
        if (err.length > 400) err = err.slice(-400);
      });
      child.on("error", () => {
        logResolutionProbeFailure(logContext, "storage pipe spawn error");
        finish(empty);
      });
      child.on("close", (code) => {
        if (code !== 0) {
          logResolutionProbeFailure(
            logContext,
            `storage pipe exit ${code}${err ? `: ${err.trim()}` : ""}`
          );
          return finish(empty);
        }
        finish(parseStreamDimensionsFromFfprobeJson(out));
      });

      if (!child.stdin) {
        logResolutionProbeFailure(logContext, "storage pipe: no stdin");
        finish(empty);
        return;
      }

      child.stdin.on("error", (pipeErr: NodeJS.ErrnoException) => {
        if (pipeErr.code === "EPIPE" || pipeErr.code === "ECONNRESET") return;
        logResolutionProbeFailure(
          logContext,
          `storage pipe stdin error: ${pipeErr.message}`
        );
      });

      void (async () => {
        try {
          const rs = await storage.getReadStream(ref);
          readStream = rs;
          rs.on("error", (streamErr) => {
            closeReadStream();
            try {
              child.kill("SIGKILL");
            } catch {
              /* ignore */
            }
            logResolutionProbeFailure(
              logContext,
              `storage read failed: ${streamErr instanceof Error ? streamErr.message : streamErr}`
            );
            finish(empty);
          });
          pipeReadableWithByteLimit(
            rs,
            child.stdin!,
            resolutionProbeMaxReadBytes(),
            () => {
              /* ffprobe may still be parsing buffered input */
            }
          );
        } catch (e) {
          try {
            child.kill("SIGKILL");
          } catch {
            /* ignore */
          }
          logResolutionProbeFailure(
            logContext,
            `storage stream open failed: ${e instanceof Error ? e.message : e}`
          );
          finish(empty);
        }
      })();
    } catch {
      resolve(empty);
    }
  });
}

/** ffprobe-only video dimensions for one library file (no filename fallback). */
export async function probeVideoDimensions(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  rel: string
): Promise<{ videoWidth: number | null; videoHeight: number | null }> {
  const base = path.basename(rel.replace(/\\/g, "/"));
  if (!isVideoFile(base) || isAudioFile(base)) {
    return { videoWidth: null, videoHeight: null };
  }

  const logContext = { root: entry.id, rel };

  const url = buildLibraryFileProbeHttpUrl(entry, rel);
  if (url) {
    const dims = await ffprobeHttpVideoDimensionsAsync(url, logContext);
    if (dims.videoWidth != null && dims.videoHeight != null) {
      return dims;
    }
  }

  try {
    const target = libraryPathToTargetEntry(entry, rel);
    if (target.backend === "local") {
      return ffprobeLocalFileDimensions(target.absolutePath, logContext);
    }
    if (target.backend === "ssh") {
      return await ffprobeStoragePipeDimensions(
        storage,
        target,
        base,
        logContext
      );
    }
  } catch (e) {
    logResolutionProbeFailure(
      logContext,
      `path resolve failed: ${e instanceof Error ? e.message : e}`
    );
  }

  return { videoWidth: null, videoHeight: null };
}

/** ffprobe-only video height for one library file (no filename fallback). */
export async function probeVideoHeight(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  rel: string
): Promise<number | null> {
  const dims = await probeVideoDimensions(storage, entry, rel);
  return dims.videoHeight;
}

function catalogItemMissingVideoHeight(it: CatalogItem): boolean {
  const h = it.videoHeight;
  return h == null || !Number.isFinite(Number(h)) || Number(h) <= 0;
}

/** Content stamp from on-disk file size (matches library-catalog `stampFromSize`). */
export function contentStampFromFileSize(fileSize: number | undefined): string {
  return typeof fileSize === "number" &&
    Number.isFinite(fileSize) &&
    fileSize >= 0
    ? `s${Math.floor(fileSize)}`
    : "na";
}

/**
 * True when ffprobe should run: missing height, or on-disk size differs from catalog stamp.
 */
export function catalogItemNeedsVideoReprobe(
  it: CatalogItem,
  discoveredFileSize?: number
): boolean {
  if (catalogItemMissingVideoHeight(it)) return true;
  if (discoveredFileSize == null || !Number.isFinite(discoveredFileSize)) {
    return false;
  }
  const stampNew = contentStampFromFileSize(discoveredFileSize);
  const stampOld =
    typeof it.contentStamp === "string" && it.contentStamp.length > 0
      ? it.contentStamp
      : "na";
  return stampNew !== stampOld;
}

const PROBED_VIDEO_FIELD_KEYS = [
  "videoWidth",
  "videoHeight",
  "pictureCropLeft",
  "pictureCropRight",
  "pictureCropTop",
  "pictureCropBottom",
  "activePictureWidth",
  "activePictureHeight",
  "displayAspectRatio",
  "pictureBoundsConfidence",
  "pictureBoundsProbedAt",
] as const;

/** Copy ffprobe-derived catalog fields from a prior row onto [target]. */
export function mergeProbedVideoFieldsFromPrior(
  target: CatalogItem,
  prior: CatalogItem
): CatalogItem {
  const next = { ...target };
  let changed = false;
  for (const key of PROBED_VIDEO_FIELD_KEYS) {
    const v = prior[key];
    if (v == null) continue;
    if (next[key] !== v) {
      (next as Record<string, unknown>)[key] = v;
      changed = true;
    }
  }
  const dur = prior.durationSec;
  if (
    dur != null &&
    Number.isFinite(Number(dur)) &&
    Number(dur) > 0 &&
    next.durationSec == null
  ) {
    next.durationSec = Number(dur);
    changed = true;
  }
  return changed ? next : target;
}

export function applyProbedDimensionsToCatalogItem(
  item: CatalogItem,
  dims: { videoWidth: number | null; videoHeight: number | null }
): CatalogItem {
  const next = { ...item };
  if (dims.videoWidth != null && dims.videoWidth > 0) {
    next.videoWidth = dims.videoWidth;
  }
  if (dims.videoHeight != null && dims.videoHeight > 0) {
    next.videoHeight = dims.videoHeight;
  }
  return next;
}

/**
 * After TMDB/TVDB enrich: keep probed video fields when the file is unchanged,
 * otherwise ffprobe the file on disk.
 */
export async function mergeOrProbeVideoCatalogFields(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  raw: { path: string; fileSize?: number },
  item: CatalogItem,
  prior: CatalogItem | undefined
): Promise<CatalogItem> {
  if (
    prior &&
    prior.contentStamp === item.contentStamp &&
    !catalogItemMissingVideoHeight(prior)
  ) {
    return mergeProbedVideoFieldsFromPrior(item, prior);
  }
  if (!catalogItemNeedsVideoReprobe(item, raw.fileSize)) {
    return item;
  }
  const dims = await probeVideoDimensions(storage, entry, raw.path);
  const next = applyProbedDimensionsToCatalogItem(item, dims);
  if (dims.videoWidth == null && dims.videoHeight == null) {
    return next;
  }
  try {
    const { metadataCacheGet, metadataCacheSet } = await import(
      "./metadata-cache.js"
    );
    const { libraryMetadataCacheKey } = await import("./library-catalog-path.js");
    const cacheKey = libraryMetadataCacheKey(entry.id, raw.path);
    const cached =
      (await metadataCacheGet<Record<string, unknown>>(cacheKey)) ?? {};
    await metadataCacheSet(cacheKey, {
      ...cached,
      ...(dims.videoWidth != null ? { videoWidth: dims.videoWidth } : {}),
      ...(dims.videoHeight != null ? { videoHeight: dims.videoHeight } : {}),
    });
  } catch {
    /* best-effort cache patch */
  }
  return next;
}

export type VideoHeightBackfillProgress = {
  done: number;
  total: number;
};

export type VideoHeightBackfillOptions = {
  onProgress?: (p: VideoHeightBackfillProgress) => void;
  /** When set, re-probe rows whose on-disk size differs from [contentStamp]. */
  discoveredFileSizeByKey?: ReadonlyMap<string, number>;
};

function catalogItemBackfillKey(it: CatalogItem): string {
  return `${it.root}:${normalizeLibraryCatalogRelPath(it.path)}`;
}

/** Batch ffprobe missing or stale video heights and patch catalog rows. */
export async function backfillCategoryVideoHeights(
  storage: LibraryStoragePool,
  roots: LibraryRootEntry[],
  category: Extract<CatalogCategory, "movie" | "tv">,
  items: CatalogItem[],
  onProgressOrOptions?:
    | ((p: VideoHeightBackfillProgress) => void)
    | VideoHeightBackfillOptions
): Promise<number> {
  const options: VideoHeightBackfillOptions =
    typeof onProgressOrOptions === "function"
      ? { onProgress: onProgressOrOptions }
      : (onProgressOrOptions ?? {});
  const onProgress = options.onProgress;
  const maxItemsPerBatch = resolutionBackfillMaxItems();
  const maxTotalPerRun = resolutionBackfillMaxTotalPerRun();
  const concurrency = resolutionBackfillConcurrency();
  const deadline = Date.now() + resolutionBackfillMaxDurationMs();
  const candidates: CatalogItem[] = [];

  for (const it of items) {
    if (it.category !== category) continue;
    const discoveredSize = options.discoveredFileSizeByKey?.get(
      catalogItemBackfillKey(it)
    );
    if (!catalogItemNeedsVideoReprobe(it, discoveredSize)) continue;
    const entry = roots.find((r) => r.id === it.root);
    if (!entry) continue;
    const base = it.fileName || path.basename(it.path.replace(/\\/g, "/"));
    if (!isVideoFile(base) || isAudioFile(base)) continue;
    candidates.push(it);
  }

  const totalMissing = candidates.length;
  if (totalMissing === 0) return 0;

  const runTotal = Math.min(totalMissing, maxTotalPerRun);

  const patches: Array<{ root: number; path: string; item: CatalogItem }> = [];
  let probed = 0;
  let failed = 0;
  let done = 0;
  let flushInFlight: Promise<void> = Promise.resolve();
  let timedOut = false;
  let candidateOffset = 0;

  async function flushPatches(force = false): Promise<void> {
    if (patches.length === 0) return;
    if (!force && patches.length < 5) return;
    const batchPatches = patches.splice(0, patches.length);
    flushInFlight = flushInFlight.then(async () => {
      const { patchCatalogItemsByPath } = await import("./library-catalog.js");
      await patchCatalogItemsByPath(batchPatches);
    });
    await flushInFlight;
  }

  async function processOne(it: CatalogItem): Promise<void> {
    if (Date.now() >= deadline) {
      timedOut = true;
      return;
    }
    const entry = roots.find((r) => r.id === it.root);
    if (!entry) {
      failed++;
      done++;
      onProgress?.({ done, total: runTotal });
      return;
    }
    let height: number | null = null;
    let width: number | null = null;
    try {
      const dims = await probeVideoDimensions(storage, entry, it.path);
      height = dims.videoHeight;
      width = dims.videoWidth;
    } catch {
      height = null;
      width = null;
    }
    if (Date.now() >= deadline) {
      timedOut = true;
    }
    done++;
    onProgress?.({ done, total: runTotal });
    if (height == null) {
      failed++;
      return;
    }
    probed++;
    const patched = applyProbedDimensionsToCatalogItem(it, {
      videoWidth: width,
      videoHeight: height,
    });
    const discoveredSize = options.discoveredFileSizeByKey?.get(
      catalogItemBackfillKey(it)
    );
    if (discoveredSize != null && Number.isFinite(discoveredSize)) {
      patched.contentStamp = contentStampFromFileSize(discoveredSize);
    }
    patches.push({
      root: it.root,
      path: it.path,
      item: patched,
    });
    await flushPatches();
  }

  async function processBatch(batch: CatalogItem[]): Promise<void> {
    let nextIdx = 0;
    async function worker(): Promise<void> {
      while (true) {
        if (timedOut || Date.now() >= deadline) {
          timedOut = true;
          return;
        }
        const i = nextIdx++;
        if (i >= batch.length) return;
        await processOne(batch[i]!);
      }
    }

    const workers = Math.min(concurrency, batch.length);
    if (workers > 0) {
      await Promise.all(Array.from({ length: workers }, () => worker()));
    }
  }

  onProgress?.({ done: 0, total: runTotal });

  while (
    candidateOffset < candidates.length &&
    done < maxTotalPerRun &&
    !timedOut &&
    Date.now() < deadline
  ) {
    const batchEnd = Math.min(
      candidateOffset + maxItemsPerBatch,
      candidates.length,
      candidateOffset + (maxTotalPerRun - done)
    );
    const batch = candidates.slice(candidateOffset, batchEnd);
    candidateOffset = batchEnd;
    await processBatch(batch);
  }

  if (candidateOffset < candidates.length || done >= maxTotalPerRun) {
    timedOut = true;
  }

  await flushPatches(true);

  const remaining = totalMissing - probed - failed;
  if (remaining > 0) {
    console.log(
      `[Home Cinema] Video height backfill: ${remaining} item(s) remaining${timedOut ? " (run budget)" : ""}.`
    );
  }

  console.log(
    `[Home Cinema] Video height backfill summary: probed=${probed} failed=${failed}${remaining > 0 ? ` remaining=${remaining}` : ""}${timedOut ? " time_budget" : ""}`
  );

  return probed;
}
