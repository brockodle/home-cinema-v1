#!/usr/bin/env bash
# Build NAS .env from a desktop HomeCinema .env (strips LIBRARY_SSH_* / legacy SSH SMB creds).
set -euo pipefail
SRC="${1:?usage: nas-env-from-desktop.sh /path/to/HomeCinema/.env [dest]}"
DEST="${2:-.env}"
grep -v -E '^(LIBRARY_SSH_|SSH_LIBRARY_|SMB_USERNAME=|SMB_PASSWORD=)' "$SRC" \
  | sed 's|^PUBLIC_APP_URL=.*|PUBLIC_APP_URL=http://nas.example:8787|' \
  >"$DEST"
echo "Wrote $DEST — review paths and secrets"
