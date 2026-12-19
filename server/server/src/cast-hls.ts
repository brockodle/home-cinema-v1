import {
  existsSync,
  mkdirSync,
  readFileSync,
  readdirSync,
  rmSync,
  statSync,
} from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { spawn, type ChildProcess } from "node:child_process";
import type { Readable } from "node:stream";

import {
  resolveCastRemuxInput,
  castRemuxProbeUrl,
  probeCastVideoCodec,
  type CastRemuxInput,
} from "./cast-remux-input.js";
import type { LibraryFileRef } from "./library-file-ref.js";
import type { LibraryStoragePool } from "./library-storage-pool.js";
import {
  buildHwVideoEncodeArgs,
  buildStereoAacAudioArgs,
  castHlsSegmentSec,
  planCastVideoTranscode,
} from "./hw-transcode.js";
import {
  codecNeedsFmp4VideoTranscode,
  ffprobeHttpVideoCodec,
  isFfmpegAvailable,
  needsLegacyVideoEncodeByFileName,
  type RemuxStreamOptions,
} from "./remux.js";
import { castPlaybackBaseUrl } from "./cast-playback.js";
import { getCastSession, patchCastTranscodeState } from "./cast-session.js";
import { buildLibraryInternalFileUrl } from "./library-internal-file-url.js";

const CACHE_TTL_MS = 2 * 60 * 60 * 1000;
const inFlight = new Map<string, Promise<string>>();
const ffmpegBySession = new Map<string, ChildProcess>();
const readStreamBySession = new Map<string, Readable>();
const abortControllers = new Map<string, AbortController>();
let activeTranscodes = 0;
const MAX_CONCURRENT = Math.max(
  1,
  Math.min(2, Number(process.env.CAST_MAX_CONCURRENT_TRANSCODES ?? "1") || 1)
);

export function castHlsCorsHeaders(): Record<string, string> {
  return {
    "Access-Control-Allow-Origin": "*",
    "Access-Control-Allow-Headers": "Range, Content-Type, Authorization",
    "Access-Control-Expose-Headers":
      "Content-Length, Content-Range, Accept-Ranges",
    "Cache-Control": "no-store",
  };
}

export function castHlsCacheDir(): string {
  const fromEnv = (process.env.CAST_HLS_CACHE_DIR ?? "").trim();
  if (fromEnv) return path.resolve(fromEnv);
  return path.resolve(
    path.dirname(fileURLToPath(import.meta.url)),
    "..",
    "data",
    "cast-hls-cache"
  );
}

function inputFormatFromFileName(fileName: string): string | undefined {
  const ext = path.extname(fileName).toLowerCase();
  if (ext === ".mkv") return "matroska";
  if (ext === ".webm") return "webm";
  if (ext === ".avi") return "avi";
  if (ext === ".ts" || ext === ".m2ts") return "mpegts";
  return undefined;
}

function castHlsInitPath(sessionId: string): string {
  return path.join(sessionDir(sessionId), "init.mp4");
}

function hasCastHlsMediaSegment(dir: string): boolean {
  if (!existsSync(dir)) return false;
  try {
    for (const name of readdirSync(dir)) {
      if (!/^seg_\d+\.(m4s|ts)$/i.test(name)) continue;
      const st = statSync(path.join(dir, name));
      if (st.size > 0) return true;
    }
  } catch {
    return false;
  }
  return false;
}

export function castHlsReady(sessionId: string): boolean {
  const master = castHlsMasterPath(sessionId);
  const dir = sessionDir(sessionId);
  if (!existsSync(master) || !hasCastHlsMediaSegment(dir)) return false;
  try {
    return statSync(master).size > 0;
  } catch {
    return false;
  }
}

function sessionDir(sessionId: string): string {
  const safe = sessionId.replace(/[^a-zA-Z0-9_-]/g, "_");
  return path.join(castHlsCacheDir(), safe);
}

export function castHlsMasterPath(sessionId: string): string {
  return path.join(sessionDir(sessionId), "master.m3u8");
}

