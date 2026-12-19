# Home Cinema native desktop (Flutter)

Standalone **Flutter Soft Stack** client with **embedded libVLC Soft Texture** (dart_vlc) on Linux/Windows by default, or **media_kit** Soft Stack (libmpv) when **`HOMECINEMA_PLAYER_ENGINE=mpv`**. It does **not** embed a React web app.

**Product director (all surfaces):** [docs/CURRENT_APP_STATE.md](../docs/CURRENT_APP_STATE.md). Client `.env` template: [deploy/.env.client.example](../deploy/.env.client.example).

**Soft Stack chapters / stream info:** MKV chapters appear as scrub pips and a below-player chapter strip (titles + server thumbs). Top-chrome info icon opens stream stats; **Open folder** needs a working `HOMECINEMA_DIRECT_MOUNT_ROOT` (otherwise the overlay shows the NAS path).

## What it uses

- **Catalog**: `GET /api/library/smb/catalog` (Movies / TV / Music grids; optional `?refresh=1` to rescan all library roots). First build walks every folder and can take a long time.
- **Metadata**: `GET /api/library/smb/metadata` (TMDB/TVDB; cached on the NAS server).
- **Playback**: **direct SSH/SFTP** to `/mnt/*` paths on the NAS (`LIBRARY_SSH_*` in `.env`); HTTP Range via `GET /api/library/smb/file` is fallback.
- **Play on TV**: Custom web receiver on the NAS (`/cast-receiver/`). Bookmark that URL on your TV browser; use **Play on TV** in the app. See [docs/CAST_PLAYBACK.md](../docs/CAST_PLAYBACK.md).

The desktop talks to the API on the NAS; it does not run the server locally in production.

## Requirements

