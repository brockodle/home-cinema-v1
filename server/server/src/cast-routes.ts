import { readFile } from "node:fs/promises";
import path from "node:path";

import type { Hono } from "hono";
import { streamSSE } from "hono/streaming";

import { buildCastBingeQueueFromPath } from "./cast-binge.js";
import {
  isCastDmrMonitorActive,
  startCastDmrMonitor,
  stopCastDmrMonitor,
} from "./cast-dmr-monitor.js";
import { dmrMediaDurationSec } from "./cast-dmr-duration.js";
import { enrichCastSessionBodyWithDuration } from "./cast-session-duration.js";
import { buildCastDiag } from "./cast-diag.js";
import type { LibraryRootEntry } from "./library-config.js";
import type { LibraryStoragePool } from "./library-storage-pool.js";
import {
  abortCastTranscodeForSession,
  kickoffCastTranscode,
} from "./cast-transcode-runner.js";
import { waitForCastHlsReady } from "./cast-hls.js";

import {
  castPlaybackBaseUrl,
  castPlaybackConfigured,
  castReceiverAppId,
  castReceiverPublicUrl,
} from "./cast-playback.js";
import {
  castSenderAvailable,
  discoverCastDevices,
  findCastDeviceById,
  isCastReceiverNotFoundError,
  launchCastPlayback,
} from "./cast-launcher.js";
import { resolveCastReceiverRoot } from "./cast-receiver-root.js";
import {
  clearCastSession,
  getCastSession,
  patchCastSession,
  subscribeCastSession,
  replaceCastSession,
  upsertCastSession,
} from "./cast-session.js";
import { formatUnknownError } from "./format-unknown-error.js";

const receiverRoot = resolveCastReceiverRoot();

function normCastRel(rel: string): string {
  return rel.replace(/\\/g, "/").replace(/^\/+/, "").trim();
}

function castResumeSec(body: Record<string, unknown>): number {
  const n = Number(body.resumeSec ?? 0);
  return Number.isFinite(n) && n > 0 ? n : 0;
}

function canReusePreparingCastSession(
  prev: NonNullable<ReturnType<typeof getCastSession>>,
  body: Record<string, unknown>
): boolean {
  const root = Number(body.root ?? 0);
  const rel = normCastRel(String(body.path ?? ""));
  if (prev.root !== root || prev.path !== rel) return false;
  if (prev.transcodeState !== "preparing") return false;
  if (Math.abs((prev.resumeSec ?? 0) - castResumeSec(body)) > 0.5) return false;
  return true;
}

const receiverMime: Record<string, string> = {
  ".html": "text/html; charset=utf-8",
  ".js": "application/javascript; charset=utf-8",
  ".css": "text/css; charset=utf-8",
  ".json": "application/json; charset=utf-8",
};
const receiverRootResolved = path.resolve(receiverRoot);

function receiverNotFoundHtml(pageUrl: string): string {
  return `<!DOCTYPE html>
<html lang="en">
<head><meta charset="utf-8" /><title>Home Cinema TV</title></head>
<body style="font-family:system-ui,sans-serif;max-width:36rem;margin:2rem auto;padding:0 1rem">
  <h1>Home Cinema TV</h1>
  <p>This path is not part of the TV receiver.</p>
  <p>Open <a href="${pageUrl}">${pageUrl}</a> on your TV browser, then use <strong>Play on TV</strong> in the desktop app.</p>
</body>
</html>`;
}

async function readReceiverAsset(relativePath: string): Promise<Buffer | null> {
  const normalized =
    path.normalize(relativePath || "index.html").replace(/^(\.\.(\/|\\|$))+/, "") ||
    "index.html";
  const safe = normalized === "." ? "index.html" : normalized;
  const fp = path.resolve(receiverRootResolved, safe);
  if (
    fp !== receiverRootResolved &&
    !fp.startsWith(`${receiverRootResolved}${path.sep}`)
  ) {
    return null;
  }
  try {
    return await readFile(fp);
  } catch {
    return null;
  }
}

