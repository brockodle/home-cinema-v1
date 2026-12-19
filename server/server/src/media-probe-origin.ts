/**
 * Base URL for ffprobe/ffmpeg to read library files via this server's `GET /api/library/file`
 * from **loopback** (metadata, music tags, remux). Avoids using the client's LAN hostname
 * from `c.req.url`, which often fails from the server process (hairpin NAT).
 * Set from server port on startup; override with `HOME_CINEMA_PROBE_ORIGIN` if needed.
 */
let probeOrigin: string | null = null;

export function setMediaProbeOriginFromPort(port: number): void {
  if (!Number.isFinite(port) || port <= 0) return;
  probeOrigin = `http://127.0.0.1:${Math.floor(port)}`;
}

export function getMediaProbeOrigin(): string | null {
  const fromEnv = (process.env.HOME_CINEMA_PROBE_ORIGIN ?? "").trim();
  if (fromEnv) return fromEnv.replace(/\/+$/, "");
  return probeOrigin;
}
