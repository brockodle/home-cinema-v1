# Home Cinema server — operator environment variables

Tune these for your NAS and LAN. Defaults favor stability on slow SMB devices; raise concurrency on fast LAN only after verifying no `request_timeout` / SMB errors.

## Library roots (SSH / local)

| Variable | Purpose |
|----------|---------|
| `LIBRARY_SSH_HOST` | When set, every `localPath` row in `MEDIA_PATH_MAP_*` is read over **SFTP/SSH** from this host. Use when the server runs on your desktop, not on the NAS. Alias: `SSH_LIBRARY_HOST`. |
| `LIBRARY_SSH_USER` | SSH login. Aliases: `SSH_LIBRARY_USER`, then legacy `SMB_USERNAME`. |
| `LIBRARY_SSH_PASSWORD` | SSH password. Aliases: `SSH_LIBRARY_PASSWORD`, then `SMB_PASSWORD`. |
| `LIBRARY_SSH_PASSWORD_FILE` | Password file path. Aliases: `SSH_LIBRARY_PASSWORD_FILE`, then `SMB_PASSWORD_FILE`. |
| `LIBRARY_SSH_PORT` | Default **22**. Alias: `SSH_LIBRARY_PORT`. |
| *(no SSH host)* | `localPath` rows are read from the **local disk** of the machine running the server (use when the server runs on the NAS with bind mounts). |
| `SMB_USERNAME` / `SMB_PASSWORD` | **Legacy names** still accepted as SSH credentials when `LIBRARY_SSH_HOST` is set and no `LIBRARY_SSH_USER` is provided. |
| `MEDIA_PATH_MAP_JSON` | Optional JSON array (same row shape as below). Parsed **strictly** when non-empty. Merged with the split lists. |
| `MEDIA_PATH_MAP_MOVIES` | Optional JSON array of map rows; rows **without** `libraryCategory` default to `movie`. Invalid JSON is skipped (warned). |
| `MEDIA_PATH_MAP_TV` | Same for TV (`libraryCategory` defaults to `tv`). |
| `MEDIA_PATH_MAP_MUSIC` | Same for music libraries (`libraryCategory` defaults to `music`). |
| *(row shape)* | `{ "localPath": "/mnt/share/Movies", "libraryCategory"?: "movie"\|"tv"\|…, "libraryLabel"?: "...", "pathPrefix"?: "..." }`. Legacy `smb://` rows are ignored with a warning. |
| `LIBRARY_ROOTS` | Optional legacy JSON array (alias: `SMB_LIBRARY_ROOTS`). Legacy `smb://` entries are ignored. |
| `LIBRARY_URL` | Legacy single-root fallback (alias: `SMB_LIBRARY_URL`). Ignored unless it is a `localPath`-style path. |

### Dedicated music roots (`MEDIA_PATH_MAP_MUSIC`)

The **Music** tab only indexes audio whose path is under a music silo segment (`Music/`, `Music(FLAC)/`, `Music(C)/`, etc.), under an SMB URL that ends in `/music`, or whose map/root row has **`libraryCategory: "music"`**. If your NAS keeps libraries under one share (e.g. `vol1`) with separate folders for TV and music, declare **music-only** SMB subtrees so those rows get `libraryCategory: "music"` and the scanner can skip movie/TV subtrees on those roots (see parallel silo guards in the catalog walk).

Example: two libraries under the same host, FLAC and lossy, both tagged as music (adjust host, share, and `pathPrefix` to match your machine and **local** paths used for `/api/file` mapping if applicable):

```json
[
  {
    "smb": "smb://nas/vol1/Music/Music(FLAC)",
    "libraryCategory": "music",
    "libraryLabel": "Music (FLAC)"
  },
  {
    "smb": "smb://nas/vol1/Music/Music(C)",
    "libraryCategory": "music",
    "libraryLabel": "Music (C)"
  }
]
```

Set `MEDIA_PATH_MAP_MUSIC` to that JSON string (or merge the same rows into `MEDIA_PATH_MAP_JSON`). After changing roots, run a **full catalog refresh** (`GET /api/library/catalog?refresh=1`) or **Refresh Music collection** so stale TV-adjacent audio rows drop out of the index.

## SMB transport

