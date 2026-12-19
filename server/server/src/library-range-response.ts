import type { Context } from "hono";
import { createReadStream, statSync } from "node:fs";
import { Readable } from "node:stream";
import { formatUnknownError } from "./format-unknown-error.js";
import type { LibraryFileRef } from "./library-file-ref.js";
import type { LibraryStoragePool } from "./library-storage-pool.js";
import { guessVideoContentType } from "./remux.js";
import {
  clampRangeEndToMaxSpan,
  smbMaxRangeChunkBytes,
  withReadableBackpressure,
} from "./stream-backpressure.js";

/**
 * Explicit CORS for raw `new Response(...)` media replies.
 * Hono's cors middleware does not always attach to hand-built Responses, and
 * reverse proxies (Caddy) may surface errors that browsers report as CORS.
 */
export function libraryMediaCorsHeaders(
  headers: Headers = new Headers()
): Headers {
  headers.set("Access-Control-Allow-Origin", "*");
  headers.set(
    "Access-Control-Allow-Headers",
    "Range, Content-Type, Authorization, Accept, Origin"
  );
  headers.set(
    "Access-Control-Expose-Headers",
    "Content-Length, Content-Range, Accept-Ranges"
  );
  headers.set("Access-Control-Allow-Methods", "GET, HEAD, OPTIONS");
  return headers;
}
/** Video/audio from [guessVideoContentType] plus stills/subtitles often fetched via `/api/library/file`. */
function guessLibraryFileContentType(logicalNameForMime: string): string | undefined {
  const fromVideo = guessVideoContentType(logicalNameForMime);
  if (fromVideo) return fromVideo;
  const lower = logicalNameForMime.toLowerCase();
  const base = lower.split("/").pop() ?? lower;
  if (base.endsWith(".png")) return "image/png";
  if (base.endsWith(".jpg") || base.endsWith(".jpeg")) return "image/jpeg";
  if (base.endsWith(".webp")) return "image/webp";
  if (base.endsWith(".gif")) return "image/gif";
  if (base.endsWith(".bmp")) return "image/bmp";
  if (base.endsWith(".svg") || base.endsWith(".svgz")) return "image/svg+xml";
  if (base.endsWith(".srt")) return "application/x-subrip; charset=utf-8";
  if (base.endsWith(".vtt")) return "text/vtt; charset=utf-8";
  return undefined;
}

export async function respondWithLibraryRange(
  c: Context,
  storage: LibraryStoragePool,
  ref: LibraryFileRef,
  logicalNameForMime: string
): Promise<Response> {
  let size: number;
  try {
    size = (await storage.stat(ref)).size;
  } catch (e) {
    return c.json(
      {
        error: "storage_stat_failed",
        message: formatUnknownError(e),
      },
      502
    );
  }

  const rangeHeader = c.req.header("Range");
  const probe = c.req.query("probe") === "1";
  let start = 0;
  let end = size > 0 ? size - 1 : 0;
  let status = 200;
  const headers = libraryMediaCorsHeaders();
  headers.set("Accept-Ranges", "bytes");
  headers.set("Cache-Control", "no-store");
  const ctGuess = guessLibraryFileContentType(logicalNameForMime);
  if (ctGuess) headers.set("Content-Type", ctGuess);
  /** Avoid keep-alive reuse glitches when VLC aborts overlapping byte-range reads on seek. */
  if (ctGuess?.startsWith("audio/") || ctGuess?.startsWith("video/")) {
    headers.set("Connection", "close");
  }

  if (rangeHeader) {
    const m = /^bytes=(\d*)-(\d*)$/.exec(rangeHeader.trim());
    if (m) {
      const a = m[1] ? Number(m[1]) : NaN;
      const b = m[2] ? Number(m[2]) : NaN;
      if (Number.isFinite(a) && a >= 0) start = Math.floor(a);
      if (Number.isFinite(b) && b >= 0) end = Math.floor(b);
      if (!Number.isFinite(a) && Number.isFinite(b)) {
        const n = Math.floor(b);
        start = Math.max(0, size - n);
        end = size - 1;
      }
      if (Number.isFinite(a) && !Number.isFinite(b)) {
        end = size - 1;
      }
      if (start > end || start >= size) {
        headers.set("Content-Range", `bytes */${size}`);
        return new Response(null, { status: 416, headers });
      }
      // Audio (FLAC/MP3/…) needs faithful open-ended ranges for HTML5 seeking.
      // SMB video still clamps to keep reverse-proxy / Node memory bounded.
      const isAudio = ctGuess?.startsWith("audio/") === true;
      if (!probe && !isAudio) {
        const maxSpan = smbMaxRangeChunkBytes();
        end = clampRangeEndToMaxSpan(start, end, size, maxSpan);
      }
      status = 206;
      headers.set("Content-Range", `bytes ${start}-${end}/${size}`);
      headers.set("Content-Length", String(end - start + 1));
    }
  } else {
    if (size > 0) headers.set("Content-Length", String(size));
  }

  let rs;
  try {
    rs = await storage.getReadStream(ref, { start, end });
  } catch (e) {
    return c.json(
      {
        error: "storage_stream_failed",
        message: formatUnknownError(e),
      },
      502
    );
  }

  const bridged = withReadableBackpressure(rs as Readable);
  const abortSignal = c.req.raw.signal;
  const onAbort = () => {
    try {
      rs.destroy();
      bridged.destroy();
    } catch {
      /* ignore */
    }
  };
  if (!abortSignal.aborted) {
    abortSignal.addEventListener("abort", onAbort, { once: true });
    bridged.once("close", () => abortSignal.removeEventListener("abort", onAbort));
  } else {
    onAbort();
    return c.json({ error: "request_aborted" }, 400);
  }

  return new Response(Readable.toWeb(bridged) as BodyInit, { status, headers });
}

