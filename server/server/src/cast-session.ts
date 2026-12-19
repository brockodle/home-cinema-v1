import path from "node:path";

import { lookupCatalogDurationSecSync } from "./cast-session-duration.js";
import { buildCastHlsPlaybackUrl } from "./cast-hls.js";
import {
  buildCastFilePlaybackUrl,
  castFileNeedsRemux,
  castPlaybackBaseUrl,
} from "./cast-playback.js";
import { castStreamMode } from "./hw-transcode.js";

export interface CastQueueEntry {
  root: number;
  path: string;
  title?: string;
  subtitle?: string;
  posterUrl?: string;
}

export interface CastSession {
  sessionId: string;
  updatedAt: string;
  apiBase: string;
  root: number;
  path: string;
  title: string;
  subtitle: string;
  posterUrl: string | null;
  resumeSec: number;
  /** Full media duration from the sender; not overwritten by receiver progress patches. */
  fileDurationSec: number | null;
  durationSec: number | null;
  remux: boolean;
  streamMode: "hls" | "progressive";
  hlsUrl: string | null;
  /** Progressive fMP4 remux URL (Chromecast fallback when HLS load stalls). */
  progressiveRemuxUrl: string | null;
  transcodeState: "preparing" | "ready" | "error" | null;
  playbackUrl: string;
  queue: CastQueueEntry[];
  state: string;
  positionSec: number | null;
  errorMessage: string | null;
  audioIndex: number | null;
  subtitleIndex: number | null;
}

let current: CastSession | null = null;
const subscribers = new Set<(session: CastSession | null) => void>();

function emit(): void {
  const snap = current;
  for (const cb of [...subscribers]) {
    try {
      cb(snap);
    } catch (e) {
      console.warn("[Home Cinema] cast session subscriber error:", e);
    }
  }
}

export function subscribeCastSession(
  cb: (session: CastSession | null) => void
): () => boolean {
  subscribers.add(cb);
  return () => subscribers.delete(cb);
}

export function getCastSession(): CastSession | null {
  return current;
}

function newSessionId(): string {
  return `cast_${Date.now().toString(36)}_${Math.random().toString(36).slice(2, 8)}`;
}

function normRel(rel: string): string {
  return rel.replace(/\\/g, "/").replace(/^\/+/, "").trim();
}

function buildSession(
  body: Record<string, unknown>,
  prev: CastSession | null
): CastSession {
  const root = Number(body.root ?? prev?.root ?? 0);
  const rel = normRel(String(body.path ?? prev?.path ?? ""));
  if (!rel) throw new Error("missing_path");
  const base = path.basename(rel);
  const remux =
    body.remux === true ||
    (body.remux !== false && castFileNeedsRemux(base));
  const resumeSec = Math.max(
    0,
    Number(body.resumeSec ?? prev?.resumeSec ?? 0) || 0
  );
  let fileDurationSec: number | null =
    body.durationSec == null
      ? (prev?.fileDurationSec ?? prev?.durationSec ?? null)
      : Number.isFinite(Number(body.durationSec)) && Number(body.durationSec) > 0
        ? Number(body.durationSec)
        : null;
  if (fileDurationSec == null && rel) {
    fileDurationSec = lookupCatalogDurationSecSync(root, rel);
  }
  const apiBase = castPlaybackBaseUrl();
  // Remux casts always use incremental HLS — progressive full-file spool blocks on SSH/MKV.
  const streamMode: CastSession["streamMode"] = remux
    ? "hls"
    : castStreamMode();
  const pathChanged =
    prev != null && (prev.root !== root || prev.path !== rel);
  const sessionId =
    pathChanged || prev == null ? newSessionId() : prev.sessionId;
  const progressiveUrl = buildCastFilePlaybackUrl(root, rel, {
    remux,
    startSec: resumeSec >= 0.05 ? resumeSec : undefined,
    baseUrl: apiBase,
    audioIndex:
      body.audioIndex != null && Number.isFinite(Number(body.audioIndex))
        ? Number(body.audioIndex)
        : prev?.audioIndex ?? null,
    subtitleIndex: parseSubtitleIndex(body, prev),
  });
  const hlsUrl = remux ? buildCastHlsPlaybackUrl(sessionId, apiBase) : null;
  const playbackUrl = hlsUrl ?? progressiveUrl;
  const queue = Array.isArray(body.queue)
    ? body.queue
        .filter(
          (q): q is Record<string, unknown> =>
            Boolean(q) && typeof (q as { path?: unknown }).path === "string"
        )
        .filter((q) => String(q.path).trim())
        .map((q) => ({
          root: Number(q.root ?? root) || root,
          path: normRel(String(q.path)),
          title: typeof q.title === "string" ? q.title : undefined,
          subtitle: typeof q.subtitle === "string" ? q.subtitle : undefined,
          posterUrl: typeof q.posterUrl === "string" ? q.posterUrl : undefined,
        }))
    : (prev?.queue ?? []);
  const audioIndex =
    body.audioIndex != null && Number.isFinite(Number(body.audioIndex))
      ? Number(body.audioIndex)
      : (prev?.audioIndex ?? null);
  const subtitleIndex = parseSubtitleIndex(body, prev);

  return {
    sessionId,
    updatedAt: new Date().toISOString(),
    apiBase,
    root,
    path: rel,
    title: String(body.title ?? prev?.title ?? base).trim() || base,
    subtitle: String(body.subtitle ?? prev?.subtitle ?? "").trim(),
    posterUrl:
      body.posterUrl === null
        ? null
        : typeof body.posterUrl === "string" && body.posterUrl.trim()
          ? body.posterUrl.trim()
          : (prev?.posterUrl ?? null),
    resumeSec,
    fileDurationSec,
    durationSec: fileDurationSec,
    remux,
    streamMode,
    hlsUrl,
    progressiveRemuxUrl: remux ? progressiveUrl : null,
    transcodeState: remux ? "preparing" : "ready",
    playbackUrl,
    queue,
    state: "loading",
    positionSec: resumeSec > 0 ? resumeSec : null,
    errorMessage: null,
    audioIndex,
    subtitleIndex,
  };
}

