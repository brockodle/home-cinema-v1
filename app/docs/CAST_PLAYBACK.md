# Google Cast / TV playback (Home Cinema)

> Product context: [CURRENT_APP_STATE.md](CURRENT_APP_STATE.md) §8. Desktop Soft Stack stays local; Cast is the TV HTTP path.

Chromecast and Google TV **cannot** open `sftp://`, `smb://`, or `file://` URLs from the desktop app. They play **HTTP** streams from the Home Cinema server API.

## Primary: Play on TV (Google Cast sender)

When `GOOGLE_CAST_RECEIVER_APP_ID` is set on the server:

1. Desktop app → **Play on TV** → pick **Nest Hub**, **Hisense TV**, etc.
2. Server discovers Cast devices on the LAN (`GET /api/cast/devices`).
3. Server launches your registered CAF receiver (`POST /api/cast/play`).
4. Receiver at `https://cinema.example.com/cast-receiver/caf.html` loads on the TV.
5. Video streams from **`CAST_PLAYBACK_BASE_URL`** (LAN IP, e.g. `http://nas.example:8787`).

Register **`/cast-receiver/caf.html`** as a **Custom Receiver** in the [Google Cast Developer Console](https://developers.google.com/cast/docs/registration). Register each TV device while the app is unpublished.

### Server `.env`

```env
PUBLIC_APP_URL=https://cinema.example.com
CAST_PLAYBACK_BASE_URL=http://nas.example:8787
GOOGLE_CAST_RECEIVER_APP_ID=32FF9A75
```

Docker uses **`network_mode: host`** so the server can discover Chromecasts via mDNS. If you cannot use host networking, set static devices:

```env
CAST_DEVICE_HOSTS=Nest Hub|device.example,Hisense TV|device.example
```

### API

| Endpoint | Role |
|----------|------|
| `GET /api/cast/config` | `castSenderAvailable`, `receiverAppId`, `apiBase` |
| `GET /api/cast/devices` | LAN Chromecast / Google TV list |
| `POST /api/cast/play` | Launch receiver + start session |
| `POST /api/cast/session` | Session only (browser fallback) |

## Fallback: TV browser (no Cast launch)

Bookmark on the TV:

```
https://cinema.example.com/cast-receiver/
```

Use **Play on TV** from the desktop — the HTML5 receiver picks up the session over SSE. Works without Google registration.

## Requirements

1. **`CAST_PLAYBACK_BASE_URL`** — LAN IP Chromecast can reach for video (not loopback).
2. **`PUBLIC_APP_URL`** — HTTPS hostname for the registered receiver (`caf.html`).
3. **FFmpeg** on the server for **`?remux=1`** (MKV and many TV rips).

## HTTPS / Cloudflare

See **`home_cinema_server/deploy/cloudflare-brockbitdesign.md`** for tunnel + DNS setup.

## Verify

```bash
curl -s https://cinema.example.com/api/cast/config
curl -s https://cinema.example.com/api/cast/devices
CAST_VERIFY_BASE_URL=http://nas.example:8787 ./scripts/verify-cast-playback-url.sh "TV Shows/Show/S01E01.mkv"
```

## Architecture

```mermaid
sequenceDiagram
  participant Desktop
  participant Server
  participant CastTV
  participant CAF as caf.html

  Desktop->>Server: GET /api/cast/devices
  Desktop->>Server: POST /api/cast/play
  Server->>CastTV: CASTV2 LAUNCH appId
  CastTV->>CAF: Load HTTPS receiver
  Server->>Server: upsertCastSession
  CAF->>Server: SSE session + LAN playback URL
```

## Binge on TV

The desktop sender includes a **queue** of next episodes. The receiver shows **Up next** and calls `PATCH /api/cast/session` with `advanceQueue: true`.

Progress is saved via `PUT /api/library/smb/playback-progress` during playback.
