#!/usr/bin/env bash
# dart_vlc must pass Dart commandlineArguments (not drop them). Music Dart opts
# into --codec=avcodec; the native patch must NOT force it on video players.
# Video/music Dart must not pass --audio-filter/--aout.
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

HOST="${LIBRARY_SSH_HOST:-${SSH_LIBRARY_HOST:-nas.example}}"
USER="${LIBRARY_SSH_USER:-${SSH_LIBRARY_USER:-${SMB_USERNAME:-}}}"
RELPATH="${HOMECINEMA_VLC_AUDIO_RELPATH:-mnt/showtime2/TV Shows/Star Trek The Next Generation/Season 3/S03E18.mkv}"
MRL="${HOMECINEMA_VLC_AUDIO_MRL:-}"
if [[ -z "$MRL" ]]; then
  if [[ -z "$USER" ]]; then
    echo "[verify:desktop-vlc-audio] FAIL: set LIBRARY_SSH_USER or HOMECINEMA_VLC_AUDIO_MRL" >&2
    exit 1
  fi
  MRL="sftp://${USER}@${HOST}/${RELPATH}"
fi

echo "[verify:desktop-vlc-audio] mrl=${MRL%%@*}@…"

if ! command -v cvlc >/dev/null 2>&1; then
  echo "[verify:desktop-vlc-audio] FAIL: cvlc not on PATH" >&2
  exit 1
fi

bash "$ROOT/scripts/patch-flutter-linux-plugins.sh"

PATCHED=0
while IFS= read -r -d '' api_cc; do
  if grep -q 'HOMECINEMA: pass commandlineArguments into libvlc_new' "$api_cc" &&
     grep -q 'std::make_unique<Player>(args)' "$api_cc" &&
     ! grep -q 'args.emplace_back("--codec=avcodec")' "$api_cc"; then
    PATCHED=1
    echo "[verify:desktop-vlc-audio] dart_vlc argv pass-through OK ($api_cc)"
    break
  fi
done < <(find "${PUB_CACHE:-$HOME/.pub-cache}/hosted/pub.dev" -path '*/dart_vlc-*/core/api/api.cc' -print0 2>/dev/null)

if [[ "$PATCHED" -ne 1 ]]; then
  echo "[verify:desktop-vlc-audio] FAIL: dart_vlc must pass argv without forcing --codec=avcodec" >&2
  exit 1
fi

if grep -E -- '--audio-filter=|--aout=|--no-avcodec-dr|--stereo-mode=' \
  "$ROOT/desktop-flutter/lib/playback/player_vlc_pane.dart" \
  "$ROOT/desktop-flutter/lib/playback/music_playback_controller.dart"; then
  echo "[verify:desktop-vlc-audio] FAIL: video/music must not pass filter/aout/hw flags" >&2
  exit 1
fi
if ! grep -q -- '--codec=avcodec' "$ROOT/desktop-flutter/lib/playback/vlc_audio_track.dart"; then
  echo "[verify:desktop-vlc-audio] FAIL: Dart PCM argv missing --codec=avcodec" >&2
  exit 1
fi
if grep -E 'vlcForcePcmDecodeArgv|'\''--codec=avcodec'\''' \
  "$ROOT/desktop-flutter/lib/playback/player_vlc_pane.dart"; then
  echo "[verify:desktop-vlc-audio] FAIL: video pane must not opt into --codec=avcodec" >&2
  exit 1
fi
echo "[verify:desktop-vlc-audio] Dart PCM-only flags OK (music only)"

LOG=$(mktemp)
cleanup() { rm -f "$LOG"; }
trap cleanup EXIT

START_S=$(date +%s)
set +e
timeout 20 cvlc -I dummy --play-and-exit --run-time=6 --vout=dummy --ignore-config \
  --codec=avcodec \
  "$MRL" >"$LOG" 2>&1
RC=$?
set -e
ELAPSED=$(( $(date +%s) - START_S ))

if grep -q 'unknown option' "$LOG"; then
  echo "[verify:desktop-vlc-audio] FAIL: unknown VLC option" >&2
  cat "$LOG" >&2
  exit 1
fi
if grep -q 'digital pass-through' "$LOG"; then
  echo "[verify:desktop-vlc-audio] FAIL: --codec=avcodec still tried Pulse passthrough" >&2
  cat "$LOG" >&2
  exit 1
fi
if [[ "$RC" -eq 124 ]]; then
  echo "[verify:desktop-vlc-audio] FAIL: cvlc timed out" >&2
  cat "$LOG" >&2
  exit 1
fi
if [[ "$ELAPSED" -lt 4 ]]; then
  echo "[verify:desktop-vlc-audio] FAIL: cvlc returned in ${ELAPSED}s" >&2
  cat "$LOG" >&2
  exit 1
fi

echo "[verify:desktop-vlc-audio] cvlc PCM playback OK (exit=$RC, ${ELAPSED}s)"
echo "[verify:desktop-vlc-audio] OK"
