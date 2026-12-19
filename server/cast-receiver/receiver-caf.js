/* global cast, castReceiverFramework */

(function () {
  const BINGE_COUNTDOWN_SEC = 8;
  const PROGRESS_INTERVAL_MS = 5000;

  const idleEl = document.getElementById("idle");
  const playerEl = document.getElementById("player");
  const idleStatusEl = document.getElementById("idle-status");
  const titleEl = document.getElementById("title");
  const subtitleEl = document.getElementById("subtitle");
  const backdropEl = document.getElementById("backdrop");
  const progressEl = document.getElementById("progress");
  const progressBarEl = document.getElementById("progress-bar");
  const upNextEl = document.getElementById("up-next");
  const upNextTitleEl = document.getElementById("up-next-title");
  const upNextCountdownEl = document.getElementById("up-next-countdown");

  let apiBase = "";
  let currentSession = null;
  let bingeTimer = null;
  let bingeDeadline = 0;
  let progressTimer = null;
  let playerManager = null;
  let loadGeneration = 0;
  let loadInFlight = false;
  let suppressLoadCancelledErrors = false;
  let playbackStarted = false;

  function showIdle(msg) {
    idleEl.classList.remove("hidden");
    playerEl.classList.add("hidden");
    if (msg) idleStatusEl.textContent = msg;
  }

  function showPlayer(session) {
    idleEl.classList.add("hidden");
    playerEl.classList.remove("hidden");
    titleEl.textContent = session.title || "Home Cinema";
    subtitleEl.textContent = session.subtitle || "";
    if (session.posterUrl) {
      backdropEl.style.backgroundImage = `url("${rewriteMediaUrl(session.posterUrl)}")`;
    } else {
      backdropEl.style.backgroundImage = "none";
    }
    progressEl.classList.toggle("hidden", !(session.durationSec > 0));
    upNextEl.classList.add("hidden");
  }

  function updateProgressBar(positionSec, durationSec) {
    if (!(durationSec > 0)) return;
    const pct = Math.min(100, (positionSec / durationSec) * 100);
    progressBarEl.style.width = `${pct}%`;
  }

  async function apiJson(path, opts) {
    const url = `${apiBase.replace(/\/+$/, "")}${path}`;
    const r = await fetch(url, {
      ...opts,
      headers: {
        "Content-Type": "application/json",
        ...(opts && opts.headers),
      },
    });
    if (!r.ok) {
      const t = await r.text();
      throw new Error(`${r.status} ${t}`);
    }
    return r.json();
  }

  /** HTTPS CAF receiver cannot fetch HTTP LAN session API (mixed content). */
  function resolveApiBase(cfg) {
    if (location.protocol === "https:") {
      return location.origin.replace(/\/+$/, "");
    }
    const configured = (cfg.apiBase || "").replace(/\/+$/, "");
    return configured || location.origin.replace(/\/+$/, "");
  }

  /** Route HLS/remux streams through the same origin as the receiver page when HTTPS. */
  function rewriteMediaUrl(url) {
    if (!url || location.protocol !== "https:") return url;
    try {
      const u = new URL(url);
      return `${location.origin.replace(/\/+$/, "")}${u.pathname}${u.search}`;
    } catch {
      return url;
    }
  }

  async function saveProgress(positionSec, durationSec, completed) {
    if (!currentSession) return;
    try {
      await apiJson(
        `/api/library/playback-progress?root=${encodeURIComponent(String(currentSession.root))}`,
        {
          method: "PUT",
          body: JSON.stringify({
            path: currentSession.path,
            positionSec,
            durationSec: durationSec > 0 ? durationSec : null,
            completed: completed === true,
          }),
        }
      );
    } catch (e) {
      console.warn("progress save failed", e);
    }
  }

  function clearBingeTimer() {
    if (bingeTimer) clearInterval(bingeTimer);
    bingeTimer = null;
    bingeDeadline = 0;
    upNextEl.classList.add("hidden");
  }

  function scheduleBinge() {
    if (!currentSession || !currentSession.queue || !currentSession.queue.length) {
      return;
    }
    const next = currentSession.queue[0];
    upNextTitleEl.textContent = next.title || next.path.split("/").pop();
    upNextEl.classList.remove("hidden");
    clearBingeTimer();
    bingeDeadline = Date.now() + BINGE_COUNTDOWN_SEC * 1000;
    upNextCountdownEl.textContent = `Starting in ${BINGE_COUNTDOWN_SEC}s`;
    bingeTimer = setInterval(async () => {
      const left = Math.max(0, Math.ceil((bingeDeadline - Date.now()) / 1000));
      upNextCountdownEl.textContent =
        left > 0 ? `Starting in ${left}s` : "Loading next episode…";
      if (left <= 0) {
        clearBingeTimer();
        try {
          const patched = await apiJson("/api/cast/session", {
            method: "PATCH",
            body: JSON.stringify({ advanceQueue: true }),
          });
          if (patched.session) {
            // SSE cast-session will deliver the new session; avoid duplicate load.
            currentSession = patched.session;
          }
        } catch (e) {
          console.error("binge advance failed", e);
        }
      }
    }, 250);
  }

  function formatCastError(value) {
    if (value == null) return "";
    if (typeof value === "string") return value;
    if (value instanceof Error) return value.message || value.name || "playback_error";
    if (typeof value === "object") {
      if (typeof value.message === "string" && value.message) return value.message;
      if (value.detailedErrorCode != null) {
        return `cast_error_${value.detailedErrorCode}`;
      }
      if (value.reason != null) return formatCastError(value.reason);
      try {
        const s = JSON.stringify(value);
        if (s && s !== "{}") return s;
      } catch (_) {}
    }
    return String(value);
  }

  function sessionFileDuration(session) {
    const d = session.fileDurationSec ?? session.durationSec;
    return d != null && d > 0 ? Number(d) : null;
  }

  async function waitForCastStreamReady(url, maxMs) {
    const limit = maxMs != null ? maxMs : 180000;
    const t0 = Date.now();
    const isHls = /\.m3u8(\?|#|$)/i.test(url);
    const playUrl = rewriteMediaUrl(url);
    while (Date.now() - t0 < limit) {
      try {
        if (isHls) {
          const r = await fetch(playUrl);
          if (!r.ok) throw new Error(`hls_master_${r.status}`);
          const text = await r.text();
          const mapMatch = text.match(/#EXT-X-MAP:URI="([^"]+)"/i);
          if (mapMatch) {
            const initUrl = new URL(mapMatch[1], playUrl).href;
            const init = await fetch(rewriteMediaUrl(initUrl), {
              headers: { Range: "bytes=0-0" },
            });
            if (!init.ok && init.status !== 206) {
              throw new Error(`hls_init_${init.status}`);
            }
          }
          const lines = text.split(/\r?\n/);
          let segmentUrl = null;
          for (const line of lines) {
            const t = line.trim();
            if (!t || t.startsWith("#")) continue;
            segmentUrl = new URL(t, playUrl).href;
            break;
          }
          if (!segmentUrl) throw new Error("hls_no_segments");
          const seg = await fetch(rewriteMediaUrl(segmentUrl), {
            headers: { Range: "bytes=0-0" },
          });
          if (seg.ok || seg.status === 206) return;
          throw new Error(`hls_segment_${seg.status}`);
        }
        const r = await fetch(playUrl, { headers: { Range: "bytes=0-0" } });
        if (r.ok || r.status === 206) {
          try {
            await r.arrayBuffer();
          } catch (_) {}
          return;
        }
      } catch (e) {
        console.warn("waitForCastStreamReady", e);
      }
      await new Promise((resolve) => setTimeout(resolve, 1500));
    }
    throw new Error("cast_stream_timeout");
  }

  async function waitForCastTranscodeReady(session, maxMs) {
    const limit = maxMs != null ? maxMs : 180000;
    const t0 = Date.now();
    while (Date.now() - t0 < limit) {
      if (session.transcodeState === "ready") return;
      if (session.transcodeState === "error") {
        throw new Error(session.errorMessage || "transcode_failed");
      }
      try {
        const resp = await apiJson("/api/cast/session");
        if (resp.session) {
          session.transcodeState = resp.session.transcodeState;
          session.errorMessage = resp.session.errorMessage;
          if (resp.session.transcodeState === "ready") return;
          if (resp.session.transcodeState === "error") {
            throw new Error(resp.session.errorMessage || "transcode_failed");
          }
        }
      } catch (e) {
        if (e.message && e.message !== "transcode_failed") throw e;
      }
      await new Promise((resolve) => setTimeout(resolve, 800));
    }
    throw new Error("cast_transcode_timeout");
  }

  function mergeSessionFields(target, source) {
    if (!target || !source) return;
    target.transcodeState = source.transcodeState;
    target.errorMessage = source.errorMessage;
    target.state = source.state;
    target.updatedAt = source.updatedAt;
  }

  /** Avoid duplicate playerManager.load (causes LOAD_CANCELLED) on progress/transcode SSE noise. */
  function shouldStartLoad(prev, next) {
    if (!next) return false;
    if (!prev) return true;
    if (prev.sessionId !== next.sessionId) return true;
    if (prev.root !== next.root || prev.path !== next.path) return true;
    return false;
  }

  function isLoadCancelledError(value) {
    const msg = formatCastError(value);
    return msg.includes("LOAD_CANCELLED");
  }

  function humanizeCastError(message) {
    if (message === "cast_transcode_timeout") return "Transcoder timeout";
    if (message === "cast_stream_timeout") return "Stream timeout";
    if (message === "cast_load_timeout") {
      return "Player load timed out — stream may be incompatible with Chromecast";
    }
    if (message === "cast_playback_start_timeout") {
      return "Playback did not start — trying another stream format";
    }
    return message;
  }

  function sessionProgressiveRemuxUrl(session) {
    if (session.progressiveRemuxUrl) {
      return session.progressiveRemuxUrl;
    }
    const params = new URLSearchParams();
    params.set("root", String(session.root));
    params.set("path", session.path);
    params.set("remux", "1");
    if ((session.resumeSec || 0) > 0.05) {
      params.set("startSec", String(session.resumeSec));
    }
    if (session.audioIndex != null) {
      params.set("audioIndex", String(session.audioIndex));
    }
    if (session.subtitleIndex != null) {
      params.set("subtitleIndex", String(session.subtitleIndex));
    }
    return `${apiBase.replace(/\/+$/, "")}/api/library/file?${params}`;
  }

  function withTimeout(promise, ms, code) {
    return new Promise((resolve, reject) => {
      const timer = setTimeout(
        () => reject(new Error(code || "cast_load_timeout")),
        ms
      );
      promise.then(
        (value) => {
          clearTimeout(timer);
          resolve(value);
        },
        (err) => {
          clearTimeout(timer);
          reject(err);
        }
      );
    });
  }

  function buildLoadRequest(session, playUrl, hls) {
    const { trimmed, startAt, duration } = castLoadTiming(session);
    const hasDuration = duration != null && duration > 0;
    const mediaInfo = new cast.framework.messages.MediaInformation();
    mediaInfo.contentId = playUrl;
    mediaInfo.contentUrl = playUrl;
    mediaInfo.streamType =
      hls
        ? cast.framework.messages.StreamType.BUFFERED
        : !hasDuration && session.remux
          ? cast.framework.messages.StreamType.LIVE
          : cast.framework.messages.StreamType.BUFFERED;
    mediaInfo.contentType = hls
      ? "application/vnd.apple.mpegurl"
      : session.remux
        ? "video/mp4"
        : "video/*";
    if (hasDuration) {
      mediaInfo.duration = Number(duration);
    }
    mediaInfo.metadata = new cast.framework.messages.GenericMediaMetadata();
    mediaInfo.metadata.title = session.title;
    mediaInfo.metadata.subtitle = session.subtitle;
    if (session.posterUrl) {
      const img = new cast.framework.messages.Image(
        rewriteMediaUrl(session.posterUrl)
      );
      mediaInfo.metadata.images = [img];
    }
    mediaInfo.customData = {
      homeCinema: true,
      sessionId: session.sessionId,
      queue: session.queue || [],
      streamTrimmedToResume: trimmed,
    };
    if (startAt > 0.05) {
      mediaInfo.startAbsoluteTime = startAt;
    }
    const request = new cast.framework.messages.LoadRequestData();
    request.media = mediaInfo;
    request.currentTime = startAt;
    return request;
  }

  async function startPlayerLoad(session, request, gen) {
    subtitleEl.textContent = session.subtitle
      ? `${session.subtitle} · Starting playback…`
      : "Starting playback…";
    playbackStarted = false;
    await withTimeout(playerManager.load(request), 90_000, "cast_load_timeout");
    if (gen !== loadGeneration) return;
    await waitForPlaybackStarted(gen, 60_000);
    if (gen !== loadGeneration) return;
    subtitleEl.textContent = session.subtitle || "";
    await apiJson("/api/cast/session", {
      method: "PATCH",
      body: JSON.stringify({ state: "playing" }),
    });
  }

  function waitForPlaybackStarted(gen, maxMs) {
    const limit = maxMs != null ? maxMs : 45000;
    return new Promise((resolve, reject) => {
      const t0 = Date.now();
      const timer = setInterval(() => {
        if (gen !== loadGeneration) {
          clearInterval(timer);
          reject(new Error("load_cancelled"));
          return;
        }
        const pos = playerManager?.getCurrentTimeSec?.() || 0;
        if (pos > 2) {
          playbackStarted = true;
          clearInterval(timer);
          resolve();
          return;
        }
        if (Date.now() - t0 >= limit) {
          clearInterval(timer);
          reject(new Error("cast_playback_start_timeout"));
        }
      }, 500);
    });
  }

  function sessionPlaybackUrl(session) {
    if (session.streamMode === "hls" && session.hlsUrl) return session.hlsUrl;
    return session.playbackUrl;
  }

  function sessionIsHls(session) {
    return session.streamMode === "hls" || /\.m3u8(\?|#|$)/i.test(sessionPlaybackUrl(session));
  }

  function castStreamTrimmedToResume(session) {
    return Boolean(session?.remux && (session.resumeSec || 0) > 0.05);
  }

  function castLoadTiming(session) {
    const fileDur = sessionFileDuration(session);
    const trimmed = castStreamTrimmedToResume(session);
    const startAt = trimmed ? 0 : Math.max(0, session.resumeSec || 0);
    let duration = null;
    if (fileDur != null) {
      duration = trimmed
        ? Math.max(1, fileDur - session.resumeSec)
        : fileDur;
    }
    return { trimmed, startAt, duration };
  }

  function castAbsolutePosition(localPos, session, trimmed) {
    if (!trimmed) return localPos;
    return localPos + Math.max(0, session.resumeSec || 0);
  }

  async function reportPlaybackError(message) {
    idleStatusEl.textContent =
      message || "Could not play stream — check NAS reachability and remux.";
    showIdle(null);
    try {
      await apiJson("/api/cast/session", {
        method: "PATCH",
        body: JSON.stringify({
          state: "error",
          errorMessage: message || "playback_error",
        }),
      });
    } catch (e) {
      console.warn("error report failed", e);
    }
  }

  async function loadSession(session) {
    const gen = ++loadGeneration;
    loadInFlight = true;
    currentSession = session;
    showPlayer(session);
    clearBingeTimer();

    const playUrl = rewriteMediaUrl(sessionPlaybackUrl(session));
    const hls = sessionIsHls(session);
    if (session.remux || hls) {
      const prep =
        session.transcodeState === "preparing"
          ? "Preparing stream…"
          : session.transcodeState === "error"
            ? session.errorMessage || "Transcode failed"
            : "Preparing stream…";
      subtitleEl.textContent = session.subtitle
        ? `${session.subtitle} · ${prep}`
        : prep;
      try {
        if (session.transcodeState === "preparing") {
          await waitForCastTranscodeReady(session);
        }
        if (gen !== loadGeneration) return;
        await waitForCastStreamReady(playUrl);
        if (gen !== loadGeneration) return;
        subtitleEl.textContent = session.subtitle || "";
      } catch (e) {
        if (gen !== loadGeneration) return;
        await reportPlaybackError(
          humanizeCastError(formatCastError(e) || "cast_stream_timeout")
        );
        return;
      }
    }
    if (gen !== loadGeneration) return;

    const loadAttempts = [];
    const hls = sessionIsHls(session);
    const hlsUrl = rewriteMediaUrl(sessionPlaybackUrl(session));
    if (hls) {
      loadAttempts.push({ url: hlsUrl, hls: true, label: "hls" });
    }
    if (session.remux) {
      loadAttempts.push({
        url: rewriteMediaUrl(sessionProgressiveRemuxUrl(session)),
        hls: false,
        label: "remux",
      });
    }
    if (!loadAttempts.length) {
      loadAttempts.push({ url: hlsUrl, hls: false, label: "direct" });
    }

    try {
      suppressLoadCancelledErrors = true;
      let lastErr = null;
      for (let i = 0; i < loadAttempts.length; i += 1) {
        if (gen !== loadGeneration) return;
        const attempt = loadAttempts[i];
        if (i > 0) {
          const hint =
            attempt.label === "remux"
              ? "Trying direct remux stream…"
              : "Trying alternate stream…";
          subtitleEl.textContent = session.subtitle
            ? `${session.subtitle} · ${hint}`
            : hint;
          try {
            await waitForCastStreamReady(attempt.url, 120_000);
          } catch (e) {
            lastErr = e;
            continue;
          }
        }
        try {
          const request = buildLoadRequest(session, attempt.url, attempt.hls);
          await startPlayerLoad(session, request, gen);
          return;
        } catch (e) {
          lastErr = e;
          console.warn(`cast ${attempt.label} load failed`, e);
        }
      }
      throw lastErr || new Error("playback_failed");
    } catch (e) {
      if (gen !== loadGeneration) return;
      console.error("playback failed", e);
      await reportPlaybackError(formatCastError(e) || "playback_failed");
    } finally {
      suppressLoadCancelledErrors = false;
      if (gen === loadGeneration) loadInFlight = false;
    }
  }

  function startProgressReporter() {
    if (progressTimer) clearInterval(progressTimer);
    progressTimer = setInterval(() => {
      if (!playerManager) return;
      if (!playerManager.getMediaInformation()) return;
      const localPos = playerManager.getCurrentTimeSec() || 0;
      const trimmed = castStreamTrimmedToResume(currentSession);
      const pos = castAbsolutePosition(localPos, currentSession, trimmed);
      const fileDur = sessionFileDuration(currentSession);
      const dur =
        playerManager.getDurationSec() ||
        (trimmed && fileDur != null
          ? Math.max(1, fileDur - (currentSession.resumeSec || 0))
          : fileDur) ||
        0;
      updateProgressBar(pos, dur);
      const stateEnum = playerManager.getPlayerState();
      const paused =
        stateEnum === cast.framework.messages.PlayerState.PAUSED ||
        stateEnum === cast.framework.messages.PlayerState.IDLE;
      if (!paused) {
        void saveProgress(pos, dur, false);
      }
      void apiJson("/api/cast/session", {
        method: "PATCH",
        body: JSON.stringify({
          state: paused ? "paused" : "playing",
          positionSec: pos,
        }),
      }).catch(() => {});
    }, PROGRESS_INTERVAL_MS);
  }

  function connectSessionEvents() {
    const es = new EventSource(`${apiBase.replace(/\/+$/, "")}/api/cast/session/events`);
    es.addEventListener("cast-session", async (ev) => {
      try {
        const payload = JSON.parse(ev.data);
        const session = payload.session;
        if (!session) {
          showIdle("Waiting for Play on TV…");
          currentSession = null;
          return;
        }
        if (shouldStartLoad(currentSession, session)) {
          if (loadInFlight) {
            loadGeneration += 1;
            loadInFlight = false;
          }
          await beginPlaybackFromSession(session);
        } else if (currentSession && currentSession.sessionId === session.sessionId) {
          mergeSessionFields(currentSession, session);
        }
      } catch (e) {
        console.error("cast-session event", e);
      }
    });
    es.onerror = () => {
      idleStatusEl.textContent = "Reconnecting to Home Cinema server…";
    };
  }

  function isStaleLaunchError(session) {
    const msg = session?.errorMessage || "";
    return (
      msg === "cast_launch_timeout" ||
      msg === "cast_connect_timeout" ||
      msg === "cast_receiver_not_registered"
    );
  }

  async function beginPlaybackFromSession(session) {
    if (!session) return;
    if (isStaleLaunchError(session) && session.transcodeState !== "error") {
      session = { ...session, state: "loading", errorMessage: null };
    }
    if (!shouldStartLoad(currentSession, session)) return;
    if (loadInFlight) {
      loadGeneration += 1;
      loadInFlight = false;
    }
    try {
      await loadSession(session);
    } catch (e) {
      console.error("playback from session failed", e);
      await reportPlaybackError(
        humanizeCastError(formatCastError(e) || "playback_failed")
      );
    }
  }

  async function bootstrap() {
    const cfg = await fetch(`${location.origin}/api/cast/config`).then((r) => {
      if (!r.ok) throw new Error(`cast_config_${r.status}`);
      return r.json();
    });
    apiBase = resolveApiBase(cfg);
    showIdle(cfg.enabled ? "CAF receiver ready" : "Set PUBLIC_APP_URL to your LAN IP");

    const context = cast.framework.CastReceiverContext.getInstance();
    playerManager = context.getPlayerManager();

    playerManager.addEventListener(
      cast.framework.events.EventType.PLAYING,
      () => {
        playbackStarted = true;
      }
    );

    playerManager.addEventListener(
      cast.framework.events.EventType.MEDIA_FINISHED,
      async () => {
        const playedSec = playerManager.getCurrentTimeSec() || 0;
        if (!playbackStarted || playedSec < 3) {
          console.warn(
            "ignoring MEDIA_FINISHED — playback never really started",
            playedSec
          );
          return;
        }
        const trimmed = castStreamTrimmedToResume(currentSession);
        const localDur =
          playerManager.getDurationSec() || sessionFileDuration(currentSession) || 0;
        const dur = trimmed
          ? castAbsolutePosition(localDur, currentSession, trimmed)
          : localDur;
        await saveProgress(dur, dur, true);
        if (currentSession?.queue?.length) {
          scheduleBinge();
        } else {
          await apiJson("/api/cast/session", {
            method: "PATCH",
            body: JSON.stringify({ state: "ended" }),
          }).catch(() => {});
        }
      }
    );

    playerManager.addEventListener(cast.framework.events.EventType.ERROR, (ev) => {
      if (suppressLoadCancelledErrors && isLoadCancelledError(ev)) return;
      const detail = formatCastError(ev) || "playback_error";
      console.error("player error", ev);
      idleStatusEl.textContent = `Playback error: ${detail}`;
      showIdle(null);
      void reportPlaybackError(detail);
    });

    const options = new cast.framework.CastReceiverOptions();
    options.disableIdleTimeout = true;
    context.start(options);
    startProgressReporter();
    connectSessionEvents();

    const initial = await apiJson("/api/cast/session");
    await beginPlaybackFromSession(initial.session);
  }

  bootstrap().catch((e) => {
    console.error(e);
    showIdle(
      `CAF receiver failed to start: ${formatCastError(e) || "unknown error"}`
    );
  });
})();
