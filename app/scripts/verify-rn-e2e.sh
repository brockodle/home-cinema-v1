#!/usr/bin/env bash
# Smoke E2E for rn-client against a live Home Cinema server.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BASE="${EXPO_PUBLIC_HOMECINEMA_BASE_URL:-${HOMECINEMA_BASE_URL:-http://nas.example:8787}}"
BASE="${BASE%/}"

echo "[verify:rn:e2e] base=$BASE"

code="$(curl -sS -o /tmp/hc-rn-health.json -w '%{http_code}' "$BASE/api/health" || true)"
if [[ "$code" != "200" ]]; then
  echo "[verify:rn:e2e] FAIL health HTTP $code"
  exit 1
fi
echo "[verify:rn:e2e] health OK"

page_code="$(curl -sS -o /tmp/hc-rn-page.json -w '%{http_code}' \
  "$BASE/api/library/catalog/page?root=0&category=movie&offset=0&limit=4" || true)"
if [[ "$page_code" != "200" ]]; then
  echo "[verify:rn:e2e] FAIL catalog page HTTP $page_code"
  exit 1
fi
echo "[verify:rn:e2e] catalog page OK"

np_put="$(curl -sS -o /tmp/hc-rn-np.json -w '%{http_code}' \
  -X PUT "$BASE/api/now-playing/session" \
  -H 'Content-Type: application/json' \
  -d '{"path":"Movies/_rn_e2e.mkv","root":0,"active":true,"playing":true,"paused":false,"clientId":"rn:e2e","deviceName":"rn-e2e","title":"RN E2E","contentType":"movie"}' || true)"
if [[ "$np_put" != "200" ]]; then
  echo "[verify:rn:e2e] FAIL now-playing PUT HTTP $np_put (body follows)"
  cat /tmp/hc-rn-np.json 2>/dev/null || true
  exit 1
fi
echo "[verify:rn:e2e] now-playing PUT OK"

np_del="$(curl -sS -o /tmp/hc-rn-np-del.json -w '%{http_code}' \
  -X DELETE "$BASE/api/now-playing/session?clientId=rn:e2e" || true)"
if [[ "$np_del" != "200" ]]; then
  echo "[verify:rn:e2e] FAIL now-playing DELETE HTTP $np_del"
  exit 1
fi
echo "[verify:rn:e2e] now-playing DELETE OK"

# Poster: try first localKey from page if present
poster_key="$(node -e "
try {
  const j=require('/tmp/hc-rn-page.json');
  const items=j.items||j.rows||[];
  const hit=items.find(i=>i&&i.posterLocalKey);
  if(hit) process.stdout.write(String(hit.posterLocalKey));
} catch {}
" 2>/dev/null || true)"
if [[ -n "$poster_key" ]]; then
  enc="$(node -e "process.stdout.write(encodeURIComponent(process.argv[1]))" "$poster_key")"
  pcode="$(curl -sS -o /dev/null -w '%{http_code}' "$BASE/api/library/poster/$enc" || true)"
  if [[ "$pcode" != "200" ]]; then
    echo "[verify:rn:e2e] FAIL poster HTTP $pcode"
    exit 1
  fi
  echo "[verify:rn:e2e] poster OK"
else
  echo "[verify:rn:e2e] poster skipped (no posterLocalKey in sample page)"
fi

# Unit tests
(
  cd "$ROOT/rn-client"
  npm test --silent
)
echo "[verify:rn:e2e] rn:test OK"

# Confirm Flutter package scripts still present (non-reductive check)
if ! grep -q '"package:linux:desktop"' "$ROOT/package.json"; then
  echo "[verify:rn:e2e] FAIL root package.json missing package:linux:desktop"
  exit 1
fi
if ! grep -q '"rn:package:android"' "$ROOT/package.json"; then
  echo "[verify:rn:e2e] FAIL root package.json missing rn:package:android"
  exit 1
fi
if ! grep -q 'EXPO_PUBLIC_HOMECINEMA_BASE_URL' "$ROOT/scripts/rn-sync-expo-env.sh"; then
  echo "[verify:rn:e2e] FAIL rn-sync-expo-env must bake HOMECINEMA_BASE_URL"
  exit 1
fi
if ! grep -q 'usesCleartextTraffic' "$ROOT/rn-client/app.json"; then
  echo "[verify:rn:e2e] FAIL Android APK must allow LAN HTTP (usesCleartextTraffic)"
  exit 1
fi
if ! grep -q 'expo-build-properties' "$ROOT/rn-client/app.config.js"; then
  echo "[verify:rn:e2e] FAIL app.config.js must use expo-build-properties for cleartext"
  exit 1
