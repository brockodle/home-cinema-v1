import { createRequire } from "node:module";

import { dmrMediaDurationSec } from "./cast-dmr-duration.js";
import { persistCastProgress } from "./cast-progress.js";
import { castAbsolutePositionSec } from "./cast-trimmed.js";
import { kickoffCastTranscode, abortCastTranscodeForSession } from "./cast-transcode-runner.js";
import { waitForCastHlsReady } from "./cast-hls.js";
import { castPlaybackContentType, type CastDmrPlayer } from "./cast-launcher.js";
import type { CastDevice } from "./cast-launcher.js";
import type { LibraryRootEntry } from "./library-config.js";
import type { LibraryStoragePool } from "./library-storage-pool.js";
import {
  getCastSession,
  patchCastSession,
  subscribeCastSession,
  type CastSession,
} from "./cast-session.js";
import { formatUnknownError } from "./format-unknown-error.js";

const require = createRequire(import.meta.url);
// eslint-disable-next-line @typescript-eslint/no-explicit-any
const Client = require("castv2-client").Client as any;

const BINGE_COUNTDOWN_MS = 8000;
const PROGRESS_INTERVAL_MS = 5000;

type MediaStatus = {
  playerState?: string;
  idleReason?: string;
  currentTime?: number;
  media?: { duration?: number; contentId?: string };
};

type DmrPlayer = CastDmrPlayer;

let activeMonitor: {
  device: CastDevice;
  player: DmrPlayer;
  client: InstanceType<typeof Client>;
  storage: LibraryStoragePool;
  roots: LibraryRootEntry[];
  progressTimer: ReturnType<typeof setInterval> | null;
  bingeTimer: ReturnType<typeof setTimeout> | null;
  onStatus: (status: unknown) => void;
  unsubSession: () => void;
  handlingEnd: boolean;
  reloading: boolean;
  boundSessionId: string | null;
  lastPositionSec: number | null;
} | null = null;

function absolutePositionSec(
  session: CastSession,
  streamLocalSec: number
): number {
  return castAbsolutePositionSec(session, streamLocalSec);
}

function sessionStateFromStatus(status: MediaStatus): string {
  const ps = (status.playerState ?? "").toUpperCase();
  if (ps === "PLAYING") return "playing";
  if (ps === "PAUSED") return "paused";
  if (ps === "BUFFERING") return "loading";
  if (ps === "IDLE") {
    if ((status.idleReason ?? "").toUpperCase() === "FINISHED") {
      return "ended";
    }
    return "paused";
  }
  return "loading";
}

function streamUrlForSession(session: CastSession): string {
  return session.streamMode === "hls" && session.hlsUrl
    ? session.hlsUrl
    : session.playbackUrl;
}

function loadMediaOnPlayer(
  player: DmrPlayer,
  session: CastSession
): Promise<void> {
  const streamUrl = streamUrlForSession(session);
  const contentType = castPlaybackContentType(streamUrl, {
    remux: session.remux,
    streamMode: session.streamMode,
    hlsUrl: session.hlsUrl,
  });
  const duration = dmrMediaDurationSec(session);
  const media: Record<string, unknown> = {
    contentId: streamUrl,
    contentType,
    streamType: "BUFFERED",
    metadata: session.title
      ? { type: 0, metadataType: 0, title: session.title }
      : undefined,
  };
  if (duration != null) media.duration = duration;
  return new Promise((resolve, reject) => {
    player.load(media, { autoplay: true }, (err) => {
      if (err) reject(err);
      else resolve();
    });
  });
}

async function flushCastProgress(
  session: CastSession,
  positionSec: number | null | undefined,
  completed = false
): Promise<void> {
  const pos =
    positionSec ??
    session.positionSec ??
    activeMonitor?.lastPositionSec ??
    session.resumeSec ??
    0;
  if (!completed && pos < 1) return;
  try {
    await persistCastProgress(session, { positionSec: pos, completed });
  } catch (e) {
    console.warn(
      "[Home Cinema] cast dmr progress save failed:",
      formatUnknownError(e)
    );
  }
}

