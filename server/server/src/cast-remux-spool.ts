import { createHash } from "node:crypto";
import { existsSync, mkdirSync, statSync, unlinkSync } from "node:fs";
import path from "node:path";
import type { Readable } from "node:stream";
import { fileURLToPath } from "node:url";
import { spawn, spawnSync } from "node:child_process";

import {
  resolveCastRemuxInput,
  castRemuxProbeUrl,
  type CastRemuxInput,
} from "./cast-remux-input.js";
import type { LibraryFileRef } from "./library-file-ref.js";
import type { LibraryStoragePool } from "./library-storage-pool.js";
import {
  codecNeedsFmp4VideoTranscode,
  ffprobeHttpVideoCodec,
  isFfmpegAvailable,
  needsLegacyVideoEncodeByFileName,
  type RemuxStreamOptions,
} from "./remux.js";
import {
  buildHwVideoEncodeArgs,
  buildStereoAacAudioArgs,
  planCastVideoTranscode,
} from "./hw-transcode.js";

const CACHE_TTL_MS = 2 * 60 * 60 * 1000;
const inFlight = new Map<string, Promise<string>>();
/** Global encode concurrency — warm + cast spool share this (default 1). */
let remuxEncodeInFlight = 0;
const remuxEncodeWaiters: Array<() => void> = [];

async function acquireRemuxEncodeSlot(): Promise<() => void> {
  const maxRaw = Number((process.env.CAST_REMUX_MAX_CONCURRENT ?? "1").trim());
  const max =
    Number.isFinite(maxRaw) && maxRaw >= 1 ? Math.min(3, Math.floor(maxRaw)) : 1;
  while (remuxEncodeInFlight >= max) {
    await new Promise<void>((resolve) => {
      remuxEncodeWaiters.push(resolve);
    });
  }
  remuxEncodeInFlight++;
  let released = false;
  return () => {
    if (released) return;
    released = true;
    remuxEncodeInFlight = Math.max(0, remuxEncodeInFlight - 1);
    const next = remuxEncodeWaiters.shift();
    if (next) next();
  };
}

const DEMUX_ERROR_RE =
  /Error during demuxing|Read error|Stream ends prematurely|I\/O error/i;

export function castRemuxCacheDir(): string {
  const fromEnv = (process.env.CAST_REMUX_CACHE_DIR ?? "").trim();
  if (fromEnv) return path.resolve(fromEnv);
  return path.resolve(
    path.dirname(fileURLToPath(import.meta.url)),
    "..",
    "data",
    "cast-remux-cache"
  );
}

function cacheKey(root: number, rel: string, startSec: number): string {
  return createHash("sha256")
    .update(`${root}|${rel.replace(/\\/g, "/")}|${startSec.toFixed(3)}`)
    .digest("hex");
}

function inputFormatFromFileName(fileName: string): string | undefined {
  const ext = path.extname(fileName).toLowerCase();
  if (ext === ".mkv") return "matroska";
  if (ext === ".webm") return "webm";
  if (ext === ".avi") return "avi";
  if (ext === ".ts" || ext === ".m2ts") return "mpegts";
  return undefined;
}

function probeVideoCodec(
  input: CastRemuxInput,
  probeHttpUrl: string
): string | null {
  if (!isFfmpegAvailable()) return null;
  if (input.kind === "path") {
    try {
      const r = spawnSync(
        "ffprobe",
        [
          "-v",
          "error",
          "-select_streams",
          "v:0",
          "-show_entries",
          "stream=codec_name",
          "-of",
          "default=nw=1:nk=1",
          input.path,
        ],
        { encoding: "utf8", timeout: 25_000, maxBuffer: 64 * 1024 }
      );
      if (r.status !== 0) return null;
      const s = (r.stdout ?? "").trim().toLowerCase();
      return s.length > 0 ? s : null;
    } catch {
      return null;
    }
  }
  return ffprobeHttpVideoCodec(probeHttpUrl);
}

