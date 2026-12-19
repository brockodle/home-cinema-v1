# Native desktop apps

> **Historical.** Production desktop is **Flutter Soft Stack** (libVLC Soft Texture default; media_kit/mpv Soft Stack opt-in). There is no shipping Tauri + React `frontend/` path in this repo.  
> **Current director:** [CURRENT_APP_STATE.md](CURRENT_APP_STATE.md) · Soft Stack detail: [desktop-flutter/README.md](../desktop-flutter/README.md) · Packaging: [PRODUCTION.md](PRODUCTION.md).  
> Sections below about Tauri / WebKit / Plex-era web UI are retained for archaeology only.

## Flutter Soft Stack (current native UI)

The repo includes **[`desktop-flutter/`](../desktop-flutter/)**, a **non-web** desktop client (Dart/Flutter) that talks to the same **Home Cinema server** as other clients. It loads **`GET /api/library/smb/catalog`** (Movies / TV / Music poster grids; trees are scanned on the server, not shown as folders) and plays with **embedded libVLC Soft Stack Soft Texture** by default. Set **`HOMECINEMA_PLAYER_ENGINE=mpv`** for Soft Stack **media_kit** (opt-in).

- **Does not** embed a React SPA; UI is Flutter-only.
- **Single window Soft Stack**: Soft Texture (or mpv texture) under Flutter chrome/SRT.
- **Requirements**: [Flutter](https://flutter.dev/) with **Linux desktop** enabled; **VLC / libVLC** for the default engine; optional **`libmpv-dev`** + **`libepoxy-dev`** only if you enable mpv Soft Stack.

### Commands

```bash
# Terminal 1 — server + web (server is enough if you only use the Flutter app)
npm run dev

# Terminal 2 — Flutter desktop (uses flutter on PATH, or .tools/flutter if present)
npm run desktop:native
```

Optional: `export HOMECINEMA_BASE_URL=http://127.0.0.1:8787` (or pass `--dart-define=HOMECINEMA_BASE_URL=...` via the script by appending after `--`).

```bash
cd desktop-flutter && flutter test
```

---

## Tauri + WebView + mpv (web UI in a native window)

## What you get on Linux

On a **Linux** PC, `npm run desktop` builds and runs a **native** desktop window (GTK + WebKit2GTK, Rust/Tauri). It is not “Linux-only” in the sense that the same Tauri project can also produce **macOS** and **Windows** binaries when built on those OSes—but **you do not get a Linux binary without installing Rust and Tauri’s Linux libraries locally** (nothing in `npm install` replaces that).

**No Rust installed:** use Home Cinema in the **browser** only (`npm run dev` → `http://localhost:8787`). That path is complete and does not need Cargo.

## Decision: Approach B

We ship a **Tauri** shell around the existing **React** UI and delegate playback to **mpv** (user-installed, on `PATH`) for formats that Chromium’s `<video>` handles poorly. The **Node/Hono** server is still required: it proxies Plex, remuxes, and serves transcodes. The desktop window is not a substitute for the server.

Other approaches from the strategy doc:

| Approach | Use when |
|----------|----------|
| A — Shell only, same `<video>` | You only want a desktop icon; codec limits stay the same. |
| C — Fully native client | You accept maintaining a second UI. |
| D — Open external player | You skip Tauri and copy URLs (already partly in the web UI). |

## Packaging: server not bundled

**Chosen model:** the desktop app loads the UI from the dev server or from a built `frontend/dist` served by you. **The Home Cinema server (`npm start`, Docker, etc.) must be running** and reachable at the same origin the UI uses (e.g. `PUBLIC_APP_URL`).

Bundling Node inside the Tauri artifact is possible later (sidecar + installer); it is out of scope for this spike so installs stay small and updates stay independent.

## `PUBLIC_APP_URL` and LAN

Browsers and **mpv** need an **HTTP(S) URL** that resolves from the machine running the player:

- Set **`PUBLIC_APP_URL`** in the repo-root **`.env`** to a host/IP other devices (and mpv on another PC) can use, e.g. `http://192.168.1.20:8787`.
- In **Tauri dev**, the UI loads from `http://localhost:5173` with Vite proxying `/api` to the backend; stream URLs built with `window.location.origin` are still `http://localhost:5173`, so **mpv receives proxied stream paths** on the same machine — fine for local testing.
- For **mpv on another machine**, open the app using a base URL that points at your server (production build served by the same host as the API, with `PUBLIC_APP_URL` matching).

## Codecs, subtitles, and WebKit limits

**Cargo / Tauri build profile** (`debug` vs `release`) does **not** change which codecs or subtitle formats the in-window player supports. **Bundled vs dev** (`tauri build` vs `tauri dev`) uses the same WebKit stack on Linux.

### In-window playback (Tauri on Linux)

The UI runs in **WebKit2GTK** (via WRY), not Chromium. `<video>`, **hls.js**, and MSE are limited to what that engine can decode (typically **H.264** and **AAC** in common containers; **HEVC**, **AC‑3** in TS/fMP4, **HDR**, etc. are often problematic compared to Chrome).

**Subtitles in the WebView:** text-based tracks work best (WebVTT overlay, remux text). **Image-based** subs (PGS, VOBSUB) and rich **ASS/SSA** are not comparable to a dedicated player.

### What Home Cinema does for the desktop app

- **Transcode (HLS)** from the player uses a **Safari-style client profile** plus **Plex profile extras** that nudge the server toward **H.264 + AAC** in HLS (see `webKitSafeProfile` in [`frontend/src/api.ts`](../frontend/src/api.ts)). When you pick a subtitle track for transcode, the app requests **burn-in** (`subtitles=burn` + `subtitleStreamID`) so WebKit receives bitmap subs in the video.
- **Direct play / remux** still follows WebKit limits; if something plays in Chrome but not in the desktop window, that is expected.

### Maximum codec and subtitle coverage

| Path | Codecs / subs | Single window |
|------|----------------|---------------|
| **mpv** (Play in mpv / transcode fallback) | Broadest (depends on your mpv/ffmpeg build) | No (separate window) |
| **Chromium** (open the same Home Cinema URL in Chrome) | Much better than WebKit for in-browser video | Browser chrome |
| **In-app WebKit** + transcode tuning | Good when PMS honors the profile | Yes |

For the strongest mpv experience, use a build with the codecs you need (some distro packages omit patent-encumbered formats). Point **`MPV_PATH`** or **`HOMECINEMA_MPV_PATH`** at that binary if it is not on the default `PATH` (see below).

## IPC contract: `play_url_in_mpv`

The frontend calls a single Tauri command so we never pass unchecked strings to the shell.

| Field | Rule |
|-------|------|
| **Command** | `play_url_in_mpv` |
| **Payload** | `{ url: string }` — absolute stream URL |
| **Allowed schemes** | `http`, `https` only (validated in Rust) |
| **Auth** | Same as the web app: whatever cookies/session or query the existing `/api` stream routes require. mpv does not send Plex tokens unless they are embedded in the URL; prefer same-LAN trusted networks. |
| **Not used** | `ratingKey` — the UI resolves the URL first; the shell only spawns mpv. Future commands could add headers only if we switch to a local pipe or mpv IPC. |

### Finding mpv: `PATH`, `MPV_PATH`, `HOMECINEMA_MPV_PATH`

The Rust command resolves the binary in this order: **`HOMECINEMA_MPV_PATH`**, **`MPV_PATH`**, directories on **`PATH`**, then common install paths (`/usr/bin/mpv`, `~/.local/bin/mpv`, `/opt/homebrew/bin/mpv` on macOS, etc.). See [`desktop/src-tauri/src/lib.rs`](../desktop/src-tauri/src/lib.rs).

**Important:** Variables in the Node server `.env` are **not** automatically visible to the Tauri process. To force a specific mpv, export `MPV_PATH` in the shell before `npm run dev:desktop`, set it in your desktop environment, or use a launcher wrapper.

### Frontend helper

[`frontend/src/lib/nativePlayback.ts`](../frontend/src/lib/nativePlayback.ts) wraps `invoke` and exposes `isNativeShell()` for conditional UI.

## Prerequisites

- **[Rust](https://rustup.rs/)** — `cargo` on `PATH`. `npm run desktop` runs [`scripts/ensure-cargo.cjs`](../scripts/ensure-cargo.cjs) first so failures are readable.
- OS libraries per [Tauri prerequisites](https://tauri.app/start/prerequisites/).
- **mpv** on `PATH` for **Play in mpv** (optional).
- From repo root: `npm install` (includes `desktop` workspace).

### Linux: Debian / Ubuntu

Install WebKit and build deps (from [Tauri v2 — Linux](https://v2.tauri.app/start/prerequisites/#linux)), then Rust:

One-shot from the repo (same packages; prompts for `sudo`):

```bash
npm run setup:tauri-linux
```

Or manually:

```bash
sudo apt update
sudo apt install -y \
  libwebkit2gtk-4.1-dev libsoup-3.0-dev build-essential curl wget file \
  libxdo-dev libssl-dev libayatana-appindicator3-dev librsvg2-dev pkg-config
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh
```

If the Tauri build fails with `javascriptcoregtk-4.1` / `pkg-config`, the WebKit dev stack above is missing—run `npm run setup:tauri-linux`.

Complete the rustup prompts, then **open a new terminal** (or `source "$HOME/.cargo/env"` **after** that file exists). Verify with `cargo --version`.

Other distributions: see the same Tauri page (Arch, Fedora, etc.).

## Commands

`beforeDevCommand` is intentionally **not** set: starting Tauri would otherwise spawn a **second** `npm run dev` and collide on ports `5173` / `8787`.

```bash
# Terminal 1 — API + Vite
npm run dev

# Terminal 2 — desktop shell (waits until devUrl responds)
npm run dev:desktop
# Alias: npm run desktop
```

`npm run tauri build --prefix desktop` runs `beforeBuildCommand` to produce `frontend/dist`, then compiles the Rust shell (requires Rust + OS deps).

Production-style UI (no Vite): build the frontend, run the server to serve `dist` + API, then point Tauri at that URL via `devUrl` / static hosting — adjust [`desktop/src-tauri/tauri.conf.json`](../desktop/src-tauri/tauri.conf.json) as needed.

## Chromecast

The web UI loads the Cast SDK in [`frontend/index.html`](../frontend/index.html). Behavior inside **WebView2 / WKWebView** may differ from Chrome; treat Cast as best-effort in the desktop build until a native Cast path exists.
