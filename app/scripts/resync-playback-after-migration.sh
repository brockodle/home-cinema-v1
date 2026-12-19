#!/usr/bin/env bash
# After NAS / path migration: re-import Jellyfin continue-watching and optionally
# trigger a full catalog refresh.
#
# Usage:
#   bash scripts/resync-playback-after-migration.sh
#   REPLACE_PROGRESS=1 bash scripts/resync-playback-after-migration.sh
#   REFRESH_CATALOG=1 bash scripts/resync-playback-after-migration.sh
set -euo pipefail

BASE="${HOMECINEMA_BASE_URL:-http://127.0.0.1:8787}"
BASE="${BASE%/}"
REPLACE="${REPLACE_PROGRESS:-0}"
REFRESH="${REFRESH_CATALOG:-0}"

if ! command -v jq >/dev/null 2>&1; then
  echo "Install jq for this script." >&2
  exit 1
fi

echo "== Resync playback after migration ($BASE) =="

import_ready=$(curl -sfS "$BASE/api/health" | jq -r '.metadata.jellyfin.importReady // false')
if [[ "$import_ready" != "true" ]]; then
  echo "Jellyfin import not configured (metadata.jellyfin.importReady=false)." >&2
  echo "Set JELLYFIN_SERVER_URL, JELLYFIN_API_KEY, JELLYFIN_USER_ID, and JELLYFIN_MEDIA_PATH_MAP_SYNC_JSON in .env" >&2
  exit 1
fi

body='{}'
if [[ "$REPLACE" == "1" ]]; then
  body='{"replace":true}'
  echo "Replacing all local continue-watching rows from Jellyfin..."
else
  echo "Merging Jellyfin continue-watching into local progress (set REPLACE_PROGRESS=1 to replace)..."
fi

result=$(curl -sfS -X POST "$BASE/api/library/playback-progress/jellyfin-import" \
  -H 'Content-Type: application/json' \
  -d "$body")
echo "$result" | jq '{
  ok,
  imported,
  skipped,
  watchedImported,
  resumeImported,
  playableRowsFromJellyfin,
  unmatchedSample
}'

skipped=$(echo "$result" | jq -r '.skipped // 0')
if [[ "$skipped" -gt 0 ]]; then
  echo ""
  echo "Some Jellyfin rows were skipped — fix pathPrefix in JELLYFIN_MEDIA_PATH_MAP_SYNC_JSON"
  echo "to match Jellyfin Item.Path values."
fi

if [[ "$REFRESH" == "1" ]]; then
  echo ""
  echo "Triggering full catalog refresh (async)..."
  curl -sfS "$BASE/api/library/catalog?refresh=1" | jq '{ok, catalogRevision, phase: .status.phase}' || true
  echo "Poll GET /api/library/catalog/status until phase is idle."
fi

echo ""
echo "Run: bash scripts/verify-library-paths.sh"
echo "Run: bash scripts/verify-jellyfin-watch-sync.sh"
