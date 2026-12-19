#!/usr/bin/env bash
# Verify Flutter Linux build deps; on Debian/Ubuntu install missing packages via apt.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"

[[ "$(uname -s)" == "Linux" ]] || exit 0

if bash "$ROOT/scripts/check-flutter-linux-deps.sh"; then
  exit 0
fi

if ! command -v apt-get >/dev/null 2>&1; then
  exit 1
fi

echo "==> Installing missing Flutter Linux build dependencies (sudo)…"
bash "$ROOT/scripts/install-flutter-linux-deps.sh"