export function buildCastHlsPlaybackUrl(
  sessionId: string,
  baseUrl?: string
): string {
  const base = (baseUrl ?? castPlaybackBaseUrl()).replace(/\/+$/, "");
  return `${base}/api/library/cast/hls/${encodeURIComponent(sessionId)}/master.m3u8`;
}

function cleanupOldSessions(): void {
  const dir = castHlsCacheDir();
  if (!existsSync(dir)) return;
  const now = Date.now();
  for (const name of readdirSync(dir)) {
    const fp = path.join(dir, name);
    try {
      const st = statSync(fp);
      if (now - st.mtimeMs > CACHE_TTL_MS) {
        rmSync(fp, { recursive: true, force: true });
      }
    } catch {
      /* ignore */
    }
  }
}

function buildFfmpegHlsArgs(
  input: CastRemuxInput,
  logicalFileName: string,
  probeHttpUrl: string,
  outDir: string,
  streamOpts?: RemuxStreamOptions
): string[] {
  let legacy = needsLegacyVideoEncodeByFileName(logicalFileName);
  let probed = probeCastVideoCodec(input, probeHttpUrl);
  // SSH storage pipes skip sync probe; try loopback HTTP before assuming copy is safe.
  if (!probed && input.kind === "storage") {
    probed = ffprobeHttpVideoCodec(probeHttpUrl);
  }
  if (!legacy && probed && codecNeedsFmp4VideoTranscode(probed)) {
    legacy = true;
  }
  // Chromecast requires H.264 — never stream-copy when codec is still unknown.
  if (!legacy && probed == null && input.kind === "storage") {
    legacy = true;
  }
  const plan = planCastVideoTranscode({
    legacyByName: legacy,
    probedCodec: probed,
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

  const segSec = castHlsSegmentSec();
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
  if (start > 0) args.push("-ss", String(start));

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

  args.push("-map", "0:v:0");
  const ai = streamOpts?.audioIndex;
  if (ai != null && Number.isFinite(ai)) {
    args.push("-map", `0:${ai}`);
  } else {
    args.push("-map", "0:a:0");
  }
  const si = streamOpts?.subtitleIndex;
  if (si != null && Number.isFinite(si)) {
    args.push("-map", `0:${si}`, "-c:s", "mov_text");
  }
  args.push("-map_chapters", "-1");
  args.push(...videoArgs.outputArgs);
  if (plan.videoEncode) {
    args.push(
      "-sc_threshold",
      "0",
      "-force_key_frames",
      `expr:gte(t,n_forced*${segSec})`
    );
  }
  args.push(...buildStereoAacAudioArgs());
  args.push("-max_muxing_queue_size", "2048");
  args.push(
    "-f",
    "hls",
    "-hls_time",
    String(segSec),
    "-hls_list_size",
    "0",
    "-hls_playlist_type",
    "event",
    "-hls_segment_filename",
    path.join(outDir, "seg_%05d.ts"),
    "-hls_flags",
    "independent_segments+omit_endlist",
    path.join(outDir, "master.m3u8")
  );
  return args;
}

function pushStderrLine(lines: string[], line: string, max = 30): void {
  const t = line.trim();
  if (!t) return;
  lines.push(t);
  while (lines.length > max) lines.shift();
}

function formatHlsTranscodeError(
  code: number | null,
  stderrLines: string[],
  signal?: NodeJS.Signals | null
): Error {
  if (signal === "SIGKILL" || signal === "SIGTERM") {
    return new Error("cast_hls_aborted");
  }
  const tail = stderrLines.slice(-30).join(" | ");
  const base = `cast_hls_failed:${code ?? "unknown"}`;
  return new Error(tail ? `${base} ${tail}` : base);
}

function killFfmpegForSession(sessionId: string): void {
  const rs = readStreamBySession.get(sessionId);
  if (rs && !rs.destroyed) {
    try {
      rs.destroy();
    } catch {
      /* ignore */
    }
    readStreamBySession.delete(sessionId);
  }
  const proc = ffmpegBySession.get(sessionId);
  if (proc) {
    try {
      proc.kill("SIGKILL");
    } catch {
      /* ignore */
    }
    ffmpegBySession.delete(sessionId);
  }
  const ac = abortControllers.get(sessionId);
  if (ac) {
    ac.abort();
    abortControllers.delete(sessionId);
  }
}

function reportBackgroundTranscodeFailure(sessionId: string, err: unknown): void {
  const msg = err instanceof Error ? err.message : String(err);
  console.error(
    `[Home Cinema] cast hls background transcode ended session=${sessionId}:`,
    msg
  );
  const cur = getCastSession();
  if (cur?.sessionId === sessionId) {
    patchCastTranscodeState(sessionId, "error", msg);
  }
}

async function runHlsTranscode(
  sessionId: string,
  input: CastRemuxInput,
  logicalFileName: string,
  probeHttpUrl: string,
  outDir: string,
  streamOpts?: RemuxStreamOptions,
  abortSignal?: AbortSignal
): Promise<void> {
  const args = buildFfmpegHlsArgs(
    input,
    logicalFileName,
    probeHttpUrl,
    outDir,
    streamOpts
  );
  const usesNvenc = args.includes("h264_nvenc");
  if (usesNvenc) {
    console.log(`[Home Cinema] cast hls nvenc session=${sessionId}`);
  } else if (args.includes("libx264")) {
    console.log(`[Home Cinema] cast hls software encode session=${sessionId}`);
  }
  const stderrLines: string[] = [];
  return new Promise((resolve, reject) => {
    let settled = false;
    const finish = (err?: Error) => {
      if (settled) return;
      settled = true;
      if (abortSignal) abortSignal.removeEventListener("abort", onAbort);
      ffmpegBySession.delete(sessionId);
      readStreamBySession.delete(sessionId);
      if (err) reject(err);
      else resolve();
    };

    const stdio: ["pipe" | "ignore", "ignore", "pipe"] =
      input.kind === "storage"
        ? ["pipe", "ignore", "pipe"]
        : ["ignore", "ignore", "pipe"];
    const ff = spawn("ffmpeg", args, { stdio });
    ffmpegBySession.set(sessionId, ff);

    const onAbort = () => {
      try {
        ff.kill("SIGKILL");
      } catch {
        /* ignore */
      }
      finish(new Error("cast_hls_aborted"));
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
          readStreamBySession.set(sessionId, rs);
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
        pushStderrLine(stderrLines, line);
        console.error("[ffmpeg hls]", line);
      }
    });
    ff.on("error", (err) => finish(err));
    ff.on("close", (code, signal) => {
      if (code === 0 && existsSync(path.join(outDir, "master.m3u8"))) {
        finish();
        return;
      }
      finish(formatHlsTranscodeError(code, stderrLines, signal));
    });
  });
}

