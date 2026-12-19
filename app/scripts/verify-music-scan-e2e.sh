#!/usr/bin/env bash
# Music scan kickoff + status progression smoke test.
# Requires: server running (default http://127.0.0.1:8787), curl, jq.
#
# Usage:
#   bash scripts/verify-music-scan-e2e.sh
#   HOMECINEMA_BASE_URL=http://127.0.0.1:8787 bash scripts/verify-music-scan-e2e.sh
set -euo pipefail

BASE="${HOMECINEMA_BASE_URL:-http://127.0.0.1:8787}"
BASE="${BASE%/}"
QUEUED_MAX_SEC=15
POLL_MAX_SEC=120
POLL_INTERVAL_SEC=2

if ! command -v jq >/dev/null 2>&1; then
  echo "Install jq (JSON CLI) for this script." >&2
  exit 1
fi

echo "== Home Cinema music scan E2E against $BASE =="

echo ""
echo "== GET /api/health =="
HEALTH_JSON=$(curl -sfS "$BASE/api/health")
ROOT_COUNT=$(echo "$HEALTH_JSON" | jq -r '.library.rootCount // 0')
if [[ "${ROOT_COUNT:-0}" -eq 0 ]]; then
  echo "FAIL: library has no roots." >&2
  exit 1
fi

echo ""
echo "== POST /api/library/music/scan?async=1 =="
HTTP_CODE=$(curl -sfS -o /tmp/hc-music-scan.json -w "%{http_code}" \
  -X POST "$BASE/api/library/music/scan?async=1" \
  -H "Content-Type: application/json")
if [[ "$HTTP_CODE" != "202" && "$HTTP_CODE" != "200" ]]; then
  echo "FAIL: expected HTTP 202, got $HTTP_CODE" >&2
  cat /tmp/hc-music-scan.json >&2 || true
  exit 1
fi
echo "accepted (HTTP $HTTP_CODE)"

START_TS=$(date +%s)
QUEUED_ONLY_UNTIL=$((START_TS + QUEUED_MAX_SEC))
POLL_UNTIL=$((START_TS + POLL_MAX_SEC))
SAW_ACTIVE=false
LAST_STATUS=""

echo ""
echo "== Poll GET /api/library/catalog/status (max ${POLL_MAX_SEC}s) =="
while true; do
  NOW=$(date +%s)
  if (( NOW > POLL_UNTIL )); then
    echo "FAIL: timed out waiting for music scan to leave queued / start Pass 1 or 2." >&2
    echo "Last status: $LAST_STATUS" >&2
    exit 1
  fi

  STATUS_JSON=$(curl -sfS "$BASE/api/library/catalog/status")
  LAST_STATUS=$(echo "$STATUS_JSON" | jq -c '{running,phase,categoryRefresh,statusDetail,enrichedCount,totalToEnrich,musicCurrentArtistIndex}')
  PHASE=$(echo "$STATUS_JSON" | jq -r '.phase // ""')
  RUNNING=$(echo "$STATUS_JSON" | jq -r '.running // false')
  CAT=$(echo "$STATUS_JSON" | jq -r '.categoryRefresh // ""')

  if [[ "$PHASE" == "music_remote" || "$PHASE" == "music_local" || "$PHASE" == "starting" ]]; then
    if [[ "$RUNNING" == "true" && "$CAT" == "music" ]]; then
      echo "PASS: phase=$PHASE running=$RUNNING"
      SAW_ACTIVE=true
      break
    fi
  fi

  if [[ "$PHASE" == "queued" ]]; then
    if (( NOW > QUEUED_ONLY_UNTIL )); then
      echo "FAIL: still phase=queued after ${QUEUED_MAX_SEC}s." >&2
      echo "Last status: $LAST_STATUS" >&2
      exit 1
    fi
  fi

  ENRICHED=$(echo "$STATUS_JSON" | jq -r '.enrichedCount // empty')
  ARTIST_IDX=$(echo "$STATUS_JSON" | jq -r '.musicCurrentArtistIndex // empty')
  if [[ -n "$ENRICHED" || -n "$ARTIST_IDX" ]]; then
    if [[ "$PHASE" == "music_remote" || "$PHASE" == "music_local" ]]; then
      echo "PASS: progress phase=$PHASE enriched=$ENRICHED artistIdx=$ARTIST_IDX"
      SAW_ACTIVE=true
      break
    fi
  fi

  sleep "$POLL_INTERVAL_SEC"
done

if [[ "$SAW_ACTIVE" != "true" ]]; then
  echo "FAIL: scan never reported an active music phase." >&2
  exit 1
fi

echo ""
echo "== POST /api/library/music/scan/cancel =="
curl -sfS -X POST "$BASE/api/library/music/scan/cancel" >/dev/null

CANCEL_UNTIL=$(( $(date +%s) + 30 ))
while true; do
  if (( $(date +%s) > CANCEL_UNTIL )); then
    echo "WARN: cancel did not report running=false within 30s (scan may have already finished)." >&2
    break
  fi
  STATUS_JSON=$(curl -sfS "$BASE/api/library/catalog/status")
  RUNNING=$(echo "$STATUS_JSON" | jq -r '.running // false')
  if [[ "$RUNNING" == "false" ]]; then
    echo "PASS: scan stopped (running=false)."
    break
  fi
  sleep 2
done

echo ""
echo "== Music scan E2E OK =="
