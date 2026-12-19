import { spawn, spawnSync } from "node:child_process";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { isFfmpegAvailable } from "./remux.js";
import type { LibraryFileRef } from "./library-file-ref.js";
import { buildLibraryInternalFileUrl } from "./library-internal-file-url.js";
import {
  readCachedMuxedSubtitleSrt,
  writeCachedMuxedSubtitleSrt,
} from "./subtitle-local-cache.js";
import {
  isPgsOcrAvailable,
  ocrPgsSubtitleToSrt,
} from "./subtitle-pgs-ocr.js";

const EXTRACT_TIMEOUT_MS = 120_000;

let _mkvextractOk: boolean | null = null;
let _mkvmergeOk: boolean | null = null;

export function isMkvextractAvailable(): boolean {
  if (_mkvextractOk != null) return _mkvextractOk;
  try {
    const r = spawnSync("mkvextract", ["--version"], {
      encoding: "utf8",
      timeout: 3000,
    });
    _mkvextractOk = r.status === 0;
  } catch {
    _mkvextractOk = false;
  }
  return _mkvextractOk;
}

function isMkvmergeAvailable(): boolean {
  if (_mkvmergeOk != null) return _mkvmergeOk;
  try {
    const r = spawnSync("mkvmerge", ["--version"], {
      encoding: "utf8",
      timeout: 3000,
    });
    _mkvmergeOk = r.status === 0;
  } catch {
    _mkvmergeOk = false;
  }
  return _mkvmergeOk;
}

/**
 * Prefer a bind-mounted absolute path for ffmpeg (fast, no HTTP loopback).
 * SSH-backed files still use the internal `/api/library/file` URL.
 */
export function subtitleExtractInputForFileRef(
  ref: LibraryFileRef,
  requestUrl: string,
  rootId: number,
  normRel: string
): string {
  if (ref.backend === "local") {
    return ref.absolutePath;
  }
  return buildLibraryInternalFileUrl(requestUrl, rootId, normRel);
}

function runFfmpegExtractSubtitle(
  inputUrl: string,
  subtitleIndex: number,
  signal?: AbortSignal
): Promise<string> {
  return new Promise((resolve, reject) => {
    const args = [
      "-hide_banner",
      "-loglevel",
      "error",
      "-nostdin",
      "-i",
      inputUrl,
      "-map",
      `0:${subtitleIndex}`,
      "-c:s",
      "srt",
      "-f",
      "srt",
      "pipe:1",
    ];
    const ff = spawn("ffmpeg", args, { stdio: ["ignore", "pipe", "pipe"] });
    const chunks: Buffer[] = [];
    const errChunks: Buffer[] = [];
    let settled = false;

    const finish = (fn: () => void) => {
      if (settled) return;
      settled = true;
      signal?.removeEventListener("abort", onAbort);
      fn();
    };

    const onAbort = () => {
      ff.kill("SIGKILL");
      finish(() => reject(new Error("subtitle_extract_aborted")));
    };
    signal?.addEventListener("abort", onAbort, { once: true });

    const timer = setTimeout(() => {
      ff.kill("SIGKILL");
      finish(() => reject(new Error("subtitle_extract_timeout")));
    }, EXTRACT_TIMEOUT_MS);

    ff.stdout?.on("data", (c: Buffer) => chunks.push(c));
    ff.stderr?.on("data", (c: Buffer) => errChunks.push(c));
    ff.on("error", (e) => {
      clearTimeout(timer);
      finish(() => reject(e));
    });
    ff.on("close", (code) => {
      clearTimeout(timer);
      if (code !== 0) {
        const err = Buffer.concat(errChunks).toString("utf8").trim();
        finish(() =>
          reject(
            new Error(
              err.length > 0 ? err.slice(0, 400) : `ffmpeg_exit_${code}`
            )
          )
        );
        return;
      }
      const text = Buffer.concat(chunks).toString("utf8");
      if (text.trim().length === 0) {
        finish(() => reject(new Error("subtitle_extract_empty")));
        return;
      }
      finish(() => resolve(text));
    });
  });
}

