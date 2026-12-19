#!/usr/bin/env bash
# Post-migration checks: library roots (SSH/SMB/local), metadata on sample files,
# and continue-watching rows that fail root/metadata/file probes.
#
# Requires: server running, curl, jq.
# Usage:
#   bash scripts/verify-library-paths.sh
#   HOMECINEMA_BASE_URL=http://127.0.0.1:8787 bash scripts/verify-library-paths.sh
set -euo pipefail

BASE="${HOMECINEMA_BASE_URL:-http://127.0.0.1:8787}"
BASE="${BASE%/}"

if ! command -v jq >/dev/null 2>&1; then
  echo "Install jq for this script." >&2
  exit 1
fi

failures=0
warn() { echo "WARN: $*" >&2; }
die() { echo "FAIL: $*" >&2; failures=$((failures + 1)); }

echo "== Library path verification against $BASE =="

HEALTH_JSON=$(curl -sfS "$BASE/api/health") || {
  echo "FAIL: cannot reach $BASE/api/health" >&2
  exit 1
}

ROOT_COUNT=$(echo "$HEALTH_JSON" | jq -r '.library.rootCount // 0')
if [[ "${ROOT_COUNT:-0}" -eq 0 ]]; then
  die "No library roots configured (library.rootCount=0)"
  exit 1
fi

echo ""
echo "== Roots (from /api/health) =="
echo "$HEALTH_JSON" | jq '.library.roots'

echo ""
echo "== GET /api/library/diag =="
DIAG_JSON=$(curl -sfS "$BASE/api/library/diag")
echo "$DIAG_JSON" | jq '[.roots[] | {id, label, backend: (.url | if startswith("ssh://") then "ssh" elif startswith("file://") then "local" else "smb" end), ok, entryCount}]'

for ((i=0; i<ROOT_COUNT; i++)); do
  ok=$(echo "$DIAG_JSON" | jq -r --argjson id "$i" '.roots[] | select(.id == $id) | .ok')
  if [[ "$ok" != "true" ]]; then
    label=$(echo "$DIAG_JSON" | jq -r --argjson id "$i" '.roots[] | select(.id == $id) | .label')
    die "Root $i ($label): diag ok=$ok — check LIBRARY_SSH_HOST, localPath, and credentials"
  fi
done

echo ""
echo "== Metadata probe (first video file per root, if any) =="
for ((i=0; i<ROOT_COUNT; i++)); do
  sample_path=$(curl -sfS "$BASE/api/library/discover-preview?root=$i&maxDepth=8&maxFiles=40" \
    | jq -r '[.discovered[] | select(.category == "movie" or .category == "tv") | .path][0] // empty')
  if [[ -z "$sample_path" ]]; then
    warn "Root $i: no movie/tv sample in discover-preview (skipping metadata probe)"
    continue
  fi
  enc_path=$(python3 -c 'import urllib.parse,sys; print(urllib.parse.quote(sys.argv[1], safe=""))' "$sample_path")
  meta_code=$(curl -s -o /tmp/hc-meta-$$.json -w '%{http_code}' \
    "$BASE/api/library/metadata?root=$i&path=$enc_path")
  if [[ "$meta_code" != "200" ]]; then
    body=$(cat /tmp/hc-meta-$$.json)
    die "Root $i metadata HTTP $meta_code for $sample_path — $body"
  else
    err=$(jq -r '.error // empty' /tmp/hc-meta-$$.json)
    if [[ -n "$err" ]]; then
      die "Root $i metadata error for $sample_path — $(cat /tmp/hc-meta-$$.json)"
    fi
    echo "OK root $i: metadata 200 for $(basename "$sample_path")"
  fi
  rm -f /tmp/hc-meta-$$.json
done

echo ""
echo "== Continue watching (/api/library/playback-progress) =="
PROGRESS_JSON=$(curl -sfS "$BASE/api/library/playback-progress")
entry_count=$(echo "$PROGRESS_JSON" | jq -r '.entries | length')
echo "Entries: $entry_count"

if [[ "$entry_count" -gt 0 ]]; then
  while IFS= read -r row; do
  [[ -z "$row" ]] && continue
  root=$(echo "$row" | jq -r '.root')
  path=$(echo "$row" | jq -r '.path')
  enc_path=$(python3 -c 'import urllib.parse,sys; print(urllib.parse.quote(sys.argv[1], safe=""))' "$path")
  root_max=$((ROOT_COUNT - 1))
  if [[ "$root" -lt 0 || "$root" -gt "$root_max" ]]; then
    die "Progress row bad root=$root path=$path (valid roots: 0..$root_max)"
    continue
  fi
  meta_code=$(curl -s -o /tmp/hc-prog-meta-$$.json -w '%{http_code}' \
    "$BASE/api/library/metadata?root=$root&path=$enc_path")
  if [[ "$meta_code" != "200" ]]; then
    die "Progress root=$root path=$path metadata HTTP $meta_code — $(cat /tmp/hc-prog-meta-$$.json)"
  fi
  file_code=$(curl -s -o /dev/null -w '%{http_code}' \
    -H 'Range: bytes=0-0' "$BASE/api/library/file?root=$root&path=$enc_path")
  if [[ "$file_code" != "200" && "$file_code" != "206" ]]; then
    die "Progress root=$root path=$path file probe HTTP $file_code"
  else
    echo "OK progress root=$root $(basename "$path")"
  fi
  rm -f /tmp/hc-prog-meta-$$.json
  done < <(echo "$PROGRESS_JSON" | jq -c '.entries[] | select(.completed != true)')
fi

echo ""
if [[ "$failures" -gt 0 ]]; then
  echo "$failures check(s) failed. Fix .env localPath / PLEX_MEDIA_PATH_MAP_SYNC_JSON, then:"
  echo "  bash scripts/resync-playback-after-migration.sh"
  exit 1
fi
echo "All library path checks passed."