fi
if [[ ! -f "$ROOT/rn-client/plugins/withCleartextNetworkSecurity.js" ]]; then
  echo "[verify:rn:e2e] FAIL missing withCleartextNetworkSecurity plugin"
  exit 1
fi
if [[ ! -f "$ROOT/rn-client/android-network-security-config.xml" ]]; then
  echo "[verify:rn:e2e] FAIL missing android-network-security-config.xml"
  exit 1
fi
if ! grep -q 'cleartextTrafficPermitted="true"' "$ROOT/rn-client/android-network-security-config.xml"; then
  echo "[verify:rn:e2e] FAIL network security config must permit cleartext"
  exit 1
fi
if ! grep -q 'homeCinema' "$ROOT/rn-client/app.config.js"; then
  echo "[verify:rn:e2e] FAIL app.config.js must bake extra.homeCinema"
  exit 1
fi
if ! grep -q 'EAS_NO_VCS=1' "$ROOT/scripts/rn-eas-build.sh"; then
  echo "[verify:rn:e2e] FAIL EAS APK build must upload .env (EAS_NO_VCS)"
  exit 1
fi
echo "[verify:rn:e2e] root scripts OK (Flutter preserved + RN additive)"

# Shell / grid parity structure checks (no browser)
if [[ ! -f "$ROOT/rn-client/src/components/LibraryShell.tsx" ]]; then
  echo "[verify:rn:e2e] FAIL missing LibraryShell"
  exit 1
fi
if [[ ! -d "$ROOT/rn-client/app/(library)" ]]; then
  echo "[verify:rn:e2e] FAIL missing app/(library) routes"
  exit 1
fi
if [[ -d "$ROOT/rn-client/app/(tabs)" ]]; then
  echo "[verify:rn:e2e] FAIL bottom tabs still present under app/(tabs)"
  exit 1
fi
if ! grep -q 'browse-cols-' "$ROOT/rn-client/src/components/LibraryBrowseGrid.tsx"; then
  echo "[verify:rn:e2e] FAIL LibraryBrowseGrid missing numColumns remount key"
  exit 1
fi
if ! grep -q 'games-cols-' "$ROOT/rn-client/app/(library)/games/index.tsx"; then
  echo "[verify:rn:e2e] FAIL games FlatList missing numColumns remount key"
  exit 1
fi
if ! grep -q "libraryBrowse" "$ROOT/rn-client/src/api/homeCinemaClient.ts"; then
  echo "[verify:rn:e2e] FAIL missing libraryBrowse client method"
  exit 1
fi
echo "[verify:rn:e2e] RN shell/grid structure OK"

# Metadata rematch API smoke (candidates endpoint exists)
cand_code="$(curl -sS -o /tmp/hc-rn-cand.json -w '%{http_code}' \
  "$BASE/api/library/metadata/candidates?root=0&path=Movies/_missing_rn_e2e.mkv" || true)"
if [[ "$cand_code" != "200" && "$cand_code" != "400" && "$cand_code" != "502" ]]; then
  echo "[verify:rn:e2e] FAIL metadata candidates unexpected HTTP $cand_code"
  exit 1
fi
echo "[verify:rn:e2e] metadata candidates endpoint reachable (HTTP $cand_code)"

# Section-specific APIs (Movies/TV browse ≠ catalog page)
browse_movie="$(curl -sS -o /tmp/hc-rn-browse-movie.json -w '%{http_code}' \
  "$BASE/api/library/browse?category=movie&offset=0&limit=4&letter=all&slim=1" || true)"
if [[ "$browse_movie" != "200" ]]; then
  echo "[verify:rn:e2e] FAIL library browse movie HTTP $browse_movie"
  exit 1
fi
node -e "
const j=require('/tmp/hc-rn-browse-movie.json');
if (j.ok!==true || !Array.isArray(j.rows)) { console.error('bad movie browse shape'); process.exit(1); }
"
echo "[verify:rn:e2e] library browse movie OK"

browse_tv="$(curl -sS -o /tmp/hc-rn-browse-tv.json -w '%{http_code}' \
  "$BASE/api/library/browse?category=tv&offset=0&limit=4&letter=all&slim=1" || true)"
if [[ "$browse_tv" != "200" ]]; then
  echo "[verify:rn:e2e] FAIL library browse tv HTTP $browse_tv"
  exit 1
fi
echo "[verify:rn:e2e] library browse tv OK"

browse_bad="$(curl -sS -o /dev/null -w '%{http_code}' \
  "$BASE/api/library/browse?category=music&offset=0&limit=4" || true)"
if [[ "$browse_bad" != "400" ]]; then
  echo "[verify:rn:e2e] WARN browse music expected 400 got $browse_bad (ok if older server)"
