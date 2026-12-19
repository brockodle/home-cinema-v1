import type { Context } from "hono";
import { createReadStream, statSync } from "node:fs";
import { Readable } from "node:stream";

function guessRomContentType(filename: string): string {
  const lower = filename.toLowerCase();
  if (lower.endsWith(".iso")) return "application/x-iso9660-image";
  if (lower.endsWith(".bin")) return "application/octet-stream";
  if (lower.endsWith(".cue")) return "application/x-cue";
  if (lower.endsWith(".zip")) return "application/zip";
  if (lower.endsWith(".7z")) return "application/x-7z-compressed";
  return "application/octet-stream";
}

export function respondWithRomFileRange(
  c: Context,
  filePath: string,
  filename: string,
  etag?: string
): Response {
  let size: number;
  try {
    size = statSync(filePath).size;
  } catch (e) {
    return c.json(
      {
        error: "file_missing",
        message: e instanceof Error ? e.message : String(e),
      },
      404
    );
  }

  const rangeHeader = c.req.header("Range");
  let start = 0;
  let end = size > 0 ? size - 1 : 0;
  let status = 200;
  const headers = new Headers();
  headers.set("Accept-Ranges", "bytes");
  headers.set("Cache-Control", "public, max-age=3600");
  headers.set("Content-Type", guessRomContentType(filename));
  headers.set("Content-Disposition", `attachment; filename="${filename.replace(/"/g, "")}"`);
  if (etag) headers.set("ETag", etag);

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
      status = 206;
      headers.set("Content-Range", `bytes ${start}-${end}/${size}`);
      headers.set("Content-Length", String(end - start + 1));
    }
  } else if (size > 0) {
    headers.set("Content-Length", String(size));
  }

  const rs = createReadStream(filePath, { start, end });
  const abortSignal = c.req.raw.signal;
  const onAbort = () => {
    try {
      rs.destroy();
    } catch {
      /* ignore */
    }
  };
  if (!abortSignal.aborted) {
    abortSignal.addEventListener("abort", onAbort, { once: true });
    rs.once("close", () => abortSignal.removeEventListener("abort", onAbort));
  } else {
    onAbort();
    return c.json({ error: "request_aborted" }, 400);
  }

  return new Response(Readable.toWeb(rs) as BodyInit, { status, headers });
}

export function romFileHeadResponse(
  filePath: string,
  filename: string,
  etag?: string
): Response {
  let size: number;
  try {
    size = statSync(filePath).size;
  } catch (e) {
    return new Response(
      JSON.stringify({
        error: "file_missing",
        message: e instanceof Error ? e.message : String(e),
      }),
      { status: 404, headers: { "Content-Type": "application/json" } }
    );
  }
  const headers = new Headers();
  headers.set("Accept-Ranges", "bytes");
  headers.set("Content-Length", String(size));
  headers.set("Content-Type", guessRomContentType(filename));
  if (etag) headers.set("ETag", etag);
  return new Response(null, { status: 200, headers });
}
