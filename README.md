# Home Cinema

Home Cinema is a self-hosted media system. A Node server catalogs the movie, TV, and music folders you choose, and desktop, phone, and TV apps play from that catalog.

This repository contains the apps in `app/` and the server in `server/`. It ships with empty libraries and example config. Point it at your own media and fill in your own keys.

## What you need installed

- Git
- Node.js 20 or newer
- Flutter 3.x, if you want the desktop or TV apps
- Optional: Docker, if you prefer to run the server in a container

## Folder map

- `app/desktop-flutter/` — desktop player
- `app/rn-client/` — phone and web client
- `app/tv-flutter/` — Google TV client
- `server/` — API, Docker files, and the Cast receiver
- `server/server/` — Node API source

## First run

1. Clone this repository.

```bash
git clone https://github.com/brockodle/home-cinema-v1.git
cd home-cinema-v1
```

2. Copy the example env for the server.

```bash
cp server/deploy/.env.nas.example server/.env
```

3. Open `server/.env` and fill only the required keys:

- `JWT_SECRET` — a long random string (`openssl rand -base64 32`)
- `PUBLIC_APP_URL` — for a local first run use `http://127.0.0.1:8787`
- `MEDIA_PATH_MAP_MOVIES` / `MEDIA_PATH_MAP_TV` / `MEDIA_PATH_MAP_MUSIC` — your own library folders
- `AUTH_BOOTSTRAP_EMAIL` and `AUTH_BOOTSTRAP_PASSWORD` — the first login

Leave Immich, Jellyfin, Plex, and translation keys empty until you want those extras.

4. Start the server first.

```bash
cd server
npm install
cd server
PORT=8787 npx tsx src/index.ts
```

5. In a second terminal, point the desktop app at that server and start it.

```bash
cp .env.example .env
```

Set `HOMECINEMA_BASE_URL=http://127.0.0.1:8787` in `.env`, then:

```bash
cd app/desktop-flutter
flutter pub get
flutter run -d linux
```

6. Open the desktop window and sign in with the bootstrap email and password.

## How to check that it worked

```bash
curl -s http://127.0.0.1:8787/api/health
```

You should get JSON with a healthy status. The Cast page is at `http://127.0.0.1:8787/cast-receiver/`.

## Optional modules

Each extra stays off until you set its keys in `server/.env` and restart the server.

- Immich photos: `IMMICH_UPSTREAM_URL` (and the desktop Immich key after you connect)
- Jellyfin watch sync: `JELLYFIN_SERVER_URL`, `JELLYFIN_API_KEY`, `JELLYFIN_USER_ID`
- Phone/web client: `cd app/rn-client && npm install && npm run web`
- TV and Cast: only after the server URL is reachable from that device
- Docker: copy `server/.env`, edit library bind mounts in `server/docker-compose.yml`, then `cd server && npm run docker:up:build`

## Common problems

- Desktop cannot connect: confirm the server is running and `HOMECINEMA_BASE_URL` matches `PUBLIC_APP_URL`.
- Empty library: the media paths in `server/.env` must exist on the machine running the server.
- Cast page does not load: open `/cast-receiver/` on the same host and port as the API.
- Login fails: `JWT_SECRET` must be set, and the bootstrap user is created only when the auth database is empty.

## Where to go next

- `server/server/docs/operator-env.md` — full server env list
- `app/desktop-flutter/README.md` — desktop playback notes
- `app/rn-client/README.md` — phone client notes
