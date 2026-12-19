#!/usr/bin/env bash
# Run the Flutter native desktop client (embedded libVLC Soft Stack + SFTP by default).
# Optional Soft Stack GPU: HOMECINEMA_PLAYER_ENGINE=mpv + HOMECINEMA_DIRECT_MOUNT_ROOT.
# Requires Flutter SDK on PATH. API runs on the NAS; see HOMECINEMA_BASE_URL in `.env`.
set -euo pipefail

# If CXX/CC point at a missing compiler (common: CXX=clang++ without LLVM installed),
# CMake fails. Drop them so CMake picks the default (usually g++ from build-essential).
_compiler_usable() {
  local c="${1:-}"
  [[ -n "$c" ]] || return 1
  if [[ "$c" == */* ]]; then
    [[ -x "$c" ]]
  else
    command -v "$c" >/dev/null 2>&1
  fi
}
if [[ -n "${CXX:-}" ]] && ! _compiler_usable "$CXX"; then
  unset CXX
fi
if [[ -n "${CC:-}" ]] && ! _compiler_usable "$CC"; then
  unset CC
fi

ROOT="$(cd "$(dirname "$0")/.." && pwd)"

# libVLC in the Flutter app does not read Node's SMB pool; for `smb://` playback it
# needs SMB credentials in the environment (`--smb-user` / `--smb-pwd`). Map repo
# `.env` into those when unset so the desktop build matches server credentials.
if [[ -f "$ROOT/.env" ]]; then
  # Repo `.env` values often contain `$` (passwords). `set -u` makes `$foo` an error
  # when `foo` is unset; disable nounset only while sourcing.
  set +u
  set -a
  # shellcheck disable=SC1091
  source "$ROOT/.env"
  set +a
  set -u
fi
# Match server auth: password-only-in-file; resolve relative paths from repo root.
_pwfile="${LIBRARY_SSH_PASSWORD_FILE:-${SSH_LIBRARY_PASSWORD_FILE:-${SMB_PASSWORD_FILE:-}}}"
if [[ -z "${LIBRARY_SSH_PASSWORD:-}${SSH_LIBRARY_PASSWORD:-}${SMB_PASSWORD:-}" && -n "$_pwfile" ]]; then
  [[ "$_pwfile" == /* ]] || _pwfile="$ROOT/$_pwfile"
  if [[ -f "$_pwfile" ]]; then
    _pw="$(tr -d '\r\n' <"$_pwfile")"
    export LIBRARY_SSH_PASSWORD="${LIBRARY_SSH_PASSWORD:-$_pw}"
    export SSH_LIBRARY_PASSWORD="${SSH_LIBRARY_PASSWORD:-$_pw}"
    export SMB_PASSWORD="${SMB_PASSWORD:-$_pw}"
  fi
fi
# Backfill VLC env when unset *or empty* (`.env` may set `HOMECINEMA_VLC_SMB_USER=`).
_vlc_user="${LIBRARY_SSH_USER:-${SSH_LIBRARY_USER:-${SMB_USERNAME:-}}}"
_vlc_pass="${LIBRARY_SSH_PASSWORD:-${SSH_LIBRARY_PASSWORD:-${SMB_PASSWORD:-}}}"
if [[ -z "${HOMECINEMA_VLC_SMB_USER:-}" ]]; then
  export HOMECINEMA_VLC_SMB_USER="$_vlc_user"
fi
if [[ -z "${HOMECINEMA_VLC_SMB_PASSWORD:-}" ]]; then
  export HOMECINEMA_VLC_SMB_PASSWORD="$_vlc_pass"
fi
if [[ -z "${HOMECINEMA_VLC_SMB_DOMAIN:-}" && -n "${SMB_DOMAIN+x}" ]]; then
  export HOMECINEMA_VLC_SMB_DOMAIN="$SMB_DOMAIN"
fi

# Default API to NAS server when unset (override in .env or HOMECINEMA_BASE_URL).
: "${HOMECINEMA_BASE_URL:=http://nas.example:8787}"
export HOMECINEMA_BASE_URL
: "${HOMECINEMA_VLC_HTTP_BASE_URL:=$HOMECINEMA_BASE_URL}"
export HOMECINEMA_VLC_HTTP_BASE_URL

cd "$ROOT/desktop-flutter"

# shellcheck disable=SC1091
source "$ROOT/scripts/flutter-sdk.sh"

# Mixing snap/global Flutter with the pinned SDK breaks hot restart (framework/engine skew).
_pc="$ROOT/desktop-flutter/.dart_tool/package_config.json"
_norm_root="file://$FLUTTER_ROOT"
if [[ -f "$_pc" ]] && ! grep -Fq "\"flutterRoot\": \"$_norm_root\"" "$_pc"; then
  echo "Flutter SDK changed ($FLUTTER_ROOT) — clean + pub get to resync toolchain" >&2
  "$FLUTTER" clean
  "$FLUTTER" pub get
elif [[ ! -f "$_pc" ]]; then
  "$FLUTTER" pub get
fi

if [[ "$FLUTTER" == /snap/* ]]; then
  echo "warning: using snap Flutter; pin SDK at $ROOT/.tools/flutter for reproducible builds" >&2
fi

# gamepads_linux declares cmake 3.20; patch to 3.13 for distro cmake 3.16 (Ubuntu 20.04).
if [[ "$(uname -s)" == "Linux" ]]; then
  if command -v cmake >/dev/null 2>&1; then
    _cmake_ver="$(cmake --version 2>/dev/null | head -1 | grep -oE '[0-9]+\.[0-9]+(\.[0-9]+)?' | head -1 || true)"
    _cmake_major="${_cmake_ver%%.*}"
    _cmake_minor="${_cmake_ver#*.}"
    _cmake_minor="${_cmake_minor%%.*}"
    if [[ -n "$_cmake_major" && -n "$_cmake_minor" ]]; then
      if [[ "$_cmake_major" -lt 3 ]] || { [[ "$_cmake_major" -eq 3 ]] && [[ "$_cmake_minor" -lt 13 ]]; }; then
        echo "Flutter desktop: cmake 3.13+ required (found ${_cmake_ver:-unknown})." >&2
        echo "  sudo apt install cmake   # or Kitware: https://cmake.org/download/" >&2
        exit 1
      fi
    fi
  fi
  bash "$ROOT/scripts/patch-flutter-linux-plugins.sh"
fi

# media_kit_video's Linux CMake links PkgConfig::mpv and PkgConfig::epoxy.
# dart_vlc links the system libVLC (same codecs as the VLC app) for in-app playback.
if [[ "$(uname -s)" == "Linux" ]] && command -v pkg-config >/dev/null 2>&1; then
  _mk_missing=()
  pkg-config --exists mpv || _mk_missing+=(mpv)
  pkg-config --exists epoxy || _mk_missing+=(epoxy)
  pkg-config --exists libvlc || _mk_missing+=(libvlc)
  pkg-config --exists libsecret-1 || _mk_missing+=(libsecret-1)
  if [[ ${#_mk_missing[@]} -gt 0 ]]; then
    echo "Flutter desktop: pkg-config packages missing: ${_mk_missing[*]}" >&2
    echo "media_kit needs libmpv + libepoxy; libVLC (dart_vlc) needs libvlc." >&2
    echo "Immich Photos (flutter_secure_storage) needs libsecret-1." >&2
    echo "On Debian/Ubuntu:" >&2
    echo "  sudo apt install libmpv-dev libepoxy-dev libvlc-dev libsecret-1-dev" >&2
    exit 1
  fi
fi

# Soft Texture on Wayland by default (Flutter-over-video chrome/SRT).
# Soft Stack GPU (opt-in): HOMECINEMA_PLAYER_ENGINE=mpv HOMECINEMA_DIRECT_MOUNT_ROOT=/mnt
# X11 VAAPI gutters are not the Soft Stack path: HOMECINEMA_VLC_X11_SINK=1 GDK_BACKEND=x11
export GDK_BACKEND="${GDK_BACKEND:-wayland}"
export LIBVA_DRIVER_NAME="${LIBVA_DRIVER_NAME:-radeonsi}"
: "${HOMECINEMA_VLC_X11_SINK:=0}"
export HOMECINEMA_VLC_X11_SINK
: "${HOMECINEMA_PLAYER_ENGINE:=vlc}"
export HOMECINEMA_PLAYER_ENGINE
# Optional mount root is read from process env at runtime (no dart-define required).
export HOMECINEMA_DIRECT_MOUNT_ROOT="${HOMECINEMA_DIRECT_MOUNT_ROOT:-}"
export HOMECINEMA_DIRECT_MOUNT_REMOTE_PREFIX="${HOMECINEMA_DIRECT_MOUNT_REMOTE_PREFIX:-}"

exec "$FLUTTER" run -d linux \
  --dart-define=HOMECINEMA_BASE_URL="$HOMECINEMA_BASE_URL" \
  --dart-define=HOMECINEMA_VLC_HTTP_BASE_URL="$HOMECINEMA_VLC_HTTP_BASE_URL" \
  --dart-define=HOMECINEMA_PLAYER_ENGINE="$HOMECINEMA_PLAYER_ENGINE" \
  --dart-define=HOMECINEMA_PLAYBACK_EXTERNAL_VLC=0 \
  --dart-define=HOMECINEMA_VLC_X11_SINK="$HOMECINEMA_VLC_X11_SINK" \
  ${HOMECINEMA_DIRECT_MOUNT_ROOT:+--dart-define=HOMECINEMA_DIRECT_MOUNT_ROOT="$HOMECINEMA_DIRECT_MOUNT_ROOT"} \
  ${HOMECINEMA_DIRECT_MOUNT_REMOTE_PREFIX:+--dart-define=HOMECINEMA_DIRECT_MOUNT_REMOTE_PREFIX="$HOMECINEMA_DIRECT_MOUNT_REMOTE_PREFIX"} \
  ${IMMICH_API_KEY:+--dart-define=IMMICH_API_KEY="$IMMICH_API_KEY"} \
  ${IMMICH_BASE_URL:+--dart-define=IMMICH_BASE_URL="$IMMICH_BASE_URL"} \
  "$@"
