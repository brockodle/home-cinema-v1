#!/usr/bin/env bash
# Real-world Chromecast cast E2E — mimics desktop "Play on TV" (discover → cast/play → playback).
#
# Unlike curl-only HLS checks, this script:
#   - POSTs /api/cast/play with remux=true (MKV path)
#   - Waits for transcode + launch + positionSec to advance (real playback)
#   - Audits server logs for EPIPE, uncaughtException, CAST_INIT_TIMEOUT, cast_hls_failed
#
# Usage:
#   HOMECINEMA_BASE_URL=http://nas.example:8787 \
#   CAST_DEVICE_NAME="Power Crystal" \
#   CAST_TEST_PATH="Futurama/Season 1/S01e01.mkv" \
#   CAST_TEST_ROOT=6 \
#   NAS_SSH_PASSWORD='…' \
#   bash scripts/verify-cast-e2e.sh
#
# Optional: CAST_VERIFY_SSH=user@host (default USER@nas.example)
#           CAST_TRANSCODE_TIMEOUT_SEC=120  CAST_LAUNCH_TIMEOUT_SEC=90
#           CAST_PLAYBACK_TIMEOUT_SEC=180   CAST_MIN_POSITION_SEC=5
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

BASE="${HOMECINEMA_BASE_URL:-http://nas.example:8787}"
BASE="${BASE%/}"
PUBLIC_BASE="${CAST_PLAYBACK_BASE_URL:-https://cinema.example.com}"
PUBLIC_BASE="${PUBLIC_BASE%/}"

DEVICE_NAME="${CAST_DEVICE_NAME:-Power Crystal}"
TEST_PATH="${CAST_TEST_PATH:-Futurama/Season 1/S01e01.mkv}"
TEST_ROOT="${CAST_TEST_ROOT:-6}"

TRANSCODE_TIMEOUT="${CAST_TRANSCODE_TIMEOUT_SEC:-120}"
LAUNCH_TIMEOUT="${CAST_LAUNCH_TIMEOUT_SEC:-90}"
PLAYBACK_TIMEOUT="${CAST_PLAYBACK_TIMEOUT_SEC:-180}"
MIN_POSITION="${CAST_MIN_POSITION_SEC:-5}"
RESUME_SEC="${CAST_TEST_RESUME_SEC:-300}"

NAS_SSH="${CAST_VERIFY_SSH:-USER@nas.example}"
DOCKER_CONTAINER="${CAST_VERIFY_DOCKER:-home_cinema_server}"

START_ISO="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
FAILURES=()

fail() {
  FAILURES+=("$1")
  echo "FAIL: $1" >&2
}

ssh_logs() {
  if [[ -z "${NAS_SSH_PASSWORD:-}" ]] && ! ssh -o BatchMode=yes -o ConnectTimeout=5 "$NAS_SSH" true 2>/dev/null; then
    echo "(skip server log audit — set NAS_SSH_PASSWORD or SSH keys)" >&2
    return 0
  fi
  local cmd="docker logs $DOCKER_CONTAINER --since 5m 2>&1"
  if [[ -n "${NAS_SSH_PASSWORD:-}" ]] && command -v sshpass >/dev/null 2>&1; then
    sshpass -p "${NAS_SSH_PASSWORD}" ssh -o ConnectTimeout=15 "$NAS_SSH" "$cmd"
  else
    ssh -o ConnectTimeout=15 "$NAS_SSH" "$cmd"
  fi
}

poll_session() {
  curl -fsS "$BASE/api/cast/session"
}

echo "== Cast E2E (real-world) against $BASE =="
echo "   device=$DEVICE_NAME path=$TEST_PATH root=$TEST_ROOT"
echo "   timeouts: transcode=${TRANSCODE_TIMEOUT}s launch=${LAUNCH_TIMEOUT}s playback=${PLAYBACK_TIMEOUT}s min_pos=${MIN_POSITION}s"
echo "   started=$START_ISO"
echo ""

