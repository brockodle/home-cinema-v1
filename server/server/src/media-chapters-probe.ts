/**
 * ffprobe chapter list for binge / credit-start detection.
 * Same loopback HTTP probe pattern as [media-streams-probe.ts].
 */

import { spawn } from "node:child_process";
import { buildLibraryFileProbeHttpUrl } from "./audio-tags-ffprobe.js";
import { isFfmpegAvailable } from "./remux.js";

export type MediaChapter = {
  startSec: number;
  endSec: number;
  title: string;
};

const CREDIT_TITLE = /\b(credit|ending|outro)\b/i;
const INTRO_TITLE = /\b(opening|intro)\b/i;

/** Parse ffprobe `-show_chapters` JSON (exported for tests). */
export function parseChaptersFromFfprobeRoot(j: unknown): MediaChapter[] {
  if (!j || typeof j !== "object") return [];
  const chapters = (j as Record<string, unknown>)["chapters"];
  if (!Array.isArray(chapters)) return [];
  const out: MediaChapter[] = [];
  for (const raw of chapters) {
    if (!raw || typeof raw !== "object") continue;
    const ch = raw as Record<string, unknown>;
    const startRaw = ch["start_time"];
    const endRaw = ch["end_time"];
    const start =
      typeof startRaw === "number"
        ? startRaw
        : typeof startRaw === "string"
          ? Number(startRaw)
          : NaN;
    const end =
      typeof endRaw === "number"
        ? endRaw
        : typeof endRaw === "string"
          ? Number(endRaw)
          : NaN;
    if (!Number.isFinite(start) || start < 0) continue;
    if (!Number.isFinite(end) || end <= start) continue;
    let title = "";
    const tags = ch["tags"];
    if (tags && typeof tags === "object") {
      const t = (tags as Record<string, unknown>)["title"];
      if (typeof t === "string") title = t.trim();
    }
    out.push({ startSec: start, endSec: end, title });
  }
  return out.sort((a, b) => a.startSec - b.startSec);
}

/**
 * Pick the last chapter that looks like credits, starting in the second half of the file.
 */
export function inferCreditStartSec(
  chapters: MediaChapter[],
  durationSec: number
): number | null {
  if (chapters.length === 0 || durationSec <= 0) return null;
  const minStart = durationSec * 0.5;
  let best: MediaChapter | null = null;
  for (const ch of chapters) {
    if (ch.startSec < minStart) continue;
    if (INTRO_TITLE.test(ch.title)) continue;
    if (!CREDIT_TITLE.test(ch.title)) continue;
    if (best == null || ch.startSec > best.startSec) best = ch;
  }
  return best != null ? best.startSec : null;
}

const CACHE_TTL_MS = 10 * 60 * 1000;
type CacheEntry = {
  at: number;
  chapters: MediaChapter[];
  creditStartSec: number | null;
};
const probeCache = new Map<string, CacheEntry>();

function cacheKey(rootId: number, rel: string): string {
  return `${rootId}:${rel.replace(/\\/g, "/")}`;
}

export function probeChaptersFromHttpUrlAsync(
  httpUrl: string
): Promise<MediaChapter[] | null> {
  if (!isFfmpegAvailable()) return Promise.resolve(null);
  return new Promise((resolve) => {
    const child = spawn(
      "ffprobe",
      [
        "-v",
        "error",
        "-print_format",
        "json",
        "-show_chapters",
        "-show_entries",
        "chapter=start_time,end_time:chapter_tags=title",
        httpUrl,
      ],
      { stdio: ["ignore", "pipe", "pipe"], windowsHide: true }
    );
    let stdout = "";
    let settled = false;
    const finish = (v: MediaChapter[] | null) => {
      if (settled) return;
      settled = true;
      clearTimeout(to);
      resolve(v);
    };
    const maxBuffer = 4 * 1024 * 1024;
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
        finish(parseChaptersFromFfprobeRoot(j));
      } catch {
        finish(null);
      }
    });
  });
}

export type ChaptersProbeResult = {
  chapters: MediaChapter[];
  creditStartSec: number | null;
};

export async function probeChaptersForLibraryFile(
  rootId: number,
  rel: string,
  durationSec: number | null
): Promise<ChaptersProbeResult | null> {
  if (!isFfmpegAvailable()) return null;
  const key = cacheKey(rootId, rel);
  const hit = probeCache.get(key);
  if (hit && Date.now() - hit.at < CACHE_TTL_MS) {
    return { chapters: hit.chapters, creditStartSec: hit.creditStartSec };
  }

  const httpUrl = buildLibraryFileProbeHttpUrl(rootId, rel);
  if (!httpUrl) return null;

  const chapters = await probeChaptersFromHttpUrlAsync(httpUrl);
  if (chapters == null) return null;

  const dur =
    durationSec != null && Number.isFinite(durationSec) && durationSec > 0
      ? durationSec
      : chapters.length > 0
        ? chapters[chapters.length - 1]!.endSec
        : 0;
  const creditStartSec =
    dur > 0 ? inferCreditStartSec(chapters, dur) : null;

  probeCache.set(key, {
    at: Date.now(),
    chapters,
    creditStartSec,
  });
  return { chapters, creditStartSec };
}
