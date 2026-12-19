(function () {
  const BINGE_COUNTDOWN_SEC = 8;
  const PROGRESS_INTERVAL_MS = 5000;

  const idleEl = document.getElementById("idle");
  const playerEl = document.getElementById("player");
  const idleStatusEl = document.getElementById("idle-status");
  const idleUrlEl = document.getElementById("idle-url");
  const titleEl = document.getElementById("title");
  const subtitleEl = document.getElementById("subtitle");
  const backdropEl = document.getElementById("backdrop");
  const progressEl = document.getElementById("progress");
  const progressBarEl = document.getElementById("progress-bar");
  const upNextEl = document.getElementById("up-next");
  const upNextTitleEl = document.getElementById("up-next-title");
  const upNextCountdownEl = document.getElementById("up-next-countdown");
  const videoEl = document.getElementById("player-video");

  let apiBase = "";
  let currentSession = null;
  let bingeTimer = null;
  let bingeDeadline = 0;
  let progressTimer = null;
  let loadToken = 0;
  let hlsInstance = null;

  function destroyHls() {
    if (hlsInstance) {
      try {
        hlsInstance.destroy();
      } catch (_) {}
      hlsInstance = null;
    }
  }

  function showIdle(msg) {
    idleEl.classList.remove("hidden");
    playerEl.classList.add("hidden");
    videoEl.pause();
    destroyHls();
    videoEl.removeAttribute("src");
    videoEl.load();
    if (msg) idleStatusEl.textContent = msg;
  }

  function showPlayer(session) {
    idleEl.classList.add("hidden");
    playerEl.classList.remove("hidden");
    titleEl.textContent = session.title || "Home Cinema";
    subtitleEl.textContent = session.subtitle || "";
    if (session.posterUrl) {
      backdropEl.style.backgroundImage = `url("${session.posterUrl}")`;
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
            await loadSession(patched.session);
          }
        } catch (e) {
          console.error("binge advance failed", e);
        }
      }
    }, 250);
  }

  function waitForVideoEvent(el, event, token) {
    return new Promise((resolve, reject) => {
      function cleanup() {
        el.removeEventListener(event, onOk);
        el.removeEventListener("error", onErr);
      }
      function onOk() {
        if (token !== loadToken) return;
        cleanup();
        resolve();
      }
      function onErr() {
        if (token !== loadToken) return;
        cleanup();
        reject(new Error("video_error"));
      }
      el.addEventListener(event, onOk, { once: true });
      el.addEventListener("error", onErr, { once: true });
    });
  }

  function formatCastError(value) {
    if (value == null) return "";
    if (typeof value === "string") return value;
    if (value instanceof Error) return value.message || value.name || "playback_error";
    if (typeof value === "object") {
      if (typeof value.message === "string" && value.message) return value.message;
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

  function castStreamTrimmedToResume(session) {
    return session.remux && (session.resumeSec || 0) > 0.05;
  }

  function sessionPlaybackUrl(session) {
    if (session.streamMode === "hls" && session.hlsUrl) return session.hlsUrl;
    return session.playbackUrl;
  }

  function sessionIsHls(session) {
    const url = sessionPlaybackUrl(session);
    return session.streamMode === "hls" || /\.m3u8(\?|#|$)/i.test(url);
  }

  async function waitForCastTranscodeReady(session, maxMs) {
    const limit = maxMs != null ? maxMs : 180000;
    const t0 = Date.now();
    while (Date.now() - t0 < limit) {
      if (session.transcodeState === "ready") return;
      if (session.transcodeState === "error") {
        throw new Error(session.errorMessage || "transcode_failed");
      }
      const resp = await apiJson("/api/cast/session");
      if (resp.session) {
        session.transcodeState = resp.session.transcodeState;
        session.errorMessage = resp.session.errorMessage;
        if (resp.session.transcodeState === "ready") return;
        if (resp.session.transcodeState === "error") {
          throw new Error(resp.session.errorMessage || "transcode_failed");
        }
      }
      await new Promise((r) => setTimeout(r, 1200));
    }
    throw new Error("cast_transcode_timeout");
  }

  async function playStreamUrl(url, token) {
    destroyHls();
    const isHls = /\.m3u8(\?|#|$)/i.test(url);
    if (isHls && window.Hls && window.Hls.isSupported()) {
      hlsInstance = new window.Hls({ enableWorker: false });
      return new Promise((resolve, reject) => {
        hlsInstance.on(window.Hls.Events.MANIFEST_PARSED, () => {
          if (token !== loadToken) return;
          videoEl.play().then(resolve).catch(reject);
        });
        hlsInstance.on(window.Hls.Events.ERROR, (_, data) => {
          if (data && data.fatal) reject(new Error("hls_error"));
        });
        hlsInstance.loadSource(url);
        hlsInstance.attachMedia(videoEl);
      });
    }
    if (isHls && videoEl.canPlayType("application/vnd.apple.mpegurl")) {
      videoEl.src = url;
      videoEl.load();
      await waitForVideoEvent(videoEl, "loadedmetadata", token);
      await videoEl.play();
      return;
    }
    videoEl.src = url;
    videoEl.load();
    await waitForVideoEvent(videoEl, "loadedmetadata", token);
    await videoEl.play();
  }

  async function loadSession(session) {
    const token = ++loadToken;
    currentSession = session;
    apiBase = session.apiBase || apiBase;
    showPlayer(session);
    clearBingeTimer();

    const playUrl = sessionPlaybackUrl(session);
    const hls = sessionIsHls(session);

    try {
      if (session.remux || hls) {
        subtitleEl.textContent = session.subtitle
          ? `${session.subtitle} · Preparing stream…`
          : "Preparing stream…";
        if (session.transcodeState === "preparing") {
          await waitForCastTranscodeReady(session);
        }
        if (hls) {
          let ready = false;
          const t0 = Date.now();
          while (!ready && Date.now() - t0 < 180000) {
            try {
              const r = await fetch(playUrl);
              if (r.ok) ready = true;
            } catch (_) {}
            if (!ready) await new Promise((r) => setTimeout(r, 1200));
          }
          if (!ready) throw new Error("cast_stream_timeout");
        }
        subtitleEl.textContent = session.subtitle || "";
      }

      const trimmed = castStreamTrimmedToResume(session);
      if (session.resumeSec > 0.05 && !trimmed && !hls) {
        try {
          videoEl.currentTime = session.resumeSec;
        } catch (_) {}
      }
      await playStreamUrl(playUrl, token);
      if (token !== loadToken) return;
      if (session.resumeSec > 0.05 && !trimmed && hls) {
        try {
          videoEl.currentTime = session.resumeSec;
        } catch (_) {}
      }
      await apiJson("/api/cast/session", {
        method: "PATCH",
        body: JSON.stringify({ state: "playing" }),
      });
    } catch (e) {
      console.error("playback failed", e);
      idleStatusEl.textContent = "Could not play stream — check NAS reachability and remux.";
      showIdle(null);
      await apiJson("/api/cast/session", {
        method: "PATCH",
        body: JSON.stringify({
          state: "error",
          errorMessage: formatCastError(e) || "playback_error",
        }),
      }).catch(() => {});
    }
  }

  function startProgressReporter() {
    if (progressTimer) clearInterval(progressTimer);
    progressTimer = setInterval(() => {
      if (!currentSession) return;
      const localPos = videoEl.currentTime || 0;
      const trimmed = castStreamTrimmedToResume(currentSession);
      const fileDur = sessionFileDuration(currentSession);
      const pos = trimmed
        ? localPos + Math.max(0, currentSession.resumeSec || 0)
        : localPos;
      const dur =
        videoEl.duration ||
        (trimmed && fileDur != null
          ? Math.max(1, fileDur - (currentSession.resumeSec || 0))
          : fileDur) ||
        0;
      if (!Number.isFinite(dur) || dur <= 0) return;
      updateProgressBar(pos, dur);
      const paused = videoEl.paused;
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
        if (
          !currentSession ||
          session.sessionId !== currentSession.sessionId ||
          session.updatedAt !== currentSession.updatedAt
        ) {
          await loadSession(session);
        }
      } catch (e) {
        console.error("cast-session event", e);
      }
    });
    es.onerror = () => {
      idleStatusEl.textContent = "Reconnecting to Home Cinema server…";
    };
  }

  videoEl.addEventListener("ended", async () => {
    const dur = videoEl.duration || currentSession?.durationSec || 0;
    await saveProgress(dur, dur, true);
    if (currentSession?.queue?.length) {
      scheduleBinge();
    } else {
      await apiJson("/api/cast/session", {
        method: "PATCH",
        body: JSON.stringify({ state: "ended" }),
      }).catch(() => {});
    }
  });

  async function bootstrap() {
    const cfg = await fetch(`${location.origin}/api/cast/config`).then((r) => r.json());
    apiBase = cfg.apiBase || location.origin;
    idleUrlEl.textContent = location.href;
    showIdle(
      cfg.enabled
        ? "Ready — waiting for Play on TV from your library."
        : "Set PUBLIC_APP_URL to your LAN IP on the server."
    );

    startProgressReporter();
    connectSessionEvents();

    const initial = await apiJson("/api/cast/session");
    if (initial.session) {
      await loadSession(initial.session);
    }
  }

  window.addEventListener("load", () => {
    bootstrap().catch((e) => {
      console.error(e);
      showIdle("Receiver failed to start");
    });
  });
})();
