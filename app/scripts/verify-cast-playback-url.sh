#!/usr/bin/env bash
# Probe a Home Cinema HTTP playback URL for Chromecast compatibility.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
if [[ -f "$ROOT/.env" ]]; then
  set +u
  set -a
  # shellcheck disable=SC1091
  source "$ROOT/.env"
  set +a
  set -u
fi

REL="${1:-}"
if [[ -z "$REL" ]]; then
  echo "Usage: $0 <catalog-relative-path>" >&2
  echo "Example: $0 'TV Shows/Futurama/Season 6/S06E06.mkv'" >&2
  exit 1
fi

BASE="${CAST_PLAYBACK_BASE_URL:-${PUBLIC_APP_URL:-${HOMECINEMA_BASE_URL:-http://nas.example:8787}}}"
# Allow explicit override when .env points at loopback but NAS is on LAN.
if [[ -n "${CAST_VERIFY_BASE_URL:-}" ]]; then
  BASE="${CAST_VERIFY_BASE_URL%/}"
fi
ROOT_ID="${2:-0}"

ENC_PATH="$(python3 -c "import urllib.parse,sys; print(urllib.parse.quote(sys.argv[1]))" "$REL")"
URL="${BASE}/api/library/file?root=${ROOT_ID}&path=${ENC_PATH}&remux=1"

echo "Cast playback base: $BASE"
echo "Probe URL: $URL"
echo

echo "== Health =="
curl -fsS "${BASE}/api/health" | python3 -m json.tool 2>/dev/null | head -20 || curl -fsS "${BASE}/api/health" | head -c 500
echo
echo

echo "== Cast config =="
curl -fsS "${BASE}/api/cast/config" | python3 -m json.tool 2>/dev/null || curl -fsS "${BASE}/api/cast/config"
echo

echo "== Range probe (first byte) =="
curl -fsSI -H "Range: bytes=0-0" "$URL" | sed -n '1,12p'
echo

echo "If you see HTTP/1.1 206 or 200 with Content-Type video/mp4, Chromecast can likely reach this stream."
echo "Open the custom web receiver on your TV browser: ${BASE}/cast-receiver/"