export type StartCastHlsOptions = {
  sessionId: string;
  storage: LibraryStoragePool;
  fileRef: LibraryFileRef;
  requestUrl: string;
  logicalFileName: string;
  root: number;
  rel: string;
  streamOpts?: RemuxStreamOptions;
  abortSignal?: AbortSignal;
};

/** Loopback raw library file (no remux) — ffmpeg can HTTP-range seek with `-ss`. */
export function castHlsRawFileHttpUrl(
  requestUrl: string,
  root: number,
  rel: string
): string {
  return buildLibraryInternalFileUrl(requestUrl, root, rel);
}

/** Pick ffmpeg input for cast HLS; resume uses path or raw HTTP seek, not blocking remux. */
export function resolveCastHlsInput(
  opts: StartCastHlsOptions
): { input: CastRemuxInput; streamOpts?: RemuxStreamOptions; probeHttpUrl: string } {
  const startSec = opts.streamOpts?.startSec;
  const probeHttpUrl = castRemuxProbeUrl(opts.requestUrl, opts.root, opts.rel);
  const resuming =
    startSec != null && Number.isFinite(startSec) && startSec > 0.05;
  if (resuming) {
    if (opts.fileRef.backend === "local") {
      console.log(
        `[Home Cinema] cast hls resume session=${opts.sessionId} via path startSec=${startSec!.toFixed(1)}`
      );
      return {
        input: { kind: "path", path: opts.fileRef.absolutePath },
        streamOpts: opts.streamOpts,
        probeHttpUrl,
      };
    }
    const url = castHlsRawFileHttpUrl(opts.requestUrl, opts.root, opts.rel);
    console.log(
      `[Home Cinema] cast hls resume session=${opts.sessionId} via raw HTTP startSec=${startSec!.toFixed(1)}`
    );
    return {
      input: { kind: "http", url },
      streamOpts: opts.streamOpts,
      probeHttpUrl: url,
    };
  }
  return {
    input: resolveCastRemuxInput(
      opts.storage,
      opts.fileRef,
      opts.requestUrl,
      opts.root,
      opts.rel
    ),
    streamOpts: opts.streamOpts,
    probeHttpUrl,
  };
}

