import { spawn } from "node:child_process";
import { isFfmpegAvailable } from "./remux.js";
import type { LibraryFileRef } from "./library-file-ref.js";
import { buildLibraryInternalFileUrl } from "./library-internal-file-url.js";
import {
  readCachedMuxedSubtitleSrt,
  writeCachedMuxedSubtitleSrt,
} from "./subtitle-local-cache.js";

const EXTRACT_TIMEOUT_MS = 120_000;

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

/**
 * Extract one embedded subtitle stream to SRT (cached per root/path/index).
 */
export async function extractEmbeddedSubtitleSrt(
  inputUrl: string,
  rootId: number,
  normRel: string,
  subtitleIndex: number,
  signal?: AbortSignal
): Promise<{ text: string; cached: boolean }> {
  if (!isFfmpegAvailable()) {
    throw new Error("ffmpeg_missing");
  }
  if (!Number.isFinite(subtitleIndex) || subtitleIndex < 0) {
    throw new Error("bad_subtitle_index");
  }
  const cached = await readCachedMuxedSubtitleSrt(
    rootId,
    normRel,
    subtitleIndex
  );
  if (cached != null && cached.trim().length > 0) {
    return { text: cached, cached: true };
  }
  const text = await runFfmpegExtractSubtitle(
    inputUrl,
    Math.floor(subtitleIndex),
    signal
  );
  await writeCachedMuxedSubtitleSrt(rootId, normRel, text, subtitleIndex);
  return { text, cached: false };
}
