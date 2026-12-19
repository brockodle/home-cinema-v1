/**
 * ffprobe container stream list for movie/TV playback options (audio / subtitles).
 * Same loopback HTTP probe pattern as [audio-tags-ffprobe.ts].
 */

import { spawn } from "node:child_process";
import {
  buildLibraryFileProbeHttpUrl,
} from "./audio-tags-ffprobe.js";
import { isFfmpegAvailable } from "./remux.js";

export type MediaStreamVideo = {
  index: number;
  codec?: string;
  language?: string;
  title?: string;
};

export type MediaStreamAudio = {
  index: number;
  codec?: string;
  channels?: number;
  language?: string;
  title?: string;
  default?: boolean;
};

export type MediaStreamSubtitle = {
  index: number;
  codec?: string;
  language?: string;
  title?: string;
  forced?: boolean;
  hearingImpaired?: boolean;
};

export type MediaStreamsPayload = {
  ok: true;
  streams: {
    video: MediaStreamVideo[];
    audio: MediaStreamAudio[];
    subtitles: MediaStreamSubtitle[];
  };
};

export type MediaStreamsError = {
  ok: false;
  error: "ffmpeg_missing" | "probe_failed";
  message?: string;
};

export type MediaStreamsResult = MediaStreamsPayload | MediaStreamsError;

function pickTagString(tags: unknown, ...keys: string[]): string | undefined {
  if (!tags || typeof tags !== "object") return undefined;
  const o = tags as Record<string, unknown>;
  for (const k of keys) {
    for (const [tk, tv] of Object.entries(o)) {
      if (tk.toLowerCase() === k.toLowerCase() && typeof tv === "string") {
        const t = tv.trim();
        if (t) return t;
      }
    }
  }
  return undefined;
}

function dispositionFlag(
  stream: Record<string, unknown>,
  key: string
): boolean {
  const d = stream["disposition"];
  if (!d || typeof d !== "object") return false;
  const v = (d as Record<string, unknown>)[key];
  return v === 1 || v === true;
}

function streamLanguage(stream: Record<string, unknown>): string | undefined {
  const tags = stream["tags"];
  return pickTagString(tags, "language", "lang");
}

function streamTitle(stream: Record<string, unknown>): string | undefined {
  const tags = stream["tags"];
  return pickTagString(tags, "title");
}

/** Parse ffprobe `-show_streams` JSON (exported for tests). */
export function parseMediaStreamsFromFfprobeRoot(j: unknown): MediaStreamsPayload["streams"] {
  const video: MediaStreamVideo[] = [];
  const audio: MediaStreamAudio[] = [];
  const subtitles: MediaStreamSubtitle[] = [];

  if (!j || typeof j !== "object") {
    return { video, audio, subtitles };
  }
  const streams = (j as Record<string, unknown>)["streams"];
  if (!Array.isArray(streams)) {
    return { video, audio, subtitles };
  }

  for (const raw of streams) {
    if (!raw || typeof raw !== "object") continue;
    const st = raw as Record<string, unknown>;
    const idxRaw = st["index"];
    const index =
      typeof idxRaw === "number" && Number.isFinite(idxRaw)
        ? Math.floor(idxRaw)
        : null;
    if (index == null || index < 0) continue;

    const codec = String(st["codec_name"] ?? st["codec_tag_string"] ?? "")
      .trim()
      .toLowerCase() || undefined;
    const kind = String(st["codec_type"] ?? "").toLowerCase();
    const lang = streamLanguage(st);
    const title = streamTitle(st);

    if (kind === "video") {
      video.push({ index, codec, language: lang, title });
      continue;
    }
    if (kind === "audio") {
      const chRaw = st["channels"];
      const channels =
        typeof chRaw === "number" && Number.isFinite(chRaw) && chRaw > 0
          ? Math.floor(chRaw)
          : undefined;
      audio.push({
        index,
        codec,
        channels,
        language: lang,
        title,
        default: dispositionFlag(st, "default"),
      });
      continue;
    }
    if (kind === "subtitle") {
      subtitles.push({
        index,
        codec,
        language: lang,
        title,
        forced: dispositionFlag(st, "forced"),
        hearingImpaired:
          dispositionFlag(st, "hearing_impaired") ||
          pickTagString(st["tags"], "hearing_impaired") === "1",
      });
    }
  }

  return { video, audio, subtitles };
}