echo "== Preflight =="
curl -fsS "$BASE/api/health" | python3 -c "import json,sys; d=json.load(sys.stdin); assert d.get('ok'), d"
curl -fsS "$BASE/api/cast/config" | python3 -c "import json,sys; d=json.load(sys.stdin); assert d.get('enabled'), 'cast not enabled'"

DEVICE_ID="$(
  curl -fsS "$BASE/api/cast/devices?refresh=1" | python3 -c "
import json,sys
name=sys.argv[1]
d=json.load(sys.stdin)
ids=[x['id'] for x in d.get('devices',[]) if x.get('name')==name]
if not ids: raise SystemExit(f'device not found: {name}')
print(ids[0])
" "$DEVICE_NAME"
)"
echo "deviceId=$DEVICE_ID"

echo ""
echo "== Clear stale session =="
curl -fsS -X DELETE "$BASE/api/cast/session" >/dev/null 2>&1 || true

echo ""
echo "== POST /api/cast/play (desktop-equivalent) =="
CAST_JSON="$(
  python3 -c "
import json,sys
print(json.dumps({
  'deviceId': sys.argv[1],
  'root': int(sys.argv[2]),
  'path': sys.argv[3],
  'title': 'Cast E2E',
  'remux': True,
}))
" "$DEVICE_ID" "$TEST_ROOT" "$TEST_PATH"
)"
PLAY_RESP="$(curl -fsS -X POST "$BASE/api/cast/play" \
  -H 'Content-Type: application/json' \
  -d "$CAST_JSON")"
SESSION_ID="$(echo "$PLAY_RESP" | python3 -c "import json,sys; print(json.load(sys.stdin)['session']['sessionId'])")"
echo "sessionId=$SESSION_ID"

echo ""
echo "== Wait for transcodeState=ready (≤${TRANSCODE_TIMEOUT}s) =="
TRANSCODE_OK=0
for ((i=1; i<=TRANSCODE_TIMEOUT; i+=2)); do
  S="$(poll_session)"
  TS="$(echo "$S" | python3 -c "import json,sys; print(json.load(sys.stdin)['session']['transcodeState'])")"
  ERR="$(echo "$S" | python3 -c "import json,sys; print(json.load(sys.stdin)['session']['errorMessage'])")"
  echo "  [${i}s] transcode=$TS err=$ERR"
  if [[ "$TS" == "error" ]]; then
    fail "transcodeState=error: $ERR"
    break
  fi
  if [[ "$ERR" != "None" && -n "$ERR" ]]; then
  if [[ "$ERR" == *cast_hls* || "$ERR" == *transcode* ]]; then
    fail "transcode error during prepare: $ERR"
    break
  fi
  fi
  if [[ "$TS" == "ready" ]]; then
    TRANSCODE_OK=1
    break
  fi
  sleep 2
done
[[ "$TRANSCODE_OK" -eq 1 ]] || fail "transcodeState not ready within ${TRANSCODE_TIMEOUT}s"

echo ""
echo "== Wait for launch (≤${LAUNCH_TIMEOUT}s) — session playing or server launch log =="
LAUNCH_OK=0
for ((i=1; i<=LAUNCH_TIMEOUT; i+=3)); do
  S="$(poll_session)"
  STATE="$(echo "$S" | python3 -c "
import json,sys
d=json.load(sys.stdin)
s=d.get('session')
print(s.get('state') if s else 'none')
")"
  if [[ "$STATE" == "playing" || "$STATE" == "paused" ]]; then
    LAUNCH_OK=1
    echo "  [${i}s] session state=$STATE (launch ok)"
    break
  fi
  LOGS="$(ssh_logs | tail -80)"
  if echo "$LOGS" | grep -q "cast launched on $DEVICE_NAME"; then
    LAUNCH_OK=1
    echo "$LOGS" | grep "cast launched on $DEVICE_NAME" | tail -1
    break
  fi
  if echo "$LOGS" | grep -q "CAST_DMR_FIRST: launching Default Media Receiver"; then
    LAUNCH_OK=1
    echo "$LOGS" | grep "CAST_DMR_FIRST: launching Default Media Receiver" | tail -1
    break
  fi
  if echo "$LOGS" | grep -q "trying Default Media Receiver"; then
    echo "$LOGS" | grep -E "CAF receiver launch failed|trying Default Media Receiver" | tail -2
  fi
  S="$(poll_session)"
  ERR="$(echo "$S" | python3 -c "
