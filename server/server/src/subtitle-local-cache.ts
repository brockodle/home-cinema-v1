import { createHash } from "node:crypto";
import { constants } from "node:fs";
import { access, mkdir, readFile, writeFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));

export function subtitleLocalCacheDir(): string {
  const fromEnv = (process.env.SUBTITLE_CACHE_DIR ?? "").trim();
  if (fromEnv) {
    return path.isAbsolute(fromEnv) ? fromEnv : path.join(process.cwd(), fromEnv);
  }
  return path.join(__dirname, "..", "data", "subtitles");
}

function cacheKeyHex(
  rootId: number,
  normRel: string,
  subtitleIndex?: number
): string {
  const sub =
    subtitleIndex != null && Number.isFinite(subtitleIndex) && subtitleIndex >= 0
      ? `\0sub:${Math.floor(subtitleIndex)}`
      : "";
  return createHash("sha256")
    .update(`${rootId}\0${normRel}${sub}`, "utf8")
    .digest("hex");
}

function absoluteCachePath(
  rootId: number,
  normRel: string,
  subtitleIndex?: number
): string {
  const hex = cacheKeyHex(rootId, normRel, subtitleIndex);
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

export async function readCachedMuxedSubtitleSrt(
  rootId: number,
  normRel: string,
  subtitleIndex?: number
): Promise<string | null> {
  const full = absoluteCachePath(rootId, normRel, subtitleIndex);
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
  subtitleIndex?: number
): Promise<void> {
  const full = absoluteCachePath(rootId, normRel, subtitleIndex);
  const safe = assertUnderCache(full);
  if (!safe) throw new Error("subtitle_cache_path_escape");
  const dir = subtitleLocalCacheDir();
  await mkdir(dir, { recursive: true });
  await writeFile(safe, utf8, "utf8");
}
