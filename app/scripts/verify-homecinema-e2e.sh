#!/usr/bin/env bash
# End-to-end checks: metadata APIs, library roots, discovery preview, one movie + one TV metadata row.
# Requires: server running and reachable (default http://127.0.0.1:8787), curl, jq.
# Usage:
#   npm start   # or npm run dev -w server
#   bash scripts/verify-homecinema-e2e.sh
#   HOMECINEMA_BASE_URL=http://192.168.1.5:8787 bash scripts/verify-homecinema-e2e.sh
set -euo pipefail

BASE="${HOMECINEMA_BASE_URL:-http://127.0.0.1:8787}"
BASE="${BASE%/}"

echo "== Home Cinema E2E against $BASE =="

if ! command -v jq >/dev/null 2>&1; then
  echo "Install jq (JSON CLI) for this script." >&2
  exit 1
fi

echo ""
echo "== GET /api/health =="
HEALTH_JSON=$(curl -sfS "$BASE/api/health")
echo "$HEALTH_JSON" | jq '{ ok, library, metadata, libraryAuth: { mode: .libraryAuth.mode, usernameSet: .libraryAuth.usernameSet, passwordSet: .libraryAuth.passwordSet } }'

ROOT_COUNT=$(echo "$HEALTH_JSON" | jq -r '.library.rootCount // 0')
if [[ "${ROOT_COUNT:-0}" -eq 0 ]]; then
  echo "" >&2
  echo "FAIL: library has no roots (library.rootCount=0). /api/library/* is not registered → 404 on diag." >&2
  echo "Fix: add smb://host/share/… to MEDIA_PATH_MAP_* rows, or set SMB_LIBRARY_ROOTS / SMB_LIBRARY_URL." >&2
  echo "$HEALTH_JSON" | jq '.library' >&2
  exit 1
fi

echo ""
echo "== GET /api/diag/metadata (TMDB + TVDB live) =="
META=$(curl -sfS "$BASE/api/diag/metadata")
echo "$META" | jq .
TMDB_OK=$(echo "$META" | jq -r '.tmdb.ok // false')
TVDB_OK=$(echo "$META" | jq -r '.tvdb.ok // false')
if [[ "$TMDB_OK" != "true" ]]; then
  echo "FAIL: TMDB probe did not succeed (.tmdb.ok)" >&2
  exit 1
fi
if [[ "$TVDB_OK" != "true" ]]; then
  echo "FAIL: TVDB probe did not succeed (.tvdb.ok). If login fails, set TVDB_PIN in .env." >&2
  exit 1
fi

echo ""
echo "== GET /api/library/diag (list each library root) =="
curl -sfS "$BASE/api/library/diag" | jq .

echo ""
echo "== GET /api/library/discover-preview (auto-pick roots with movie + tv, capped) =="
# Scanning all roots in one call can fill maxFiles on movie shares before TV is reached — probe each root index.
DISC_MOV_JSON=""
DISC_TV_JSON=""
for ((i=0; i<ROOT_COUNT; i++)); do
  qclear=""
  [[ "$i" -eq 0 ]] && qclear="&clearCache=1"
  J=$(curl -sfS "$BASE/api/library/discover-preview?root=$i&maxDepth=24&maxFiles=120$qclear")
  if [[ -z "$DISC_MOV_JSON" ]] && echo "$J" | jq -e '[.discovered[] | select(.category == "movie")] | length > 0' >/dev/null 2>&1; then
    DISC_MOV_JSON=$J
  fi
  if [[ -z "$DISC_TV_JSON" ]] && echo "$J" | jq -e '[.discovered[] | select(.category == "tv")] | length > 0' >/dev/null 2>&1; then
    DISC_TV_JSON=$J
  fi
  if [[ -n "$DISC_MOV_JSON" && -n "$DISC_TV_JSON" ]]; then
    break
  fi
done

MOV_COUNT=$(echo "${DISC_MOV_JSON:-[]}" | jq -r '.discovered | length')
TV_COUNT=$(echo "${DISC_TV_JSON:-[]}" | jq -r '.discovered | length')
if [[ "${MOV_COUNT:-0}" -eq 0 ]]; then
  echo "FAIL: No discover-preview root returned a movie-category file. Check SMB and MEDIA_PATH_MAP_JSON." >&2
  exit 1
fi
if [[ "${TV_COUNT:-0}" -eq 0 ]]; then
  echo "FAIL: No discover-preview root returned a tv-category file. Set libraryCategory tv on the TV share (see /api/library/roots)." >&2
  exit 1
fi

MOV_PATH=$(echo "$DISC_MOV_JSON" | jq -r '[.discovered[] | select(.category == "movie")] | first | .path // empty')
MOV_ROOT=$(echo "$DISC_MOV_JSON" | jq -r '[.discovered[] | select(.category == "movie")] | first | .root // empty')
TV_PATH=$(echo "$DISC_TV_JSON" | jq -r '[.discovered[] | select(.category == "tv")] | first | .path // empty')
TV_ROOT=$(echo "$DISC_TV_JSON" | jq -r '[.discovered[] | select(.category == "tv")] | first | .root // empty')
echo "$DISC_MOV_JSON" | jq --argjson r "${MOV_ROOT:-0}" '{ root: $r, discoveredCount: (.discovered | length), truncated, failedRootIds }'
echo "$DISC_TV_JSON" | jq --argjson r "${TV_ROOT:-0}" '{ root: $r, discoveredCount: (.discovered | length), truncated, failedRootIds }'