import json,sys
d=json.load(sys.stdin)
s=d.get('session')
print(s.get('errorMessage') if s else 'None')
")"
  if [[ "$ERR" != "None" && -n "$ERR" ]]; then
    echo "  [${i}s] session error=$ERR state=$STATE"
  elif [[ "$STATE" != "none" ]]; then
    echo "  [${i}s] state=$STATE"
  fi
  if [[ "$ERR" == *"CAST_INIT_TIMEOUT"* && "$LAUNCH_OK" -eq 0 ]]; then
    if ! echo "$LOGS" | grep -q "trying Default Media Receiver"; then
      echo "  [${i}s] CAST_INIT_TIMEOUT seen, waiting for fallback…"
    fi
  fi
  sleep 3
done
if [[ "$LAUNCH_OK" -eq 0 ]]; then
  S="$(poll_session)"
  STATE="$(echo "$S" | python3 -c "
import json,sys
d=json.load(sys.stdin)
s=d.get('session')
print(s.get('state') if s else 'none')
")"
  if [[ "$STATE" == "playing" || "$STATE" == "paused" ]]; then
    LAUNCH_OK=1
    echo "  session state=$STATE (launch ok without SSH logs)"
  fi
fi
if [[ "$LAUNCH_OK" -eq 0 ]]; then
  LOGS="$(ssh_logs | tail -40)"
  if echo "$LOGS" | grep -q "cast launch failed on $DEVICE_NAME"; then
    fail "cast launch failed (see server logs); no successful launch line"
  else
    fail "no cast launched log within ${LAUNCH_TIMEOUT}s"
  fi
fi

echo ""
echo "== Wait for playback position ≥${MIN_POSITION}s (≤${PLAYBACK_TIMEOUT}s) =="
PLAYBACK_OK=0
LAST_POS=0
for ((i=1; i<=PLAYBACK_TIMEOUT; i+=3)); do
  S="$(poll_session)"
  POS="$(echo "$S" | python3 -c "
import json,sys
d=json.load(sys.stdin)
s=d.get('session')
print(s.get('positionSec') or 0 if s else 0)
")"
  STATE="$(echo "$S" | python3 -c "
import json,sys
d=json.load(sys.stdin)
s=d.get('session')
print(s.get('state') if s else 'none')
")"
  ERR="$(echo "$S" | python3 -c "
import json,sys
d=json.load(sys.stdin)
s=d.get('session')
print(s.get('errorMessage') if s else 'None')
")"
  if [[ "$STATE" == "ended" ]]; then
    echo "  playback ended (no queue); position sync verified during watch"
    PLAYBACK_OK=1
    LAST_POS="$POS"
    break
  fi
  if [[ "$STATE" == "none" ]]; then
    echo "  [${i}s] session cleared"
    break
  fi
  echo "  [${i}s] state=$STATE pos=$POS err=$ERR"
  if [[ "$ERR" != "None" && -n "$ERR" ]]; then
    fail "session error during playback wait: $ERR"
    break
  fi
  if python3 -c "import sys; sys.exit(0 if float(sys.argv[1])>=float(sys.argv[2]) else 1)" "$POS" "$MIN_POSITION"; then
    PLAYBACK_OK=1
    LAST_POS="$POS"
    break
  fi
  sleep 3