function remuxToCastMp4File(
  input: CastRemuxInput,
  logicalFileName: string,
  probeHttpUrl: string,
  outputPath: string,
  streamOpts?: RemuxStreamOptions,
  abortSignal?: AbortSignal
): Promise<void> {
  let legacy = needsLegacyVideoEncodeByFileName(logicalFileName);
  let probedCodec: string | null = null;
  if (!legacy && logicalFileName.toLowerCase().endsWith(".mkv")) {
    probedCodec = probeVideoCodec(input, probeHttpUrl);
    if (probedCodec && codecNeedsFmp4VideoTranscode(probedCodec)) {
      legacy = true;
    }
  }
  const plan = planCastVideoTranscode({
    legacyByName: legacy,
    probedCodec: legacy ? probedCodec ?? "mpeg2video" : probedCodec,
  });
  const videoArgs = buildHwVideoEncodeArgs(plan, {
    preferCpuDecode: input.kind === "storage",
  });

  const start =
    streamOpts?.startSec != null &&
    Number.isFinite(streamOpts.startSec) &&
    streamOpts.startSec > 0.05
      ? streamOpts.startSec
      : 0;

  const args: string[] = [
    "-hide_banner",
    "-loglevel",
    "error",
    "-nostdin",
    "-analyzeduration",
    "15000000",
    "-probesize",
    "15000000",
    "-fflags",
    "+genpts+discardcorrupt",
  ];

  // Same hybrid seek as live remux: input-only `-ss` + video copy → audio leads.
  const seekable = input.kind === "path" || input.kind === "http";
  let fineSeekSec = 0;
  if (start > 0 && seekable) {
    if (start > 5) {
      args.push("-ss", String(start - 3));
      fineSeekSec = 3;
    } else {
      fineSeekSec = start;
    }
  }

  args.push(...videoArgs.inputArgs);

  if (input.kind === "storage") {
    const fmt = inputFormatFromFileName(logicalFileName);
    if (fmt) args.push("-f", fmt);
    args.push("-i", "pipe:0");
  } else if (input.kind === "path") {
    args.push("-i", input.path);
  } else {
    args.push(
      "-user_agent",
      "Mozilla/5.0 (compatible; HomeCinema/1.0; +https://github.com/)"
    );
    args.push("-i", input.url);
  }

  if (start > 0) {
    args.push("-ss", String(seekable ? fineSeekSec : start));
  }

  args.push("-map", "0:v:0", "-map", "0:a:0");
  if (streamOpts?.stripInputChapters !== false) {
    args.push("-map_chapters", "-1");
  }
  args.push(...videoArgs.outputArgs);
  args.push(...buildStereoAacAudioArgs());
  args.push(
    "-max_muxing_queue_size",
    "2048",
    "-movflags",
    "+faststart",
    "-f",
    "mp4",
    "-y",
    outputPath
  );

  return new Promise((resolve, reject) => {
    let settled = false;
    const stderrLines: string[] = [];
    const stdio: ["pipe" | "ignore", "ignore", "pipe"] =
      input.kind === "storage" ? ["pipe", "ignore", "pipe"] : ["ignore", "ignore", "pipe"];
    const ff = spawn("ffmpeg", args, { stdio });

    const finish = (err?: Error) => {
      if (settled) return;
      settled = true;
      if (abortSignal) abortSignal.removeEventListener("abort", onAbort);
      if (err) reject(err);
      else resolve();
    };

    const onAbort = () => {
      try {
        ff.kill("SIGKILL");
      } catch {
        /* ignore */
      }
      finish(new Error("cast_remux_aborted"));
    };
    if (abortSignal) {
      if (abortSignal.aborted) {
        onAbort();
        return;
      }
      abortSignal.addEventListener("abort", onAbort, { once: true });
    }

    if (input.kind === "storage" && ff.stdin) {
      const stdin = ff.stdin;
      stdin.on("error", (pipeErr: NodeJS.ErrnoException) => {
        if (pipeErr.code === "EPIPE" || pipeErr.code === "ECONNRESET") return;
        finish(pipeErr);
      });

      void (async () => {
        try {
          const rs = await input.readFull();
          rs.on("error", (err) => {
            try {
              ff.kill("SIGKILL");
            } catch {
              /* ignore */
            }
            finish(err instanceof Error ? err : new Error(String(err)));
          });
          ff.once("close", () => {
            if (!rs.destroyed) rs.destroy();
          });
          rs.pipe(stdin);
        } catch (e) {
          try {
            ff.kill("SIGKILL");
          } catch {
            /* ignore */
          }
          finish(e instanceof Error ? e : new Error(String(e)));
        }
      })();
    }

    ff.stderr?.on("data", (chunk: Buffer) => {
      const line = chunk.toString().trim();
      if (line) {
        console.error("[ffmpeg cast]", line);
        stderrLines.push(line);
      }
    });
    ff.on("error", (err) => finish(err));
    ff.on("close", (code) => {
      const demuxErr = stderrLines.some((l) => DEMUX_ERROR_RE.test(l));
      if (code === 0 && !demuxErr) finish();
      else if (demuxErr) finish(new Error("cast_remux_demux_error"));
      else finish(new Error(`cast_remux_failed:${code ?? "unknown"}`));
    });
  });
}

