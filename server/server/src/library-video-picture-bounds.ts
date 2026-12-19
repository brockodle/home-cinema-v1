import { spawn, spawnSync } from "node:child_process";
import path from "node:path";
import { isFfmpegAvailable } from "./remux.js";
import { getMediaProbeOrigin } from "./media-probe-origin.js";
import type { LibraryRootEntry } from "./library-config.js";
import { libraryPathToTargetEntry } from "./library-entry-path.js";
import type { LibraryStoragePool } from "./library-storage-pool.js";
import { isAudioFile, isVideoFile } from "./parse-media-name.js";
import { readLibraryEnvNumber } from "./library-env.js";
import type { CatalogCategory, CatalogItem } from "./library-catalog.js";
import { probeVideoDimensions } from "./library-video-resolution.js";
import { libraryMetadataCacheKey } from "./library-catalog-path.js";
import {
  attachLibraryMetaSchema,
  LIBRARY_META_SCHEMA_VERSION,
} from "./library-metadata-resolve.js";
import { metadataCacheGet, metadataCacheSet } from "./metadata-cache.js";
import { isUserMetadataApplyQueueBusy } from "./user-metadata-apply-queue.js";

export type PictureBounds = {
  pictureCropLeft: number;
  pictureCropRight: number;
  pictureCropTop: number;
  pictureCropBottom: number;
  activePictureWidth: number;
  activePictureHeight: number;
  displayAspectRatio: number;
  pictureBoundsConfidence: number;
  pictureBoundsProbedAt: string;
};

export type CropInsets = {
  left: number;
  right: number;
  top: number;
  bottom: number;
};

const SCAN_MAX_WIDTH = 640;
const CONSENSUS_TOLERANCE_FRAC = 0.02;
const TRIVIAL_EDGE_FRAC = 0.02;

export function pictureBoundsEnabled(): boolean {
  return (process.env.PICTURE_BOUNDS_ENABLED ?? "1").trim() !== "0";
}

export function pictureBoundsConcurrency(): number {
  return readLibraryEnvNumber(["PICTURE_BOUNDS_CONCURRENCY"], 2, {
    min: 1,
    max: 4,
  });
}

export function pictureBoundsMaxItems(): number {
  return readLibraryEnvNumber(["PICTURE_BOUNDS_MAX_ITEMS"], 100, {
    min: 1,
    max: 10_000,
  });
}

function pictureBoundsMaxDurationMs(): number {
  return readLibraryEnvNumber(["PICTURE_BOUNDS_MAX_MS"], 1_800_000, {
    min: 5_000,
    max: 3_600_000,
  });
}