type MkvmergeTrack = {
  id?: number;
  type?: string;
  codec?: string;
  properties?: { number?: number; language?: string };
};

/**
 * Map ffprobe absolute stream index → mkvextract track id via mkvmerge -J.
 * Matches by track `properties.number` (1-based mkv number) or subtitle ordinal.
 */
export function mkvextractTrackIdForFfprobeIndex(
  mkvmergeJson: unknown,
  subtitleIndex: number
): number | null {
  if (!mkvmergeJson || typeof mkvmergeJson !== "object") return null;
  const tracks = (mkvmergeJson as { tracks?: unknown }).tracks;
  if (!Array.isArray(tracks)) return null;
  const typed = tracks.filter(
    (t): t is MkvmergeTrack => !!t && typeof t === "object"
  );
  const byNumber = typed.find(
    (t) =>
      t.type === "subtitles" &&
      typeof t.properties?.number === "number" &&
      t.properties.number - 1 === subtitleIndex
  );
  if (byNumber && typeof byNumber.id === "number") return byNumber.id;

  // Fallback: nth subtitle track whose id equals stream index (common for simple MKVs).
  const byId = typed.find(
    (t) => t.type === "subtitles" && t.id === subtitleIndex
  );
  if (byId && typeof byId.id === "number") return byId.id;

  const subs = typed.filter((t) => t.type === "subtitles");
  // Heuristic: ffprobe index often equals container stream order; pick subtitle
  // whose id is closest but ≤ subtitleIndex among subtitle tracks.
  const le = subs
    .filter((t) => typeof t.id === "number" && (t.id as number) <= subtitleIndex)
    .sort((a, b) => (b.id as number) - (a.id as number));
  if (le[0] && typeof le[0].id === "number") return le[0].id;
  return typeof subs[0]?.id === "number" ? subs[0].id : null;
}

function runMkvextractSubtitle(
  localMkvPath: string,
  subtitleIndex: number
): string {
  if (!isMkvextractAvailable() || !isMkvmergeAvailable()) {
    throw new Error("mkvextract_missing");
  }
  const merge = spawnSync("mkvmerge", ["-J", localMkvPath], {
    encoding: "utf8",
    timeout: 60_000,
    maxBuffer: 8 * 1024 * 1024,
  });
  if (merge.status !== 0) {
    throw new Error(
      (merge.stderr || merge.stdout || "mkvmerge_failed").toString().slice(0, 400)
    );
  }
  let json: unknown;
  try {
    json = JSON.parse(merge.stdout || "{}");
  } catch {
    throw new Error("mkvmerge_json_parse");
  }
  const tid = mkvextractTrackIdForFfprobeIndex(json, subtitleIndex);
  if (tid == null) {
    throw new Error("mkvextract_track_not_found");
  }
  const dir = mkdtempSync(path.join(tmpdir(), "hc-sub-"));
  const outFile = path.join(dir, "track.srt");
  try {
    const ext = spawnSync(
      "mkvextract",
      ["tracks", localMkvPath, `${tid}:${outFile}`],
      { encoding: "utf8", timeout: EXTRACT_TIMEOUT_MS }
    );
    if (ext.status !== 0) {
      throw new Error(
        (ext.stderr || ext.stdout || "mkvextract_failed").toString().slice(0, 400)
      );
    }
    let text = readFileSync(outFile, "utf8");
    // Some extracts are ASS/SSA — leave as-is if already SRT-like; otherwise wrap failed.
    if (text.trim().length === 0) {
      // Try .sup / .ass extension variants mkvextract may write
      const altAss = path.join(dir, "track.ass");
      try {
        text = readFileSync(altAss, "utf8");
      } catch {
        throw new Error("mkvextract_empty");
      }
    }
    if (text.trim().length === 0) throw new Error("mkvextract_empty");
    // If ASS, convert via ffmpeg pipe
    if (/^\[Script Info\]/im.test(text) || /Dialogue:/i.test(text)) {
      writeFileSync(outFile, text, "utf8");
      const conv = spawnSync(
        "ffmpeg",
        [
          "-hide_banner",
          "-loglevel",
          "error",
          "-i",
          outFile,
          "-c:s",
          "srt",
          "-f",
          "srt",
          "pipe:1",
        ],
        { encoding: "utf8", timeout: 60_000, maxBuffer: 16 * 1024 * 1024 }
      );
      if (conv.status !== 0 || !(conv.stdout ?? "").trim()) {
        throw new Error("mkvextract_ass_convert_failed");
      }
      return conv.stdout;
    }
    return text;
  } finally {
    try {
      rmSync(dir, { recursive: true, force: true });
    } catch {
      /* ignore */
    }
  }
}

