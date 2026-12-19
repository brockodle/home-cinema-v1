# NAS cast / HTTPS status (nas-host)

## Stack

| Component | Role |
|-----------|------|
| **homecinema_gateway** (Caddy, host network) | Public `:8787` → Home Cinema `:8789` + Immich `:2283` |
| **Immich** (`~/Docker/immich`) | Photo library API on `127.0.0.1:2283` |
| **cloudflared** | HTTPS `cinema.example.com` → `localhost:8787` |
| **Caddy** | Optional; not required when using Cloudflare Tunnel |

## Device matrix

| Device type | Path | Notes |
|-------------|------|-------|
| Chromecast / Google TV (registered app) | `https://cinema.example.com/cast-receiver/caf.html` | Register in Google Cast Console (HTTPS) |
| Chromecast without custom app | Default Media Receiver | Server falls back to direct HLS/MP4 URL |
| Smart TV browser (Samsung/LG) | `http://nas.example:8787/cast-receiver/` | **Use LAN HTTP bookmark** — avoids mixed-content blocking HTTP streams |
| Nest Hub | Same as Chromecast | Add `CAST_DEVICE_HOSTS=Nest Hub\|192.168.x.x` if mDNS flaky |

**Media streams** always use LAN HTTP (`CAST_PLAYBACK_BASE_URL`), not the Cloudflare HTTPS hostname.

## Cast sender (implemented)

- `GET /api/cast/config` — receiver + playback base
- `GET /api/cast/diag` — ffmpeg/NVENC/HLS cache diagnostics
- `GET /api/cast/devices` — mDNS + `CAST_DEVICE_HOSTS`
- `GET /api/cast/binge-queue` — server-side next-episode queue
- `POST /api/cast/play` — launch `GOOGLE_CAST_RECEIVER_APP_ID`, start HLS transcode
- Desktop **Play on TV** — device picker → `cast/play`

## Server `.env`

```env
PUBLIC_APP_URL=https://cinema.example.com
CAST_PLAYBACK_BASE_URL=http://nas.example:8787
GOOGLE_CAST_RECEIVER_APP_ID=32FF9A75
CAST_STREAM_MODE=hls
CAST_HWACCEL=nvenc
CAST_MAX_HEIGHT=1080
CAST_NVENC_PRESET=p4
CAST_NVENC_CQ=20
# CAST_DEVICE_HOSTS=Nest Hub|192.168.x.x,Hisense TV|192.168.x.x
```

Register receiver: `https://cinema.example.com/cast-receiver/caf.html`

## GPU / Docker

`docker-compose.yml` passes `gpus: all` and mounts `/dev/dri` for NVENC on the RTX 2080.
Image uses `jrottenberg/ffmpeg:7.1-nvidia2204` when `FFMPEG_IMAGE` is set (default on NAS).

## Verify

```bash
curl -s http://nas.example:8787/api/cast/config | python3 -m json.tool
curl -s http://nas.example:8787/api/cast/diag | python3 -m json.tool
curl -s http://nas.example:8787/api/cast/devices | python3 -m json.tool
bash scripts/verify-cast-playback-url.sh http://nas.example:8787 0 "Movies/foo.mp4"
```

Expect `castSenderAvailable: true`, `nvenc: true` in diag (when GPU image deployed), and your TVs in `devices`.

## Docker host network

`docker-compose.yml` uses `network_mode: host` so Chromecast mDNS works. After deploy:

```bash
cd ~/Docker/home_cinema_server && npm run docker:up:build
```

If discovery is empty, add `CAST_DEVICE_HOSTS` with each TV's LAN IP.
