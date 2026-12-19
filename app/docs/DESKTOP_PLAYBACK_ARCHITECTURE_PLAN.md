# Desktop playback architecture plan (Plex-class UX, no Plex)

> **Historical / planning.** Superseded for **defaults** by Soft Stack Soft Texture (VLC) on Wayland.  
> **Current director:** [CURRENT_APP_STATE.md](CURRENT_APP_STATE.md) · living Soft Stack notes: [desktop-flutter/README.md](../desktop-flutter/README.md).  
> Do not treat “external VLC default” or “Flutter alone is wrong for primary video” as current product law without an explicit product decision.

This document is **planning only**. It describes how Home Cinema could evolve so Linux desktop playback matches **Plex Desktop–class** expectations (reliable SMB playback, rich UI, offline-friendly library) while **keeping the existing Node API and library catalog/metadata system**.

## Goals (from product intent)

1. **UI** — Keep a **Flutter (or equivalent) shell** for library browsing, detail pages, and posters—similar to the current app.
2. **Playback** — **direct-play-first, full-featured video**: seek, audio/subtitle selection, HDR/codec breadth, and behavior close to **standalone VLC/mpv**, not embedded libVLC in Flutter.
3. **Backend** — **Reuse** `server/` APIs: catalog, metadata, `directPlayUrl`, optional HTTP proxy/remux for edge cases, playback-progress endpoints if we wire them to an external player again later.
4. **Offline / no mandatory cloud** — The app should **not depend on Plex or third-party streaming**. “Offline” here means:
   - **Library and metadata** can be shown from **local catalog cache** when the server is unreachable (already partially true).
   - **Playback** uses **LAN SMB** (or local mounts) without requiring Home Cinema’s HTTP stream for the common case.
   - Optional: sync **watched state** locally without a cloud account.

## Why Flutter-alone is the wrong place for primary video

- **Embedded libVLC / media_kit** inside Flutter shares process limits, credential/keyring differences, and SMB URL quirks that **standalone VLC does not**.
- Plex Desktop avoids this by using **native or separate player pipelines**, not a toy embed for primary movie watching.

**Conclusion:** Treat Flutter as **navigation + metadata + settings**; treat **playback** as an **out-of-process** concern unless/until a mature embed path is proven.

## Near-term direction (as shipped — Soft Stack)

- **Default on Linux/Windows:** **`LibraryPlayerScreen` Soft Stack** — **embedded libVLC Soft Texture** (**dart_vlc**) under Flutter chrome/SRT. Prefer **SFTP** to NAS `/mnt/*` when `LIBRARY_SSH_*` is set; HTTP **`GET /api/library/smb/file`** as fallback. Classic Soft Stack layout is **4:3 height-first**.
- **`HOMECINEMA_PLAYER_ENGINE=mpv`:** Soft Stack **media_kit** (opt-in; prefer `HOMECINEMA_DIRECT_MOUNT_ROOT` `file://`). **`HOMECINEMA_MPV_SIDECAR=1`:** separate system mpv window.
- **Continue watching:** Same in-app Soft Stack player with resume from playback-progress.
- **Standalone VLC (optional):** **`HOMECINEMA_PLAYBACK_EXTERNAL_VLC=1`**. Detail/player chrome still offer **Open in VLC**.
- **Hot restart:** `PlayersReset` abandons Soft Texture outlets (never unregister across a torn-down registrar).
- **Native mpv X11 `--wid` research:** [NATIVE_MPV_EMBED_SPIKE.md](NATIVE_MPV_EMBED_SPIKE.md) (historical spike).

## Medium-term options (pick one primary strategy)

### A. **External player contract (recommended baseline)**

- Flutter remains the **UI shell**.
- **Playback:** always `Process.start` **VLC**, **mpv**, or user-configured `PlayerCommand` with templated args (`{url}`, `{start}`, `{title}`).
- **SMB URL** from API; optional fallback to `http://…/api/library/smb/file` or `?remux=1` for exotic codecs.
- **Progress:** parse VLC `--extraintf` / rc, or mpv IPC socket, or periodic “guess” from window title—**or** accept **manual** progress until a small **sidecar** (JSON next to file) is defined.

**Pros:** Matches Plex’s “real player” feel, minimal risk. **Cons:** No single in-window video surface without more work.

### B. **Sidecar native window (GTK/Qt “player host”)**

- Small **C++/Rust** binary using **libmpv** or **libVLC** in its own window; Flutter communicates via **IPC** (socket / stdin).
- Flutter embeds nothing; it **positions** the native window or uses **platform views** where stable.

**Pros:** In-app video without Flutter codec stack. **Cons:** Highest integration cost on Linux (Wayland, focus, resize).

### C. **GIO / GVfs — `file://` after implicit mount**

- Use **gio mount** or user-preconfigured **fstab/cifs** so paths become `file:///run/user/…/gvfs/...`.
- Player opens **local paths**; SMB auth is **OS-level**.

**Pros:** Every player works. **Cons:** Setup friction; permissions; not always “one click.”

### D. **Replace Flutter desktop with Tauri / Electron + webview + native player**

- **Only** if team wants one web UI and is willing to maintain **Rust/Node** shell + native player hooks.

**Pros:** Web tech for UI. **Cons:** Large migration; still need native player story.

## API / library system (keep)

- **Keep:** `GET /api/library/smb/catalog`, metadata routes, `direct-url`, `file` + `remux`, playback-progress CRUD for future sync.
- **Add later (optional):** `GET /api/library/smb/roots` expanded for **client-side path building** if we ever stop calling `direct-url` per tap.
- **Offline:** strengthen **local catalog store** + **detail bundle cache** so grids and detail pages work **without server**; show a clear banner when server is down and playback must use **already-known smb://** or **mounted paths** only.

## Success criteria (when to call “Plex-class” achieved)

- User can **browse** library with posters and metadata **offline** (cached).
- **Play** from detail or continue row **reliably** on SMB using **system player**, with **seek** and **resume** good enough for daily use.
- **No Plex** binaries or accounts in the loop.
- **Server** remains optional for playback when SMB URLs are known and credentials exist in the OS or env.

## What we are explicitly not doing in this plan

- No implementation tasks in this file.
- No commitment to a specific framework (Flutter vs Tauri) beyond **Flutter UI + external player** as the **current** default.

---

*Last updated: planning archive; product defaults are Soft Stack Soft Texture (VLC) — see CURRENT_APP_STATE.md.*
