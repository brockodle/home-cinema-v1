# Jellyfin watch sync

> Product context: [CURRENT_APP_STATE.md](CURRENT_APP_STATE.md) §8. Server-side; deploy via `home_cinema_server`.

Home Cinema syncs "Continue Watching" / watched state with a Jellyfin server the same way it
previously synced with Plex Media Server: a local `playback-progress.json` store is the source
of truth for the Home Cinema UI, and Jellyfin is treated as an optional remote that Home Cinema
pushes to (on play/pause/mark-played) and periodically pulls from (resume + watched flags).

## Environment

| Var | Required | Purpose |
| --- | --- | --- |
| `JELLYFIN_SERVER_URL` | yes | Base URL including any Jellyfin `BaseUrl` path, e.g. `http://nas.example:8096/jellyfin` |
| `JELLYFIN_API_KEY` | yes | Jellyfin API key (Dashboard → API Keys) |
| `JELLYFIN_USER_ID` | yes | The Jellyfin user whose watch state syncs with Home Cinema |
| `JELLYFIN_SYNC_PROGRESS` | no | Set `0`/`false`/`off` to disable push/pull while keeping the other three set |
| `JELLYFIN_MEDIA_PATH_MAP_SYNC_JSON` | no | JSON array of `{ localPath, pathPrefix }` rows mapping Home Cinema's local paths to the path Jellyfin reports on `Item.Path`. Falls back to the legacy `PLEX_MEDIA_PATH_MAP_SYNC_JSON` when unset (same shape — Jellyfin and Plex see the same NAS mounts). |
| `JELLYFIN_WATCH_POLL_SECONDS` | no | Poll interval for pulling Jellyfin watch state into the store (default `120`; `0` disables) |

Path-map rows only need `localPath` (Home Cinema's absolute path for that root, e.g.
`/media/syno1/Movies`) and `pathPrefix` (what Jellyfin reports for the same files — usually
identical to `localPath` since both run against the same NAS mounts).

## How matching works

Home Cinema never stores a Jellyfin library scan; instead it derives the NAS-absolute path for a
catalog item from the library root + relative path, maps that to the Jellyfin-visible path via
the sync path map, and either:

- **Push**: resolve Jellyfin `Item.Id` by (1) filename/stem SearchTerm, (2) walking
  `VirtualFolders` locations + children until `Item.Path` matches, (3) ancestor-folder
  SearchTerm variants (e.g. `Star Trek: The Next Generation`). Filename search alone is
  not enough for `SxxExx.mkv` libraries — Jellyfin indexes episode titles, not basenames.
- **Import**: reads `Item.Path` directly off Jellyfin's resumable/played items and maps it back
  to `(root, relativePath)` via the same path map, in reverse.

Resolved `Item.Id`s are cached on the local `playback-progress.json` row (`jellyfinItemId`) so
repeat pushes skip the search.

## Endpoints

- `PUT /api/library/playback-progress` — as before; now also pushes to Jellyfin
  (`jellyfinPushed` in the response) when configured, and accepts an optional
  `jellyfinItemId` body field to set/clear the linkage explicitly.
- `POST /api/library/playback-progress/mark-played` / `mark-unplayed` — now push Jellyfin
  played/unplayed state instead of Plex; batch responses include `jellyfinSynced` (and a
  legacy `plexSynced` alias of `jellyfinSynced`, kept for older Flutter builds during the transition).
- `POST /api/library/playback-progress/jellyfin-import` — replaces the old `plex-import`
  route. Body `{ "replace": true }` replaces the whole store; omit/`false` merges
  (last-write-wins by `updatedAt`).

## Jellyfin REST calls used

- `GET /Users/{userId}/Items/Resume?Recursive=true&Fields=Path,UserData` — in-progress items.
- `GET /Users/{userId}/Items?Recursive=true&Filters=IsPlayed&Fields=Path,UserData` — watched items.
- `GET /Users/{userId}/Items?SearchTerm=<filename>&Fields=Path,UserData` — resolve `Item.Id` by
  filename, then confirm by `Path`.
- `POST /Users/{userId}/PlayedItems/{itemId}` — mark played.
- `DELETE /Users/{userId}/PlayedItems/{itemId}` — mark unplayed.
- `POST /Users/{userId}/Items/{itemId}/UserData` `{ PlaybackPositionTicks, Played }` — push resume
  position.

All auth uses the `X-Emby-Token` header (Jellyfin's Emby-compatible auth scheme). Ticks are
Jellyfin's 100ns units: `ticks = round(seconds * 10_000_000)`.

## Scripts

- `npm run jellyfin:backfill -w server` — dry run of `scripts/jellyfin-backfill-from-homecinema.ts`;
  for every in-progress TV episode in the local store, marks *prior* episodes in the same series
  played (locally + on Jellyfin) and pushes the resume position for the current episode. Movies
  push as-is. Pass `-- --apply` to write; `-- --show "Some Show"` to scope to one series.
- `npm run verify:jellyfin-watch-sync` (repo root) — basic health check: confirms
  `/api/health` reports Jellyfin as configured/import-ready, then exercises a merge-only
  `jellyfin-import`.
