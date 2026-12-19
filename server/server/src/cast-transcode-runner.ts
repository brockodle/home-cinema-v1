import path from "node:path";

import {
  abortCastHlsSession,
  inFlightCastHlsJob,
  startCastHlsForSession,
  waitForCastHlsReady,
} from "./cast-hls.js";
import {
  getCastSession,
  patchCastTranscodeState,
  type CastSession,
} from "./cast-session.js";
import { probeAndPatchCastSessionDuration } from "./cast-session-duration.js";
import { libraryPathToTargetEntry } from "./library-entry-path.js";
import type { LibraryRootEntry } from "./library-config.js";
import type { LibraryStoragePool } from "./library-storage-pool.js";
import { warmCastPlaybackUrl } from "./cast-remux-warm.js";
import { formatUnknownError } from "./format-unknown-error.js";

function streamOptsFromSession(session: CastSession) {
  const opts: {
    startSec?: number;
    audioIndex?: number;
    subtitleIndex?: number | null;
  } = {};
  if (session.resumeSec >= 0.05) opts.startSec = session.resumeSec;
  if (session.audioIndex != null) opts.audioIndex = session.audioIndex;
  if (session.subtitleIndex !== undefined) {
    opts.subtitleIndex = session.subtitleIndex;
  }
  return Object.keys(opts).length > 0 ? opts : undefined;
}

/** Kick off HLS or progressive warm-up for the active cast session. */
export function kickoffCastTranscode(
  session: CastSession,
  storage: LibraryStoragePool,
  roots: LibraryRootEntry[]
): void {
  if (!session.remux) {
    patchCastTranscodeState(session.sessionId, "ready");
    return;
  }

  patchCastTranscodeState(session.sessionId, "preparing");

  if (session.streamMode === "progressive") {
    void warmCastPlaybackUrl(session.playbackUrl).then((ok) => {
      const cur = getCastSession();
      if (cur?.sessionId !== session.sessionId) return;
      if (ok) {
        patchCastTranscodeState(session.sessionId, "ready");
      } else {
        patchCastTranscodeState(
          session.sessionId,
          "error",
          "cast_remux_warm_failed"
        );
      }
    });
    return;
  }

  const entry = roots.find((r) => r.id === session.root);
  if (!entry) {
    patchCastTranscodeState(
      session.sessionId,
      "error",
      `bad_root:${session.root}`
    );
    return;
  }

  let target;
  try {
    target = libraryPathToTargetEntry(entry, session.path);
  } catch (e) {
    patchCastTranscodeState(
      session.sessionId,
      "error",
      formatUnknownError(e)
    );
    return;
  }

  const base = path.basename(session.path.replace(/[/\\]/g, "/"));
  const requestUrl = `${session.apiBase.replace(/\/+$/, "")}/api/library/file?root=${session.root}&path=${encodeURIComponent(session.path)}&cast=1&remux=1`;

  void probeAndPatchCastSessionDuration(session, requestUrl);

  void (async () => {
    const t0 = Date.now();
    try {
      startCastHlsForSession({
        sessionId: session.sessionId,
        storage,
        fileRef: target,
        requestUrl,
        logicalFileName: base,
        root: session.root,
        rel: session.path,
        streamOpts: streamOptsFromSession(session),
      });

      const job = inFlightCastHlsJob(session.sessionId);
      if (job) {
        void job.catch((e) => {
          const cur = getCastSession();
          if (cur?.sessionId !== session.sessionId) return;
          if (cur.transcodeState === "preparing") {
            patchCastTranscodeState(
              session.sessionId,
              "error",
              formatUnknownError(e)
            );
          }
        });
      }

      const ok = await waitForCastHlsReady(session.sessionId, 180_000);
      const cur = getCastSession();
      if (cur?.sessionId !== session.sessionId) return;
      if (ok) {
        console.log(
          `[Home Cinema] cast hls ready session=${session.sessionId} after ${Date.now() - t0}ms`
        );
        patchCastTranscodeState(session.sessionId, "ready");
      } else {
        patchCastTranscodeState(
          session.sessionId,
          "error",
          "hls_start_timeout"
        );
      }
    } catch (e) {
      const cur = getCastSession();
      if (cur?.sessionId === session.sessionId) {
        patchCastTranscodeState(
          session.sessionId,
          "error",
          formatUnknownError(e)
        );
      }
    }
  })();
}

export function abortCastTranscodeForSession(sessionId: string): void {
  abortCastHlsSession(sessionId);
}
