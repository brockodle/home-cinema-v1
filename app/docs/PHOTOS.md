# Immich Photos (Flutter desktop)

> Product context: [CURRENT_APP_STATE.md](CURRENT_APP_STATE.md) §3 / §8. Photos is drawer section 6 on Soft Stack desktop (and RN).

The Photos tab talks to Immich at **`{same origin as HOMECINEMA_BASE_URL}/api`** — the same hostname and port as the library API (including through Cloudflare).

## How it works on the NAS

```text
Desktop / Cloudflare  →  Caddy gateway :8787  →  Immich :2283
                        →  Home Cinema :8789   (library / games / cast)
```

On the NAS (`~/Docker/home_cinema_server`):

| Component | Port | Role |
|-----------|------|------|
| **homecinema_gateway** (Caddy) | **8787** | Public entry — Cloudflare tunnel target |
| **home_cinema_server** | **8789** | Library, games, cast APIs |
| **Immich** (`~/Docker/immich`) | **2283** (localhost only) | Photo library API |

`deploy/Caddyfile.gateway` routes Home Cinema paths (`/api/library/*`, `/api/games/*`, …) to `:8789` and forwards everything else (Immich `/api/server/ping`, `/api/albums`, thumbnails, …) to `localhost:2283`.

Cloudflare Tunnel (`cinema.example.com` → `localhost:8787`) therefore carries Photos traffic without a separate public Immich port.

## Shared content only

- **Timeline** — partner libraries (`GET /partners?direction=shared-with`, then `POST /search/metadata`).
- **Albums** — albums shared with you (`GET /albums?shared=true`).

## Configuration (desktop)

```env
HOMECINEMA_BASE_URL=http://nas.example:8787
IMMICH_API_KEY=your_key_here
```

Or via Cloudflare:

```env
HOMECINEMA_BASE_URL=https://cinema.example.com
IMMICH_API_KEY=your_key_here
```

Optional override (dev only — bypasses gateway):

```env
IMMICH_BASE_URL=http://nas.example:2283/api
```

## NAS operations

Start / restart the full stack:

```bash
cd ~/Docker/home_cinema_server && npm run docker:up:build   # Home Cinema + gateway
cd ~/Docker/immich && docker compose up -d                 # Immich (separate compose)
```

Verify:

```bash
curl -s http://127.0.0.1:8787/api/health          # Home Cinema via gateway
curl -s http://127.0.0.1:8787/api/server/ping     # Immich via gateway → {"res":"pong"}
```

Server `.env` should keep `PORT=8789` (internal). **Do not** bind Home Cinema directly on `:8787` — that port belongs to the Caddy gateway.

## Troubleshooting

| Symptom | Check |
|---------|--------|
| Photos 404, library OK | `docker ps` — is `homecinema_gateway` running? |
| Photos 502, library OK | Immich down — `docker start immich_server` or `cd ~/Docker/immich && docker compose up -d` |
| Cloudflare **502** | `cloudflared` + gateway on NAS |
| Auth errors | `IMMICH_API_KEY` in desktop `.env` |

Use **Photos → Settings → Test connection** after the stack is healthy.

## API reference

[Immich OpenAPI](https://immich.app/docs/api)
