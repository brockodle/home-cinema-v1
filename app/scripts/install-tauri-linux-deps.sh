#!/usr/bin/env bash
# Debian/Ubuntu: WebKitGTK + JavaScriptCore (javascriptcoregtk-4.1) for Tauri on Linux.
# Run from repo root; you will be prompted for sudo.
set -euo pipefail

if [[ "$(uname -s)" != "Linux" ]]; then
  echo "This script targets Linux (Debian/Ubuntu). See https://v2.tauri.app/start/prerequisites/"
  exit 1
fi

if ! command -v apt-get >/dev/null 2>&1; then
  echo "apt-get not found. Install Tauri deps for your distro:"
  echo "https://v2.tauri.app/start/prerequisites/#linux"
  exit 1
fi

sudo apt-get update
sudo apt-get install -y \
  libwebkit2gtk-4.1-dev \
  libsoup-3.0-dev \
  build-essential \
  curl \
  wget \
  file \
  libxdo-dev \
  libssl-dev \
  libayatana-appindicator3-dev \
  librsvg2-dev \
  pkg-config

echo ""
echo "Done. Retry: npm run dev   (terminal 1)"
echo "         npm run desktop (terminal 2, after cargo is on PATH)"
