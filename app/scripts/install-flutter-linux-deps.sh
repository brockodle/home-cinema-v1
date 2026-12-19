#!/usr/bin/env bash
# Debian/Ubuntu: native libraries and build tools for desktop-flutter on Linux.
# Run from repo root; you will be prompted for sudo.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"

if [[ "$(uname -s)" != "Linux" ]]; then
  echo "This script targets Linux (Debian/Ubuntu)."
  exit 0
fi

if ! command -v apt-get >/dev/null 2>&1; then
  echo "apt-get not found. Install these packages for your distro:" >&2
  echo "  ninja-build cmake pkg-config build-essential clang lld" >&2
  echo "  libmpv-dev libepoxy-dev libvlc-dev libsecret-1-dev" >&2
  exit 1
fi

echo "==> Linux (apt): Flutter desktop build dependencies"
sudo apt-get update -qq
sudo apt-get install -y \
  ninja-build \
  build-essential \
  clang \
  lld \
  cmake \
  pkg-config \
  libmpv-dev \
  libepoxy-dev \
  libvlc-dev \
  libsecret-1-dev

bash "$ROOT/scripts/check-flutter-linux-deps.sh"
echo ""
echo "Done. Retry: npm run desktop:native"
echo "         npm run package:linux:desktop"