async function reloadDmrForSession(
  session: CastSession,
  prevSessionId?: string
): Promise<void> {
  if (!activeMonitor) return;
  if (activeMonitor.reloading) return;
  activeMonitor.reloading = true;
  try {
    if (prevSessionId) abortCastTranscodeForSession(prevSessionId);
    if (session.remux) {
      kickoffCastTranscode(session, activeMonitor.storage, activeMonitor.roots);
      if (session.streamMode === "hls") {
        const ready = await waitForCastHlsReady(session.sessionId, 180_000);
        if (!ready) {
          patchCastSession({
            state: "error",
            errorMessage: "cast_hls_not_ready",
          });
          stopCastDmrMonitor();
          return;
        }
      }
    }
    activeMonitor.boundSessionId = session.sessionId;
    await loadMediaOnPlayer(activeMonitor.player, session);
    const resume = session.resumeSec > 0.05 ? session.resumeSec : 0;
    patchCastSession({
      state: "playing",
      positionSec: resume > 0 ? resume : 0,
      errorMessage: null,
    });
    console.log(
      `[Home Cinema] cast dmr reloaded ${session.path} on ${activeMonitor.device.name}`
    );
  } catch (e) {
    console.error(
      "[Home Cinema] cast dmr reload failed:",
      formatUnknownError(e)
    );
    patchCastSession({
      state: "error",
      errorMessage: formatUnknownError(e),
    });
    stopCastDmrMonitor();
  } finally {
    if (activeMonitor) activeMonitor.reloading = false;
  }
}

function applyStatusToSession(status: unknown): void {
  const st = status as MediaStatus;
  const session = getCastSession();
  if (!session || !activeMonitor) return;
  if (
    activeMonitor.boundSessionId &&
    session.sessionId !== activeMonitor.boundSessionId
  ) {
    return;
  }

  const state = sessionStateFromStatus(st);
  const pos =
    typeof st.currentTime === "number" && Number.isFinite(st.currentTime)
      ? absolutePositionSec(session, st.currentTime)
      : undefined;

  if (state === "ended") {
    void handleDmrPlaybackFinished(session, pos);
    return;
  }

  if (pos != null) activeMonitor.lastPositionSec = pos;

  const prevState = session.state;
  patchCastSession({
    state,
    ...(pos != null ? { positionSec: pos } : {}),
  });

  if (
    (state === "playing" || state === "paused") &&
    pos != null &&
    (prevState === "playing" ||
      prevState === "paused" ||
      prevState === "loading")
  ) {
    void flushCastProgress(session, pos, false);
  }
}

async function handleDmrPlaybackFinished(
  session: CastSession,
  positionSec?: number
): Promise<void> {
  if (!activeMonitor || activeMonitor.handlingEnd) return;
  activeMonitor.handlingEnd = true;

  const endPos =
    positionSec ??
    session.positionSec ??
    activeMonitor.lastPositionSec ??
    session.fileDurationSec ??
    0;

  await flushCastProgress(session, endPos, true);

  if (session.queue.length > 0) {
    patchCastSession({ state: "binge_countdown" });
    console.log(
      `[Home Cinema] cast dmr binge: advancing in ${BINGE_COUNTDOWN_MS / 1000}s (${session.queue.length} queued on ${activeMonitor.device.name})`
    );
    activeMonitor.bingeTimer = setTimeout(() => {
      void (async () => {
        try {
          const prevId = session.sessionId;
          patchCastSession({ advanceQueue: true });
          const next = getCastSession();
          if (!next || next.sessionId === prevId || !activeMonitor) {
            if (activeMonitor) activeMonitor.handlingEnd = false;
            return;
          }
          activeMonitor.boundSessionId = next.sessionId;
          activeMonitor.handlingEnd = false;
          await reloadDmrForSession(next, prevId);
          console.log(
            `[Home Cinema] cast dmr binge: now playing ${next.path} on ${activeMonitor.device.name}`
          );
        } catch (e) {
          console.error(
            "[Home Cinema] cast dmr binge advance failed:",
            formatUnknownError(e)
          );
          patchCastSession({
            state: "error",
            errorMessage: formatUnknownError(e),
          });
          stopCastDmrMonitor();
        }
      })();
    }, BINGE_COUNTDOWN_MS);
    return;
  }

  patchCastSession({ state: "ended" });
  console.log(
    `[Home Cinema] cast dmr playback finished on ${activeMonitor.device.name}`
  );
  stopCastDmrMonitor();
}