else
  echo "[verify:rn:e2e] browse rejects music category (expected)"
fi

status_code="$(curl -sS -o /tmp/hc-rn-status.json -w '%{http_code}' \
  "$BASE/api/library/catalog/status" || true)"
if [[ "$status_code" != "200" ]]; then
  echo "[verify:rn:e2e] FAIL catalog status HTTP $status_code"
  exit 1
fi
echo "[verify:rn:e2e] catalog status OK"

# Fat TV browse: episodeTitle present when metadata enriched
tv_fat="$(curl -sS -o /tmp/hc-rn-tv-fat.json -w '%{http_code}' \
  --get "$BASE/api/library/browse" \
  --data-urlencode "category=tv" \
  --data-urlencode "offset=0" \
  --data-urlencode "limit=8" \
  --data-urlencode "letter=all" \
  --data-urlencode "slim=0" || true)"
if [[ "$tv_fat" != "200" ]]; then
  echo "[verify:rn:e2e] FAIL fat TV browse HTTP $tv_fat"
  exit 1
fi
node -e "
const j=require('/tmp/hc-rn-tv-fat.json');
if (j.ok!==true || !Array.isArray(j.rows)) { console.error('bad tv fat browse'); process.exit(1); }
const hubs=j.rows||[];
let eps=[];
for (const h of hubs) {
  if (Array.isArray(h._tvHubEpisodes)) eps=eps.concat(h._tvHubEpisodes);
}
const withTitle=eps.find(e=>e && typeof e.episodeTitle==='string' && e.episodeTitle.trim());
if (eps.length && !withTitle) {
  console.log('[verify:rn:e2e] WARN no episodeTitle in sample fat hubs (metadata may be thin)');
} else if (withTitle) {
  console.log('[verify:rn:e2e] fat TV hub episodeTitle sample OK');
} else {
  console.log('[verify:rn:e2e] fat TV browse OK (empty library)');
}
" 
echo "[verify:rn:e2e] fat TV browse OK"

# Structure: TV hub helpers + Collections-first home
if ! grep -q 'tvEpisodePrimaryTitleForMap' "$ROOT/rn-client/src/catalog/tvEpisodeDisplay.ts"; then
  echo "[verify:rn:e2e] FAIL missing tvEpisodePrimaryTitleForMap"
  exit 1
fi
if ! grep -q 'Collections' "$ROOT/rn-client/app/(library)/home/index.tsx"; then
  echo "[verify:rn:e2e] FAIL home missing Collections"
  exit 1
fi
# Collections section should appear before Continue watching in source
node -e "
const fs=require('fs');
const s=fs.readFileSync('$ROOT/rn-client/app/(library)/home/index.tsx','utf8');
const c=s.indexOf('Collections');
const w=s.indexOf('Continue watching');
if (c<0||w<0||c>w) { console.error('Collections must appear before Continue watching'); process.exit(1); }
"
echo "[verify:rn:e2e] home Collections-first OK"

# Games list shape + client parses `games` key (not only `items`)
games_code="$(curl -sS -o /tmp/hc-rn-games.json -w '%{http_code}' "$BASE/api/games" || true)"
if [[ "$games_code" != "200" ]]; then
  echo "[verify:rn:e2e] FAIL games HTTP $games_code"
  exit 1
fi
node -e "
const j=require('/tmp/hc-rn-games.json');
if (!Array.isArray(j.games)) { console.error('expected { games: [] }'); process.exit(1); }
"
if ! grep -q 'o.games' "$ROOT/rn-client/src/api/homeCinemaClient.ts"; then
  echo "[verify:rn:e2e] FAIL gamesList must parse response.games"
  exit 1
fi
echo "[verify:rn:e2e] games API + client parse OK"

# Web + native Android: non-browser-native containers remux to AAC
if ! grep -q "resolveAutoPlaybackMode" "$ROOT/rn-client/src/playback/resolvePlayable.ts"; then
  echo "[verify:rn:e2e] FAIL resolvePlayable must export resolveAutoPlaybackMode"
  exit 1
fi
if ! grep -q "isBrowserNativeVideoPath" "$ROOT/rn-client/src/playback/resolvePlayable.ts"; then
  echo "[verify:rn:e2e] FAIL resolvePlayable must gate remux for browser audio"
  exit 1
fi
# Must remux on native too (not web-only) — expo-video is silent on MKV/DTS
if grep -q "Platform.OS === 'web' && !isBrowserNativeVideoPath" "$ROOT/rn-client/src/playback/resolvePlayable.ts"; then
  echo "[verify:rn:e2e] FAIL remux must not be web-only (Android needs AAC remux)"
  exit 1
