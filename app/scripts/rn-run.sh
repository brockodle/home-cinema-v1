#!/usr/bin/env bash
# Run Expo RN client with repo-root .env (same HOMECINEMA_BASE_URL as Flutter).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

# shellcheck disable=SC1091
source "$ROOT/scripts/rn-sync-expo-env.sh"

TARGET="${1:-web}"
shift || true
case "$TARGET" in
  web|android|ios|start|tv:android)
    npm run "$TARGET" --prefix rn-client "$@"
    ;;
  *)
    echo "usage: $0 web|android|ios|start|tv:android" >&2
    exit 2
    ;;
esac
