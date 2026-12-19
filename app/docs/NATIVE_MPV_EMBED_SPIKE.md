# Native mpv window / embed spike (Linux)

> **Historical spike.** Current Soft Stack default is **VLC Soft Texture** on Wayland; Soft Stack **media_kit** is opt-in (`HOMECINEMA_PLAYER_ENGINE=mpv`). Sidecar mpv already exists via `HOMECINEMA_MPV_SIDECAR=1`.  
> **Director:** [CURRENT_APP_STATE.md](CURRENT_APP_STATE.md).

Planning note for **Strategy 3** in [DESKTOP_PLAYBACK_ARCHITECTURE_PLAN.md](DESKTOP_PLAYBACK_ARCHITECTURE_PLAN.md): a **small native process** using **libmpv** (or **libVLC**) when Flutter Soft Stack embed paths are not enough (e.g. maximum HDR/PGS control, isolating crashes).

## X11

- **mpv** supports **`--wid=<window-id>`** embedding into an existing X11 window.
- Flutter on Linux can expose a native view ID in some setups; wiring **resize + focus** is non-trivial but well-trodden (mpv + Electron examples exist).

## Wayland

- There is **no portable equivalent** of X11 `--wid` across Wayland compositors.
- Practical options:
  - **Layer-shell / compositor protocols** (highly compositor-specific).
  - **Separate top-level window** positioned to *look* attached to the Flutter shell (focus and resize sync via IPC).
  - **PipeWire / portal** paths are orthogonal to “embed mpv in my widget.”

**Conclusion:** Treat **X11 embed** as an optional optimization; treat **Wayland** as **sidecar window + IPC** unless you commit to a single compositor.

## IPC sketch

- Spawn `homecinema-mpv-host` (Rust/C++) with:
  - **`--input-ipc-server=/run/user/…/hc-mpv.sock`**
  - optional HTTP or `file://` URL (same as today’s player).
- Flutter sends JSON commands: `seek`, `set_property pause`, `cycle sub`, `quit`.
- Host emits JSON events: `time-pos`, `duration`, `eof`, `error`.

## When to build this

Only after **HTTP + media_kit** (current default) shows a concrete gap: e.g. unfixable subtitle behavior, HDR metadata, or remux CPU on low-end hosts.