function prepareCastHlsJob(opts: StartCastHlsOptions): {
  outDir: string;
  master: string;
  input: CastRemuxInput;
  probeHttpUrl: string;
  streamOpts?: RemuxStreamOptions;
} | null {
  if (!isFfmpegAvailable()) {
    throw new Error("ffmpeg_missing");
  }
  cleanupOldSessions();
  const outDir = sessionDir(opts.sessionId);
  const master = path.join(outDir, "master.m3u8");
  if (castHlsReady(opts.sessionId)) {
    const st = statSync(master);
    if (Date.now() - st.mtimeMs < CACHE_TTL_MS) {
      return null;
    }
    rmSync(outDir, { recursive: true, force: true });
  }

  const { input, streamOpts, probeHttpUrl } = resolveCastHlsInput(opts);
  return { outDir, master, input, probeHttpUrl, streamOpts };
}

/** Spawn fMP4 HLS ffmpeg without awaiting completion (for cast kickoff). */
export function startCastHlsForSession(opts: StartCastHlsOptions): void {
  const existing = inFlight.get(opts.sessionId);
  if (existing) return;

  const prepared = prepareCastHlsJob(opts);
  if (!prepared) return;

  const { outDir, master, input, probeHttpUrl, streamOpts } = prepared;
  const ac = new AbortController();
  abortControllers.set(opts.sessionId, ac);

  const job = (async () => {
    while (activeTranscodes >= MAX_CONCURRENT) {
      await new Promise((r) => setTimeout(r, 500));
    }
    activeTranscodes++;
    mkdirSync(outDir, { recursive: true });
    const transcode = runHlsTranscode(
      opts.sessionId,
      input,
      opts.logicalFileName,
      probeHttpUrl,
      outDir,
      streamOpts,
      opts.abortSignal ?? ac.signal
    );
    transcode.catch((e) => {
      reportBackgroundTranscodeFailure(opts.sessionId, e);
    });
    try {
      const ready = await waitForCastHlsReady(opts.sessionId, 180_000);
      if (!ready) {
        await transcode.catch(() => {});
        throw new Error("cast_hls_not_ready");
      }
      return master;
    } catch (e) {
      try {
        rmSync(outDir, { recursive: true, force: true });
      } catch {
        /* ignore */
      }
      await transcode.catch(() => {});
      throw e;
    } finally {
      activeTranscodes--;
      abortControllers.delete(opts.sessionId);
    }
  })();

  inFlight.set(opts.sessionId, job);
  void job
    .catch((e) => {
      reportBackgroundTranscodeFailure(opts.sessionId, e);
    })
    .finally(() => {
    if (inFlight.get(opts.sessionId) === job) {
      inFlight.delete(opts.sessionId);
    }
  });
}

/** Expose in-flight HLS job for error monitoring during kickoff. */
export function inFlightCastHlsJob(
  sessionId: string
): Promise<string> | undefined {
  return inFlight.get(sessionId);
}

