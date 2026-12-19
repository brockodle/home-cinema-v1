# Home Cinema — Architecture and HTTP API

This document describes how the **desktop Flutter application** and the **Node.js server** fit together, lists every HTTP API the server exposes (and which ones the app calls), and flags places where **operators or end users see machine-oriented text** instead of clear human language.

**Product / Soft Stack behavior director:** [CURRENT_APP_STATE.md](CURRENT_APP_STATE.md).  
**Server source of truth for deploy:** [home_cinema_server](https://github.com/brockodle/home_cinema_server) — the `HomeCinema/server/` tree is a deprecated snapshot. Prefer live route modules there when filenames diverge (e.g. `library-routes.ts` vs older `library-smb-routes.ts`). Canonical paths are `/api/library/*` with `/api/library/smb/*` often kept as aliases.

---

## 1. Overall architecture

### 1.1 Monorepo layout

| Area | Role |
|------|------|
| **`home_cinema_server` (sibling repo)** | **Live** HTTP API (Hono on Node), catalog, metadata, posters, progress, remux, cast, Immich proxy. |
| **`server/` (this repo)** | Deprecated mirror — do not edit for new work. |
| **`desktop-flutter/`** | Soft Stack desktop UI: library grids, detail, Soft Texture / opt-in mpv theater, session catalog, WebP poster cache. **Primary Linux desktop client.** |
| **`rn-client/`** | Expo React Native client (phone / tablet / TV / web; Win/Mac packaging scripts). Same `/api/*` surface and interaction-first UX contract. See [`rn-client/README.md`](../rn-client/README.md). |
| **Root `package.json`** | Script orchestration; Flutter launch/package scripts plus additive `rn:*` / `verify:rn:e2e` commands. |

There is no separate SPA for the main library experience; **Flutter Soft Stack desktop remains the primary production desktop client**. The RN app is a second first-party client of `/api/*`.

### 1.2 Server runtime model

1. Server `index` boots the app: loads env, builds **`LibraryClientPool`**, resolves **`LibraryRootEntry[]`** from `MEDIA_PATH_MAP_*` / legacy SMB root envs, registers routes, and optionally starts **timers** (incremental reconcile, stale metadata refresh) when at least one library root exists.
2. Library route registration attaches **`/api/library/*`** (and smb aliases) **only if** `roots.length > 0`. If no library roots are configured, those routes are absent; **`/api/health`** still reports why the library is disabled.
3. **Catalog** is a persisted JSON snapshot (v3) plus sidecar meta (`catalogRevision`, timestamps). Builds and patches run through a **mutation chain** (`runCatalogMutation` in `smb-catalog.ts`) so concurrent writers serialize.
4. **Background pause** (`catalog-background-pause.ts`) and **metadata external fetch gate** (`metadata-external-fetch-gate.ts`) coordinate **automatic** work vs **explicit** HTTP-driven work. User-driven routes combine **`runWithMetadataExternalFetchAllowed`** and **`beginMetadataApplyMutation` / `endMetadataApplyMutation`** (`metadata-apply-active.ts`) so timers do not overlap long user operations and TMDB/TVDB/etc. remain allowed where intended.
5. **Playback** can use **`smb://` direct URLs** (`/api/library/smb/direct-url`) or **HTTP range reads** through **`/api/library/smb/file`** (and optionally remux to fMP4 when ffmpeg is available).

### 1.3 Flutter client model

- **`desktop-flutter/lib/api/homecinema_client.dart`** centralizes most JSON and streaming calls to the server base URL (configured in app settings).
- **SSE** (`/api/library/smb/catalog/events`) is handled in **`library_catalog_sse_client.dart`** to learn when `catalogRevision` changed; the UI then refreshes catalog data via REST.
- **Posters** use **`GET /api/library/smb/poster/:name`** URLs built in **`catalog_poster_uri.dart`**.
- **Local persistence**: optimized **WebP poster cache** on disk (`poster_disk_cache.dart`); **catalog** and **detail bundles** in session memory only (`catalog_session_cache.dart`, `detail_bundle_cache.dart`). Server remains canonical.

### 1.4 Data flow (simplified)

```mermaid
flowchart LR
  subgraph flutter [Flutter desktop]
    UI[Screens / dialogs]
    HC[HomeCinemaClient]
    Cache[Local catalog / bundle cache]
    UI --> HC
    HC --> Cache
  end
  subgraph server [Node server]
    Hono[Hono routes]
    SMB[LibraryClientPool]
    Cat[library catalog + mutations]
    Meta[Metadata resolve / apply]
    Hono --> SMB
    Hono --> Cat
    Hono --> Meta
    Cat --> SMB
    Meta --> SMB
  end
  HC <-->|HTTP SSE| Hono
```

---

## 2. HTTP API reference

Unless noted, responses are **JSON**. Many routes take a **`root`** query parameter: it is the **0-based index** into the server’s loaded `roots` array for this process (see §3.1). Default is **`0`**.

### 2.1 Core server routes (`server/src/index.ts`)

These are always registered (they do not depend on library roots).

| Method | Path | Purpose |
|--------|------|---------|
| **GET** | `/api/health` | Liveness and configuration summary: library roots count/labels, credential shape (no secrets), TMDB/TVDB/MusicBrainz/IMVDb flags, ffmpeg, `publicAppUrl`, and hints when library is disabled. |
| **GET** | `/api/diag/metadata` | Live probes against TMDB + TVDB (sample searches). Used to validate API keys after `.env` changes. **Not used by `HomeCinemaClient`** today; useful for operators / scripts. |
| **GET** | `/api/config` | Small JSON: `publicAppUrl`, `libraryRootCount`. **Not used by the Flutter client** in-repo. |
| **GET** | `/api/file` | **Mapped-file** SMB range streaming: query **`file=`** must match a path prefix from merged `MEDIA_PATH_MAP_*` rows with SMB targets. **Different** from `/api/library/smb/file` (library-relative paths). **Not used by the Flutter client** in-repo. |

### 2.2 library routes (`server/src/library-smb-routes.ts`)

Registered **only when** at least one library root exists.

| Method | Path | Query / body | Response notes |
|--------|------|----------------|----------------|
| **GET** | `/api/library/smb/roots` | — | `{ roots: [{ id, label, url }] }`. **Not wrapped by `HomeCinemaClient`**; useful for diagnostics. |
| **GET** | `/api/library/smb/diag` | — | Per-root SMB list smoke test. **Client: `smbDiag()`.** |
| **GET** | `/api/library/smb/discover-preview` | `root?`, `maxDepth`, `maxFiles`, `clearCache=1?` | Bounded tree scan without full catalog. **Client: `smbDiscoverPreview`.** |
| **GET** | `/api/library/smb/catalog` | `diskOnly=1` → snapshot from disk only; **`refresh=1`** → force full rebuild | Full **`CatalogPayload`** JSON (large). **Client: `libraryCatalogGet` / refresh.** |
| **GET** | `/api/library/smb/catalog/meta` | — | Lightweight `{ catalogRevision, generatedAt, itemCount }`. **Client: `libraryCatalogMeta`.** |
| **GET** | `/api/library/smb/catalog/page` | `offset`, `limit` (max 5000) | Paged `items` slice + meta; no library scan. **Client: `libraryCatalogPageUri`.** |
| **GET** | `/api/library/smb/catalog/delta` | **`sinceRevision`** (required, int ≥ 0) | Either `{ unchanged: true, … }` or full payload fields including `items`. **Client: `libraryCatalogDeltaUri`.** |
| **GET** | `/api/library/smb/catalog/changes` | **`sinceRevision`** (required, int ≥ 0) | Item-level delta: `{ added, updated, removed }`, or `{ unchanged: true }`, or `{ reset: true }` when the changelog window was pruned. **Client: `libraryCatalogChangesSince`.** |
| **GET** | `/api/library/smb/catalog/events` | — | **SSE** stream: pings + `data:` JSON with `catalogRevision` / `generatedAt` / `itemCount` on catalog writes. **Client: `libraryCatalogEventsUri`.** |
| **POST** | `/api/library/smb/catalog/incremental` | Query: `refreshMetadata=1?`, `libraryCategory=movie\|tv\|music\|music_video?` | Full catalog JSON if changed, else `{ unchanged: true, stats, … }` (may include `backgroundPaused: true`). **Client: `libraryCatalogIncremental`.** |
| **GET** | `/api/library/smb/tv/season-info` | `root`, `tmdbId`, `season` | `{ ok, overview, … }` or errors. **Client: `tvSeasonInfo`.** |
| **GET** | `/api/library/smb/playlist.m3u` | `kind=tv_season`, `tmdbId`, `season`, `root?` | **M3U text** (`smb://` lines). **Client: `tvSeasonPlaylistUri`.** |
| **GET** | `/api/library/smb/catalog/status` | — | Build phase, errors, disk meta, `backgroundPaused`. **Client: `libraryCatalogStatus`.** |
| **GET** | `/api/library/smb/catalog/background-pause` | — | `{ ok, paused }`. **Client: `libraryCatalogBackgroundPauseGet`.** |
| **PUT** | `/api/library/smb/catalog/background-pause` | JSON **`{ "paused": boolean }`** | Toggles automatic timer / implicit work. **Client: `libraryCatalogBackgroundPausePut`.** |
| **POST** | `/api/library/smb/catalog/metadata-refresh` | **JSON:** `{ "catalogCategory": "movie"\|"tv"\|"music"\|"music_video" }` → synchronous tab refresh; **non-JSON / empty** → queues stale refresh if not paused | Full catalog or `{ unchanged: true }` / `{ ok, queued }` / `{ ok: false, paused }`. **Client: `libraryCatalogMetadataRefresh*` / queue POST.** |
| **GET** | `/api/library/smb/poster/:name` | Path segment = cached poster filename | **Binary** image with long cache headers. Built by **`catalog_poster_uri.dart`**. |
| **GET** | `/api/library/smb/browse` | `root`, `path` | Directory listing JSON. **Client: `libraryBrowse`.** |
| **GET** | `/api/library/smb/direct-url` | `root`, `path` | `{ directPlayUrl }`. **Client: `smbDirectUrl`.** |
| **GET** | `/api/library/smb/file` | `root`, `path`, **`remux=1`**?, **`startSec`**? | Media bytes (Range) or **fMP4** stream when remuxing. **Client: `libraryFileUri` / remux helpers.** |
| **GET** | `/api/library/media-streams` | `root`, `path` | ffprobe **`streams.audio` / `streams.subtitles`** plus **`siblingSubtitles[]`** (sidecar `.srt` next to the file). **Client: `libraryMediaStreams`.** |
| **GET** | `/api/library/subtitle/extract` | `root`, `path`, **`subtitleIndex`** | **SRT** UTF-8 from embedded text track (ffmpeg; Matroska may fall back to `mkvextract`). Cached under **`SUBTITLE_CACHE_DIR`**. Bitmap/PGS → **422**. **Client: `librarySubtitleExtract`.** |
| **GET** | `/api/library/subtitle/file` | `root`, `path`, **`source`**=`embedded`\|`subdl`\|`sibling`, optional **`subtitleIndex`** | Same SRT cache as extract/SubDL/sibling; `Content-Type: application/x-subrip`. Used for overlay + VLC `--sub-file` / input-slave. **Client: `librarySubtitleFile`.** |
| **GET** | `/api/library/smb/subdl/search` (alias `/api/library/subdl/search`) | `root`, `path`, optional `tmdb_id`, `film_name`, `type` (`movie`\|`tv`), `season_number`, `episode_number`, `languages`, **`ignore_catalog_ids=1`** | JSON: SubDL **`candidates[]`**. With **`ignore_catalog_ids`**, cached TMDB (and library default title) are skipped so SubDL matches **`film_name`** / file stem — for manual title search when metadata is wrong. Needs **`SUBDL_API_KEY`**. **`503`** if unset (`metadata.subdl.apiKeySet` on `/api/health`). **Client: `subdlSubtitleSearch`.** |
| **GET** | `/api/library/smb/subdl/local` (alias `/api/library/subdl/local`) | `root`, `path` | **SRT** UTF-8: last successful download for this library file (same cache as `subtitle/file?source=subdl`). **`404`** `subdl_local_miss` if none. No SubDL key. **Client: `subdlSubtitleTryLocal`.** |
| **GET** | `/api/library/smb/subdl/download` (alias `/api/library/subdl/download`) | **`subtitle_id`** (or `file_id`), optional **`root`** + **`path`** (persist SRT for local/`subtitle/file`) | **SRT** UTF-8 from ZIP. **`404`** `subdl_subtitle_not_found`. **Client: `subdlSubtitleDownload`.** |
| **GET** | `/api/library/smb/metadata` | `root`, `path`, `refresh=1?` | Per-file metadata JSON + `directPlayUrl`. **Client: HTTP GET builder in client.** |
| **GET** | `/api/library/smb/item-detail-bundle` | `root`, `path`, `refreshMeta=1?` | Detail UI bundle (duration, season art, etc.). **Client: GET builder.** |
| **GET** | `/api/library/smb/metadata/candidates` | `root`, `path`, `q?`, `metadataSilo?`, legacy `musicVideo=1` | Rematch candidate list. **Client: `libraryMetadataCandidates`.** |
| **GET** | `/api/library/smb/metadata/search` | `source`, `q` (`source` = `tvdb` \| `tmdb_movie` \| `tmdb_tv` \| `imvdb` \| `musicbrainz`) | Text search hits. **Client: `libraryMetadataSearch`.** |
| **POST** | `/api/library/smb/metadata/apply` | `root` + JSON: `paths[]`, `pick`, optional `localEpisodeHints` | Updated **`CatalogPayload`**. **Client: `libraryMetadataApplyUri`.** |
| **POST** | `/api/library/smb/metadata/auto-resolve` | `root` + JSON: `paths[]`, optional `metadataSilo` / legacy `musicVideoOnly` | Re-resolve from filenames; returns catalog JSON. **Client: `libraryMetadataAutoResolveUri`.** |
| **POST** | `/api/library/smb/catalog/pin-music-video` | `root` + JSON: `paths[]`, optional `moveToMusicVideosFolder` | Pins rows / may move files on share. **Client: `smbPinMusicVideoUri`.** |
| **POST** | `/api/library/smb/music/artist-profiles/refresh` | `async=1` (recommended) | Fanart.tv portraits + Wikidata bios for every folder artist (`phase: portraits`). **Client: `libraryMusicArtistProfilesRefreshAsync`.** |
| **GET** | `/api/library/smb/music/artist-meta` | `artistMbid`, `refresh=1?` | Cached portrait + bio for Music grid/detail. **Client: `libraryMusicArtistMeta`.** |
| **POST** | `/api/library/smb/metadata/apply-async` | Same body as sync apply | **`202`** `{ ok, jobId }`. **Client: `libraryMetadataApplyAsyncUri`.** |
| **GET** | `/api/library/smb/metadata/apply/status` | `jobId` | Job state: `queued` \| `running` \| `done` \| `error`, `done`/`total`, optional `message`, `error`. **Client: `libraryMetadataApplyStatus`.** |
| **POST** | `/api/library/smb/file/rename` | `root` + JSON: `path`, `newFileName` | Catalog JSON. **Client: `smbFileRenameUri`.** |
| **POST** | `/api/library/smb/file/delete` | `root` + JSON: `path` | Catalog JSON. **Client: `smbFileDeleteUri`.** |
| **GET** | `/api/library/smb/playback-progress` | no query → list all; **`path` + `root`** → single row | `{ entries }` or `{ entry }`. **Client: list / single getters.** |
| **PUT** | `/api/library/smb/playback-progress` | `root` + JSON: `path`, `positionSec`, optional `durationSec`, `completed` | `{ ok, entry }`. **Client: PUT helper.** |
| **DELETE** | `/api/library/smb/playback-progress` | `root`, `path` (query) | `{ ok: true }`. Removes one row. **Client: `libraryPlaybackProgressDelete`.** |
| **POST** | `/api/library/smb/playback-progress/clear` | (no body) | `{ ok: true }`. Clears entire store. **Client: `libraryPlaybackProgressClear`.** |

### 2.3 Typical HTTP status and error shapes

- Many failures return **`{ "error": "<snake_case_code>", "message": "<free text>" }`**; not all errors include `message`.
- Metadata blocked by pause often returns **`503`** with **`error: "metadata_paused"`** and an explanatory **`message`** from `jsonMetadataPaused` in `library-smb-routes.ts`.
- **`POST …/metadata/apply-async`** returns **`400`** with `{ ok: false, error }` when the job cannot start, and **`202`** on success.

---

## 3. Human-readability weak spots

These are places where **users or operators** can see **snake_case codes, exception strings, or internal jargon** without a deliberate mapping to short, friendly copy.

### 3.1 Ambiguous naming: query parameter `root`

Across SMB routes, **`root` is the index into the server’s `roots` array** (default `0`), not necessarily the stable **`id`** field returned in `/roots` or catalog items. That is correct for the implementation but **easy to misunderstand** in docs and in UI that might show “root id”. Any future public API doc should spell this out next to every example.

### 3.2 `/api/health` when SMB is disabled

The JSON includes **`hint`** string values such as `media_path_map_needs_smb_urls`, `set_MEDIA_PATH_MAP_*_or_SMB_LIBRARY_*`, `no_smb_library_roots` — useful for grep and support, **not** ideal as the only thing a non-technical user reads. The top-level **`message`** is clearer; **`hint`** is the weak layer unless the UI maps codes to prose.

### 3.3 Async metadata apply job errors and progress

- **`GET …/metadata/apply/status`**: On failure, **`error`** is set from **`formatUnknownError(e)`** in `smb-metadata-apply-job.ts`, which may surface **raw exception text** or internal messages to any client that displays `error` verbatim.
- The thrown **`MetadataExternalFetchPausedError`** uses **`code = "metadata_external_fetch_paused"`** and **`message = "metadata_external_fetch_paused"`** (`metadata-external-fetch-gate.ts`). If that string flows through to the job’s **`error`** field, the **Flutter “Applying metadata” dialog** can show that **machine token** instead of a sentence (until the client maps known codes).
- **`message`** on the job record is reused for **progress** strings from metadata apply; most are human-oriented (e.g. “TMDB: loading movie detail…”), but **TVDB** progress callbacks sometimes emit **low-level strings** (e.g. “tail list season … page N”) from `tvdb-client.ts` — acceptable for power users, less so for a generic family UI.

### 3.4 `GET …/metadata/candidates` when paused

On pause, the handler can return **`message: "metadata_paused"`** alongside **`error: "metadata_paused"`** — redundant and still **code-like** rather than a full sentence (unlike `jsonMetadataPaused` on other routes).

### 3.5 Incremental reconcile: internal error prefix

`reconcileLibraryCatalog` signals “no roots for category” via an **`Error` message starting with `no_roots_for_library_category:`**; the route parses that prefix to return structured JSON. **Works**, but the coupling between **throw string** and **HTTP layer** is brittle and not self-documenting for new contributors.

### 3.6 Mixed patterns: `ok: false` vs `error:` only

Some endpoints use **`{ ok: false, error }`**, others **`{ error, message }`** only. Clients must handle **both shapes**; users see **inconsistent** error surfaces depending on which button they pressed.

### 3.7 M3U and non-JSON error channels

**`GET …/playlist.m3u`** encodes failures as **`#EXTINF` lines** (including raw `formatUnknownError` text). That is appropriate for M3U consumers but **not human-auditable** in the same way as JSON `message` fields.

### 3.8 Flutter rematch dialog: partial mapping

**`rematchUserFacingApiError`** improves network errors, but **job polling** still assigns **`_error` from `s['error']`** with little code-specific mapping (`metadata_rematch_dialog.dart`). Any new server **`error`** string appears **verbatim** in the UI.

### 3.9 Playback progress validation

**`PUT …/playback-progress`** may return **`error: e.message`** when the message matches `/^invalid_/i` — those messages are only as clear as the server throws inside `putPlaybackProgress`.

---

## 4. Related reading

- **`server/docs/operator-env.md`** — environment variables for SMB, catalog timers, TMDB/TVDB, concurrency, and related tuning.
- **`docs/DESKTOP_PLAYBACK_ARCHITECTURE_PLAN.md`**, **`docs/NATIVE_APP.md`** — desktop playback and embedding notes (orthogonal to the REST catalog above).

---

*Generated as an architecture/API survey of the repository layout described in this file’s sources (`server/src/index.ts`, `server/src/library-smb-routes.ts`, `desktop-flutter/lib/api/homecinema_client.dart`, and related modules).*