function parseSubtitleIndex(
  body: Record<string, unknown>,
  prev: CastSession | null
): number | null {
  if (body.subtitleIndex === null) return null;
  if (body.subtitleIndex === -1) return null;
  if (
    body.subtitleIndex != null &&
    Number.isFinite(Number(body.subtitleIndex))
  ) {
    return Number(body.subtitleIndex);
  }
  return prev?.subtitleIndex ?? null;
}

export function upsertCastSession(body: Record<string, unknown>): CastSession {
  current = buildSession(body, current);
  emit();
  return current;
}

/** New cast play from desktop — always a fresh session id (not a receiver patch). */
export function replaceCastSession(body: Record<string, unknown>): CastSession {
  current = buildSession(body, null);
  emit();
  return current;
}

export function patchCastSession(
  body: Record<string, unknown>
): CastSession | null {
  if (!current) return null;
  if (body.advanceQueue === true && current.queue.length > 0) {
    const [next, ...rest] = current.queue;
    current = buildSession(
      {
        root: next.root,
        path: next.path,
        title: next.title,
        subtitle: next.subtitle,
        posterUrl: next.posterUrl ?? null,
        resumeSec: 0,
        queue: rest,
      },
      null
    );
    emit();
    return current;
  }
  const next: CastSession = {
    ...current,
    updatedAt: new Date().toISOString(),
    state: typeof body.state === "string" ? body.state : current.state,
    positionSec:
      body.positionSec === undefined
        ? current.positionSec
        : body.positionSec == null
          ? null
          : Math.max(0, Number(body.positionSec) || 0),
    // Keep fileDurationSec immutable; ignore receiver durationSec patches (they report stream-local length).
    durationSec: current.fileDurationSec,
    errorMessage:
      body.errorMessage === undefined
        ? current.errorMessage
        : body.errorMessage == null
          ? null
          : String(body.errorMessage),
  };
  current = next;
  emit();
  return current;
}

export function patchCastSessionFileDuration(
  sessionId: string,
  durationSec: number
): void {
  if (!current || current.sessionId !== sessionId) return;
  if (!Number.isFinite(durationSec) || durationSec <= 0) return;
  if (current.fileDurationSec != null && current.fileDurationSec > 0) return;
  current = {
    ...current,
    updatedAt: new Date().toISOString(),
    fileDurationSec: durationSec,
    durationSec,
  };
  emit();
}

export function patchCastTranscodeState(
  sessionId: string,
  transcodeState: "preparing" | "ready" | "error",
  errorMessage?: string | null
): void {
  if (!current || current.sessionId !== sessionId) return;
  current = {
    ...current,
    updatedAt: new Date().toISOString(),
    transcodeState,
    errorMessage:
      transcodeState === "error"
        ? (errorMessage ?? current.errorMessage ?? "transcode_failed")
        : current.errorMessage,
  };
  emit();
}

export function clearCastSession(): void {
  current = null;
  emit();
}

/** Test helper */
export function _resetCastSessionForTest(): void {
  current = null;
  subscribers.clear();
}