/** Start or await fMP4 HLS generation for a cast session. */
export async function ensureCastHlsForSession(
  opts: StartCastHlsOptions
): Promise<string> {
  startCastHlsForSession(opts);
  const job = inFlight.get(opts.sessionId);
  if (job) return job;
  const master = path.join(sessionDir(opts.sessionId), "master.m3u8");
  if (existsSync(master)) return master;
  throw new Error("cast_hls_not_started");
}

/** Wait until master.m3u8 exists (polling for progressive HLS start). */
export async function waitForCastHlsReady(
  sessionId: string,
  maxMs = 180_000
): Promise<boolean> {
  const t0 = Date.now();
  while (Date.now() - t0 < maxMs) {
    if (castHlsReady(sessionId)) return true;
    await new Promise((r) => setTimeout(r, 500));
  }
  return castHlsReady(sessionId);
}

export function isCastHlsTranscodeActive(sessionId: string): boolean {
  return ffmpegBySession.has(sessionId);
}

function segmentFileReady(fp: string): boolean {
  if (!existsSync(fp)) return false;
  try {
    return statSync(fp).size > 0;
  } catch {
    return false;
  }
}

function sleepMs(ms: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

/** Drop playlist lines for segments ffmpeg has not finished writing yet. */
export function sanitizeCastHlsPlaylist(
  text: string,
  dir: string,
  transcodeActive: boolean
): string {
  const lines = text.split(/\r?\n/);
  const out: string[] = [];
  let pendingExtinf: string | null = null;
  let hasEndList = false;
  let hasPlaylistType = false;

  for (const line of lines) {
    const t = line.trim();
    if (t === "#EXT-X-ENDLIST") {
      hasEndList = true;
      out.push(line);
      continue;
    }
    if (t.startsWith("#EXT-X-PLAYLIST-TYPE:")) {
      hasPlaylistType = true;
      out.push(line);
      continue;
    }
    if (t.startsWith("#EXTINF:")) {
      pendingExtinf = line;
      continue;
    }
    if (pendingExtinf && t && !t.startsWith("#")) {
      const segPath = path.join(dir, t);
      if (segmentFileReady(segPath)) {
        out.push(pendingExtinf);
        out.push(line);
      }
      pendingExtinf = null;
      continue;
    }
    if (pendingExtinf) pendingExtinf = null;
    out.push(line);
  }

  if (transcodeActive && !hasEndList) {
    const extm3u = out.findIndex((l) => l.trim() === "#EXTM3U");
    if (!hasPlaylistType && extm3u >= 0) {
      out.splice(extm3u + 1, 0, "#EXT-X-PLAYLIST-TYPE:EVENT");
    }
    const filtered = out.filter((l) => l.trim() !== "#EXT-X-ENDLIST");
    return filtered.join("\n");
  }
  return out.join("\n");
}

async function waitForSegmentFile(
  fp: string,
  maxMs: number
): Promise<boolean> {
  const t0 = Date.now();
  while (Date.now() - t0 < maxMs) {
    if (segmentFileReady(fp)) return true;
    await sleepMs(200);
  }
  return segmentFileReady(fp);
}

function contentTypeForHlsAsset(fp: string): string {
  const ext = path.extname(fp).toLowerCase();
  if (ext === ".m3u8") return "application/vnd.apple.mpegurl";
  if (ext === ".m4s") return "video/iso.segment";
  if (ext === ".ts") return "video/mp2t";
  if (ext === ".mp4") return "video/mp4";
  return "application/octet-stream";
}

export type CastHlsAssetResponse = {
  body: Buffer;
  contentType: string;
  status: number;
  contentRange?: string;
};

export function readCastHlsAsset(
  sessionId: string,
  assetPath: string
): { body: Buffer; contentType: string } | null {
  const ranged = readCastHlsAssetRanged(sessionId, assetPath, undefined);
  if (!ranged) return null;
  return { body: ranged.body, contentType: ranged.contentType };
}

export function readCastHlsAssetRanged(
  sessionId: string,
  assetPath: string,
  rangeHeader: string | undefined
): CastHlsAssetResponse | null {
  return readCastHlsAssetRangedSync(sessionId, assetPath, rangeHeader);
}

/** Async read — waits briefly for in-flight ffmpeg segments before 404. */
export async function readCastHlsAssetRangedAsync(
  sessionId: string,
  assetPath: string,
  rangeHeader: string | undefined
): Promise<CastHlsAssetResponse | null> {
  const dir = sessionDir(sessionId);
  const normalized = path
    .normalize(assetPath)
    .replace(/^(\.\.(\/|\\|$))+/, "");
  const fp = path.resolve(dir, normalized);
  if (!fp.startsWith(`${dir}${path.sep}`) && fp !== dir) return null;

  const ext = path.extname(fp).toLowerCase();
  const isSegment = ext === ".ts" || ext === ".m4s";
  if (isSegment && !segmentFileReady(fp) && isCastHlsTranscodeActive(sessionId)) {
    const ok = await waitForSegmentFile(fp, 45_000);
    if (!ok) return null;
  }
  return readCastHlsAssetRangedSync(sessionId, assetPath, rangeHeader);
}

function readCastHlsAssetRangedSync(
  sessionId: string,
  assetPath: string,
  rangeHeader: string | undefined
): CastHlsAssetResponse | null {
  const dir = sessionDir(sessionId);
  const normalized = path
    .normalize(assetPath)
    .replace(/^(\.\.(\/|\\|$))+/, "");
  const fp = path.resolve(dir, normalized);
  if (!fp.startsWith(`${dir}${path.sep}`) && fp !== dir) return null;
  if (!existsSync(fp)) return null;

  const contentType = contentTypeForHlsAsset(fp);
  const isSegment =
    contentType === "video/iso.segment" ||
    contentType === "video/mp2t" ||
    contentType === "video/mp4";

  try {
    const transcodeActive = isCastHlsTranscodeActive(sessionId);
    if (contentType === "application/vnd.apple.mpegurl") {
      const raw = readFileSync(fp, "utf8");
      const body = Buffer.from(
        sanitizeCastHlsPlaylist(raw, dir, transcodeActive),
        "utf8"
      );
      return { body, contentType, status: 200 };
    }

    const size = statSync(fp).size;
    if (!isSegment || !rangeHeader) {
      const body = readFileSync(fp);
      return { body, contentType, status: 200 };
    }

    const m = /^bytes=(\d*)-(\d*)$/.exec(rangeHeader.trim());
    if (!m) {
      const body = readFileSync(fp);
      return { body, contentType, status: 200 };
    }

    let start = m[1] !== "" ? Number(m[1]) : NaN;
    let end = m[2] !== "" ? Number(m[2]) : NaN;
    if (!Number.isFinite(start) || start < 0) start = 0;
    if (!Number.isFinite(end) || end < 0) end = size - 1;
    if (m[1] === "" && m[2] !== "") {
      const n = Math.floor(Number(m[2]));
      start = Math.max(0, size - n);
      end = size - 1;
    }
    if (m[2] === "" && m[1] !== "") {
      end = size - 1;
    }
    if (start > end || start >= size) {
      return {
        body: Buffer.alloc(0),
        contentType,
        status: 416,
        contentRange: `bytes */${size}`,
      };
    }
    end = Math.min(end, size - 1);
    const fd = readFileSync(fp);
    const body = fd.subarray(start, end + 1);
    return {
      body,
      contentType,
      status: 206,
      contentRange: `bytes ${start}-${end}/${size}`,
    };
  } catch {
    return null;
  }
}

export function abortCastHlsSession(sessionId: string): void {
  killFfmpegForSession(sessionId);
  const dir = sessionDir(sessionId);
  try {
    if (existsSync(dir)) rmSync(dir, { recursive: true, force: true });
  } catch {
    /* ignore */
  }
  inFlight.delete(sessionId);
}

/** Test helper */
export function _resetCastHlsForTest(): void {
  for (const sessionId of [...ffmpegBySession.keys()]) {
    killFfmpegForSession(sessionId);
  }
  readStreamBySession.clear();
  inFlight.clear();
  abortControllers.clear();
  activeTranscodes = 0;
}