function onCastSessionChanged(session: CastSession | null): void {
  if (!activeMonitor || !session) return;
  if (activeMonitor.handlingEnd || activeMonitor.reloading) return;
  const bound = activeMonitor.boundSessionId;
  if (!bound || session.sessionId === bound) return;
  void (async () => {
    const prev = bound;
    activeMonitor!.boundSessionId = session.sessionId;
    await reloadDmrForSession(session, prev);
  })();
}

export function stopCastDmrMonitor(): void {
  const mon = activeMonitor;
  if (!mon) return;
  const session = getCastSession();
  if (session) {
    void flushCastProgress(
      session,
      mon.lastPositionSec ?? session.positionSec,
      false
    );
  }
  activeMonitor = null;
  if (mon.progressTimer) clearInterval(mon.progressTimer);
  if (mon.bingeTimer) clearTimeout(mon.bingeTimer);
  mon.unsubSession();
  try {
    mon.player.removeListener("status", mon.onStatus);
  } catch {
    /* ignore */
  }
  try {
    mon.client.close();
  } catch {
    /* ignore */
  }
}

/** Keep DMR connection open: PATCH position/state and advance binge queue on FINISHED. */
export function startCastDmrMonitor(opts: {
  device: CastDevice;
  player: DmrPlayer;
  client: InstanceType<typeof Client>;
  storage: LibraryStoragePool;
  roots: LibraryRootEntry[];
}): void {
  stopCastDmrMonitor();
  const session = getCastSession();
  const onStatus = (status: unknown) => {
    applyStatusToSession(status);
  };
  const unsubSession = subscribeCastSession(onCastSessionChanged);
  const unsubSessionFn = () => {
    unsubSession();
  };
  activeMonitor = {
    device: opts.device,
    player: opts.player,
    client: opts.client,
    storage: opts.storage,
    roots: opts.roots,
    progressTimer: null,
    bingeTimer: null,
    onStatus,
    unsubSession: unsubSessionFn,
    handlingEnd: false,
    reloading: false,
    boundSessionId: session?.sessionId ?? null,
    lastPositionSec: session?.positionSec ?? session?.resumeSec ?? null,
  };
  opts.player.on("status", onStatus);
  patchCastSession({ state: "playing", errorMessage: null });
  activeMonitor.progressTimer = setInterval(() => {
    if (!activeMonitor) return;
    activeMonitor.player.getStatus((err, status) => {
      if (err || !status || !activeMonitor) return;
      applyStatusToSession(status);
    });
  }, PROGRESS_INTERVAL_MS);
  setTimeout(() => {
    if (!activeMonitor) return;
    activeMonitor.player.getStatus((err, status) => {
      if (err || !status || !activeMonitor) return;
      applyStatusToSession(status);
    });
  }, 1500);
}

/** Test helper */
export function _resetCastDmrMonitorForTest(): void {
  stopCastDmrMonitor();
}

/** True when DMR monitor is connected (optionally for a specific session). */
export function isCastDmrMonitorActive(sessionId?: string): boolean {
  if (!activeMonitor) return false;
  if (sessionId != null && activeMonitor.boundSessionId !== sessionId) {
    return false;
  }
  return true;
}
