#!/usr/bin/env bash
# Desktop export stubs — Expo desktop / EAS profiles when available.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT/rn-client"
TARGET="${1:?usage: rn-package-desktop.sh win|mac}"
case "$TARGET" in
  win)
    PROFILE=desktop-win
    OUT=dist-desktop-win
    ;;
  mac)
    PROFILE=desktop-mac
    OUT=dist-desktop-mac
    ;;
  *)
    echo "unknown target: $TARGET" >&2
    exit 2
    ;;
esac
if command -v eas >/dev/null 2>&1; then
  echo "[rn:package:desktop:$TARGET] eas build --profile $PROFILE"
  eas build --profile "$PROFILE" --non-interactive || true
fi
npx expo export --platform web --output-dir "$OUT"
echo "[rn:package:desktop:$TARGET] web export → rn-client/$OUT (native desktop shell is Phase F)"
