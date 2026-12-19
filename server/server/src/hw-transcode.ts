import { spawnSync } from "node:child_process";

export type CastHwAccelMode = "nvenc" | "software";

let nvencProbe: boolean | null = null;
let nvencRuntimeProbe: boolean | null = null;

function envTrim(key: string): string {
  return (process.env[key] ?? "").trim();
}

export function castHwAccelEnv(): string {
  return envTrim("CAST_HWACCEL").toLowerCase() || "auto";
}

export function castMaxHeight(): number | null {
  const raw = envTrim("CAST_MAX_HEIGHT");
  if (!raw) return 1080;
  const n = Number(raw);
  if (!Number.isFinite(n) || n <= 0) return null;
  return Math.floor(n);
}

export function castNvencPreset(): string {
  return envTrim("CAST_NVENC_PRESET") || "p4";
}

export function castNvencCq(): number {
  const raw = envTrim("CAST_NVENC_CQ");
  const n = raw ? Number(raw) : 20;
  return Number.isFinite(n) && n > 0 ? Math.floor(n) : 20;
}

export function castAudioBitrateK(): number {
  const raw = envTrim("CAST_AUDIO_BITRATE");
  if (!raw) return 192;
  const m = /^(\d+)(k)?$/i.exec(raw);
  if (!m) return 192;
  return Math.max(64, Math.min(512, Number(m[1])));
}

export function castStreamMode(): "hls" | "progressive" {
  const m = envTrim("CAST_STREAM_MODE").toLowerCase();
  return m === "progressive" ? "progressive" : "hls";
}

export function castHlsSegmentSec(): number {
  const raw = envTrim("CAST_HLS_SEGMENT_SEC");
  const n = raw ? Number(raw) : 4;
  if (!Number.isFinite(n) || n < 2) return 4;
  return Math.min(10, Math.floor(n));
}

/** Codecs Chromecast cannot play when stream-copied into MP4. */
export function codecNeedsCastTranscode(codec: string): boolean {
  const c = codec.toLowerCase();
  if (codecNeedsLegacyMpeg(c)) return true;
  return (
    c === "hevc" ||
    c === "h265" ||
    c === "vp9" ||
    c === "vp8" ||
    c === "av1" ||
    c.includes("hevc") ||
    c.includes("h265")
  );
}

function codecNeedsLegacyMpeg(codec: string): boolean {
  return (
    codec === "mpeg2video" ||
    codec.includes("mpeg2") ||
    codec === "mpeg1video" ||
    codec === "msmpeg4v2" ||
    codec === "msmpeg4v3"
  );
}

export function codecNeedsFmp4VideoTranscode(codec: string): boolean {
  return codecNeedsLegacyMpeg(codec.toLowerCase()) || codecNeedsCastTranscode(codec);
}

export function ffmpegEncodersList(): string {
  try {
    const r = spawnSync("ffmpeg", ["-hide_banner", "-encoders"], {
      encoding: "utf8",
      timeout: 10_000,
      maxBuffer: 512 * 1024,
    });
    return r.stdout ?? "";
  } catch {
    return "";
  }
}

export function ffmpegHwaccelsList(): string {
  try {
    const r = spawnSync("ffmpeg", ["-hide_banner", "-hwaccels"], {
      encoding: "utf8",
      timeout: 10_000,
      maxBuffer: 64 * 1024,
    });
    return r.stdout ?? "";
  } catch {
    return "";
  }
}

export function ffmpegHasNvenc(): boolean {
  if (nvencProbe !== null) return nvencProbe;
  const enc = ffmpegEncodersList();
  nvencProbe = /h264_nvenc/i.test(enc);
  return nvencProbe;
}

/** Encoder listed but CUDA init fails on this host (e.g. driver mismatch in Docker). */
export function ffmpegNvencRuntimeWorks(): boolean {
  if (nvencRuntimeProbe !== null) return nvencRuntimeProbe;
  if (!ffmpegHasNvenc()) {
    nvencRuntimeProbe = false;
    return false;
  }
  try {
    const r = spawnSync(
      "ffmpeg",
      [
        "-hide_banner",
        "-loglevel",
        "error",
        "-f",
        "lavfi",
        "-i",
        "nullsrc=s=256x256:d=0.1",
        "-c:v",
        "h264_nvenc",
        "-f",
        "null",
        "-",
      ],
      { encoding: "utf8", timeout: 15_000, maxBuffer: 64 * 1024 }
    );
    nvencRuntimeProbe = r.status === 0;
  } catch {
    nvencRuntimeProbe = false;
  }
  return nvencRuntimeProbe;
}