function looksLikeLocalMkv(inputUrl: string): boolean {
  if (inputUrl.startsWith("http://") || inputUrl.startsWith("https://")) {
    return false;
  }
  return /\.mkv$/i.test(inputUrl) || /\.mks$/i.test(inputUrl);
}

function isBitmapSubtitleExtractError(msg: string): boolean {
  return /bitmap|dvd_subtitle|hdmv_pgs|pgssub|dvb_subtitle|Subtitle encoding currently only possible/i.test(
    msg
  );
}

/**
 * Extract one embedded subtitle stream to SRT (cached per root/path/index).
 * Text: ffmpeg → mkvextract. Bitmap/PGS: OCR (pgsrip) when available.
 */
export async function extractEmbeddedSubtitleSrt(
  inputUrl: string,
  rootId: number,
  normRel: string,
  subtitleIndex: number,
  signal?: AbortSignal,
  opts?: { language?: string }
): Promise<{
  text: string;
  cached: boolean;
  via?: "ffmpeg" | "mkvextract" | "pgs_ocr";
}> {
  if (!isFfmpegAvailable()) {
    throw new Error("ffmpeg_missing");
  }
  if (!Number.isFinite(subtitleIndex) || subtitleIndex < 0) {
    throw new Error("bad_subtitle_index");
  }
  const idx = Math.floor(subtitleIndex);
  const cached = await readCachedMuxedSubtitleSrt(
    rootId,
    normRel,
    idx,
    "embedded"
  );
  if (cached != null && cached.trim().length > 0) {
    return { text: cached, cached: true };
  }

  let text: string;
  let via: "ffmpeg" | "mkvextract" | "pgs_ocr" = "ffmpeg";
  try {
    text = await runFfmpegExtractSubtitle(inputUrl, idx, signal);
  } catch (ffmpegErr) {
    const msg = ffmpegErr instanceof Error ? ffmpegErr.message : String(ffmpegErr);
    if (isBitmapSubtitleExtractError(msg)) {
      if (!isPgsOcrAvailable()) {
        throw new Error(
          "Bitmap/PGS subtitles need OCR on the server " +
            "(install pgsrip: pip install 'pgsrip[rapidocr]'). " +
            msg.slice(0, 160)
        );
      }
      if (signal?.aborted) throw new Error("subtitle_extract_aborted");
      text = await ocrPgsSubtitleToSrt(
        inputUrl,
        idx,
        opts?.language,
        signal
      );
      via = "pgs_ocr";
    } else if (looksLikeLocalMkv(inputUrl) && isMkvextractAvailable()) {
      try {
        text = runMkvextractSubtitle(inputUrl, idx);
        via = "mkvextract";
      } catch (mkvErr) {
        const m2 = mkvErr instanceof Error ? mkvErr.message : String(mkvErr);
        if (isBitmapSubtitleExtractError(m2) && isPgsOcrAvailable()) {
          text = await ocrPgsSubtitleToSrt(
            inputUrl,
            idx,
            opts?.language,
            signal
          );
          via = "pgs_ocr";
        } else {
          throw new Error(
            `ffmpeg: ${msg.slice(0, 200)}; mkvextract: ${m2.slice(0, 200)}`
          );
        }
      }
    } else {
      throw ffmpegErr;
    }
  }

  await writeCachedMuxedSubtitleSrt(rootId, normRel, text, idx, "embedded");
  return { text, cached: false, via };
}
