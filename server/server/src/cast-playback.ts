import path from "node:path";

import { publicAppUrl } from "./public-app-url.js";

/** LAN-reachable API base Chromecast uses for media streams and session API (never loopback). */
export function castPlaybackBaseUrl(): string {
  const explicit = (process.env.CAST_PLAYBACK_BASE_URL ?? "").trim();
  if (explicit) return explicit.replace(/\/+$/, "");
  return publicAppUrl().replace(/\/+$/, "");
}

/**
 * HTTPS URL registered in Google Cast Developer Console (caf.html).
 * Uses PUBLIC_APP_URL when https, else CAST_RECEIVER_PUBLIC_URL, else playback base.
 */
export function castReceiverPublicUrl(): string {
  const explicit = (process.env.CAST_RECEIVER_PUBLIC_URL ?? "").trim();
  if (explicit) return explicit.replace(/\/+$/, "");
  const pub = publicAppUrl().replace(/\/+$/, "");
  try {
    if (new URL(pub).protocol === "https:") return pub;
  } catch {
    /* fall through */
  }
  return castPlaybackBaseUrl();
}

export function castReceiverAppId(): string {
  return (
    process.env.GOOGLE_CAST_RECEIVER_APP_ID ??
    process.env.CAST_RECEIVER_APP_ID ??
    ""
  ).trim();
}

/** True when Chromecast can reach the NAS HTTP API from the LAN. */
export function castPlaybackConfigured(): boolean {
  try {
    const h = new URL(castPlaybackBaseUrl()).hostname.toLowerCase();
    return h !== "127.0.0.1" && h !== "localhost" && h !== "::1";
  } catch {
    return false;
  }
}

/** MKV and legacy containers usually need server remux for Cast receivers. */
export function castFileNeedsRemux(filename: string): boolean {
  const ext = path.extname(filename).toLowerCase();
  return (
    ext === ".mkv" ||
    ext === ".avi" ||
    ext === ".wmv" ||
    ext === ".mpg" ||
    ext === ".mpeg" ||
    ext === ".ts" ||
    ext === ".m2ts" ||
    ext === ".vob"
  );
}

export function buildCastFilePlaybackUrl(
  root: number,
  rel: string,
  opts?: {
    remux?: boolean;
    startSec?: number;
    baseUrl?: string;
    audioIndex?: number | null;
    subtitleIndex?: number | null;
  }
): string {
  const base = (opts?.baseUrl ?? castPlaybackBaseUrl()).replace(/\/+$/, "");
  const u = new URL(`${base}/api/library/file`);
  u.searchParams.set("root", String(root));
  u.searchParams.set("path", rel.replace(/\\/g, "/"));
  u.searchParams.set("cast", "1");
  if (opts?.remux) u.searchParams.set("remux", "1");
  if (opts?.startSec != null && opts.startSec >= 0.05) {
    u.searchParams.set("startSec", opts.startSec.toFixed(3));
  }
  if (opts?.audioIndex != null && Number.isFinite(opts.audioIndex)) {
    u.searchParams.set("audioIndex", String(opts.audioIndex));
  }
  if (opts?.subtitleIndex != null && Number.isFinite(opts.subtitleIndex)) {
    u.searchParams.set("subtitleIndex", String(opts.subtitleIndex));
  }
  return u.href;
}
