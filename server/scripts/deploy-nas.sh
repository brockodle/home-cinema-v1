#!/usr/bin/env bash
# Sync home_cinema_server to the NAS and rebuild the Docker container.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"

echo "==> Playwright pre-deploy checks"
bash "$ROOT/scripts/predeploy-e2e.sh"

NAS_HOST="${NAS_HOST:-USER@nas.example}"
NAS_DIR="${NAS_DIR:-~/Docker/home_cinema_server}"

echo "Syncing to ${NAS_HOST}:${NAS_DIR} ..."
rsync -az --delete \
  --exclude node_modules \
  --exclude server/node_modules \
  --exclude server/data \
  --exclude .git \
  --exclude .env \
  "$ROOT/" "${NAS_HOST}:${NAS_DIR}/"

echo "Rebuilding container on NAS ..."
ssh "$NAS_HOST" "cd ${NAS_DIR} && npm run docker:up:build"

echo "Verifying cast API ..."
curl -sf "http://nas.example:8787/api/cast/config" | python3 -m json.tool
curl -sfI "http://nas.example:8787/cast-receiver/" | sed -n '1,5p'
echo "Done. Bookmark http://nas.example:8787/cast-receiver/ on your TV."
