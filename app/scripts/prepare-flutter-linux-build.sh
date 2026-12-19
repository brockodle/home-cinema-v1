#!/usr/bin/env bash
# Patches Flutter + media_kit for Linux desktop builds; reconfigure cmake when CMakeLists changes.
set -euo pipefail

FLUTTER="${1:?usage: prepare-flutter-linux-build.sh /path/to/flutter}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

[[ "$(uname -s)" == "Linux" ]] || exit 0

_fr="$(cd "$(dirname "$FLUTTER")/.." && pwd)"
bash "$ROOT/scripts/patch-flutter-linux-cmake.sh" "$_fr"
bash "$ROOT/scripts/patch-media-kit-video-linux.sh"

_cmake="$ROOT/desktop-flutter/linux/CMakeLists.txt"
[[ -f "$_cmake" ]] || exit 0

_needs_clean=0
while IFS= read -r -d '' _cache; do
  if [[ "$_cmake" -nt "$_cache" ]]; then
    _needs_clean=1
    break
  fi
done < <(find "$ROOT/desktop-flutter/build/linux" -name CMakeCache.txt -print0 2>/dev/null || true)

if [[ "$_needs_clean" -eq 1 ]]; then
  echo "==> linux/CMakeLists.txt changed — flutter clean (refresh compile flags)"
  (cd "$ROOT/desktop-flutter" && "$FLUTTER" clean)
fi
