#!/usr/bin/env bash
# Sync translation/server changes from HomeCinema into home_cinema_server, then deploy Docker on NAS.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SERVER_REPO="${HOME_CINEMA_SERVER_REPO:-$ROOT/../server}"

if [[ ! -d "$SERVER_REPO/server/src" ]]; then
  echo "home_cinema_server not found at: $SERVER_REPO" >&2
  echo "Clone it or set HOME_CINEMA_SERVER_REPO." >&2
  exit 1
fi

SRC="$ROOT/server/src"
DST="$SERVER_REPO/server/src"
for f in \
  deepl-client.ts \
  google-translate-client.ts \
  metadata-text-translate.ts \
  metadata-text-translate.test.ts \
  metadata-translate.ts \
  metadata-translate-job.ts \
  metadata-translate-idle.ts \
  metadata-translate.test.ts \
  metadata-translate.integration.test.ts \
  metadata-translate-route.test.ts \
  tmdb-translations.ts \
  tmdb-translations.test.ts
do
  if [[ -f "$SRC/$f" ]]; then
    cp "$SRC/$f" "$DST/$f"
  fi
done

echo "Synced translation modules → $SERVER_REPO"
echo "Run NAS deploy: bash $SERVER_REPO/scripts/deploy-to-nas.sh"
