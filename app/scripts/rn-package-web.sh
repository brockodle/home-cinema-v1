#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT/rn-client"
npx expo export --platform web --output-dir dist-web
echo "[rn:package:web] wrote rn-client/dist-web"