if [[ -z "$MOV_PATH" || -z "$MOV_ROOT" ]]; then
  echo "FAIL: No movie-category file in preview (set libraryCategory movie on at least one smb root or use filenames TMDB can treat as movie)." >&2
  exit 1
fi
if [[ -z "$TV_PATH" || -z "$TV_ROOT" ]]; then
  echo "FAIL: No tv-category file in preview (set libraryCategory tv on TV share)." >&2
  exit 1
fi

echo ""
echo "== GET /api/library/metadata movie root=$MOV_ROOT path=$(printf %q "$MOV_PATH") (refresh=1) =="
curl -sfS --get "$BASE/api/library/metadata" \
  --data-urlencode "root=$MOV_ROOT" \
  --data-urlencode "path=$MOV_PATH" \
  --data-urlencode "refresh=1" | jq '{ title, kind, source, posterUrl: (.posterUrl != null), unmatched }'

echo ""
echo "== GET /api/library/metadata tv root=$TV_ROOT path=$(printf %q "$TV_PATH") (refresh=1) =="
TV_META=$(curl -sfS --get "$BASE/api/library/metadata" \
  --data-urlencode "root=$TV_ROOT" \
  --data-urlencode "path=$TV_PATH" \
  --data-urlencode "refresh=1")
echo "$TV_META" | jq '{ title, kind, source, posterUrl: (.posterUrl != null), tvdb: (.tvdb != null), unmatched }'
TV_UNMATCHED=$(echo "$TV_META" | jq -r '.unmatched // false')
if [[ "$TV_UNMATCHED" == "true" ]]; then
  echo "FAIL: TV metadata is unmatched (TMDB did not resolve). Fix filename/folder hints or API keys." >&2
  exit 1
fi

echo ""
echo "== Parallel metadata apply queue (two sync POSTs, no 409) =="
CAT_JSON=$(curl -sfS "$BASE/api/library/catalog?diskOnly=1")
MOV_ITEMS=$(echo "$CAT_JSON" | jq -c '[.items[] | select(.category == "movie")] | .[0:2]')
MOV_N=$(echo "$MOV_ITEMS" | jq 'length')
if [[ "${MOV_N:-0}" -lt 2 ]]; then
  echo "SKIP: need at least 2 movie rows in catalog for parallel apply test (found ${MOV_N:-0})."
else
  PATH_A=$(echo "$MOV_ITEMS" | jq -r '.[0].path')
  PATH_B=$(echo "$MOV_ITEMS" | jq -r '.[1].path')
  ROOT_A=$(echo "$MOV_ITEMS" | jq -r '.[0].root')
  ROOT_B=$(echo "$MOV_ITEMS" | jq -r '.[1].root')
  APPLY_BODY_A=$(jq -nc --arg p "$PATH_A" '{ paths: [$p], pick: { source: "tmdb_movie", tmdbId: 550 } }')
  APPLY_BODY_B=$(jq -nc --arg p "$PATH_B" '{ paths: [$p], pick: { source: "tmdb_movie", tmdbId: 603 } }')
  TMP_A=$(mktemp)
  TMP_B=$(mktemp)
  TMP_CA=$(mktemp)
  TMP_CB=$(mktemp)
  curl -sS -o "$TMP_A" -w '%{http_code}' -X POST \
    -H 'Content-Type: application/json' \
    -d "$APPLY_BODY_A" \
    "$BASE/api/library/metadata/apply?root=$ROOT_A" > "$TMP_CA" &
  PID_A=$!
  curl -sS -o "$TMP_B" -w '%{http_code}' -X POST \
    -H 'Content-Type: application/json' \
    -d "$APPLY_BODY_B" \
    "$BASE/api/library/metadata/apply?root=$ROOT_B" > "$TMP_CB" &
  PID_B=$!
  wait "$PID_A" || true
  wait "$PID_B" || true
  CODE_A=$(cat "$TMP_CA")
  CODE_B=$(cat "$TMP_CB")
  rm -f "$TMP_CA" "$TMP_CB"
  echo "apply A HTTP $CODE_A apply B HTTP $CODE_B"
  if [[ "$CODE_A" != "200" || "$CODE_B" != "200" ]]; then
    echo "FAIL: parallel metadata apply must both return 200 (got $CODE_A and $CODE_B)" >&2
    cat "$TMP_A" >&2 || true
    cat "$TMP_B" >&2 || true
    rm -f "$TMP_A" "$TMP_B"
    exit 1
  fi
  jq -e '.items | length >= 1' "$TMP_A" >/dev/null
  jq -e '.items | length >= 1' "$TMP_B" >/dev/null
  rm -f "$TMP_A" "$TMP_B"
  echo "Parallel apply queue: both requests returned 200 with catalog payload."
fi

echo ""
echo "== OK: E2E passed (metadata APIs + library discovery + one movie + one TV metadata with TMDB match). =="
echo "Optional post-migration: npm run verify:library-paths && npm run resync:playback"
