#!/usr/bin/env bash
# Focused health check for Jellyfin watch sync: confirms the server sees Jellyfin as
# configured/import-ready, then runs one merge-only import and prints the stats.
#
# Usage:
#   bash scripts/verify-jellyfin-watch-sync.sh
#   HOMECINEMA_BASE_URL=http://nas.example:8787 bash scripts/verify-jellyfin-watch-sync.sh
set -euo pipefail

BASE="${HOMECINEMA_BASE_URL:-http://127.0.0.1:8787}"
BASE="${BASE%/}"

if ! command -v jq >/dev/null 2>&1; then
  echo "Install jq for this script." >&2
  exit 1
fi

failures=0
die() { echo "FAIL: $*" >&2; failures=$((failures + 1)); }

echo "== Jellyfin watch sync verification ($BASE) =="

HEALTH_JSON=$(curl -sfS "$BASE/api/health") || {
  echo "FAIL: cannot reach $BASE/api/health" >&2
  exit 1
}

CONFIGURED=$(echo "$HEALTH_JSON" | jq -r '.metadata.jellyfin.configured // false')
IMPORT_READY=$(echo "$HEALTH_JSON" | jq -r '.metadata.jellyfin.importReady // false')
PUSH_CONFIGURED=$(echo "$HEALTH_JSON" | jq -r '.metadata.jellyfin.progressPushConfigured // false')

echo ""
echo "== Capability =="
echo "configured=$CONFIGURED importReady=$IMPORT_READY progressPushConfigured=$PUSH_CONFIGURED"

if [[ "$CONFIGURED" != "true" ]]; then
  die "Jellyfin not configured — set JELLYFIN_SERVER_URL, JELLYFIN_API_KEY, JELLYFIN_USER_ID"
fi

if [[ "$IMPORT_READY" != "true" ]]; then
  die "Jellyfin import not ready — set JELLYFIN_MEDIA_PATH_MAP_SYNC_JSON (or legacy PLEX_MEDIA_PATH_MAP_SYNC_JSON) with localPath + pathPrefix rows"
fi

if [[ "$failures" -gt 0 ]]; then
  echo "$failures check(s) failed."
  exit 1
fi

echo ""
echo "== Jellyfin import (merge, no replace) =="
IMPORT_JSON=$(curl -sfS -X POST "$BASE/api/library/playback-progress/jellyfin-import" \
  -H 'Content-Type: application/json' \
  -d '{}')
echo "$IMPORT_JSON" | jq '{ ok, imported, resumeImported, watchedImported, playableRowsFromJellyfin, unmatchedSample }'

if ! echo "$IMPORT_JSON" | jq -e '.ok == true' >/dev/null; then
  die "jellyfin-import response missing ok:true — $(echo "$IMPORT_JSON" | jq -c '.')"
fi

echo ""
if [[ "$failures" -gt 0 ]]; then
  echo "$failures check(s) failed."
  exit 1
fi
echo "Jellyfin watch sync verification passed."
