# Production — desktop client

Home Cinema is split into two parts:

| Component | Where it runs | Repo |
|-----------|---------------|------|
| **Server** (API, catalog, metadata) | NAS Docker `:8787` | [home_cinema_server](https://github.com/brockodle/home_cinema_server) |
| **Desktop app** (Flutter Soft Stack) | Your PC | This repo (`desktop-flutter/`) |

Product behavior director: [CURRENT_APP_STATE.md](CURRENT_APP_STATE.md). Soft Stack / env detail: [desktop-flutter/README.md](../desktop-flutter/README.md).

## Architecture (NAS + desktop)

```text
Desktop  ──HTTP──►  NAS API (:8787)     catalog, posters, metadata
Desktop  ──SSH──►  NAS /mnt/* paths    Soft Stack video (libVLC Soft Texture / SFTP)
```

- The **server** reads library files from **local bind mounts** on the NAS (fast scans).
- The **desktop** plays video in-window (**Soft Stack**: Flutter chrome over Soft Texture) via **SSH/SFTP** to the same `/mnt/*` paths (`LIBRARY_SSH_*` in `.env`) by default.
- **HTTP Range** (`GET /api/library/smb/file`) is **fallback** when direct SSH play fails.
- Opt-in engines (mpv Soft Stack, X11 VAAPI sink, detached VLC) are documented in the director / desktop README — do not assume they are defaults.

## Client quick start

```bash
cp deploy/.env.client.example .env
# Set HOMECINEMA_BASE_URL and LIBRARY_SSH_* (NAS IP + SSH login)
npm run install:all
npm run desktop:native
```

`HOMECINEMA_BASE_URL` defaults to `http://nas.example:8787` when unset (see `scripts/run-flutter-desktop.sh`).

**Immich Photos** (optional 7th library tab) uses the same host at `/api` with a separate API key — see [PHOTOS.md](PHOTOS.md).

After switching API base URL, clear stale poster caches keyed to the old host if needed:

```bash
rm -rf ~/.local/share/com.homecinema.homecinema_desktop/posters/
```

## Persistent client data

| Location | Contents |
|----------|----------|
| `~/.local/share/com.homecinema.homecinema_desktop/posters/` | Optimized WebP artwork cache (splash warmup) |
| `~/.local/share/com.homecinema.homecinema_desktop/` | Library roots cache (optional) |

Catalog and detail bundles are held **in memory for the session** only; the NAS API is the source of truth each launch.

Server data (`server/data/` on the NAS) is documented in **home_cinema_server**.

## Build an install tarball

### Desktop-only (NAS API) — recommended

Builds the Flutter client and installs to **`~/Apps/Home Cinema`** (override with `--install-dir`):

```bash
npm run package:linux:desktop
```

Options:

```bash
bash scripts/package-linux-desktop.sh --skip-flutter          # reuse existing bundle
bash scripts/package-linux-desktop.sh --install-dir ~/Apps/Home\ Cinema
bash scripts/package-linux-desktop.sh --no-tarball            # skip .tar.gz backup
```

After packaging:

```bash
# Edit if needed (created from .env.example on first run)
nano ~/Apps/Home\ Cinema/.env

~/Apps/Home\ Cinema/deploy/bin/homecinema-app
```

**Runtime on the PC:** `vlc` / libVLC Soft Stack Soft Texture (default embedded Soft Stack). **No Node server** on the desktop — API stays on the NAS.

A `homecinema-desktop-<version>.tar.gz` backup is written into the install directory unless you pass `--no-tarball`.

### All-in-one (server + desktop on localhost)

For a single Linux machine running both the Node API and the Flutter app:

```bash
npm run package:linux
```

Options:

```bash
bash scripts/package-linux-single.sh --skip-flutter
```

That tarball includes the Node server, production `node_modules`, and desktop bundle (default API URL `http://127.0.0.1:8787`).

## Environment

Template: [deploy/.env.client.example](../deploy/.env.client.example)

| Variable | Purpose |
|----------|---------|
| `HOMECINEMA_BASE_URL` | NAS API URL (required) |
| `HOMECINEMA_VLC_HTTP_BASE_URL` | HTTP fallback streaming host for libVLC |
| `LIBRARY_SSH_HOST` / `SSH_LIBRARY_HOST` | NAS host for direct SFTP playback |
| `LIBRARY_SSH_USER` / `SMB_USERNAME` | SSH user for SFTP |
| `LIBRARY_SSH_PASSWORD` / `SMB_PASSWORD` | SSH password for SFTP |
| `HOMECINEMA_VLC_SMB_*` | Optional; used when legacy `smb://` roots exist |

**Note:** `GET /api/library/smb/subdl/local` returning **404** (`subdl_local_miss`) means no cached subtitle — normal unless you downloaded one via SubDL before.

## Remote access — Tunnel + JWT (QuestKeeper-style)

Public HTTPS (Cloudflare Tunnel → Caddy `:8787` → API `:8789`) is enough for day-to-day remote use. **VPN is not required.** Protect the API with app-level JWT, not Cloudflare Access SSO.

| Piece | Role |
|-------|------|
| Tunnel + Caddy | TLS termination, CORS allow-list, Immich/Home Cinema routing |
| `JWT_SECRET` (≥32 chars) | Signs 7-day Bearer tokens (`userId`, `email`, `sessionVersion`) |
| `AUTH_BOOTSTRAP_EMAIL` / `AUTH_BOOTSTRAP_PASSWORD` | First admin when `data/auth.db` is empty |
| RN / desktop clients | `Authorization: Bearer <token>` on library/stream calls |

Unauthenticated calls from the **public tunnel** return **401**. Chromecast LAN remux (`cast=1`) and cast-receiver static assets stay lightly open. Cast **control** POSTs from a remote phone require JWT.

**Desktop Flutter:** JWT login gate + Account & server in the nav drawer (same Bearer auth as the phone). Prefer LAN `http://device.example:8787` at home; use the public tunnel hostname when remote. `AUTH_LAN_OPEN=1` still allows unauthenticated LAN tools, but the desktop app always signs in.

See QuestKeeper’s `.docs/SECURITY.md` for the same password policy (bcrypt cost 12, sessionVersion bump on password change) and login rate limits (5 / 15m).

Phone app prod default base URL: `https://cinema.example.com` (override with `EXPO_PUBLIC_HOMECINEMA_PUBLIC_URL` / Settings LAN URL).

## RN web — Lighthouse on `/home`

Measure against a **production static export**, not Metro `dev=true` (dev bundles dominate scores).

```bash
npm run package:web --prefix rn-client
npm run web:serve --prefix rn-client    # http://127.0.0.1:8091 (avoid Metro on 8081)
# Separate terminal, Incognito / extensions off:
npm run lighthouse:home --prefix rn-client
```

For local audits, point the app Settings base URL at **one** LAN origin (e.g. `http://nas.example:8787`) so health / auth / playback-progress are not split across tunnel + LAN. Re-run Lighthouse in **Incognito** with extensions disabled.

Targets (mobile throttling): LCP &lt; 4s, TBT &lt; 600ms, Performance ≥ ~70.

Android Auto music (DHU checklist): [ANDROID_AUTO.md](ANDROID_AUTO.md).

**Deploy note:** Auth lives in [home_cinema_server](https://github.com/brockodle/home_cinema_server). Set `JWT_SECRET` on the NAS. Provision accounts only via `AUTH_BOOTSTRAP_*` (empty DB) or a one-off server-side allow — **do not** leave `AUTH_ALLOW_REGISTER=1`. The phone app is login-only.
