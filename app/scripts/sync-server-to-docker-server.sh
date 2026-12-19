#!/usr/bin/env bash
# Sync HomeCinema server code into home_cinema_server, then deploy Docker on NAS.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SERVER_REPO="${HOME_CINEMA_SERVER_REPO:-$ROOT/../server}"

if [[ ! -d "$SERVER_REPO" ]]; then
  echo "home_cinema_server not found at: $SERVER_REPO" >&2
  echo "Clone it or set HOME_CINEMA_SERVER_REPO." >&2
  exit 1
fi

# Chromecast HLS cast modules — rsync --delete would wipe these from home_cinema_server
# if they are missing from HomeCinema/server. Refuse sync until the port is complete.
CAST_HLS_REQUIRED=(
  server/src/cast-hls.ts
  server/src/cast-transcode-runner.ts
  server/src/cast-diag.ts
  server/src/hw-transcode.ts
)
missing=()
for f in "${CAST_HLS_REQUIRED[@]}"; do
  if [[ ! -f "$ROOT/$f" ]]; then
    missing+=("$f")
  fi
done
if ((${#missing[@]} > 0)); then
  echo "ERROR: Refusing sync — Chromecast HLS cast files missing in HomeCinema:" >&2
  printf '  %s\n' "${missing[@]}" >&2
  echo "Port cast-hls stack into HomeCinema/server before running this script." >&2
  exit 1
fi

echo "Syncing server → $SERVER_REPO"
rsync -a --delete \
  --exclude node_modules \
  --exclude dist \
  --exclude data \
  "$ROOT/server/" "$SERVER_REPO/server/"

if [[ -f "$ROOT/server/package.json" ]]; then
  cp "$ROOT/server/package.json" "$SERVER_REPO/server/package.json"
fi
if [[ -f "$ROOT/server/package-lock.json" ]]; then
  cp "$ROOT/server/package-lock.json" "$SERVER_REPO/server/package-lock.json"
fi
if [[ -f "$ROOT/server/tsconfig.json" ]]; then
  cp "$ROOT/server/tsconfig.json" "$SERVER_REPO/server/tsconfig.json"
fi

if [[ -d "$ROOT/cast-receiver" ]]; then
  echo "Syncing cast-receiver → $SERVER_REPO/cast-receiver"
  rsync -a --delete "$ROOT/cast-receiver/" "$SERVER_REPO/cast-receiver/"
fi

echo "Synced server tree → $SERVER_REPO"
echo ""
echo "Deploy to NAS:"
echo "  cd $SERVER_REPO && bash scripts/deploy-to-nas.sh"
echo "Or on the NAS:"
echo "  cd ~/Docker/home_cinema_server && npm run docker:up:build"
echo ""
echo "Verify after deploy:"
echo "  curl -s 'http://nas.example:8787/api/library/browse?category=movie&offset=0' | head -c 120"
echo "  (expect ok:true and rows — not root/path/entries)"
echo "  curl -s -o /dev/null -w '%{http_code}\n' -X POST http://nas.example:8787/api/library/metadata/flush-cache"
echo "  (expect 400 paths_required — not 404)"