const CACHE_TTL_MS = 10 * 60 * 1000;
const probeCache = new Map<string, { at: number; result: MediaStreamsPayload }>();

function cacheKey(rootId: number, rel: string): string {
  return `${rootId}:${rel.replace(/\\/g, "/")}`;
}

export function probeMediaStreamsFromHttpUrlAsync(
  httpUrl: string
): Promise<MediaStreamsPayload | null> {
  if (!isFfmpegAvailable()) return Promise.resolve(null);
  return new Promise((resolve) => {
    const child = spawn(
      "ffprobe",
      [
        "-v",
        "error",
        "-print_format",
        "json",
        "-show_format",
        "-show_streams",
        httpUrl,
      ],
      { stdio: ["ignore", "pipe", "pipe"], windowsHide: true }
    );
    let stdout = "";
    let settled = false;
    const finish = (v: MediaStreamsPayload | null) => {
      if (settled) return;
      settled = true;
      clearTimeout(to);
      resolve(v);
    };
    const maxBuffer = 12 * 1024 * 1024;
    const to = setTimeout(() => {
      child.kill("SIGKILL");
      finish(null);
    }, 22_000);

    child.stdout?.setEncoding("utf8");
    child.stdout?.on("data", (chunk: string) => {
      stdout += chunk;
      if (stdout.length > maxBuffer) {
        child.kill("SIGKILL");
        finish(null);
      }
    });
    child.on("error", () => finish(null));
    child.on("close", (code) => {
      if (code !== 0 || !stdout.trim()) {
        finish(null);
        return;
      }
      try {
        const j = JSON.parse(stdout) as unknown;
        finish({
          ok: true,
          streams: parseMediaStreamsFromFfprobeRoot(j),
        });
      } catch {
        finish(null);
      }
    });
  });
}

export async function probeMediaStreamsForLibraryFile(
  rootId: number,
  rel: string
): Promise<MediaStreamsResult> {
  if (!isFfmpegAvailable()) {
    return {
      ok: false,
      error: "ffmpeg_missing",
      message:
        "Install ffmpeg (and ffprobe) on the server for stream lists and remux playback.",
    };
  }

  const key = cacheKey(rootId, rel);
  const hit = probeCache.get(key);
  if (hit && Date.now() - hit.at < CACHE_TTL_MS) {
    return hit.result;
  }

  const httpUrl = buildLibraryFileProbeHttpUrl(rootId, rel);
  if (!httpUrl) {
    return {
      ok: false,
      error: "probe_failed",
      message: "Media probe origin is not configured on the server.",
    };
  }

  const probed = await probeMediaStreamsFromHttpUrlAsync(httpUrl);
  if (!probed) {
    return {
      ok: false,
      error: "probe_failed",
      message: "ffprobe could not read streams for this file.",
    };
  }

  probeCache.set(key, { at: Date.now(), result: probed });
  return probed;
}

/** Parse optional ffprobe absolute stream index from a query param. */
export function parseOptionalFfprobeStreamIndex(
  raw: string | undefined
): number | undefined {
  if (raw == null || raw === "") return undefined;
  const n = Number(raw);
  if (!Number.isFinite(n) || n < 0) return undefined;
  return Math.floor(n);
}

/**
 * Parse subtitle index query: absent = omit, negative = off (`null`), else stream index.
 */
export function parseOptionalFfprobeSubtitleIndex(
  raw: string | undefined
): number | null | undefined {
  if (raw === undefined) return undefined;
  if (raw === "") return undefined;
  const n = Number(raw);
  if (!Number.isFinite(n)) return undefined;
  if (n < 0) return null;
  return Math.floor(n);
}
