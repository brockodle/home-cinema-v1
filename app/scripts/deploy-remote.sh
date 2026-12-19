#!/usr/bin/env bash
# Sync this repo's server/ (+ cast-receiver) into home_cinema_server, then deploy to NAS.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SERVER_REPO="${HOME_CINEMA_SERVER_REPO:-$ROOT/../server}"

bash "$ROOT/scripts/sync-server-to-docker-server.sh"

if [[ ! -f "$SERVER_REPO/scripts/deploy-to-nas.sh" ]]; then
  echo "Synced, but deploy-to-nas.sh not found at:" >&2
  echo "  $SERVER_REPO/scripts/deploy-to-nas.sh" >&2
  echo "Clone home_cinema_server next to this repo, or set HOME_CINEMA_SERVER_REPO." >&2
  exit 1
fi

echo "==> Deploying via $SERVER_REPO/scripts/deploy-to-nas.sh"
bash "$SERVER_REPO/scripts/deploy-to-nas.sh"