- Flutter SDK (3.6+), [Linux desktop enabled](https://docs.flutter.dev/platform-integration/linux/setup) (`flutter config --enable-linux-desktop`).
- **Linux: VLC + Qt** (default in-app player via dart_vlc): install **VLC** / libVLC, e.g. Debian/Ubuntu: `sudo apt install vlc libvlc-dev` (exact package names vary by distro).
- **Linux: optional media_kit** (`HOMECINEMA_PLAYER_ENGINE=mpv`) needs **`mpv`** + **`epoxy`**: Debian/Ubuntu: `sudo apt install libmpv-dev libepoxy-dev build-essential pkg-config`
  - Fedora (mpv): `sudo dnf install mpv-libs-devel libepoxy-devel gcc-c++ pkgconf-pkg-config`
- **Linux: Immich Photos** (`flutter_secure_storage` for API key): Debian/Ubuntu: `sudo apt install libsecret-1-dev` (runtime: `libsecret-1-0`, usually already installed). See [docs/PHOTOS.md](../docs/PHOTOS.md).
- Home Cinema server running (`npm run dev` or `npm start` from repo root).

## Setup

```bash
cd desktop-flutter
flutter pub get
```

## Run

From repo root (uses `../.tools/flutter/bin/flutter` if that path exists, otherwise `flutter` on `PATH`):

```bash
npm run desktop:native
```

Or manually:

```bash
cd desktop-flutter
export HOMECINEMA_BASE_URL=http://nas.example:8787   # NAS API; optional if using repo .env
flutter run -d linux \
  --dart-define=HOMECINEMA_BASE_URL="$HOMECINEMA_BASE_URL"
```

**Playback (Linux/Windows):** **Play** opens **LibraryPlayerScreen** with **embedded libVLC Soft Stack** by default (Flutter chrome/SRT over Soft Texture). With **`LIBRARY_SSH_HOST`** set (NAS split deploy), libVLC opens **`sftp://…`** to `/mnt/*` paths on the NAS. Soft Texture uses an **owned double-buffer RGBA** present path (no race with libVLC’s live frame pointer) plus display-sized preferred size; it is still a CPU upload path. HTTP byte-range from the API is fallback when direct SSH play is unavailable.

Set **`HOMECINEMA_PLAYER_ENGINE=mpv`** for **Soft Stack media_kit** (embedded libmpv + `hwdec=vaapi`). Prefer an OS mount of the NAS share via **`HOMECINEMA_DIRECT_MOUNT_ROOT`** (optional **`HOMECINEMA_DIRECT_MOUNT_REMOTE_PREFIX`**, default `/mnt`) so mpv opens **`file://`** of the same library file — direct-from-server without HTTP-as-primary and without copying media into app caches. If the mount file is missing, mpv falls back to HTTP Range; VLC Soft Stack remains the SFTP/SMB path. **`HOMECINEMA_MPV_SIDECAR=1`** uses a **separate system mpv window** on Linux. mpv stays **opt-in** until scrubbing, disposal, and cache gates are verified on your machine — default engine remains **vlc**.

Server **`?remux=1`** (fMP4 track remux) is **off by default**. Set **`HOMECINEMA_ALLOW_TRACK_REMUX=1`** only if you explicitly want remux for embedded subtitles or mpv watchdog fallback. **`HOMECINEMA_DISABLE_REMUX_FALLBACK=1`** hard-blocks remux regardless.

**Volume:** embedded video (libVLC / mpv / sidecar) and music playback expose a transport-bar volume slider. mpv loudness leveling is **on by default** (`dynaudnorm`; override with **`HOMECINEMA_MPV_AUDIO_FILTER`**). Set **`HOMECINEMA_AUDIO_NORMALIZE=0`** to disable. libVLC in-app playback does **not** use `--audio-filter`.

**Linux video:** Soft Flutter `Texture` on **Wayland** by default (`GDK_BACKEND=wayland`, `HOMECINEMA_VLC_X11_SINK=0`) — Soft Stack chrome and `MuxedSrtOverlay` pills stack over the picture without resizing it. Soft Texture uses `FlPixelBufferTexture` with **owned double-buffer present** plus **display-sized preferred RGBA** (libVLC scales before CPU upload). For Soft Stack + GPU present, use **`HOMECINEMA_PLAYER_ENGINE=mpv`** with a working **`HOMECINEMA_DIRECT_MOUNT_ROOT`**. X11 VIDEO sink + VAAPI (`HOMECINEMA_VLC_X11_SINK=1 GDK_BACKEND=x11`) remains available but is **not** the supported Soft Stack path (gutters / chrome composition).

**HTTP / SFTP tuning:** optional **`HOMECINEMA_VLC_NETWORK_CACHING_MS`** (default **15000**) sets libVLC `--network-caching` and `--file-caching` (full budget for HTTP and SFTP/SMB). Raise on slow NAS/Wi‑Fi if you see hitch spikes. Do **not** enable `--drop-late-frames` / `--skip-frames` for in-app playback — they make the picture look juddery.

Linux **music** libVLC uses `--codec=avcodec` (from Dart) so DTS/TrueHD decode to PCM. **Video** must not — the linux plugin patch only restores `commandlineArguments` and must **not** inject avcodec globally (that soft-decodes H.264 and tanks FPS). Video uses VLC’s normal decoder path with `--no-spdif`. Override with `HOMECINEMA_VLC_EXTRA_ARGS`. After changing the dart_vlc **native** plugin patch, fully quit (`q`) and relaunch `npm run desktop:native` once so `libdart_vlc_plugin.so` rebuilds. Hot restart (`R`) then calls `PlayersReset` at startup to stop orphan native players from the previous isolate. Soft Texture outlets are **abandoned** (not unregistered) across restart — unregistering against a torn-down Flutter texture registrar SEGVs the embedder (`Lost connection to device`).

To use **detached VLC** for every Play / continue-watching action, set **`HOMECINEMA_PLAYBACK_EXTERNAL_VLC=1`**. **Open in VLC** on the player screen uses a **tracked** VLC process (`--no-one-instance` by default).

## Test

```bash
cd desktop-flutter
flutter test
```

## Build

```bash
flutter build linux
```

Requires a working C++ toolchain (e.g. Debian/Ubuntu: `sudo apt install build-essential`) and the same libmpv dev packages media_kit expects on your distribution.

If CMake reports **`Could not find compiler set in environment variable CXX: clang++`**, your shell has `CXX=clang++` but LLVM is not installed. Either install `clang`, or `unset CXX CC` before running, or use `npm run desktop:native` (the script clears invalid `CXX`/`CC` automatically).

If CMake reports **`PkgConfig::mpv` was not found** (or **`epoxy`**), install the dev packages above so `pkg-config --exists mpv` and `pkg-config --exists epoxy` succeed.

### Playback issues

Ensure **`HOMECINEMA_BASE_URL`** points at the NAS API (`http://nas.example:8787`) and **`LIBRARY_SSH_HOST`** / password match SSH login on the NAS. The app may probe **`GET /api/library/smb/file`** with **`Range: bytes=0-0`** before play when SSH direct play is not configured.

**`GET /api/library/smb/subdl/local` → 404** (`subdl_local_miss`) is normal when no subtitle was cached — not a playback failure.

### “Cannot load libcuda.so.1” on AMD (or Intel) graphics

That message is **normal**. The bundled FFmpeg stack checks for **NVIDIA CUDA / NVDEC** by loading `libcuda.so.1`. If you don’t have an NVIDIA driver, that load fails and probing moves on. It does **not** mean the app requires CUDA. On AMD, usable decode is typically **VAAPI** (and related) where your distro/driver supports it; playback is unrelated to CUDA.

You do **not** need to install CUDA or `libcuda` for this app on AMD hardware.