fi
if ! grep -q 'consumeNativeSeekTarget\|reportNativeProgress' "$ROOT/rn-client/src/playback/musicPlaybackController.ts"; then
  echo "[verify:rn:e2e] FAIL music controller missing native seek/progress bridge"
  exit 1
fi
if ! grep -q "❚❚" "$ROOT/rn-client/src/components/PlaybackDockOverlay.tsx"; then
  echo "[verify:rn:e2e] FAIL dock must use text pause glyph (not emoji ⏸)"
  exit 1
fi
if ! grep -q 'SECTION_ACCENTS.music' "$ROOT/rn-client/src/components/PlaybackDockOverlay.tsx"; then
  echo "[verify:rn:e2e] FAIL dock must force music accent while playing"
  exit 1
fi
if ! grep -q 'layoutScale\|compactBreakpoint' "$ROOT/rn-client/src/catalog/browseGridMetrics.ts"; then
  echo "[verify:rn:e2e] FAIL browse metrics missing compact densify"
  exit 1
fi
if ! grep -q "pointerEvents: 'none'" "$ROOT/rn-client/app/player/[path].tsx"; then
  echo "[verify:rn:e2e] FAIL player video layer must use pointerEvents none"
  exit 1
fi
if ! grep -q 'Show player controls' "$ROOT/rn-client/app/player/[path].tsx"; then
  echo "[verify:rn:e2e] FAIL player missing tap-to-show chrome target"
  exit 1
fi
if ! grep -q 'ItemOverflowMenu' "$ROOT/rn-client/app/item/[path].tsx"; then
  echo "[verify:rn:e2e] FAIL item detail missing ItemOverflowMenu"
  exit 1
fi
# SyncPanel stripped from RN — assert it is gone.
if [[ -f "$ROOT/rn-client/src/components/SyncPanelOverlay.tsx" ]]; then
  echo "[verify:rn:e2e] FAIL SyncPanelOverlay must be removed from RN client"
  exit 1
fi
if grep -q 'SyncPanelOverlay' "$ROOT/rn-client/app/_layout.tsx"; then
  echo "[verify:rn:e2e] FAIL root layout must not mount SyncPanelOverlay"
  exit 1
fi
if ! grep -q 'yieldVideoForMusic' "$ROOT/rn-client/src/playback/mediaFocus.ts"; then
  echo "[verify:rn:e2e] FAIL missing mediaFocus exclusive stream arbiter"
  exit 1
fi
if ! grep -q 'musicPlaybackController.stop()' "$ROOT/rn-client/app/player/[path].tsx"; then
  echo "[verify:rn:e2e] FAIL player must stop music on open (exclusive media)"
  exit 1
fi
if ! grep -q 'libraryPlaybackProgressGetOne' "$ROOT/rn-client/app/player/[path].tsx"; then
  echo "[verify:rn:e2e] FAIL player must resume from libraryPlaybackProgressGetOne"
  exit 1
fi
if ! grep -q 'np.stop()' "$ROOT/rn-client/src/components/PlaybackDockOverlay.tsx"; then
  echo "[verify:rn:e2e] FAIL mini player missing close/stop control"
  exit 1
fi
if ! grep -q 'compact' "$ROOT/rn-client/src/playback/TransportBar.tsx"; then
  echo "[verify:rn:e2e] FAIL TransportBar missing compact mode"
  exit 1
fi
if ! grep -q 'chipScroll\|chipRow' "$ROOT/rn-client/src/components/tv/TvHubSeasonTabs.tsx"; then
  echo "[verify:rn:e2e] FAIL season tabs missing compact chips"
  exit 1
fi
if ! grep -q 'compactIdealCrossExtent' "$ROOT/rn-client/src/layout/breakpoints.ts"; then
  echo "[verify:rn:e2e] FAIL episode grid missing compact densify"
  exit 1
fi
if ! grep -q 'SECTION_LABELS' "$ROOT/rn-client/app/item/[path].tsx"; then
  echo "[verify:rn:e2e] FAIL item detail must derive chrome from SECTION_LABELS"
  exit 1
fi
if ! grep -q 'staysActiveInBackground' "$ROOT/rn-client/src/playback/MusicAudioHost.tsx"; then
  echo "[verify:rn:e2e] FAIL MusicAudioHost missing background playback"
  exit 1
fi
if ! grep -q 'replaceAsync' "$ROOT/rn-client/src/playback/MusicAudioHost.tsx"; then
  echo "[verify:rn:e2e] FAIL MusicAudioHost must replaceAsync on stable player"
  exit 1
fi
if ! grep -q 'useVideoPlayer(null' "$ROOT/rn-client/src/playback/MusicAudioHost.tsx"; then
  echo "[verify:rn:e2e] FAIL MusicAudioHost must keep a long-lived null-source player"
  exit 1