done
[[ "$PLAYBACK_OK" -eq 1 ]] || fail "positionSec did not reach ${MIN_POSITION} within ${PLAYBACK_TIMEOUT}s (last pos=$LAST_POS)"

echo ""
echo "== Stop session before resume cast test =="
curl -fsS -X DELETE "$BASE/api/cast/session" >/dev/null 2>&1 || true
sleep 2

echo ""
echo "== POST /api/cast/play with resumeSec=${RESUME_SEC} (Continue Watching) =="
RESUME_JSON="$(
  python3 -c "
import json,sys
print(json.dumps({
  'deviceId': sys.argv[1],
  'root': int(sys.argv[2]),
  'path': sys.argv[3],
  'title': 'Cast E2E Resume',
  'remux': True,
  'resumeSec': float(sys.argv[4]),
}))
" "$DEVICE_ID" "$TEST_ROOT" "$TEST_PATH" "$RESUME_SEC"
)"
RESUME_RESP="$(curl -fsS -X POST "$BASE/api/cast/play" \
  -H 'Content-Type: application/json' \
  -d "$RESUME_JSON")"
RESUME_SESSION_ID="$(echo "$RESUME_RESP" | python3 -c "import json,sys; print(json.load(sys.stdin)['session']['sessionId'])")"
echo "resumeSessionId=$RESUME_SESSION_ID"

RESUME_TRANSCODE_OK=0
for ((i=1; i<=TRANSCODE_TIMEOUT; i+=2)); do
  S="$(poll_session)"
  TS="$(echo "$S" | python3 -c "import json,sys; print(json.load(sys.stdin)['session']['transcodeState'])")"
  ERR="$(echo "$S" | python3 -c "import json,sys; print(json.load(sys.stdin)['session']['errorMessage'])")"
  echo "  [resume ${i}s] transcode=$TS err=$ERR"
  if [[ "$TS" == "error" ]]; then
    fail "resume cast transcodeState=error: $ERR"
    break
  fi
  if [[ "$ERR" == cast_hls_not_ready || "$ERR" == cast_hls_aborted ]]; then
    fail "resume cast failed during prepare: $ERR"
    break
  fi
  if [[ "$TS" == "ready" ]]; then
    RESUME_TRANSCODE_OK=1
    break
  fi
  sleep 2
done
[[ "$RESUME_TRANSCODE_OK" -eq 1 ]] || fail "resume cast transcodeState not ready within ${TRANSCODE_TIMEOUT}s"

RESUME_LAUNCH_OK=0
for ((i=1; i<=LAUNCH_TIMEOUT; i+=3)); do
  S="$(poll_session)"
  STATE="$(echo "$S" | python3 -c "
import json,sys
d=json.load(sys.stdin)
s=d.get('session')
print(s.get('state') if s else 'none')
")"
  if [[ "$STATE" == "playing" || "$STATE" == "paused" ]]; then
    RESUME_LAUNCH_OK=1
    echo "  [resume ${i}s] session state=$STATE (launch ok)"
    break
  fi
  LOGS="$(ssh_logs | tail -80)"
  if echo "$LOGS" | grep -q "cast launched on $DEVICE_NAME"; then
    RESUME_LAUNCH_OK=1
    echo "$LOGS" | grep "cast launched on $DEVICE_NAME" | tail -1
    break
  fi
  sleep 3
done
[[ "$RESUME_LAUNCH_OK" -eq 1 ]] || fail "resume cast did not launch within ${LAUNCH_TIMEOUT}s"

LOGS="$(ssh_logs | tail -120)"
if echo "$LOGS" | grep -q "cast hls resume session=${RESUME_SESSION_ID}"; then
  echo "  resume input log ok"
else
  fail "missing cast hls resume log for session ${RESUME_SESSION_ID}"
fi
if echo "$LOGS" | grep "cast remux request" | grep -q "startSec="; then
  fail "resume cast used blocking cast remux HTTP (startSec in remux request)"
fi

