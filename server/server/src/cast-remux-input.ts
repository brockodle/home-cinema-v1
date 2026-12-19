import { spawnSync } from "node:child_process";
import type { Readable } from "node:stream";

import { buildLibraryInternalFileUrl } from "./library-internal-file-url.js";
import type { LibraryFileRef } from "./library-file-ref.js";
import type { LibraryStoragePool } from "./library-storage-pool.js";
import { ffprobeHttpVideoCodec, isFfmpegAvailable } from "./remux.js";

export type CastRemuxInput =
  | { kind: "path"; path: string }
  | { kind: "http"; url: string }
  | { kind: "storage"; readFull: () => Promise<Readable> };

export type ResolveCastRemuxInputOpts = {
  /**
   * Resume / scrub offset. SSH pipes are not seekable — `-ss` before `-i pipe:0`
   * forces ffmpeg to read+discard from byte 0 (looks hung on continue-watching).
   * When set, use path or raw HTTP so ffmpeg can seek.
   */
  startSec?: number;
};

/** ffmpeg/ffprobe input: local path, SSH storage pipe, or loopback HTTP fallback. */
export function resolveCastRemuxInput(
  storage: LibraryStoragePool,
  ref: LibraryFileRef,
  requestUrl: string,
  rootId: number,
  rel: string,
  opts?: ResolveCastRemuxInputOpts
): CastRemuxInput {
  const startSec = opts?.startSec;
  const resuming =
    startSec != null && Number.isFinite(startSec) && startSec > 0.05;

  if (ref.backend === "local") {
    return { kind: "path", path: ref.absolutePath };
  }

  // Resume on SSH: raw file HTTP (no remux) so `-ss` can seek — same pattern as cast HLS.
  if (resuming) {
    return {
      kind: "http",
      url: buildLibraryInternalFileUrl(requestUrl, rootId, rel),
    };
  }

  return {
    kind: "storage",
    readFull: () => storage.getReadStream(ref),
  };
}

/** HTTP URL for ffprobe codec checks on SSH-backed files (wide range reads). */
export function castRemuxProbeUrl(
  requestUrl: string,
  rootId: number,
  rel: string
): string {
  return buildLibraryInternalFileUrl(requestUrl, rootId, rel);
}

/** Probe video codec for cast transcode planning. Skips loopback HTTP for storage pipes. */
export function probeCastVideoCodec(
  input: CastRemuxInput,
  probeHttpUrl: string
): string | null {
  if (!isFfmpegAvailable()) return null;
  // SSH storage pipes: avoid loopback ffprobe (slow, can deadlock warm/HLS handlers).
  if (input.kind === "storage") return null;
  if (input.kind === "path") {
    try {
      const r = spawnSync(
        "ffprobe",
        [
          "-v",
          "error",
          "-select_streams",
          "v:0",
          "-show_entries",
          "stream=codec_name",
          "-of",
          "default=nw=1:nk=1",
          input.path,
        ],
        { encoding: "utf8", timeout: 25_000, maxBuffer: 64 * 1024 }
      );
      if (r.status !== 0) return null;
      const s = (r.stdout ?? "").trim().toLowerCase();
      return s.length > 0 ? s : null;
    } catch {
      return null;
    }
  }
  return ffprobeHttpVideoCodec(probeHttpUrl);
}