fi
# Idle music must release shade NP — dual expo-video MediaSessions break music AND video.
# NP is enabled only after replaceAsync + play (never held idle / mid-replace).
if ! grep -q 'showNowPlayingNotification = false' "$ROOT/rn-client/src/playback/MusicAudioHost.tsx"; then
  echo "[verify:rn:e2e] FAIL MusicAudioHost must default Now Playing off"
  exit 1
fi
if ! grep -q 'sourceReadyRef' "$ROOT/rn-client/src/playback/MusicAudioHost.tsx"; then
  echo "[verify:rn:e2e] FAIL MusicAudioHost must gate play/NP on sourceReady after replace"
  exit 1
fi
if ! grep -q 'loadInFlight' "$ROOT/rn-client/src/playback/musicPlaybackController.ts"; then
  echo "[verify:rn:e2e] FAIL music controller missing loadInFlight click-through guard"
  exit 1
fi
if ! grep -q 'loadMusicTracksForArtist' "$ROOT/rn-client/src/catalog/lazyCatalogByCategory.ts"; then
  echo "[verify:rn:e2e] FAIL artist loads must use loadMusicTracksForArtist (not full catalog walk)"
  exit 1
fi
if ! grep -q 'loadMusicTracksForArtist' "$ROOT/rn-client/app/music/artist.tsx"; then
  echo "[verify:rn:e2e] FAIL music artist screen must call loadMusicTracksForArtist"
  exit 1
fi
if ! grep -q 'artist?:' "$ROOT/rn-client/src/api/homeCinemaClient.ts"; then
  echo "[verify:rn:e2e] FAIL catalog page client must accept artist filter"
  exit 1
fi
if ! grep -q 'const artist = (c.req.query("artist")' "$ROOT/server/src/library-routes.ts"; then
  echo "[verify:rn:e2e] FAIL catalog/page route must filter by artist"
  exit 1
fi
if ! grep -q 'const category = (c.req.query("category")' "$ROOT/server/src/library-routes.ts"; then
  echo "[verify:rn:e2e] FAIL catalog/page route must filter by category"
  exit 1
fi
if ! grep -q 'loadGen' "$ROOT/rn-client/src/playback/musicPlaybackController.ts"; then
  echo "[verify:rn:e2e] FAIL music controller missing loadGen stale-abort"
  exit 1
fi
if ! grep -q 'skipInFlight' "$ROOT/rn-client/src/playback/musicPlaybackController.ts"; then
  echo "[verify:rn:e2e] FAIL music controller missing skip single-flight"
  exit 1
fi
if ! grep -q 'hasActiveTrack' "$ROOT/rn-client/src/playback/VideoPlayerRestoreHost.tsx"; then
  echo "[verify:rn:e2e] FAIL VideoPlayerRestoreHost must block while music active"
  exit 1
fi
# Soft method must pass softFail (not only catch) so timeouts never throw
if ! python3 - <<'PY'
from pathlib import Path
text = Path("/home/operator/repo/HomeCinema/rn-client/src/api/homeCinemaClient.ts").read_text()
start = text.find("async libraryItemDetailBundleSoft")
end = text.find("async libraryMetadataCandidates", start)
chunk = text[start:end] if start >= 0 and end > start else ""
raise SystemExit(0 if "softFail: true" in chunk else 1)
PY
then
  echo "[verify:rn:e2e] FAIL libraryItemDetailBundleSoft must set softFail: true"
  exit 1
fi
if ! grep -q 'supportsBackgroundPlayback' "$ROOT/rn-client/app.json"; then
  echo "[verify:rn:e2e] FAIL app.json must enable expo-video background playback"
  exit 1
fi
if ! grep -q 'staysActiveInBackground' "$ROOT/rn-client/app/player/[path].tsx"; then
  echo "[verify:rn:e2e] FAIL theater player missing background NP"
  exit 1
fi
if [[ ! -f "$ROOT/rn-client/plugins/withAndroidAutoMedia.js" ]]; then
  echo "[verify:rn:e2e] FAIL missing withAndroidAutoMedia plugin"
  exit 1
fi
if [[ ! -f "$ROOT/rn-client/plugins/android-auto/HomeCinemaMediaBrowserService.kt" ]]; then
  echo "[verify:rn:e2e] FAIL missing MediaBrowserService"
  exit 1
fi
if ! grep -q 'MediaBrowserService' "$ROOT/rn-client/plugins/android-auto/HomeCinemaMediaBrowserService.kt"; then
  echo "[verify:rn:e2e] FAIL MediaBrowserService class incomplete"
  exit 1