export function pictureBoundsBlackLuma(): number {
  return readLibraryEnvNumber(["PICTURE_BOUNDS_BLACK_LUMA"], 16, {
    min: 1,
    max: 64,
  });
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

function readPositiveInt(v: unknown): number | null {
  const n = Number(v);
  if (!Number.isFinite(n) || n <= 0) return null;
  return Math.floor(n);
}

function probeTimeoutMs(): number {
  const raw = (process.env.PICTURE_BOUNDS_PROBE_TIMEOUT_MS ?? "").trim();
  if (/^\d+$/.test(raw)) return Number(raw);
  return 60_000;
}

function sleep(ms: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

/** Mean luma of one column in a gray8 buffer. */
function columnMeanLuma(
  data: Uint8Array,
  width: number,
  height: number,
  x: number
): number {
  if (width <= 0 || height <= 0 || x < 0 || x >= width) return 0;
  let sum = 0;
  for (let y = 0; y < height; y++) {
    sum += data[y * width + x]!;
  }
  return sum / height;
}

/** Mean luma of one row in a gray8 buffer. */
function rowMeanLuma(
  data: Uint8Array,
  width: number,
  height: number,
  y: number
): number {
  if (width <= 0 || height <= 0 || y < 0 || y >= height) return 0;
  let sum = 0;
  const off = y * width;
  for (let x = 0; x < width; x++) {
    sum += data[off + x]!;
  }
  return sum / width;
}

/** Detect black-bar crop insets on a downscaled gray8 frame. */
export function detectCropInsetsFromGray8(
  data: Uint8Array,
  width: number,
  height: number,
  opts?: { blackLuma?: number; trivialEdgeFraction?: number }
): CropInsets {
  const blackLuma = opts?.blackLuma ?? pictureBoundsBlackLuma();
  const trivialFrac = opts?.trivialEdgeFraction ?? TRIVIAL_EDGE_FRAC;

  let left = 0;
  for (; left < width; left++) {
    if (columnMeanLuma(data, width, height, left) > blackLuma) break;
  }
  let right = 0;
  for (; right < width - left; right++) {
    const x = width - 1 - right;
    if (columnMeanLuma(data, width, height, x) > blackLuma) break;
  }
  let top = 0;
  for (; top < height; top++) {
    if (rowMeanLuma(data, width, height, top) > blackLuma) break;
  }
  let bottom = 0;
  for (; bottom < height - top; bottom++) {
    const y = height - 1 - bottom;
    if (rowMeanLuma(data, width, height, y) > blackLuma) break;
  }

  if (left / width < trivialFrac) left = 0;
  if (right / width < trivialFrac) right = 0;
  if (top / height < trivialFrac) top = 0;
  if (bottom / height < trivialFrac) bottom = 0;

  return { left, right, top, bottom };
}

export function scaleCropInsetsToCoded(
  insets: CropInsets,
  scanW: number,
  scanH: number,
  codedW: number,
  codedH: number
): CropInsets {
  if (scanW <= 0 || scanH <= 0) return insets;
  const sx = codedW / scanW;
  const sy = codedH / scanH;
  return {
    left: Math.round(insets.left * sx),
    right: Math.round(insets.right * sx),
    top: Math.round(insets.top * sy),
    bottom: Math.round(insets.bottom * sy),
  };
}

/** True when coded-space insets remove a non-trivial edge band (matches client threshold). */
export function isCropInsetsSignificant(
  codedW: number,
  codedH: number,
  insets: CropInsets
): boolean {
  if (codedW <= 0 || codedH <= 0) return false;
  const f = TRIVIAL_EDGE_FRAC;
  return (
    insets.left / codedW >= f ||
    insets.right / codedW >= f ||
    insets.top / codedH >= f ||
    insets.bottom / codedH >= f
  );
}

function finalizePictureBoundsProbe(
  codedW: number,
  codedH: number,
  codedSamples: CropInsets[]
): PictureBounds {
  if (codedSamples.length === 0) {
    return pictureBoundsFromInsets(
      { left: 0, right: 0, top: 0, bottom: 0 },
      codedW,
      codedH,
      0.35
    );
  }

  const consensus = insetsWithinTolerance(codedSamples, codedW, codedH);
  if (!consensus) {
    return pictureBoundsFromInsets(
      { left: 0, right: 0, top: 0, bottom: 0 },
      codedW,
      codedH,
      0.35
    );
  }

  if (!isCropInsetsSignificant(codedW, codedH, consensus.consensus)) {
    return pictureBoundsFromInsets(
      { left: 0, right: 0, top: 0, bottom: 0 },
      codedW,
      codedH,
      Math.max(0.88, consensus.confidence)
    );
  }

  return pictureBoundsFromInsets(
    consensus.consensus,
    codedW,
    codedH,
    consensus.confidence
  );
}

export function insetsWithinTolerance(
  samples: CropInsets[],
  codedW: number,
  codedH: number
): { consensus: CropInsets; confidence: number } | null {
  if (samples.length === 0) return null;
  const fields: (keyof CropInsets)[] = ["left", "right", "top", "bottom"];
  const consensus: CropInsets = { left: 0, right: 0, top: 0, bottom: 0 };
  let maxDev = 0;

  for (const f of fields) {
    const vals = samples.map((s) => s[f]).sort((a, b) => a - b);
    const mid = vals[Math.floor(vals.length / 2)]!;
    consensus[f] = mid;
    const tol =
      f === "left" || f === "right"
        ? codedW * CONSENSUS_TOLERANCE_FRAC
        : codedH * CONSENSUS_TOLERANCE_FRAC;
    for (const v of vals) {
      maxDev = Math.max(maxDev, Math.abs(v - mid));
      if (Math.abs(v - mid) > tol) return null;
    }
  }

  const confidence = Math.max(0, Math.min(1, 1 - maxDev / Math.max(codedW, codedH)));
  return { consensus, confidence: Math.round(confidence * 100) / 100 };
}

export function pictureBoundsFromInsets(
  insets: CropInsets,
  codedW: number,
  codedH: number,
  confidence: number
): PictureBounds {
  const activeW = Math.max(1, codedW - insets.left - insets.right);
  const activeH = Math.max(1, codedH - insets.top - insets.bottom);
  return {
    pictureCropLeft: insets.left,
    pictureCropRight: insets.right,
    pictureCropTop: insets.top,
    pictureCropBottom: insets.bottom,
    activePictureWidth: activeW,
    activePictureHeight: activeH,
    displayAspectRatio: activeW / activeH,
    pictureBoundsConfidence: confidence,
    pictureBoundsProbedAt: new Date().toISOString(),
  };
}

function sampleTimestamps(durationSec: number | null | undefined): number[] {
  if (durationSec != null && durationSec > 90) {
    const skip = Math.min(30, durationSec * 0.05);
    const usable = durationSec - skip - 5;
    if (usable > 30) {
      return [
        skip + usable * 0.1,
        skip + usable * 0.5,
        skip + usable * 0.9,
      ];
    }
  }
  if (durationSec != null && durationSec > 20) {
    return [durationSec * 0.1, durationSec * 0.5, durationSec * 0.9];
  }
  return [30, 120, 300];
}

type HwAccelMode = "cuda" | "off";

let hwAccelResolved: HwAccelMode | null = null;

function pictureBoundsHwAccelMode(): HwAccelMode {
  const raw = (process.env.PICTURE_BOUNDS_HWACCEL ?? "auto").trim().toLowerCase();
  if (raw === "off" || raw === "0") {
    console.warn(
      "[HomeCinema] PICTURE_BOUNDS_HWACCEL=off — emergency CPU decode; HW CUDA preferred"
    );
    return "off";
  }
  if (raw === "cuda") return "cuda";
  if (hwAccelResolved != null) return hwAccelResolved;
  if (!isFfmpegAvailable()) {
    console.error("[HomeCinema] ffmpeg missing — picture-bounds HW decode unavailable");
    hwAccelResolved = "off";
    return "off";
  }
  try {
    const r = spawnSync(
      "ffmpeg",
      ["-hide_banner", "-hwaccels"],
      { encoding: "utf8", timeout: 5000 }
    );
    const out = `${r.stdout ?? ""}\n${r.stderr ?? ""}`.toLowerCase();
    hwAccelResolved = out.includes("cuda") ? "cuda" : "off";
    if (hwAccelResolved === "cuda") {
      console.info("[HomeCinema] picture-bounds using CUDA hwaccel");
    } else {
      console.error(
        "[HomeCinema] CUDA not listed in ffmpeg -hwaccels — picture-bounds falling back to CPU"
      );
    }
  } catch {
    hwAccelResolved = "off";
  }
  return hwAccelResolved;
}

function cudaDecoderForCodec(codec: string | null): string | null {
  if (!codec) return null;
  const c = codec.toLowerCase();
  if (c === "h264" || c === "avc") return "h264_cuvid";
  if (c === "hevc" || c === "h265") return "hevc_cuvid";
  if (c === "vp9") return "vp9_cuvid";
  if (c === "av1") return "av1_cuvid";
  if (c === "mpeg2video") return "mpeg2_cuvid";
  return null;
}

async function ffprobeVideoCodec(httpUrl: string): Promise<string | null> {
  return await new Promise((resolve) => {
    try {
      const child = spawn(
        "ffprobe",
        [
          "-v",
          "error",
          "-select_streams",
          "v:0",
          "-show_entries",
          "stream=codec_name",
          "-of",
          "json",
          httpUrl,
        ],
        { stdio: ["ignore", "pipe", "pipe"] }
      );
      let out = "";
      const killTimer = setTimeout(() => {
        try {
          child.kill("SIGKILL");
        } catch {
          /* ignore */
        }
        resolve(null);
      }, 15_000);
      child.stdout?.setEncoding("utf8");
      child.stdout?.on("data", (chunk) => {
        out += String(chunk);
      });
      child.on("error", () => {
        clearTimeout(killTimer);
        resolve(null);
      });
      child.on("close", () => {
        clearTimeout(killTimer);
        try {
          const j = JSON.parse(out) as { streams?: { codec_name?: string }[] };
          const name = j.streams?.[0]?.codec_name;
          resolve(typeof name === "string" ? name : null);
        } catch {
          resolve(null);
        }
      });
    } catch {
      resolve(null);
    }
  });
}

type GrayFrame = { data: Buffer; width: number; height: number };

async function extractGrayFrame(
  inputUrl: string,
  seekSec: number,
  codec: string | null
): Promise<GrayFrame | null> {
  const args: string[] = ["-hide_banner", "-loglevel", "error"];
  const hw = pictureBoundsHwAccelMode();
  const cuvid = hw === "cuda" ? cudaDecoderForCodec(codec) : null;
  if (cuvid) {
    args.push("-hwaccel", "cuda", "-hwaccel_output_format", "cuda", "-c:v", cuvid);
  }
  args.push("-ss", String(Math.max(0, seekSec)), "-i", inputUrl, "-frames:v", "1");
  args.push(
    "-vf",
    `scale=${SCAN_MAX_WIDTH}:-1:flags=fast_bilinear,format=gray8`,
    "-f",
    "rawvideo",
    "-pix_fmt",
    "gray8",
    "pipe:1"
  );

  return await new Promise((resolve) => {
    try {
      const child = spawn("ffmpeg", args, {
        stdio: ["ignore", "pipe", "pipe"],
      });
      const chunks: Buffer[] = [];
      let err = "";
      const killTimer = setTimeout(() => {
        try {
          child.kill("SIGKILL");
        } catch {
          /* ignore */
        }
        resolve(null);
      }, probeTimeoutMs());
      child.stdout?.on("data", (chunk: Buffer) => {
        chunks.push(chunk);
      });
      child.stderr?.setEncoding("utf8");
      child.stderr?.on("data", (chunk) => {
        err += String(chunk);
        if (err.length > 400) err = err.slice(-400);
      });
      child.on("error", () => {
        clearTimeout(killTimer);
        resolve(null);
      });
      child.on("close", (code) => {
        clearTimeout(killTimer);
        if (code !== 0 || chunks.length === 0) {
          resolve(null);
          return;
        }
        const data = Buffer.concat(chunks);
        const scanW = SCAN_MAX_WIDTH;
        const scanH = Math.max(1, Math.round(data.length / scanW));
        if (data.length < scanW * scanH) {
          resolve(null);
          return;
        }
        resolve({ data, width: scanW, height: scanH });
      });
    } catch {
      resolve(null);
    }
  });
}

/** Parse the last crop=W:H:X:Y line from ffmpeg cropdetect stderr. */
export function parseCropdetectFromFfmpegStderr(
  stderr: string,
  codedW: number,
  codedH: number
): CropInsets | null {
  const re = /crop=(\d+):(\d+):(\d+):(\d+)/g;
  let match: RegExpExecArray | null = null;
  let last: RegExpExecArray | null = null;
  while ((match = re.exec(stderr)) !== null) {
    last = match;
  }
  if (!last) return null;
  const w = Number(last[1]);
  const h = Number(last[2]);
  const x = Number(last[3]);
  const y = Number(last[4]);
  if (![w, h, x, y].every((n) => Number.isFinite(n) && n >= 0)) return null;
  if (w <= 0 || h <= 0 || x + w > codedW || y + h > codedH) return null;
  return {
    left: x,
    right: codedW - x - w,
    top: y,
    bottom: codedH - y - h,
  };
}

const ONDEMAND_CROPDETECT_TIMEOUT_MS = 20_000;

/** Run ffmpeg cropdetect at one timestamp; returns coded-space insets. */
export async function probeCropdetectAtTimestamp(
  inputUrl: string,
  codedW: number,
  codedH: number,
  seekSec: number,
  codec: string | null,
  timeoutMs = ONDEMAND_CROPDETECT_TIMEOUT_MS
): Promise<CropInsets | null> {
  const args: string[] = ["-hide_banner", "-loglevel", "info"];
  const hw = pictureBoundsHwAccelMode();
  const cuvid = hw === "cuda" ? cudaDecoderForCodec(codec) : null;
  if (cuvid) {
    args.push("-hwaccel", "cuda", "-hwaccel_output_format", "cuda", "-c:v", cuvid);
  }
  args.push(
    "-ss",
    String(Math.max(0, seekSec)),
    "-i",
    inputUrl,
    "-an",
    "-sn",
    "-dn",
    "-vf",
    "cropdetect=limit=24:round=2:reset=300",
    "-frames:v",
    "30",
    "-f",
    "null",
    "-"
  );

  return await new Promise((resolve) => {
    try {
      const child = spawn("ffmpeg", args, {
        stdio: ["ignore", "pipe", "pipe"],
      });
      let err = "";
      const killTimer = setTimeout(() => {
        try {
          child.kill("SIGKILL");
        } catch {
          /* ignore */
        }
        resolve(null);
      }, timeoutMs);
      child.stderr?.setEncoding("utf8");
      child.stderr?.on("data", (chunk) => {
        err += String(chunk);
        if (err.length > 64_000) err = err.slice(-64_000);
      });
      child.on("error", () => {
        clearTimeout(killTimer);
        resolve(null);
      });
      child.on("close", () => {
        clearTimeout(killTimer);
        resolve(parseCropdetectFromFfmpegStderr(err, codedW, codedH));
      });
    } catch {
      resolve(null);
    }
  });
}

async function sampleCropInsetsAtTimestamp(
  inputUrl: string,
  codedW: number,
  codedH: number,
  seekSec: number,
  codec: string | null
): Promise<CropInsets | null> {
  const cropdetect = await probeCropdetectAtTimestamp(
    inputUrl,
    codedW,
    codedH,
    seekSec,
    codec
  );
  if (cropdetect) return cropdetect;
  const frame = await extractGrayFrame(inputUrl, seekSec, codec);
  if (!frame) return null;
  const scanInsets = detectCropInsetsFromGray8(
    new Uint8Array(frame.data.buffer, frame.data.byteOffset, frame.data.byteLength),
    frame.width,
    frame.height
  );
  return scaleCropInsetsToCoded(
    scanInsets,
    frame.width,
    frame.height,
    codedW,
    codedH
  );
}

function catalogItemNeedsPictureBounds(it: CatalogItem): boolean {
  if (it.pictureBoundsProbedAt) return false;
  const w = readPositiveInt(it.videoWidth);
  const h = readPositiveInt(it.videoHeight);
  if (w == null || h == null) return false;
  if (w / h < 1.45) return false;
  return true;
}

function isWidescreenCoded(it: CatalogItem): boolean {
  const w = readPositiveInt(it.videoWidth);
  const h = readPositiveInt(it.videoHeight);
  if (w == null || h == null) return false;
  return w / h >= 1.45;
}

function applyPictureBoundsToItem(
  item: CatalogItem,
  bounds: PictureBounds
): CatalogItem {
  return {
    ...item,
    pictureCropLeft: bounds.pictureCropLeft,
    pictureCropRight: bounds.pictureCropRight,
    pictureCropTop: bounds.pictureCropTop,
    pictureCropBottom: bounds.pictureCropBottom,
    activePictureWidth: bounds.activePictureWidth,
    activePictureHeight: bounds.activePictureHeight,
    displayAspectRatio: bounds.displayAspectRatio,
    pictureBoundsConfidence: bounds.pictureBoundsConfidence,
    pictureBoundsProbedAt: bounds.pictureBoundsProbedAt,
  };
}

function applyPictureBoundsToMeta(
  meta: Record<string, unknown>,
  bounds: PictureBounds
): void {
  meta["pictureCropLeft"] = bounds.pictureCropLeft;
  meta["pictureCropRight"] = bounds.pictureCropRight;
  meta["pictureCropTop"] = bounds.pictureCropTop;
  meta["pictureCropBottom"] = bounds.pictureCropBottom;
  meta["activePictureWidth"] = bounds.activePictureWidth;
  meta["activePictureHeight"] = bounds.activePictureHeight;
  meta["displayAspectRatio"] = bounds.displayAspectRatio;
  meta["pictureBoundsConfidence"] = bounds.pictureBoundsConfidence;
  meta["pictureBoundsProbedAt"] = bounds.pictureBoundsProbedAt;
  attachLibraryMetaSchema(meta);
}

export async function persistPictureBounds(
  entry: LibraryRootEntry,
  rel: string,
  item: CatalogItem,
  bounds: PictureBounds
): Promise<CatalogItem> {
  const patched = applyPictureBoundsToItem(item, bounds);
  const cacheKey = libraryMetadataCacheKey(entry.id, rel);
  const meta = (await metadataCacheGet<Record<string, unknown>>(cacheKey)) ?? {};
  applyPictureBoundsToMeta(meta, bounds);
  if (meta.metaSchemaVersion == null || Number(meta.metaSchemaVersion) < LIBRARY_META_SCHEMA_VERSION) {
    meta.metaSchemaVersion = LIBRARY_META_SCHEMA_VERSION;
  }
  await metadataCacheSet(cacheKey, meta);
  const { patchCatalogItemsByPath } = await import("./library-catalog.js");
  await patchCatalogItemsByPath([{ root: entry.id, path: rel, item: patched }]);
  return patched;
}

class PictureBoundsSemaphore {
  private inFlight = 0;
  private readonly waiters: Array<() => void> = [];

  constructor(private readonly max: number) {}

  async acquire(): Promise<void> {
    while (this.inFlight >= this.max) {
      await new Promise<void>((resolve) => this.waiters.push(resolve));
    }
    this.inFlight++;
  }

  release(): void {
    this.inFlight = Math.max(0, this.inFlight - 1);
    const next = this.waiters.shift();
    if (next) next();
  }
}

const globalSemaphore = new PictureBoundsSemaphore(pictureBoundsConcurrency());

async function waitUntilProbeAllowed(): Promise<void> {
  const deadline = Date.now() + 120_000;
  while (isUserMetadataApplyQueueBusy()) {
    if (Date.now() >= deadline) {
      console.warn(
        "[Home Cinema] picture bounds probe: metadata apply queue busy >120s, proceeding anyway"
      );
      return;
    }
    await sleep(400);
  }
}

/** On-demand picture bounds for playback preflight (always fresh; not catalog-gated). */
export async function probePictureBoundsOnDemand(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  rel: string,
  opts?: { durationSec?: number | null }
): Promise<PictureBounds | null> {
  if (!isFfmpegAvailable()) return null;
  const base = path.basename(rel.replace(/\\/g, "/"));
  if (!isVideoFile(base) || isAudioFile(base)) return null;

  const dims = await probeVideoDimensions(storage, entry, rel);
  const codedW = readPositiveInt(dims.videoWidth);
  const codedH = readPositiveInt(dims.videoHeight);
  if (codedW == null || codedH == null) return null;

  const url = buildLibraryFileProbeHttpUrl(entry, rel);
  if (!url) return null;

  await waitUntilProbeAllowed();
  await globalSemaphore.acquire();
  try {
    const codec = await ffprobeVideoCodec(url);
    const times = sampleTimestamps(opts?.durationSec);
    const codedSamples: CropInsets[] = [];

    for (const t of times) {
      const insets = await sampleCropInsetsAtTimestamp(
        url,
        codedW,
        codedH,
        t,
        codec
      );
      if (insets) codedSamples.push(insets);
    }

    return finalizePictureBoundsProbe(codedW, codedH, codedSamples);
  } finally {
    globalSemaphore.release();
  }
}

/** Probe one library video for embedded black bars / active picture bounds. */
export async function probePictureBoundsForItem(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  item: CatalogItem
): Promise<PictureBounds | null> {
  if (!pictureBoundsEnabled() || !isFfmpegAvailable()) return null;
  const base = item.fileName || path.basename(item.path.replace(/\\/g, "/"));
  if (!isVideoFile(base) || isAudioFile(base)) return null;

  let workItem = item;
  if (!isWidescreenCoded(workItem)) {
    const dims = await probeVideoDimensions(storage, entry, workItem.path);
    const w = readPositiveInt(dims.videoWidth);
    const h = readPositiveInt(dims.videoHeight);
    if (w == null || h == null || w / h < 1.45) return null;
    workItem = { ...workItem, videoWidth: w, videoHeight: h };
  }

  const codedW = readPositiveInt(workItem.videoWidth)!;
  const codedH = readPositiveInt(workItem.videoHeight)!;
  const url = buildLibraryFileProbeHttpUrl(entry, workItem.path);
  if (!url) return null;

  await waitUntilProbeAllowed();
  await globalSemaphore.acquire();
  try {
    const codec = await ffprobeVideoCodec(url);
    const times = sampleTimestamps(workItem.durationSec);
    const codedSamples: CropInsets[] = [];

    for (const t of times) {
      const insets = await sampleCropInsetsAtTimestamp(
        url,
        codedW,
        codedH,
        t,
        codec
      );
      if (insets) codedSamples.push(insets);
    }

    if (codedSamples.length === 0) return null;

    return finalizePictureBoundsProbe(codedW, codedH, codedSamples);
  } finally {
    globalSemaphore.release();
  }
}

export type PictureBoundsBackfillProgress = {
  done: number;
  total: number;
};

/** Batch probe missing picture bounds and patch catalog + metadata cache rows. */
export async function backfillCategoryPictureBounds(
  storage: LibraryStoragePool,
  roots: LibraryRootEntry[],
  category: Extract<CatalogCategory, "movie" | "tv">,
  items: CatalogItem[],
  onProgress?: (p: PictureBoundsBackfillProgress) => void
): Promise<number> {
  if (!pictureBoundsEnabled()) return 0;

  const maxItemsPerBatch = pictureBoundsMaxItems();
  const concurrency = pictureBoundsConcurrency();
  const deadline = Date.now() + pictureBoundsMaxDurationMs();
  const candidates: CatalogItem[] = [];

  for (const it of items) {
    if (it.category !== category) continue;
    if (!catalogItemNeedsPictureBounds(it)) continue;
    const entry = roots.find((r) => r.id === it.root);
    if (!entry) continue;
    const base = it.fileName || path.basename(it.path.replace(/\\/g, "/"));
    if (!isVideoFile(base) || isAudioFile(base)) continue;
    candidates.push(it);
  }

  const totalMissing = candidates.length;
  if (totalMissing === 0) return 0;

  let probed = 0;
  let failed = 0;
  let done = 0;
  let timedOut = false;
  let candidateOffset = 0;

  async function processOne(it: CatalogItem): Promise<void> {
    if (Date.now() >= deadline) {
      timedOut = true;
      return;
    }
    const entry = roots.find((r) => r.id === it.root);
    if (!entry) {
      failed++;
      done++;
      onProgress?.({ done, total: totalMissing });
      return;
    }
    let bounds: PictureBounds | null = null;
    try {
      bounds = await probePictureBoundsForItem(storage, entry, it);
    } catch {
      bounds = null;
    }
    if (Date.now() >= deadline) timedOut = true;
    done++;
    onProgress?.({ done, total: totalMissing });
    if (bounds == null) {
      failed++;
      return;
    }
    try {
      await persistPictureBounds(entry, it.path, it, bounds);
      probed++;
    } catch {
      failed++;
    }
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

  onProgress?.({ done: 0, total: totalMissing });

  while (
    candidateOffset < candidates.length &&
    !timedOut &&
    Date.now() < deadline
  ) {
    const batchEnd = Math.min(
      candidateOffset + maxItemsPerBatch,
      candidates.length
    );
    const batch = candidates.slice(candidateOffset, batchEnd);
    candidateOffset = batchEnd;
    await processBatch(batch);
  }

  if (candidateOffset < candidates.length) timedOut = true;

  const remaining = totalMissing - done;
  if (remaining > 0) {
    console.log(
      `[Home Cinema] Picture bounds backfill: ${remaining} item(s) remaining${timedOut ? " (time budget)" : ""}.`
    );
  }

  console.log(
    `[Home Cinema] Picture bounds backfill summary: probed=${probed} failed=${failed}${remaining > 0 ? ` remaining=${remaining}` : ""}${timedOut ? " time_budget" : ""}`
  );

  return probed;
}

/** Non-blocking enqueue for Fix metadata / deferred hydration paths. */
export function enqueuePictureBoundsProbe(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  item: CatalogItem
): void {
  if (!pictureBoundsEnabled() || !catalogItemNeedsPictureBounds(item)) return;
  void (async () => {
    try {
      await waitUntilProbeAllowed();
      const bounds = await probePictureBoundsForItem(storage, entry, item);
      if (bounds) {
        await persistPictureBounds(entry, item.path, item, bounds);
      }
    } catch (e) {
      console.warn(
        "[Home Cinema] picture bounds probe:",
        e instanceof Error ? e.message : e
      );
    }
  })();
}
