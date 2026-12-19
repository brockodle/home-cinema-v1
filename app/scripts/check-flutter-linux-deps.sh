#!/usr/bin/env bash
# pkg-config packages and build tools required for desktop-flutter on Linux.
set -euo pipefail

[[ "$(uname -s)" == "Linux" ]] || exit 0

_flutter_clang_native_assets_ok() {
  local _clang_pp _clang_dir
  _clang_pp="$(command -v clang++ || return 1)"
  _clang_dir="$(dirname "$(readlink -f "$_clang_pp")")"
  [[ -x "$_clang_dir/clang" || -x "$_clang_dir/clang++" ]] || return 1
  [[ -x "$_clang_dir/llvm-ar" || -x "$_clang_dir/ar" ]] || return 1
  [[ -x "$_clang_dir/ld.lld" || -x "$_clang_dir/ld" ]] || return 1
}

_tool_missing=()
command -v ninja >/dev/null 2>&1 || _tool_missing+=(ninja-build)
command -v cmake >/dev/null 2>&1 || _tool_missing+=(cmake)
command -v pkg-config >/dev/null 2>&1 || _tool_missing+=(pkg-config)
command -v clang++ >/dev/null 2>&1 || _tool_missing+=(clang)
if command -v clang++ >/dev/null 2>&1 && ! _flutter_clang_native_assets_ok; then
  _tool_missing+=(lld)
fi
if ! command -v g++ >/dev/null 2>&1 && ! command -v clang++ >/dev/null 2>&1; then
  _tool_missing+=(build-essential)
fi
if [[ ${#_tool_missing[@]} -gt 0 ]]; then
  echo "Flutter desktop: missing build tools: ${_tool_missing[*]}" >&2
  echo "  sudo apt install ${_tool_missing[*]}" >&2
  echo "  or: npm run setup:flutter-linux" >&2
  exit 1
fi

_missing=()
pkg-config --exists mpv || _missing+=(libmpv-dev)
pkg-config --exists epoxy || _missing+=(libepoxy-dev)
pkg-config --exists libvlc || _missing+=(libvlc-dev)
pkg-config --exists libsecret-1 || _missing+=(libsecret-1-dev)

if [[ ${#_missing[@]} -eq 0 ]]; then
  exit 0
fi

echo "Flutter desktop: missing build packages: ${_missing[*]}" >&2
echo "  sudo apt install ${_missing[*]}" >&2
echo "  or: npm run setup:flutter-linux" >&2
exit 1