fi
if ! grep -q 'bindAndroidAutoBridge' "$ROOT/rn-client/app/_layout.tsx"; then
  echo "[verify:rn:e2e] FAIL root layout must bind Android Auto bridge"
  exit 1
fi
# Live remux only — cast=1 spools the whole file before first byte (looks like CORS)
if ! grep -q 'cast: false' "$ROOT/rn-client/src/playback/resolvePlayable.ts"; then
  echo "[verify:rn:e2e] FAIL remux playback must use cast:false (live stream)"
  exit 1
fi
if ! grep -q 'libraryRemuxWarm' "$ROOT/rn-client/src/playback/remuxWarmup.ts"; then
  echo "[verify:rn:e2e] FAIL remuxWarmup must POST /api/library/remux/warm"
  exit 1
fi
if ! grep -q 'Do \*\*not\*\* sync-ffprobe' "$ROOT/server/src/remux.ts"; then
  echo "[verify:rn:e2e] FAIL remux must not block HTTP on sync ffprobe"
  exit 1
fi
if ! grep -q 'collapseContinueWatchingByShow' "$ROOT/rn-client/app/(library)/home/index.tsx"; then
  echo "[verify:rn:e2e] FAIL home must collapse continue-watching by show"
  exit 1
fi
if ! grep -q 'Html5VideoSurface' "$ROOT/rn-client/app/player/[path].tsx"; then
  echo "[verify:rn:e2e] FAIL player missing Html5VideoSurface"
  exit 1
fi
if ! grep -q 'episodeGridMetrics' "$ROOT/rn-client/src/components/tv/TvHubEpisodeTile.tsx"; then
  echo "[verify:rn:e2e] FAIL missing episode grid metrics"
  exit 1
fi
if ! grep -q 'WatchStatusThumbnailOverlay' "$ROOT/rn-client/src/components/LibraryBrowseGrid.tsx"; then
  echo "[verify:rn:e2e] FAIL TV browse missing watch progress overlay"
  exit 1
fi
if ! grep -q 'cellWidth \* 1.5' "$ROOT/rn-client/src/components/LibraryBrowseGrid.tsx"; then
  echo "[verify:rn:e2e] FAIL TV posters must use cellWidth*1.5 aspect"
  exit 1
fi
if ! grep -q 'warmBrowserPlaybackAssets' "$ROOT/rn-client/app/(library)/home/index.tsx"; then
  echo "[verify:rn:e2e] FAIL home missing remux warm-up hook"
  exit 1
fi
if ! grep -q 'theaterDetailFieldsFromMeta' "$ROOT/rn-client/app/player/[path].tsx"; then
  echo "[verify:rn:e2e] FAIL player must use theaterDetailFieldsFromMeta"
  exit 1
fi
if ! grep -q 'theaterDetailFieldsFromMeta' "$ROOT/rn-client/app/item/[path].tsx"; then
  echo "[verify:rn:e2e] FAIL item detail must use theaterDetailFieldsFromMeta"
  exit 1
fi
if ! grep -q 'remuxLibraryInputToFmp4' "$ROOT/server/src/library-routes.ts"; then
  echo "[verify:rn:e2e] FAIL live remux must use storage pipe (not HTTP loopback)"
  exit 1
fi
if ! grep -q 'peekReadyCastRemuxFile' "$ROOT/server/src/library-routes.ts"; then
  echo "[verify:rn:e2e] FAIL remux should prefer ready cast spool"
  exit 1
fi
if ! grep -q 'afterPaintThenIdle' "$ROOT/rn-client/src/components/LibraryBrowseGrid.tsx"; then
  echo "[verify:rn:e2e] FAIL browse grid must idle-gate initial load"
  exit 1
fi
if ! grep -q 'softFail' "$ROOT/rn-client/src/api/homeCinemaClient.ts"; then
  echo "[verify:rn:e2e] FAIL homeCinemaClient missing softFail for idle polls"
  exit 1
fi
if ! grep -q 'ApiRequestQueue' "$ROOT/rn-client/src/api/homeCinemaClient.ts"; then
  echo "[verify:rn:e2e] FAIL homeCinemaClient must use ApiRequestQueue"
  exit 1
fi
if ! grep -q 'PosterLoadGate' "$ROOT/rn-client/src/components/GatedRemoteImage.tsx"; then
  echo "[verify:rn:e2e] FAIL GatedRemoteImage missing PosterLoadGate"
  exit 1
fi
if ! grep -q 'SSH_SFTP_MAX_READS' "$ROOT/server/src/ssh-sftp-pool.ts"; then
  echo "[verify:rn:e2e] FAIL SFTP read semaphore missing"
  exit 1
