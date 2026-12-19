#!/usr/bin/env bash
# Smoke test for retro-library API (run with server on :8790).
set -euo pipefail

BASE="${RETRO_TEST_BASE:-http://127.0.0.1:8790/api/retro}"

echo "== health =="
curl -sf "$BASE/health" | head -c 500
echo

echo "== scan =="
curl -sf -X POST "$BASE/roms/scan" | head -c 500
echo

echo "== list =="
ROMS_JSON=$(curl -sf "$BASE/roms?limit=10")
echo "$ROMS_JSON" | head -c 800
echo

FIRST_ID=$(echo "$ROMS_JSON" | node -e "const j=JSON.parse(require('fs').readFileSync(0,'utf8')); process.stdout.write((j.roms&&j.roms[0]&&j.roms[0].id)||'');")
if [[ -z "$FIRST_ID" ]]; then
  echo "No ROMs found — add files under /mnt/media/movies-extra/ROM"
  exit 1
fi

echo "== head file $FIRST_ID =="
curl -sfI "$BASE/roms/$FIRST_ID/file" | grep -iE '^(content-length|accept-ranges|etag):'

echo "== range download first 1KB =="
curl -sf -H "Range: bytes=0-1023" "$BASE/roms/$FIRST_ID/file" | wc -c

echo "OK"