| Variable | Default / notes |
|----------|-----------------|
| `SMB_AUTH_MODE` | `password` or `guest` |
| `SMB_DOMAIN` | Default `WORKGROUP` if unset |
| `SMB_USERNAME`, `SMB_PASSWORD`, `SMB_PASSWORD_FILE` | Credentials |
| `SMB_REQUEST_TIMEOUT_MS`, `SMB_CONNECT_TIMEOUT_MS` | Per SMB2 packet / TCP connect; raise on latent Wi‑Fi (request timeout max **1h**). |
| `SMB_SESSION_SETUP_ATTEMPTS` | Retries for transient auth failures |
| `SMB_MAX_CONCURRENT_FILE_READS_PER_SHARE` | Parallel `GET /api/library/file` streams per `host::share` (default **4**). Lower (e.g. **2**) when the NAS logs `request_timeout: Read` under many simultaneous players or ffmpeg range probes. |
| `SMB_MAX_RANGE_CHUNK_BYTES` | Max bytes per HTTP **206** range response (default **8 MiB**; min 256 KiB). Smaller chunks recover faster when VLC aborts overlapping seeks. |

## Catalog scan and enrich

| Variable | Default / notes |
|----------|-----------------|
| `LIBRARY_CATALOG_FS_POLL_SECONDS` | Timer reconcile interval; `0` disables. Alias: `SMB_CATALOG_FS_POLL_SECONDS`. |
| `LIBRARY_CATALOG_STARTUP_RECONCILE_SECONDS` | Delay before first reconcile. Alias: `SMB_CATALOG_STARTUP_RECONCILE_SECONDS`. |
| `LIBRARY_CATALOG_AUTO_RECONCILE_HOURS` | Full reconcile cadence. Alias: `SMB_CATALOG_AUTO_RECONCILE_HOURS`. |
| `SMB_CATALOG_MAX_DEPTH`, `SMB_CATALOG_MAX_FILES` | Walk limits |
| `SMB_CATALOG_ENRICH_CONCURRENCY` | Background metadata workers (default 4, max 20) |
| `SMB_CATALOG_ENRICH_CONCURRENCY_BLOCKING` | Full rebuild workers (default 10, max 32) |
| `SMB_CATALOG_ENRICH_HINT_PARSE_CONCURRENCY` | Parallel SMB filename parses before TV/Music batch prefetch (default **16**, clamped 4–32). |
| `SMB_CATALOG_ENRICH_TV_BATCH_CONCURRENCY` | Parallel **TV show** TheTVDB batch prefetch groups during catalog enrich (default **3**, clamped 1–8). Each group does one series search + extended + batched episode map for all files in that show folder. |
| `LIBRARY_CATALOG_FILE`, `SMB_CATALOG_FILE` | On-disk catalog path (default `data/library-catalog.json`; falls back to legacy `smb-catalog.json` when missing). Alias: `SMB_CATALOG_FILE`. |
| `SMB_CATALOG_TTL_SECONDS` | Client TTL hint |
| `CATALOG_BROWSE_PAGE_SIZE_MOVIES` | Movies tab browse **default** page size when the client omits `limit` (default **48**) |
| `CATALOG_BROWSE_PAGE_SIZE_TV` | TV tab browse **default** page size when the client omits `limit` (default **48**) |
| `CATALOG_BROWSE_DEFAULT_LETTER` | Default A–Z letter when opening browse (`#` = non-alpha bucket) |
| `SMB_STRICT_MEDIA_SILOS` | `1` = only Movies / TV Shows / Music paths in matching folders. With **`0`** (default), audio outside music library paths is still **omitted** from the Music tab so TV folders cannot pollute music. |
| `SMB_APPLY_PARSE_CONCURRENCY` | Metadata apply SMB stat concurrency (default 2, max 8) |
| `SMB_METADATA_APPLY_YIELD_MS` | Bulk metadata apply only: sleep this many ms between paths (default **10**). Set **`0`** or **`false`** to disable. Lets other HTTP work interleave; timer reconcile already defers while apply is active. |
| `TMDB_SEASON_APPLY_PREFETCH_CONCURRENCY` | TMDB season prefetch during apply (default 6, max 12) |

## Performance profiles

Tune for your network and storage **before** raising SMB walk or directory-list parallelism. If logs show `request_timeout` on SMB reads, **lengthen the poll interval** and **lower** concurrency rather than raising both.