RESUME_MIN_POS="$(python3 -c "import sys; print(float(sys.argv[1]) + 2)" "$RESUME_SEC")"
RESUME_PLAYBACK_OK=0
for ((i=1; i<=PLAYBACK_TIMEOUT; i+=3)); do
  S="$(poll_session)"
  POS="$(echo "$S" | python3 -c "
import json,sys
d=json.load(sys.stdin)
s=d.get('session')
print(s.get('positionSec') or 0 if s else 0)
")"
  ERR="$(echo "$S" | python3 -c "
import json,sys
d=json.load(sys.stdin)
s=d.get('session')
print(s.get('errorMessage') if s else 'None')
")"
  echo "  [resume playback ${i}s] pos=$POS err=$ERR"
  if [[ "$ERR" == cast_hls_not_ready || "$ERR" == cast_hls_aborted ]]; then
    fail "resume cast error during playback: $ERR"
    break
  fi
  if python3 -c "import sys; sys.exit(0 if float(sys.argv[1])>=float(sys.argv[2]) else 1)" "$POS" "$RESUME_MIN_POS"; then
    RESUME_PLAYBACK_OK=1
    LAST_POS="$POS"
    break
  fi
  sleep 3
done
[[ "$RESUME_PLAYBACK_OK" -eq 1 ]] || fail "resume cast positionSec did not reach ${RESUME_MIN_POS} (last pos=$POS)"

SESSION_ID="$RESUME_SESSION_ID"

echo ""
echo "== HLS delivery (public URL) =="
HLS_MASTER="$PUBLIC_BASE/api/library/cast/hls/$SESSION_ID/master.m3u8"
HDRS="$(curl -fsSI "$HLS_MASTER")"
echo "$HDRS" | grep -qi 'access-control-allow-origin' || fail "HLS master missing CORS"
SEG="$(curl -fsS "$HLS_MASTER" | awk '!/^#/ && NF{print; exit}')"
if [[ -z "$SEG" ]]; then
  fail "HLS playlist has no segment line"
else
  SEG_URL="$PUBLIC_BASE/api/library/cast/hls/$SESSION_ID/$SEG"
  CODE="$(curl -sSI -H 'Range: bytes=0-1023' "$SEG_URL" | awk '/^HTTP/{print $2; exit}')"
  [[ "$CODE" == "206" || "$CODE" == "200" ]] || fail "HLS segment Range probe returned HTTP $CODE (expected 206 or 200)"
  echo "  segment $SEG → HTTP $CODE"
fi

echo ""
echo "== Server log audit (since test start) =="
LOGS="$(ssh_logs)"
if echo "$LOGS" | grep -q 'uncaughtException'; then
  echo "$LOGS" | grep 'uncaughtException' | tail -3
  fail "uncaughtException in server logs during cast"
fi
if echo "$LOGS" | grep 'write EPIPE' >/dev/null 2>&1 || echo "$LOGS" | grep -q 'code: .EPIPE'; then
  echo "$LOGS" | grep -E 'EPIPE|write EPIPE' | tail -3
  fail "EPIPE in server logs during cast"
fi
if echo "$LOGS" | grep -q 'cast_hls_failed:unknown'; then
  echo "$LOGS" | grep 'cast_hls_failed' | tail -5
  fail "cast_hls_failed in server logs"
fi
if echo "$LOGS" | grep "cast launch failed on $DEVICE_NAME" | grep -q 'CAST_INIT_TIMEOUT'; then
  if ! echo "$LOGS" | grep -q 'trying Default Media Receiver'; then
    fail "CAST_INIT_TIMEOUT without Default Media Receiver fallback"
  fi
fi

echo ""
if ((${#FAILURES[@]} > 0)); then
  echo "== CAST E2E FAILED (${#FAILURES[@]} check(s)) =="
  printf ' - %s\n' "${FAILURES[@]}"
  exit 1
fi

echo "== CAST E2E PASSED =="
echo "   session=$SESSION_ID position=${LAST_POS}s"
exit 0
