#!/usr/bin/env bash
# Run any flutter command with the repo-pinned SDK (avoids snap/global mismatch).
set -euo pipefail
# shellcheck disable=SC1091
source "$(cd "$(dirname "$0")" && pwd)/flutter-sdk.sh"
cd "$(cd "$(dirname "$0")/.." && pwd)/desktop-flutter"
exec "$FLUTTER" "$@"