function removeIfExists(fp: string): void {
  try {
    if (existsSync(fp)) unlinkSync(fp);
  } catch {
    /* ignore */
  }
}

/** Return a ready cast-remux spool path when present and fresh (no encode). */
export function peekReadyCastRemuxFile(
  root: number,
  rel: string,
  startSec = 0
): string | null {
  const key = cacheKey(root, rel, startSec);
  const outPath = path.join(castRemuxCacheDir(), `${key}.mp4`);
  try {
    if (!existsSync(outPath)) return null;
    const st = statSync(outPath);
    if (st.size <= 0) return null;
    if (Date.now() - st.mtimeMs >= CACHE_TTL_MS) return null;
    return outPath;
  } catch {
    return null;
  }
}

/** Progressive faststart MP4 on disk for Chromecast byte-range playback. */
export async function ensureCastRemuxFile(opts: {
  storage: LibraryStoragePool;
  fileRef: LibraryFileRef;
  requestUrl: string;
  logicalFileName: string;
  root: number;
  rel: string;
  streamOpts?: RemuxStreamOptions;
  abortSignal?: AbortSignal;
}): Promise<string> {
  const startSec = opts.streamOpts?.startSec ?? 0;
  const key = cacheKey(opts.root, opts.rel, startSec);
  const dir = castRemuxCacheDir();
  mkdirSync(dir, { recursive: true });
  const outPath = path.join(dir, `${key}.mp4`);

  if (existsSync(outPath)) {
    const st = statSync(outPath);
    if (st.size > 0 && Date.now() - st.mtimeMs < CACHE_TTL_MS) {
      return outPath;
    }
    removeIfExists(outPath);
  }

  const existing = inFlight.get(key);
  if (existing) return existing;

  const input = resolveCastRemuxInput(
    opts.storage,
    opts.fileRef,
    opts.requestUrl,
    opts.root,
    opts.rel,
    { startSec }
  );
  const probeHttpUrl = castRemuxProbeUrl(opts.requestUrl, opts.root, opts.rel);
  const inputLabel =
    input.kind === "path"
      ? `local:${input.path}`
      : input.kind === "storage"
        ? "ssh:storage-pipe"
        : `http:${input.url}`;
  if (startSec > 0.05) {
    console.log(
      `[Home Cinema] cast remux resume startSec=${startSec.toFixed(1)} via ${input.kind}`
    );
  }

  const job = (async () => {
    const releaseEncode = await acquireRemuxEncodeSlot();
    const tmpPath = `${outPath}.part`;
    removeIfExists(tmpPath);
    console.log(`[Home Cinema] cast remux input ${inputLabel}`);
    try {
      await remuxToCastMp4File(
        input,
        opts.logicalFileName,
        probeHttpUrl,
        tmpPath,
        opts.streamOpts,
        opts.abortSignal
      );
    } catch (e) {
      removeIfExists(tmpPath);
      removeIfExists(outPath);
      throw e;
    } finally {
      releaseEncode();
    }
    const { renameSync } = await import("node:fs");
    renameSync(tmpPath, outPath);
    return outPath;
  })();

  inFlight.set(key, job);
  try {
    return await job;
  } finally {
    inFlight.delete(key);
  }
}
