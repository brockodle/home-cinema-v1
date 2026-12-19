#!/usr/bin/env bash
# Verify cast playback URLs respond within a timeout (progressive MP4 and optional HLS).
set -euo pipefail

BASE="${1:-http://127.0.0.1:8787}"
ROOT="${2:-0}"
REL="${3:-}"
MAX_SEC="${4:-120}"

if [[ -z "$REL" ]]; then
  echo "Usage: $0 <baseUrl> <root> <relativePath> [maxSec]" >&2
  exit 2
fi

enc_rel="$(python3 -c 'import urllib.parse,sys; print(urllib.parse.quote(sys.argv[1]))' "$REL")"

check_url() {
  local label="$1"
  local url="$2"
  local t0
  t0="$(date +%s)"
  echo "[verify-cast] $label"
  echo "  $url"
  while true; do
    local code
    code="$(curl -sS -o /dev/null -w '%{http_code}' -r 0-0 "$url" || true)"
    if [[ "$code" == "200" || "$code" == "206" ]]; then
      echo "[verify-cast] OK HTTP $code in $(( $(date +%s) - t0 ))s"
      return 0
    fi
    if (( $(date +%s) - t0 > MAX_SEC )); then
      echo "[verify-cast] FAIL HTTP $code after ${MAX_SEC}s" >&2
      return 1
    fi
    sleep 2
  done
}

echo "[verify-cast] diag"
curl -fsS "$BASE/api/cast/diag" | python3 -m json.tool | head -40

PROG="$BASE/api/library/file?root=$ROOT&path=$enc_rel&cast=1&remux=1"
check_url "progressive cast remux" "$PROG"

REMUX_HEVC="${5:-}"
if [[ -n "$REMUX_HEVC" ]]; then
  enc_hevc="$(python3 -c 'import urllib.parse,sys; print(urllib.parse.quote(sys.argv[1]))' "$REMUX_HEVC")"
  HEVC_URL="$BASE/api/library/file?root=$ROOT&path=$enc_hevc&cast=1&remux=1"
  check_url "HEVC cast remux" "$HEVC_URL"
fi

echo "[verify-cast] done"
