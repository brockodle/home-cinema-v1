#!/usr/bin/env bash
# media_kit_video uses gint64 width = NULL in C++ defaults; g++ errors with -Werror.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
_changed=0

_patch_header() {
  local f="$1"
  [[ -f "$f" ]] || return 0
  if ! grep -q 'gint64 width = NULL' "$f" 2>/dev/null; then
    return 0
  fi
  sed -i \
    -e 's/gint64 width = NULL/gint64 width = 0/g' \
    -e 's/gint64 height = NULL/gint64 height = 0/g' \
    "$f"
  echo "Patched $f (gint64 NULL defaults -> 0)"
  _changed=1
}

_search_roots=(
  "$ROOT/desktop-flutter"
  "${PUB_CACHE:-$HOME/.pub-cache}"
)

while IFS= read -r -d '' f; do
  _patch_header "$f"
done < <(
  for d in "${_search_roots[@]}"; do
    [[ -d "$d" ]] || continue
    find -L "$d" -type f -path '*/media_kit_video/linux/include/media_kit_video/video_output.h' -print0 2>/dev/null || true
  done
)

if [[ "$_changed" -eq 0 ]]; then
  echo "patch-media-kit-video-linux: video_output.h not found or already patched"
fi