fi
if ! grep -q 'acquireRemuxEncodeSlot' "$ROOT/server/src/cast-remux-spool.ts"; then
  echo "[verify:rn:e2e] FAIL remux encode concurrency gate missing"
  exit 1
fi
if ! grep -q 'setPlaybackActive' "$ROOT/rn-client/app/player/[path].tsx" && ! grep -q 'setPlaybackActive' "$ROOT/rn-client/src/api/apiRequestQueue.ts"; then
  echo "[verify:rn:e2e] FAIL playback must be able to pause background API queue"
  exit 1
fi
echo "[verify:rn:e2e] direct-play + TV grid/progress OK"

# Player / shell parity (Flutter theater)
if [[ ! -f "$ROOT/rn-client/src/playback/TransportBar.tsx" ]]; then
  echo "[verify:rn:e2e] FAIL missing TransportBar"
  exit 1
fi
if [[ ! -f "$ROOT/rn-client/src/playback/scrubPointer.ts" ]]; then
  echo "[verify:rn:e2e] FAIL missing scrubPointer (web-accurate timeline scrub)"
  exit 1
fi
if ! grep -q 'scrubFractionFromEvent' "$ROOT/rn-client/src/playback/MusicSeekBar.tsx"; then
  echo "[verify:rn:e2e] FAIL MusicSeekBar must use scrubPointer"
  exit 1
fi
if ! grep -q 'scrubFractionFromEvent' "$ROOT/rn-client/src/playback/TransportBar.tsx"; then
  echo "[verify:rn:e2e] FAIL TransportBar must use scrubPointer"
  exit 1
fi
if ! grep -q 'seekViaMediaFragment\|#t=' "$ROOT/rn-client/src/playback/musicPlaybackController.ts"; then
  echo "[verify:rn:e2e] FAIL music seek missing FLAC/media-fragment fallback"
  exit 1
fi
if ! grep -q 'ignoreEndedUntil' "$ROOT/rn-client/src/playback/musicPlaybackController.ts"; then
  echo "[verify:rn:e2e] FAIL music seek must suppress false ended after scrub"
  exit 1
fi
if ! grep -q 'isAudio' "$ROOT/server/src/library-range-response.ts"; then
  echo "[verify:rn:e2e] FAIL audio Range responses must skip SMB chunk clamp"
  exit 1
fi
if ! grep -q 'pickCollageSamples' "$ROOT/server/src/library-routes.ts"; then
  echo "[verify:rn:e2e] FAIL collage-samples must use pickCollageSamples"
  exit 1
fi
if ! grep -q 'recentMusicAlbumCollageItems' "$ROOT/server/src/catalog-collage-samples.ts"; then
  echo "[verify:rn:e2e] FAIL music collage must group albums"
  exit 1
fi
if ! grep -q 'recentTvShowCollageItems' "$ROOT/server/src/catalog-collage-samples.ts"; then
  echo "[verify:rn:e2e] FAIL TV collage must group shows"
  exit 1
fi
if ! grep -q 'createImmichClientFromStore' "$ROOT/rn-client/app/(library)/home/index.tsx"; then
  echo "[verify:rn:e2e] FAIL home Photos collage must load Immich"
  exit 1
fi
if ! grep -q 'recentGamesForCollage' "$ROOT/rn-client/app/(library)/home/index.tsx"; then
  echo "[verify:rn:e2e] FAIL home Games collage must prefer recent"
  exit 1
fi
if ! grep -q 'startSec' "$ROOT/rn-client/src/playback/resolvePlayable.ts"; then
  echo "[verify:rn:e2e] FAIL resolvePlayable missing hybrid remux startSec"
  exit 1
fi
if ! grep -q 'startSec' "$ROOT/rn-client/src/api/homeCinemaClient.ts"; then
  echo "[verify:rn:e2e] FAIL libraryFileUrl missing startSec"
  exit 1
fi
if ! grep -q 'libraryMediaStreams' "$ROOT/rn-client/src/api/homeCinemaClient.ts"; then
  echo "[verify:rn:e2e] FAIL missing libraryMediaStreams client method"
  exit 1
fi
if ! grep -q 'subdlSubtitleSearch' "$ROOT/rn-client/src/api/homeCinemaClient.ts"; then
  echo "[verify:rn:e2e] FAIL missing SubDL client methods"
  exit 1
fi
if [[ ! -f "$ROOT/rn-client/src/playback/srtCues.ts" ]]; then
  echo "[verify:rn:e2e] FAIL missing srtCues"
  exit 1
fi
if [[ ! -f "$ROOT/rn-client/src/components/BreadcrumbTrail.tsx" ]]; then
  echo "[verify:rn:e2e] FAIL missing BreadcrumbTrail"
  exit 1