| Profile | When to use | Starting values |
|---------|-------------|-----------------|
| **Slow NAS / Wi‑Fi** | Timeouts, UI stalls, NAS under load | `SMB_CATALOG_FS_POLL_SECONDS=300`–`900`; `SMB_CATALOG_ENRICH_CONCURRENCY=4`; `SMB_CATALOG_ENRICH_CONCURRENCY_BLOCKING=6`; `POSTER_CACHE_CONCURRENCY=2`; `SMB_MAX_CONCURRENT_FILE_READS_PER_SHARE=2`; `TVDB_EPISODE_LIST_PAGE_GAP_MS=100` or higher |
| **Normal LAN** | Typical home network to a NAS | `SMB_CATALOG_FS_POLL_SECONDS=120`–`300`; enrich **4** / **10** (defaults); `POSTER_CACHE_CONCURRENCY=3`–`4`; `SMB_MAX_CONCURRENT_FILE_READS_PER_SHARE=4` |
| **Fast local / SSD** | Server runs on the same host as media (bind mounts) | `SMB_CATALOG_FS_POLL_SECONDS=60`–`120`; `SMB_CATALOG_ENRICH_CONCURRENCY=6`–`8`; `SMB_CATALOG_ENRICH_CONCURRENCY_BLOCKING=12`–`16`; `POSTER_CACHE_CONCURRENCY=4`–`6`; Flutter `--dart-define=HOME_CINEMA_POSTER_PREFETCH_CONCURRENCY=6` |

For large libraries on NAS, prefer a **longer** `SMB_CATALOG_FS_POLL_SECONDS` over scanning every 45 seconds. Use **`GET /api/library/catalog/changes`** (item-level delta) and **`catalogRevision`** so clients avoid re-downloading the full catalog on every background reconcile.

## Poster cache

| Variable | Default / notes |
|----------|-----------------|
| `POSTER_CACHE_DISABLE` | `1` skips remote poster downloads during enrich |
| `POSTER_CACHE_DIR`, `POSTER_CACHE_CONCURRENCY`, `POSTER_CACHE_CONCURRENCY_BLOCKING` | Disk location and worker counts |
| `POSTER_WEBP_DISABLE` | `1` stores original jpg/png (no ffmpeg WebP convert) |
| `POSTER_WEBP_QUALITY` | libwebp quality 40–100 (default `82`) |
| `POSTER_WEBP_MAX_EDGE` | Max long edge in px before encode (default `1280`) |
| `POSTER_FETCH_TIMEOUT_MS` | Per-image fetch timeout |

## Metadata cache (on disk)

| Variable | Purpose |
|----------|---------|
| `METADATA_CACHE_FILE` | When set to a path ending in `.json`, use legacy **monolithic** read/write for that file. Otherwise ignored for the default sharded layout. |
| `METADATA_CACHE_SHARD_DIR` | Override directory for sharded JSON (`*.json` per first-two-hex of SHA256(key)). Default `data/metadata-cache.d/` next to the server package. |
| `ARTIST_META_CACHE_FILE` | Legacy monolithic artist-meta JSON (migrated automatically to sharded layout on first read). |
| `ARTIST_META_CACHE_SHARD_DIR` | Per–MusicBrainz-artist-ID JSON files (`{mbid}.json`). Default `data/artist-meta-cache.d/`. |

## Remote image hydration (metadata)

| Variable | Default / notes |
|----------|-----------------|
| `METADATA_HYDRATE_IMAGE_CONCURRENCY` | Bounded parallel downloads for cast/season images during metadata hydration (default **5**). |

## TMDB / TVDB / MusicBrainz / IMVDb

