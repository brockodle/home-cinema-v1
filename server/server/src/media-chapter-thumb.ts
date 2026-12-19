/**
 * Cached ffmpeg stills for Soft Stack chapter tiles.
 * Same loopback HTTP input pattern as media-streams / chapters probe.
 */

import { createHash } from "node:crypto";
import { spawn } from "node:child_process";
import { constants } from "node:fs";
import { access, mkdir, readFile, writeFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { buildLibraryFileProbeHttpUrl } from "./audio-tags-ffprobe.js";
import { isFfmpegAvailable } from "./remux.js";

const __dirname = path.dirname(fileURLToPath(import.meta.url));

const THUMB_WIDTH = 320;
const EXTRACT_TIMEOUT_MS = 28_000;

export function chapterThumbCacheDir(): string {
  const fromEnv = (process.env.CHAPTER_THUMB_CACHE_DIR ?? "").trim();
  if (fromEnv) {
    return path.isAbsolute(fromEnv)
      ? fromEnv
      : path.join(process.cwd(), fromEnv);
  }
  return path.join(__dirname, "..", "data", "chapter-thumbs");
}

function cacheKeyHex(
  rootId: number,
  normRel: string,
  startSec: number
): string {
  // Quantize to 100ms so near-identical seeks share a cache slot.
  const q = Math.round(Math.max(0, startSec) * 10) / 10;
  return createHash("sha256")
    .update(`${rootId}\0${normRel}\0${q}`, "utf8")
    .digest("hex");
}

async function fileExists(abs: string): Promise<boolean> {
  try {
    await access(abs, constants.R_OK);
    return true;
  } catch {
    return false;
  }
}

function extractChapterThumbWebp(
  ffmpegInput: string,
  startSec: number
): Promise<Buffer | null> {
  if (!isFfmpegAvailable()) return Promise.resolve(null);
  return new Promise((resolve) => {
    // Prefer -ss before -i for fast keyframe seek (local paths / HTTP).
    // Map video only — PGS/subtitle streams otherwise inflate probe cost.
    const args = [
      "-hide_banner",
      "-loglevel",
      "error",
      "-nostdin",
      "-ss",
      String(Math.max(0, startSec)),
      "-i",
      ffmpegInput,
      "-map",
      "0:v:0",
      "-frames:v",
      "1",
      "-vf",
      `scale=${THUMB_WIDTH}:-1:flags=fast_bilinear`,
      "-f",
      "webp",
      "-c:v",
      "libwebp",
      "-quality",
      "72",
      "pipe:1",
    ];
    const child = spawn("ffmpeg", args, {
      stdio: ["ignore", "pipe", "pipe"],
      windowsHide: true,
    });
    const chunks: Buffer[] = [];
    let settled = false;
    const finish = (v: Buffer | null) => {
      if (settled) return;
      settled = true;
      clearTimeout(to);
      resolve(v);
    };
    const to = setTimeout(() => {
      try {
        child.kill("SIGKILL");
      } catch {
        /* ignore */
      }
      finish(null);
    }, EXTRACT_TIMEOUT_MS);
    child.stdout?.on("data", (chunk: Buffer) => {
      chunks.push(chunk);
      // Soft cap ~2 MiB — chapter thumbs should be tiny.
      if (Buffer.concat(chunks).length > 2 * 1024 * 1024) {
        try {
          child.kill("SIGKILL");
        } catch {
          /* ignore */
        }
        finish(null);
      }
    });
    child.on("error", () => finish(null));
    child.on("close", (code) => {
      if (code !== 0 || chunks.length === 0) {
        finish(null);
        return;
      }
      finish(Buffer.concat(chunks));
    });
  });
}

export type ChapterThumbResult =
  | { ok: true; bytes: Buffer; contentType: "image/webp"; cacheHit: boolean }
  | { ok: false; error: "ffmpeg_missing" | "probe_failed" | "bad_start"; message?: string };

export type ChapterThumbInput = {
  rootId: number;
  rel: string;
  startSec: number;
  /**
   * Prefer bind-mounted absolute path when the library root is local.
   * HTTP Range seeks often fail mid-file on large MKVs via gateway/proxy.
   */
  localAbsolutePath?: string | null;
};

/**
 * Return a WebP still near [startSec] for Soft Stack chapter tiles.
 * Disk-caches under data/chapter-thumbs.
 */
export async function getChapterThumbForLibraryFile(
  rootIdOrOpts: number | ChapterThumbInput,
  relMaybe?: string,
  startSecMaybe?: number
): Promise<ChapterThumbResult> {
  const opts: ChapterThumbInput =
    typeof rootIdOrOpts === "number"
      ? {
          rootId: rootIdOrOpts,
          rel: relMaybe ?? "",
          startSec: startSecMaybe ?? NaN,
        }
      : rootIdOrOpts;
  const { rootId, rel, startSec } = opts;
  if (!Number.isFinite(startSec) || startSec < 0) {
    return { ok: false, error: "bad_start", message: "startSec must be >= 0" };
  }
  if (!isFfmpegAvailable()) {
    return {
      ok: false,
      error: "ffmpeg_missing",
      message: "Install ffmpeg on the server for chapter thumbnails.",
    };
  }

  const normRel = rel.replace(/\\/g, "/");
  const hex = cacheKeyHex(rootId, normRel, startSec);
  const dir = chapterThumbCacheDir();
  const abs = path.join(dir, `${hex}.webp`);
  if (await fileExists(abs)) {
    try {
      const bytes = await readFile(abs);
      if (bytes.length > 0) {
        return {
          ok: true,
          bytes,
          contentType: "image/webp",
          cacheHit: true,
        };
      }
    } catch {
      /* fall through to regenerate */
    }
  }

  const localAbs = (opts.localAbsolutePath ?? "").trim();
  let ffmpegInput: string | null = localAbs || null;
  if (!ffmpegInput) {
    ffmpegInput = buildLibraryFileProbeHttpUrl(rootId, rel);
  }
  if (!ffmpegInput) {
    return {
      ok: false,
      error: "probe_failed",
      message: "Media probe origin is not configured on the server.",
    };
  }

  const bytes = await extractChapterThumbWebp(ffmpegInput, startSec);
  if (!bytes || bytes.length === 0) {
    return {
      ok: false,
      error: "probe_failed",
      message: "ffmpeg could not extract a chapter still.",
    };
  }

  try {
    await mkdir(dir, { recursive: true });
    const tmp = `${abs}.tmp-${process.pid}`;
    await writeFile(tmp, bytes);
    const { rename } = await import("node:fs/promises");
    await rename(tmp, abs);
  } catch {
    /* best-effort cache; still return bytes */
  }

  return {
    ok: true,
    bytes,
    contentType: "image/webp",
    cacheHit: false,
  };
}
