# home_cinema_server

Node API and Docker deployment for [Home Cinema](https://github.com/brockodle/home-cinema). Runs on the NAS next to your `/mnt/*` library mounts. The Flutter desktop app connects over HTTP (`HOMECINEMA_BASE_URL`).

## Quick start (NAS)

```bash
git clone git@github.com:brockodle/home_cinema_server.git ~/Docker/home_cinema_server
cd ~/Docker/home_cinema_server
cp deploy/.env.nas.example .env
# Edit .env: API keys, MEDIA_PATH_MAP_*, PUBLIC_APP_URL (LAN IP of this host)
npm run docker:up:build
# Do not use bare `docker compose up` — it attaches logs and Ctrl+C stops the server.
# Use `npm run docker:logs` to follow homecinema + gateway logs safely.
curl -sf http://127.0.0.1:8787/api/health          # Caddy gateway → Home Cinema
curl -sf http://127.0.0.1:8787/api/server/ping     # Caddy gateway → Immich
curl -sf http://127.0.0.1:8790/api/retro/health    # Retro ROM library (direct)
curl -sf http://127.0.0.1:8787/api/retro/health    # Retro ROM library (via gateway)
```

**Ports:** Caddy gateway `:8787` (Cloudflare tunnel target). Home Cinema internal `:8789` (Chromecast LAN streams). Retro ROM library `:8790` (`/api/retro/*` via gateway). Immich `:2283`. Photos UI: `https://cinema.example.com/photos`

**Do not set `LIBRARY_SSH_HOST`** when using the default `docker-compose.yml` bind mounts — the server reads `/mnt/*` locally inside the container.

## Persistent data

| Path | Contents |
|------|----------|
| `server/data/` | Shared catalog, movie/TV/music metadata cache, posters |
| `server/data/instances/{id}/` | Per-app-instance silos: games library, playback progress, cast session state files |
| `retro-library/data/` | ROM catalog cache — lives in [`~/Docker/retro-games-server`](../retro-games-server) (separate compose stack) |

Back up `server/data/` before upgrades.

## Retro ROM library

Sidecar **`retro-library`** runs in a **separate compose project** [`~/Docker/retro-games-server`](../retro-games-server) on `:8790`. Caddy in this stack proxies `/api/retro/*` and `/retro/*` to it.

| Surface | URL | Purpose |
|---------|-----|---------|
| Web library + in-browser play | `http://nas:8787/retro/` | Small ROMs (EmulatorJS) |
| API | `http://nas:8787/api/retro/roms` | Catalog, file streaming |
| Desktop (large ROMs) | `retro-library/scripts/retro-sync` | Download into `~/RetroArch/ROMs` for RetroArch |

| Endpoint | Purpose |
|----------|---------|
| `GET /api/retro/health` | Service status + ROM count |
| `GET /api/retro/roms` | List ROMs (`delivery`: `browser` or `download`) |
| `GET /api/retro/bios` | Firmware list for in-browser play |
| `GET /api/retro/roms/:id/file` | Stream/download ROM (HTTP Range) |

Place optional BIOS for browser play in `/mnt/media/movies-extra/ROM/_bios/`.

Desktop RetroArch setup: [retro-library/docs/retroarch-desktop.md](retro-library/docs/retroarch-desktop.md)

```bash
bash retro-library/scripts/smoke-test.sh
./retro-library/scripts/retro-sync --dry-run --dest ~/RetroArch/ROMs
```

## Multiple app instances (one server)

Several Home Cinema desktop installs can share one server and the same NAS library. Movies, TV, and music stay **shared**; user-specific data is **siloed** per instance:

| Siloed per instance | Shared |
|---------------------|--------|
| Games library, playback progress, cast session | Catalog, browse, streaming, library metadata |

- Send `X-Home-Cinema-Instance: your_id` on API requests (or `?instance=your_id` for tests and the TV cast receiver).
- Each desktop install should use a unique instance ID (client support: `HOMECINEMA_INSTANCE_ID` in `.env` — pending home-cinema app update).
- **Photos:** use a unique `IMMICH_API_KEY` per install (already supported); the server proxy is stateless.
- **Cast TV:** bookmark `http://nas:8787/cast-receiver/?instance=your_id`.

Existing single-user deployments keep using the implicit `default` instance; legacy flat files under `server/data/` are migrated on first write.

## Commands

| Command | Purpose |
|---------|---------|
| `npm run docker:up:build` | Build image (host fallback if Docker DNS fails) and start |
| `npm run docker:logs` | Follow container logs |
| `npm run docker:restart` | Restart container |
| `npm run catalog:dedupe` | Collapse duplicate catalog path variants |
| `npm run catalog:restore-from-cache` | Rebuild catalog from metadata shards |

## Auto-start on boot

`docker-compose.yml` sets `restart: unless-stopped` so Docker keeps the container running after crashes. For a full reboot (or when the container was stopped), install the systemd unit (system scope, runs as your user):

```bash
npm run docker:install-autostart
```

That installs `deploy/systemd/homecinema-server.service` to `/etc/systemd/system/`, waits for Docker and `/mnt/*` mounts, and runs `docker compose up -d` at boot.

User-scope fallback (needs linger): `bash scripts/install-autostart.sh --user`

## Operator tuning

See [server/docs/operator-env.md](server/docs/operator-env.md) for SMB/catalog concurrency and NAS performance profiles.

## Client

Point the desktop app at this server:

```bash
export HOMECINEMA_BASE_URL=http://nas.example:8787
```

## Play on TV (custom web receiver)

The server hosts a **Custom Web Receiver** at `/cast-receiver/` (no Google registration). It uses the cast-session API and plays HTTP/remux streams from this server.

1. Ensure `PUBLIC_APP_URL` is your NAS LAN IP (same as above).
2. On your TV browser, bookmark `http://nas.example:8787/cast-receiver/`.
3. In the desktop app, tap **Play on TV** (Home tab, player, or detail page).

Optional: register `/cast-receiver/caf.html` with Google Cast Developer Console for Chromecast-launched playback (`GOOGLE_CAST_RECEIVER_APP_ID` in `.env`).

Verify: `curl -sf http://127.0.0.1:8787/api/cast/config`
