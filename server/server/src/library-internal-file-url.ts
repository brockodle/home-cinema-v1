import { getMediaProbeOrigin } from "./media-probe-origin.js";

/**
 * Loopback origin first (see [getMediaProbeOrigin]): ffprobe/ffmpeg read library files
 * via **this server's** `GET /api/library/file` when SSH-backed; local files use absolute paths.
 * Falls back to the incoming request host for tests.
 */
export function buildLibraryInternalFileUrl(
  requestUrl: string,
  rootId: number,
  rel: string
): string {
  const loopback = getMediaProbeOrigin();
  const origin =
    loopback ??
    (() => {
      const u = new URL(requestUrl);
      return `${u.protocol}//${u.host}`;
    })();
  const qs = new URLSearchParams();
  qs.set("root", String(rootId));
  qs.set("path", rel);
  qs.set("probe", "1");
  return `${origin}/api/library/file?${qs.toString()}`;
}
