#!/usr/bin/env bash
# Map repo-root .env → Expo EXPO_PUBLIC_* and write rn-client/.env
# (Metro / EAS only inline EXPO_PUBLIC_* that exist at bundle time).
set -euo pipefail
_THIS="${BASH_SOURCE[0]:-$0}"
ROOT="$(cd "$(dirname "$_THIS")/.." && pwd)"

if [[ -f "$ROOT/.env" ]]; then
  set -a
  # shellcheck disable=SC1091
  source "$ROOT/.env"
  set +a
fi

if [[ -n "${HOMECINEMA_BASE_URL:-}" ]]; then
  export EXPO_PUBLIC_HOMECINEMA_BASE_URL="${HOMECINEMA_BASE_URL}"
fi
if [[ -z "${EXPO_PUBLIC_HOMECINEMA_BASE_URL:-}" && -n "${PUBLIC_APP_URL:-}" ]]; then
  export EXPO_PUBLIC_HOMECINEMA_BASE_URL="${PUBLIC_APP_URL}"
fi
export EXPO_PUBLIC_HOMECINEMA_BASE_URL="${EXPO_PUBLIC_HOMECINEMA_BASE_URL:-http://nas.example:8787}"

if [[ -n "${IMMICH_API_KEY:-}" ]]; then
  export EXPO_PUBLIC_IMMICH_API_KEY="${IMMICH_API_KEY}"
fi
if [[ -n "${IMMICH_BASE_URL:-}" ]]; then
  export EXPO_PUBLIC_IMMICH_BASE_URL="${IMMICH_BASE_URL}"
fi
if [[ -n "${PUBLIC_APP_URL:-}" ]]; then
  export EXPO_PUBLIC_HOMECINEMA_PUBLIC_URL="${PUBLIC_APP_URL}"
fi

{
  echo "EXPO_PUBLIC_HOMECINEMA_BASE_URL=${EXPO_PUBLIC_HOMECINEMA_BASE_URL}"
  if [[ -n "${EXPO_PUBLIC_HOMECINEMA_PUBLIC_URL:-}" ]]; then
    echo "EXPO_PUBLIC_HOMECINEMA_PUBLIC_URL=${EXPO_PUBLIC_HOMECINEMA_PUBLIC_URL}"
  fi
  if [[ -n "${EXPO_PUBLIC_IMMICH_BASE_URL:-}" ]]; then
    echo "EXPO_PUBLIC_IMMICH_BASE_URL=${EXPO_PUBLIC_IMMICH_BASE_URL}"
  fi
  if [[ -n "${EXPO_PUBLIC_IMMICH_API_KEY:-}" ]]; then
    echo "EXPO_PUBLIC_IMMICH_API_KEY=${EXPO_PUBLIC_IMMICH_API_KEY}"
  fi
} > "$ROOT/rn-client/.env"
