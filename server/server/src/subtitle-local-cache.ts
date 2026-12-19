import { createHash } from "node:crypto";
import { constants } from "node:fs";
import { access, mkdir, readFile, writeFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";
import type { SubtitleSource } from "./subtitle-source.js";

const __dirname = path.dirname(fileURLToPath(import.meta.url));

export function subtitleLocalCacheDir(): string {
  const fromEnv = (process.env.SUBTITLE_CACHE_DIR ?? "").trim();
  if (fromEnv) {
    return path.isAbsolute(fromEnv) ? fromEnv : path.join(process.cwd(), fromEnv);
  }
  return path.join(__dirname, "..", "data", "subtitles");
}

/**
 * Cache key slots (stable — do not change suffixes for existing keys):
 * - subdl / default: root + path (no suffix) — last downloaded online SRT
 * - embedded: root + path + `\0sub:N`
 * - sibling: root + path + `\0src:sibling`
 */
function cacheKeyHex(
  rootId: number,
  normRel: string,
  opts?: { subtitleIndex?: number; source?: SubtitleSource }
): string {
  const source = opts?.source;
  let sub = "";
  if (source === "sibling") {
    sub = "\0src:sibling";
  } else if (
    opts?.subtitleIndex != null &&
    Number.isFinite(opts.subtitleIndex) &&
    opts.subtitleIndex >= 0
  ) {
    sub = `\0sub:${Math.floor(opts.subtitleIndex)}`;
  }
  // subdl and bare (no index) share the historical no-suffix key.
  return createHash("sha256")
    .update(`${rootId}\0${normRel}${sub}`, "utf8")
    .digest("hex");
}

function absoluteCachePath(
  rootId: number,
  normRel: string,
  opts?: { subtitleIndex?: number; source?: SubtitleSource }
): string {
  const hex = cacheKeyHex(rootId, normRel, opts);
  if (!/^[a-f0-9]{64}$/.test(hex)) {
    throw new Error("subtitle_cache_bad_key");
  }
  return path.join(subtitleLocalCacheDir(), `${hex}.srt`);
}

function assertUnderCache(abs: string): string | null {
  const resolved = path.resolve(abs);
  const base = path.resolve(subtitleLocalCacheDir());
  if (!resolved.startsWith(base + path.sep) && resolved !== base) return null;
  return resolved;
}

async function fileExists(abs: string): Promise<boolean> {
  try {
    await access(abs, constants.F_OK);
    return true;
  } catch {
    return false;
  }
}

/** Absolute path for a cache slot (for file serving / sideload). */
export function cachedSubtitleAbsolutePath(
  rootId: number,
  normRel: string,
  opts?: { subtitleIndex?: number; source?: SubtitleSource }
): string {
  return absoluteCachePath(rootId, normRel, opts);
}

export async function readCachedMuxedSubtitleSrt(
  rootId: number,
  normRel: string,
  subtitleIndex?: number,
  source?: SubtitleSource
): Promise<string | null> {
  const resolvedSource: SubtitleSource =
    source ?? (subtitleIndex != null ? "embedded" : "subdl");
  const full = absoluteCachePath(rootId, normRel, {
    subtitleIndex,
    source: resolvedSource,
  });
  const safe = assertUnderCache(full);
  if (!safe) return null;
  if (!(await fileExists(safe))) return null;
  try {
    return await readFile(safe, "utf8");
  } catch {
    return null;
  }
}

export async function writeCachedMuxedSubtitleSrt(
  rootId: number,
  normRel: string,
  utf8: string,
  subtitleIndex?: number,
  source?: SubtitleSource
): Promise<void> {
  const resolvedSource: SubtitleSource =
    source ?? (subtitleIndex != null ? "embedded" : "subdl");
  const full = absoluteCachePath(rootId, normRel, {
    subtitleIndex,
    source: resolvedSource,
  });
  const safe = assertUnderCache(full);
  if (!safe) throw new Error("subtitle_cache_path_escape");
  const dir = subtitleLocalCacheDir();
  await mkdir(dir, { recursive: true });
  await writeFile(safe, utf8, "utf8");
}