export function resolveCastHwAccel(): CastHwAccelMode {
  const mode = castHwAccelEnv();
  if (mode === "off" || mode === "software") {
    console.warn(
      `[HomeCinema] CAST_HWACCEL=${mode || "software"} — emergency software path; HW is required when GPU works`
    );
    return "software";
  }
  const works = ffmpegNvencRuntimeWorks();
  if (works) return "nvenc";
  // GPU encode unavailable: fail-visible (no silent happy-path software).
  console.error(
    "[HomeCinema] NVENC unavailable — cast HW encode cannot run. " +
      "Fix CUDA/NVENC drivers, or set CAST_HWACCEL=software only as emergency."
  );
  if (mode === "nvenc") {
    throw new Error(
      "CAST_HWACCEL=nvenc required but NVENC runtime probe failed"
    );
  }
  return "software";
}

export function cudaDecoderForCodec(codec: string): string | null {
  const c = codec.toLowerCase();
  if (c === "h264" || c.includes("avc")) return "h264_cuvid";
  if (c === "hevc" || c === "h265") return "hevc_cuvid";
  if (c === "vp9") return "vp9_cuvid";
  if (c === "av1") return "av1_cuvid";
  if (c.includes("mpeg2") || c === "mpeg2video") return "mpeg2_cuvid";
  return null;
}

export type VideoTranscodePlan = {
  hwAccel: CastHwAccelMode;
  videoEncode: boolean;
  inputCodec: string | null;
  maxHeight: number | null;
};

export function planCastVideoTranscode(opts: {
  legacyByName: boolean;
  probedCodec: string | null;
  videoHeight?: number | null;
}): VideoTranscodePlan {
  const codec = opts.probedCodec?.toLowerCase() ?? null;
  const needsEncode =
    opts.legacyByName || (codec != null && codecNeedsCastTranscode(codec));
  const maxH = castMaxHeight();
  const height = opts.videoHeight ?? null;
  const needsScale =
    maxH != null && height != null && height > maxH + 2;
  return {
    hwAccel: resolveCastHwAccel(),
    videoEncode: needsEncode || needsScale,
    inputCodec: codec,
    maxHeight: needsScale ? maxH : null,
  };
}

export type HwVideoFfmpegArgs = {
  /** Must appear before `-i` (e.g. `-hwaccel cuda`). */
  inputArgs: string[];
  /** Video encode flags after stream `-map` (e.g. `-c:v h264_nvenc`). */
  outputArgs: string[];
  usesNvenc: boolean;
};

/** @deprecated use HwVideoFfmpegArgs */
export type HwVideoEncodeArgs = HwVideoFfmpegArgs;

/** Append ffmpeg video encode flags (NVENC or libx264). */
export function buildHwVideoEncodeArgs(
  plan: VideoTranscodePlan,
  opts?: { preferCpuDecode?: boolean }
): HwVideoFfmpegArgs {
  if (!plan.videoEncode) {
    return { inputArgs: [], outputArgs: ["-c:v", "copy"], usesNvenc: false };
  }
  const useNvenc =
    plan.hwAccel === "nvenc" && ffmpegNvencRuntimeWorks();
  if (useNvenc) {
    // SSH/storage pipes cannot NVDEC-decode reliably; NVENC encode alone still helps.
    const gpuDecode = !opts?.preferCpuDecode;
    const inputArgs = gpuDecode
      ? ["-hwaccel", "cuda", "-hwaccel_output_format", "cuda"]
      : [];
    const outputArgs: string[] = [];
    if (plan.maxHeight != null) {
      outputArgs.push(
        "-vf",
        gpuDecode
          ? `scale_cuda=-2:${plan.maxHeight}:format=nv12`
          : `scale=-2:${plan.maxHeight},format=yuv420p`
      );
    } else if (!gpuDecode) {
      outputArgs.push("-vf", "format=yuv420p");
    }
    outputArgs.push(
      "-c:v",
      "h264_nvenc",
      "-preset",
      castNvencPreset(),
      "-rc",
      "vbr",
      "-cq",
      String(castNvencCq()),
      "-profile:v",
      "high",
      "-level",
      "4.1"
    );
    return { inputArgs, outputArgs, usesNvenc: true };
  }
  const outputArgs: string[] = [];
  if (plan.maxHeight != null) {
    outputArgs.push("-vf", `scale=-2:${plan.maxHeight}`);
  }
  outputArgs.push(
    "-c:v",
    "libx264",
    "-preset",
    "veryfast",
    "-crf",
    "21",
    "-pix_fmt",
    "yuv420p",
    "-profile:v",
    "high",
    "-level",
    "4.1"
  );
  return { inputArgs: [], outputArgs, usesNvenc: false };
}

export function buildStereoAacAudioArgs(): string[] {
  const br = castAudioBitrateK();
  return [
    "-af",
    "aresample=async=1:first_pts=0",
    "-ac",
    "2",
    "-c:a",
    "aac",
    "-b:a",
    `${br}k`,
    "-profile:a",
    "aac_low",
  ];
}

/** Reset cached NVENC probe (tests). */
export function _resetHwTranscodeProbeForTest(): void {
  nvencProbe = null;
  nvencRuntimeProbe = null;
}