| Variable | Purpose |
|----------|---------|
| `TMDB_API_KEY` or `TMDB_READ_ACCESS_TOKEN` / `TMDB_ACCESS_TOKEN` | TMDB auth |
| `TMDB_METADATA_LANGUAGE` | TMDB `language` for **search**, **movie/TV detail**, and **TV season** JSON (default **`en-US`** so translated titles/overviews are used when available). Set to **`none`**, **`off`**, or **`0`** to omit the parameter (original‑locale metadata only). |
| *(built-in)* | `tmdbGet` retries transient **429** / **502** / **503** / **504** and network errors (up to 4 attempts), honoring **`Retry-After`** when present. |
| `TVDB_API_KEY`, `TVDB_PIN` | TVDB v4 |
| `TVDB_FETCH_TIMEOUT_MS` | Per-request cap |
| `TVDB_EPISODES_LIST_MAX_PAGES`, `TVDB_EPISODE_LIST_PAGE_GAP_MS`, `TVDB_EPISODE_*` | Episode list batching (see `tvdb-client.ts`) |
| `MUSICBRAINZ_DISABLED` | `1` disables MusicBrainz |
| `MUSICBRAINZ_FETCH_TIMEOUT_MS` | Per-request cap for MusicBrainz + Cover Art Archive (default **15000**). On timeout the query is skipped instead of blocking the global MB queue. |
| `MUSICBRAINZ_CONTACT_EMAIL` | Contact email sent in MusicBrainz `User-Agent` (recommended for reliable API access). |
| `FANART_TV_API_KEY` | Fanart.tv personal API key for **music artist portraits** by MusicBrainz artist ID (required for artist grid/header portraits). |
| `FANART_TV_FETCH_TIMEOUT_MS` | Per-request cap for Fanart.tv artist image lookups (default **10000**). |
| `MUSIC_ARTIST_PORTRAIT_CONCURRENCY` | Parallel workers during the post-enrich music **portrait** pass (default **4**, max **8**). |
| `MUSIC_ARTIST_META_PREFETCH_CONCURRENCY` | Parallel workers for `POST …/music/artist-meta/prefetch` (default **3**). |
| `WIKIDATA_FETCH_TIMEOUT_MS` | Per-request cap for Wikidata artist portrait lookups (default **10000**). |
| `SMB_CATALOG_ENRICH_MUSIC_CONCURRENCY` | Parallel workers during music-only catalog enrich (default **3**). Keeps SMB/ffprobe load reasonable while MusicBrainz stays serial. |
| `SMB_MUSIC_FFPROBE_TAGS` | Set to **`0`** to skip **ffprobe** embedded ID3/Vorbis/etc. tags for music files (default: read tags via loopback `GET …/smb/file`, then merge with MusicBrainz). |
| `IMVDB_APP_KEY`, `IMVDB_MOVIE_REFETCH_ALWAYS` | Optional music-video metadata |
| *(built-in)* | IMVDb fetches retry **502** / **503** / **504** and network errors (bounded backoff). |

## Jellyfin watch sync (optional)

Bidirectional resume / watched sync with Jellyfin. Home Cinema keeps `playback-progress.json` as the local source of truth; Jellyfin is the remote companion. See [`docs/jellyfin-watch-sync.md`](../../docs/jellyfin-watch-sync.md).

| Variable | Purpose |
|----------|---------|
| `JELLYFIN_SERVER_URL` | Base URL of Jellyfin, including any `BaseUrl` path (e.g. `http://nas.example:8096/jellyfin`). |
| `JELLYFIN_API_KEY` | API key from Jellyfin Dashboard → API Keys (`X-Emby-Token`). |
| `JELLYFIN_USER_ID` | Jellyfin user GUID whose UserData is synced. |
| `JELLYFIN_MEDIA_PATH_MAP_SYNC_JSON` | JSON array of `{ "localPath": "/mnt/…/", "pathPrefix": "/media/…/" }` rows matching Jellyfin `Item.Path`. Falls back to legacy `PLEX_MEDIA_PATH_MAP_SYNC_JSON` when unset. |
| `JELLYFIN_SYNC_PROGRESS` | Set **`0`**, **`false`**, **`off`**, or **`no`** to disable push/poll while keeping credentials set. Default: on when the three required vars are set. |
| `JELLYFIN_WATCH_POLL_SECONDS` | Poll interval for Jellyfin → Home Cinema (default **120**; **0** disables). |

**One-off HC → Jellyfin backfill:** from `server/`, `npm run jellyfin:backfill` (dry-run) then `npm run jellyfin:backfill -- --apply`.

**In-app / API merge:** `POST /api/library/playback-progress/jellyfin-import` with optional `{ "replace": true }`. Desktop shows **Sync from Jellyfin** when `/api/health` reports `metadata.jellyfin.importReady`.

## Touchscreen Now Playing notify (optional)

Push active Home Cinema **playback sessions** (native desktop players + cast) to control-center `POST /api/internal/now-playing` so the kiosk / Smart Home Now Playing bar updates.

Native players, music, and games report via `PUT /api/now-playing/session` or video `PUT /api/library/playback-progress` (`clientId`, `deviceName`, `paused`, `active` / `playing`). Cast is mirrored into the same in-memory session map. List with `GET /api/now-playing/sessions` → `{ active, sessions }`.

| Variable | Purpose |
|----------|---------|
| `TOUCHSCREEN_NP_URL` | Full notify URL, e.g. `http://kiosk.example:3000/api/internal/now-playing` (Pi) or `http://127.0.0.1:3080/api/internal/now-playing` (NAS picontrol). |
| `TOUCHSCREEN_NP_SECRET` | Bearer token. Prefer matching `NP_NOTIFY_SECRET` on the control center; falls back to `DATA_SYNC_SECRET` on both sides when unset. |