function receiverResponse(buf: Buffer, fp: string): {
  body: Buffer;
  headers: Record<string, string>;
} {
  const ext = path.extname(fp).toLowerCase();
  return {
    body: buf,
    headers: {
      "Content-Type": receiverMime[ext] ?? "application/octet-stream",
      "Cache-Control": "no-store",
    },
  };
}

export function registerCastRoutes(
  app: Hono,
  storage: LibraryStoragePool,
  roots: LibraryRootEntry[]
): void {
  const receiverPublicBase = castReceiverPublicUrl().replace(/\/+$/, "");
  const receiverPageUrl = `${receiverPublicBase}/cast-receiver/`;
  console.log(
    `[Home Cinema] TV receiver: ${receiverPageUrl} (playback: ${castPlaybackBaseUrl()}; files: ${receiverRoot})`
  );

  app.get("/api/cast/diag", (c) => c.json(buildCastDiag()));

  app.get("/api/cast/config", (c) => {
    const playbackBase = castPlaybackBaseUrl();
    const appId = castReceiverAppId();
    const senderReady = castSenderAvailable() && castPlaybackConfigured();
    return c.json({
      enabled: castPlaybackConfigured(),
      apiBase: playbackBase,
      receiverAppId: appId || null,
      receiverPageUrl,
      cafReceiverPageUrl: `${receiverPublicBase}/cast-receiver/caf.html`,
      defaultMediaReceiverAppId: "CC1AD845",
      mode: senderReady ? "google_cast" : "custom_web_receiver",
      castSenderAvailable: senderReady,
      registrationRequired: false,
      playbackNote: senderReady
        ? "Use Play on TV in the desktop app to pick a Chromecast or Google TV. Video streams from apiBase on your LAN; MKV usually needs remux=1."
        : "Open receiverPageUrl in your TV browser, or register a Cast receiver and set GOOGLE_CAST_RECEIVER_APP_ID.",
    });
  });

  app.get("/api/cast/devices", async (c) => {
    if (!castSenderAvailable()) {
      return c.json(
        {
          error: "cast_sender_unavailable",
          hint: "Set GOOGLE_CAST_RECEIVER_APP_ID after registering /cast-receiver/caf.html.",
        },
        503
      );
    }
    const refresh = c.req.query("refresh") === "1";
    if (refresh) {
      const { clearCastDiscoveryCache } = await import("./cast-launcher.js");
      clearCastDiscoveryCache();
    }
    try {
      const devices = await discoverCastDevices();
      return c.json({ devices });
    } catch (e) {
      return c.json(
        { error: "cast_discovery_failed", message: formatUnknownError(e) },
        500
      );
    }
  });

  app.get("/api/cast/binge-queue", (c) => {
    const root = Number(c.req.query("root") ?? "0");
    const rel = (c.req.query("path") ?? "").trim();
    if (!rel) return c.json({ error: "missing_path" }, 400);
    const title = (c.req.query("title") ?? "").trim() || undefined;
    const limit = Math.min(6, Math.max(1, Number(c.req.query("limit") ?? "3") || 3));
    const queue = buildCastBingeQueueFromPath({
      root,
      relativePath: rel,
      title,
      limit,
    });
    return c.json({ queue });
  });

  app.post("/api/cast/play", async (c) => {
    let body: Record<string, unknown>;
    try {
      body = await c.req.json();
    } catch {
      return c.json({ error: "invalid_json" }, 400);
    }
    if (!body || typeof body !== "object") {
      return c.json({ error: "invalid_body" }, 400);
    }
    if (!castPlaybackConfigured()) {
      return c.json(
        {
          error: "cast_not_configured",
          hint: "Set CAST_PLAYBACK_BASE_URL to a LAN IP Chromecast can reach.",
        },
        503
      );
    }
    if (!castSenderAvailable()) {
      return c.json(
        {
          error: "cast_sender_unavailable",
          hint: "Set GOOGLE_CAST_RECEIVER_APP_ID on the server.",
        },
        503
      );
    }
    const deviceId =
      typeof body.deviceId === "string" ? body.deviceId.trim() : "";
    if (!deviceId) {
      return c.json({ error: "missing_device_id" }, 400);
    }
    const { deviceId: _drop, ...sessionBody } = body;
    let device;
    try {
      const devices = await discoverCastDevices();
      device = findCastDeviceById(devices, deviceId);
    } catch (e) {
      return c.json(
        { error: "cast_discovery_failed", message: formatUnknownError(e) },
        500
      );
    }
    if (!device) {
      return c.json({ error: "cast_device_not_found", deviceId }, 404);
    }
    const prevSession = getCastSession();
    let session;
    let reusePreparing = false;
    try {
      const enrichedBody = await enrichCastSessionBodyWithDuration(sessionBody);
      reusePreparing =
        prevSession != null && canReusePreparingCastSession(prevSession, enrichedBody);
      if (reusePreparing) {
        session = upsertCastSession(enrichedBody);
        console.log(
          `[Home Cinema] cast play: reusing preparing session=${session.sessionId} for ${session.path}`
        );
      } else {
        if (prevSession) {
          abortCastTranscodeForSession(prevSession.sessionId);
          stopCastDmrMonitor();
        }
        session = replaceCastSession(enrichedBody);
      }
    } catch (e) {
      return c.json(
        { error: "cast_session_failed", message: formatUnknownError(e) },
        400
      );
    }
    if (session.remux && !reusePreparing) {
      kickoffCastTranscode(session, storage, roots);
    }
    const skipLaunch =
      reusePreparing &&
      (isCastDmrMonitorActive(session.sessionId) ||
        session.state === "playing" ||
        session.state === "paused");
    if (skipLaunch) {
      console.log(
        `[Home Cinema] cast play: monitor already active for session=${session.sessionId}, skipping relaunch`
      );
      return c.json({
        session,
        device: { id: device.id, name: device.name, host: device.host },
        launchMode: "launching",
      });
    }
    // Respond immediately — Chromecast connect + receiver launch can take 3–5s.
    void (async () => {
      try {
        if (session.remux && session.streamMode === "hls") {
          console.log(
            `[Home Cinema] cast waiting for hls session=${session.sessionId} before launch`
          );
          const ready = await waitForCastHlsReady(session.sessionId, 180_000);
          const cur = getCastSession();
          if (cur?.sessionId !== session.sessionId) return;
          if (!ready) {
            patchCastSession({
              state: "error",
              errorMessage: "cast_hls_not_ready",
            });
            return;
          }
        }
        const launchResult = await launchCastPlayback(device, {
          playbackUrl: session.playbackUrl,
          progressiveRemuxUrl: session.progressiveRemuxUrl,
          title: session.title,
          remux: session.remux,
          streamMode: session.streamMode,
          hlsUrl: session.hlsUrl,
          durationSec: dmrMediaDurationSec(session),
        });
        const curAfterLaunch = getCastSession();
        if (curAfterLaunch?.sessionId !== session.sessionId) {
          if (launchResult.mode === "default_media") {
            try {
              launchResult.client.close();
            } catch {
              /* ignore */
            }
          }
          return;
        }
        if (launchResult.mode === "default_media") {
          startCastDmrMonitor({
            device,
            player: launchResult.player,
            client: launchResult.client,
            storage,
            roots,
          });
        } else {
          patchCastSession({ state: "loading", errorMessage: null });
        }
        console.log(
          `[Home Cinema] cast launched on ${device.name} via ${launchResult.mode === "default_media" ? "Default Media Receiver" : "CAF receiver"}`
        );
      } catch (e) {
        const msg = formatUnknownError(e);
        console.error(
          `[Home Cinema] cast launch failed on ${device.name} (${device.host}):`,
          msg
        );
        patchCastSession({
          state: "error",
          errorMessage: isCastReceiverNotFoundError(e)
            ? "cast_receiver_not_registered"
            : msg,
        });
      }
    })();
    return c.json({
      session,
      device: { id: device.id, name: device.name, host: device.host },
      launchMode: "launching",
    });
  });

  app.get("/api/cast/session", (c) => {
    const session = getCastSession();
    if (!session) return c.json({ session: null });
    return c.json({ session });
  });

  app.post("/api/cast/session", async (c) => {
    let body: Record<string, unknown>;
    try {
      body = await c.req.json();
    } catch {
      return c.json({ error: "invalid_json" }, 400);
    }
    if (!body || typeof body !== "object") {
      return c.json({ error: "invalid_body" }, 400);
    }
    if (!castPlaybackConfigured()) {
      return c.json(
        {
          error: "cast_not_configured",
          hint: "Set PUBLIC_APP_URL or CAST_PLAYBACK_BASE_URL to a LAN IP Chromecast can reach (not 127.0.0.1).",
        },
        503
      );
    }
    try {
      const session = upsertCastSession(body);
      if (session.remux) {
        kickoffCastTranscode(session, storage, roots);
      }
      return c.json({ session });
    } catch (e) {
      return c.json(
        { error: "cast_session_failed", message: formatUnknownError(e) },
        400
      );
    }
  });

  app.patch("/api/cast/session", async (c) => {
    let body: Record<string, unknown>;
    try {
      body = await c.req.json();
    } catch {
      return c.json({ error: "invalid_json" }, 400);
    }
    if (!body || typeof body !== "object") {
      return c.json({ error: "invalid_body" }, 400);
    }
    const prevSession =
      body.advanceQueue === true ? getCastSession() : null;
    const session = patchCastSession(body);
    if (!session) return c.json({ error: "no_active_session" }, 404);
    if (
      body.advanceQueue === true &&
      prevSession &&
      prevSession.sessionId !== session.sessionId
    ) {
      abortCastTranscodeForSession(prevSession.sessionId);
    }
    if (body.advanceQueue === true && session.remux) {
      kickoffCastTranscode(session, storage, roots);
    }
    return c.json({ session });
  });

  app.delete("/api/cast/session", (c) => {
    const session = getCastSession();
    if (session) abortCastTranscodeForSession(session.sessionId);
    stopCastDmrMonitor();
    clearCastSession();
    return c.json({ ok: true });
  });

  app.get("/api/cast/session/events", (c) => {
    return streamSSE(c, async (stream) => {
      let alive = true;
      const send = async (session: ReturnType<typeof getCastSession>) => {
        await stream.writeSSE({
          event: "cast-session",
          data: JSON.stringify({ session }),
        });
      };
      const unsub = subscribeCastSession((session) => {
        if (!alive) return;
        void send(session);
      });
      await send(getCastSession());
      const ping = setInterval(() => {
        if (!alive) return;
        void stream.writeSSE({ event: "ping", data: "" });
      }, 25_000);
      stream.onAbort(() => {
        alive = false;
        clearInterval(ping);
        unsub();
      });
      while (alive) {
        await stream.sleep(60_000);
      }
    });
  });

  const serveReceiver = async (
    c: { body: (body: Buffer, status: number, headers: Record<string, string>) => Response; req: { path: string } },
    relativePath: string
  ) => {
    const normalized =
      path.normalize(relativePath || "index.html").replace(/^(\.\.(\/|\\|$))+/, "") ||
      "index.html";
    const safe = normalized === "." ? "index.html" : normalized;
    const buf = await readReceiverAsset(safe);
    if (!buf) {
      return c.body(Buffer.from(receiverNotFoundHtml(receiverPageUrl), "utf8"), 404, {
        "Content-Type": "text/html; charset=utf-8",
        "Cache-Control": "no-store",
      });
    }
    const fp = path.resolve(receiverRootResolved, safe);
    const { body, headers } = receiverResponse(buf, fp);
    return c.body(body, 200, headers);
  };

  app.get("/", (c) => c.redirect("/cast-receiver/"));
  app.get("/tv", (c) => c.redirect("/cast-receiver/"));
  app.get("/tv/", (c) => c.redirect("/cast-receiver/"));
  app.get("/cast-receiver", (c) => serveReceiver(c, "index.html"));
  app.get("/cast-receiver/", (c) => serveReceiver(c, "index.html"));
  app.get("/cast-receiver/*", async (c) => {
    const reqPath =
      c.req.path.replace(/^\/cast-receiver\/?/, "") || "index.html";
    return serveReceiver(c, reqPath);
  });
}