/** Byte-range response for a local spooled file (e.g. Chromecast cast remux cache). */
export function respondWithLocalFileRange(
  c: Context,
  filePath: string,
  contentType: string
): Response {
  let size: number;
  try {
    size = statSync(filePath).size;
  } catch (e) {
    return c.json(
      {
        error: "cast_spool_missing",
        message: formatUnknownError(e),
      },
      404
    );
  }

  const rangeHeader = c.req.header("Range");
  let start = 0;
  let end = size > 0 ? size - 1 : 0;
  let status = 200;
  const headers = libraryMediaCorsHeaders();
  headers.set("Accept-Ranges", "bytes");
  headers.set("Cache-Control", "no-store");
  headers.set("Content-Type", contentType);
  headers.set("Connection", "close");

  if (rangeHeader) {
    const m = /^bytes=(\d*)-(\d*)$/.exec(rangeHeader.trim());
    if (m) {
      const a = m[1] ? Number(m[1]) : NaN;
      const b = m[2] ? Number(m[2]) : NaN;
      if (Number.isFinite(a) && a >= 0) start = Math.floor(a);
      if (Number.isFinite(b) && b >= 0) end = Math.floor(b);
      if (!Number.isFinite(a) && Number.isFinite(b)) {
        const n = Math.floor(b);
        start = Math.max(0, size - n);
        end = size - 1;
      }
      if (Number.isFinite(a) && !Number.isFinite(b)) {
        end = size - 1;
      }
      if (start > end || start >= size) {
        headers.set("Content-Range", `bytes */${size}`);
        return new Response(null, { status: 416, headers });
      }
      // Local spool / remux cache: honor full Range so HTML5 can scrub seamlessly
      // (no SMB backpressure concern on disk-backed files).
      status = 206;
      headers.set("Content-Range", `bytes ${start}-${end}/${size}`);
      headers.set("Content-Length", String(end - start + 1));
    }
  } else if (size > 0) {
    headers.set("Content-Length", String(size));
  }

  const rs = createReadStream(filePath, { start, end });
  const bridged = withReadableBackpressure(rs as Readable);
  const abortSignal = c.req.raw.signal;
  const onAbort = () => {
    try {
      rs.destroy();
      bridged.destroy();
    } catch {
      /* ignore */
    }
  };
  if (!abortSignal.aborted) {
    abortSignal.addEventListener("abort", onAbort, { once: true });
    bridged.once("close", () => abortSignal.removeEventListener("abort", onAbort));
  } else {
    onAbort();
    return c.json({ error: "request_aborted" }, 400);
  }

  return new Response(Readable.toWeb(bridged) as BodyInit, { status, headers });
}