When both are set, play / pause / stop / progress heartbeats POST JSON `{ playing, title, subtitle, posterUrl, positionSec, deviceName, … }`.

## SubDL (SMB player subtitles)

The desktop player uses [SubDL](https://subdl.com/) over **HTTPS** (`https://api.subdl.com`). Search uses the server’s **metadata cache** for the file (TMDB id, title, TV season/episode) plus the video basename. Downloads are ZIP from `dl.subdl.com` → first `.srt` inside.

| Variable | Purpose |
|----------|---------|
| `SUBDL_API_KEY` | **Required** for search + download. Create a free account at [subdl.com](https://subdl.com), then copy the key from [API panel](https://subdl.com/panel/api). |
| `SUBTITLE_CACHE_DIR` | Optional. Directory for muxed SubDL SRT files keyed by SMB root + path (default: `server/data/subtitles` under the server package). Survives app restarts; last download per file wins. |

`/api/health` includes `metadata.subdl.apiKeySet` (boolean only).

**Smoke test (optional):** from `server/`, run `SUBDL_API_KEY=… npm run subdl:smoke` to verify HTTPS search + zip→SRT against live SubDL.

## SMB metadata refresh

| Variable | Purpose |
|----------|---------|
| `SMB_METADATA_PERIODIC_REFRESH_HOURS` | Stale schema refresh cadence |
| `LIBRARY_PATH_DISK_SYNC_HOURS` / `SMB_PATH_DISK_SYNC_HOURS` | Standalone TV path disk sync interval (hours). Default **`0`**: runs after each scheduled incremental reconcile only. Sync discovers season-folder siblings, migrates renames, and applies TVDB metadata only for **synced** shows with clear `SxxExx` paths — not for flush-cache / undiscovered folders. |

## Catalog API (delta / pages / changes)

When using incremental catalog APIs, prefer `catalogRevision` and conditional requests as documented in `library-smb-routes` and the Flutter client.

| Endpoint | Purpose |
|----------|---------|
| `GET /api/library/catalog/meta` | Cheap revision poll (`catalogRevision`, `itemCount`) |
| `GET /api/library/catalog/delta?sinceRevision=N` | Unchanged shortcut, or **full** `items` when revision differs |
| `GET /api/library/catalog/changes?sinceRevision=N` | **Item-level** delta: `added`, `updated`, `removed`; `reset: true` when the changelog window was pruned |
| `GET /api/library/catalog/page?offset=&limit=` | Paged bootstrap / cold sync without SMB walk |

Retention for the changes journal: `SMB_CATALOG_CHANGELOG_MAX_REVISIONS` (default **64**).

## Local dev — HTTP trace (`npm run dev`)

| Variable | Purpose |
|----------|---------|
| `HOMECINEMA_HTTP_TRACE` | The workspace `dev` script sets **`all`**: logs every incoming request (method, path, status, duration, truncated `User-Agent`), wraps **`fetch`** for outbound URL / status / timing (TMDB, TVDB, posters, etc.), logs catalog **mutation** queue spans, and SSE **`/api/library/catalog/events`** connect / disconnect. **`off`** / **`0`** / **`false`** disables tracing. **`requests`** = incoming + catalog + SSE only (no `fetch` wrapper). **`fetch`** or **`outbound`** = outbound `fetch` only. |
| `HOMECINEMA_CATALOG_TRACE` | **`verbose`** / **`1`**: always log catalog mutation enqueue/pump, category metadata refresh phases, metadata-apply session depth, and refresh preemption — **independent of** `HOMECINEMA_HTTP_TRACE`. Recommended for Docker: `HOMECINEMA_CATALOG_TRACE=verbose` with `HOMECINEMA_HTTP_TRACE=verbose`. |

## Flutter desktop (build-time)

| Define | Purpose |
|--------|---------|
| `HOME_CINEMA_POSTER_PREFETCH_CONCURRENCY` | Optional integer **1–8** for poster disk prefetch workers. If unset, the app uses **3** for remote API hosts and **6** for `localhost` / loopback. |

## Flutter desktop — SMB playback (process env or `--dart-define`)

These are read at runtime from the environment (or compile-time defines where noted). They affect **mpv sidecar**, **embedded media_kit (libmpv)**, and **remux fallback** policy.

| Variable | Default / notes |
|----------|-----------------|
| `HOMECINEMA_MPV_SIDECAR` | Default **off** — playback uses **embedded media_kit** in the Flutter window. Set **`1`** / **`true`** on Linux to use a **separate system mpv window** + JSON IPC for the transport bar. |
| `HOMECINEMA_MPV_NETWORK_TIMEOUT_SEC` | libmpv **`network-timeout`** in seconds (embedded **media_kit** + mpv sidecar defaults). media_kit’s built-in **5** causes **repeated `GET …/smb/file` ~every 5s** when the NAS is slow to deliver first bytes. Default **300** (clamp **30–7200**). |
| `HOMECINEMA_MPV_EMBED_TEXTURE_WIDTH` / `HOMECINEMA_MPV_EMBED_TEXTURE_HEIGHT` | Initial **texture** size for embedded **media_kit** `VideoOutputManager.Create` (defaults **1280×720**). Leaving both unset in stock media_kit sends **`"null"`** to native code, which can stick at **1×1** EGL on some Linux/Wayland setups (`VideoOutput.Resize` width/height **1**). |
| `HOMECINEMA_MPV_EMBED_NO_HWACCEL` | `1` — set **`enableHardwareAcceleration: false`** on the embedded `VideoController` when **EGL display or context is invalid** and the log falls back to S/W rendering but the picture stays black. |
| `HOMECINEMA_MPV_LOG` | `1` / `true` — log mpv sidecar start failures, Unix socket issues, and **mpv stderr** (truncated lines) via Dart `developer.log` (`hc_mpv_sidecar`). |
| `HOMECINEMA_MPV_EXTRA_ARGS` | When **set** (non-empty), **only** these space-separated flags are passed to the **system** `mpv` sidecar (after `--hwdec`), replacing built-in high-bitrate defaults. |
| `HOMECINEMA_MPV_HIGH_BITRATE_DEFAULTS` | Default **on**: sidecar gets `--demuxer-max-bytes=512MiB`, `--demuxer-readahead-secs=120`, `--cache=yes`, `--stream-buffer-size=64MiB`. Set **`0`** / **`false`** and leave `HOMECINEMA_MPV_EXTRA_ARGS` unset for no extra flags. |
| `HOMECINEMA_MPV_MEDIA_KIT_BUFFER_BYTES` | Embedded **media_kit** demuxer cache (bytes). Default **192 MiB**; clamped to **32–512 MiB** if parsed. |
| `HOMECINEMA_DISABLE_REMUX_FALLBACK` | `1` — never switch to server `?remux=1` from the direct-play watchdog or player errors (useful to debug **pure HTTP Range** stability on high-bitrate remux). |
| `HOMECINEMA_PLAYER_ENGINE` | **`vlc`** (default on Linux/Windows) or **`mpv`**. **`auto`** = vlc. **`vlc`** initializes **dart_vlc** at startup; the SMB player prefers **`smb://`** MRLs + **`HOMECINEMA_VLC_SMB_*`** (same as external VLC). macOS stays **mpv** only. |

### Server `?remux=1` and long high-bitrate files

Direct playback uses **`GET /api/library/file`** with **HTTP Range** (see `SMB_MAX_RANGE_CHUNK_BYTES`). **`remux=1`** runs **ffmpeg** fragmented MP4 to a **pipe** — fine for short probes or legacy codecs, but **not** a substitute for a full segmenting / HLS pipeline on **multi-hour 15–35 Mbps** sources. Prefer **direct demux** (mpv or embedded VLC on `smb://`) for those.

### Manual validation (Synology SMB → desktop)

1. Pick a **25–35 Mbps** `.mkv` (or similar) on the NAS.  
2. **Direct HTTP** (default): play **≥ 45 minutes** without stall; seek to ~50% and confirm playback continues.  
3. With default **embedded VLC**, confirm **`HOMECINEMA_VLC_SMB_USER`** / **`HOMECINEMA_VLC_SMB_PASSWORD`** (or `.env` via `npm run desktop:native`) so **`smb://`** playback can authenticate.  
4. With **`HOMECINEMA_MPV_LOG=1`**, confirm sidecar starts or read the logged failure reason if the app falls back to embedded mpv.

### Library on local disk (Ubuntu) later

When media lives on **local** paths on the same host as the Home Cinema server, SMB hop latency drops; range reads and NAS contention usually improve, which helps demuxer underrun without raising client buffer sizes as far.