fi
if [[ ! -f "$ROOT/rn-client/src/components/AppChrome.tsx" ]]; then
  echo "[verify:rn:e2e] FAIL missing AppChrome"
  exit 1
fi
if ! grep -q 'AppChrome' "$ROOT/rn-client/app/item/[path].tsx"; then
  echo "[verify:rn:e2e] FAIL item detail missing AppChrome"
  exit 1
fi
if ! grep -q 'BreadcrumbTrail' "$ROOT/rn-client/app/tv/show.tsx"; then
  echo "[verify:rn:e2e] FAIL TV hub missing BreadcrumbTrail"
  exit 1
fi
if ! grep -q 'theaterFill' "$ROOT/rn-client/app/player/[path].tsx"; then
  echo "[verify:rn:e2e] FAIL player missing theater-fill"
  exit 1
fi
if ! grep -q 'CascadeReveal' "$ROOT/rn-client/app/(library)/home/index.tsx"; then
  echo "[verify:rn:e2e] FAIL home missing CascadeReveal"
  exit 1
fi
if ! grep -q 'CascadeReveal' "$ROOT/rn-client/src/components/LibraryBrowseGrid.tsx"; then
  echo "[verify:rn:e2e] FAIL browse grid missing CascadeReveal"
  exit 1
fi
if ! grep -q 'TvEpisodeGridMetrics' "$ROOT/rn-client/src/layout/breakpoints.ts"; then
  echo "[verify:rn:e2e] FAIL missing TvEpisodeGridMetrics breakpoints"
  exit 1
fi
if ! grep -q 'useResponsiveLayout' "$ROOT/rn-client/app/tv/show.tsx"; then
  echo "[verify:rn:e2e] FAIL TV hub missing useResponsiveLayout"
  exit 1
fi
if ! grep -q 'libraryCategory:' "$ROOT/rn-client/src/api/homeCinemaClient.ts"; then
  echo "[verify:rn:e2e] FAIL libraryCatalogIncremental must pass libraryCategory as query"
  exit 1
fi
# Ensure incremental uses query (not body-only) for libraryCategory
if ! grep -A20 'libraryCatalogIncremental' "$ROOT/rn-client/src/api/homeCinemaClient.ts" | grep -q 'query:'; then
  echo "[verify:rn:e2e] FAIL libraryCatalogIncremental must use query params"
  exit 1
fi
if ! grep -q 'isAudioLibraryPath' "$ROOT/rn-client/src/playback/resolvePlayable.ts"; then
  echo "[verify:rn:e2e] FAIL music must not remux video for audio paths"
  exit 1
fi
if grep -n '>Scan<' "$ROOT/rn-client/app/(library)/music/index.tsx" | grep -q Scan; then
  echo "[verify:rn:e2e] FAIL Music tab must not show library Scan chrome"
  exit 1
fi
if ! grep -q 'mediaSession' "$ROOT/rn-client/src/playback/mediaSessionBridge.ts"; then
  echo "[verify:rn:e2e] FAIL missing Media Session bridge"
  exit 1
fi
if ! grep -q 'updateMediaSessionMetadata' "$ROOT/rn-client/src/playback/musicPlaybackController.ts"; then
  echo "[verify:rn:e2e] FAIL music playback must update Media Session"
  exit 1
fi
if ! grep -q 'colNum' "$ROOT/rn-client/app/music/now-playing.tsx"; then
  echo "[verify:rn:e2e] FAIL now-playing missing track number column"
  exit 1
fi
echo "[verify:rn:e2e] player/shell parity structure OK"

echo ""
echo "[verify:rn:e2e] Manual APK checklist (after npm run rn:package:android):"
echo "  1. Install APK; confirm LAN cleartext to HOMECINEMA_BASE_URL works"
echo "  2. Play an MKV TV episode — audio present (Remux · AAC); transport buttons fully visible"
echo "  3. Music: dock play/pause/skip; glyph dark on green (not orange emoji)"
echo "  4. Movies browse: ≥2 columns on phone (~360–430px)"
echo "  5. Player: tap shows chrome; compact transport scrub/play hittable; meta below stage"
echo "  6. Episode/item detail: ⋯ overflow; music FLAC shows Music header (not Movies)"
echo "  7. TV hub: season text chips; episodes 2-col and visible below fold"
echo "  8. No Sync pill; mini-player close (X) stops music; music XOR video exclusive"
echo "  9. Background music: shade media controls while app minimized"
echo " 10. Background video: shade NP; return to app continues player"
echo " 11. Android Auto (if available): browse Home Cinema music; play/pause/skip"
echo ""

echo "[verify:rn:e2e] PASS"
