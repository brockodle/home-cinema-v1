# Home Cinema React Native client (Expo)

Second client alongside `desktop-flutter/`. Flutter Soft Stack remains the production **Linux desktop** app.

Product director (all surfaces): [docs/CURRENT_APP_STATE.md](../docs/CURRENT_APP_STATE.md). Mirror **interaction-first** helpers under `src/catalog/` (same contract as Flutter — see `.cursor/rules/interaction-first-loading.mdc`).

## Setup

```bash
# from repo root
npm run rn:install

# optional: point at your NAS gateway
export EXPO_PUBLIC_HOMECINEMA_BASE_URL=http://nas.example:8787
```

## Run

```bash
npm run rn:start
npm run rn:android
npm run rn:ios
npm run rn:web
npm run rn:tv:android   # Android TV / leanback profile hint
```

## Package (additive exports)

```bash
npm run rn:package:android          # preview profile → APK (sideload)
npm run rn:package:android production # Play Store AAB
npm run rn:package:android android-tv # Android TV APK
```

Package scripts load the repo-root `.env` and bake `HOMECINEMA_BASE_URL` plus Immich keys into the binary (`EXPO_PUBLIC_*` + `extra.homeCinema`). Release APKs allow LAN HTTP via `expo-build-properties` + `network_security_config` (plain `usesCleartextTraffic` in `app.json` alone is not enough). Rebuild/reinstall the APK after changing `.env` or cleartext config.
npm run rn:package:ios
npm run rn:package:web
npm run rn:package:desktop:win
npm run rn:package:desktop:mac
# optional later:
npm run rn:package:linux:web-shell
```

## Test / verify

```bash
npm run rn:test
npm run verify:rn:e2e
```

`verify:rn:e2e` asserts API smoke, unit tests, no bottom tabs, FlatList `numColumns` remount keys, and Flutter root scripts preserved.

### Visual checklist vs Flutter (manual)

With `npm run rn:web` next to the desktop Flutter app:

1. Hamburger drawer (~280px), section accents, 220ms body fade — no bottom tabs
2. Home: landscape Continue Watching tiles + Collections hub strip
3. Movies/TV/Games: square posters, alphabet + pager; resize window — no `numColumns` crash
4. Detail Rematch → candidates → apply; dock + Sync visible except on `/player`
5. Letter/page changes mask the region only (no full-tab blank)

### Android APK checklist (mobile UX)

After `npm run rn:package:android` and install:

1. LAN cleartext to `HOMECINEMA_BASE_URL` works
2. Play an MKV TV episode — audio present (`Remux · AAC`); transport fully visible
3. Music dock play/pause/skip; pause glyph dark on green (not orange emoji)
4. Movies browse: ≥2 columns on phone (~360–430px)
5. Player: tap shows chrome; compact transport hittable; meta scrolls below stage
6. Item/episode detail: `⋯` overflow; music tracks show **Music** header (not Movies)
7. TV hub: season chips + 2-col episodes above the fold
8. Sync pill above dock (no cut-off Music/Cast chips)
9. Background music appears in Android shade media controls
10. Background video shade NP; reopen continues playback
11. Android Auto (optional): music browse + transport

## Shell / routes

Library chrome is `LibraryShell` under `app/(library)/`. Section data APIs match Flutter:

| Section | Primary API |
|---------|-------------|
| Movies | `GET /api/library/browse?category=movie` |
| TV | `GET /api/library/browse?category=tv` → `/tv/show` hub |
| Videos | Catalog pages filtered to `music_video` / IMVDb (not browse) |
| Music | Catalog pages → artists/albums; refresh via music scan |

Env: `npm run rn:web` runs `scripts/rn-run.sh`, which sources repo-root `.env` and sets `EXPO_PUBLIC_HOMECINEMA_BASE_URL` from `HOMECINEMA_BASE_URL` (same as Flutter).

## Interaction-first

Shared helpers live in `src/catalog/` (`libraryUiScheduler`, `selectionContentGate`, `libraryUserPriorityGate`, `interactionPauseController`) with motion timings in `src/navigation/libraryMotion.ts` (220 / 236 / 420 ms) — same contract as `.cursor/rules/interaction-first-loading.mdc`.
