#!/usr/bin/env bash
# EAS build with repo-root .env baked as EXPO_PUBLIC_* (APK/IPA Metro + extra).
# Usage: rn-eas-build.sh <android|ios> [profile] [extra eas args...]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PLATFORM="${1:?usage: rn-eas-build.sh android|ios [profile]}"
shift
DEFAULT_PROFILE="preview"
if [[ "$PLATFORM" == "ios" ]]; then
  DEFAULT_PROFILE="production"
fi
PROFILE="${1:-$DEFAULT_PROFILE}"
if [[ $# -gt 0 ]]; then
  shift
fi

# Load Expo token + library URLs/keys
# shellcheck disable=SC1091
source "$ROOT/scripts/rn-sync-expo-env.sh"

if [[ -z "${EXPO_TOKEN:-}" ]]; then
  echo "[rn:package:$PLATFORM] EXPO_TOKEN is not set."
  echo "Add EXPO_TOKEN to the repo-root .env, or run: eas login"
  exit 1
fi

if [[ -z "${EXPO_PUBLIC_HOMECINEMA_BASE_URL:-}" ]]; then
  echo "[rn:package:$PLATFORM] EXPO_PUBLIC_HOMECINEMA_BASE_URL missing after env sync"
  exit 1
fi

cd "$ROOT/rn-client"

EXTRA_FLAGS=(--non-interactive)
if [[ "${CI:-}" == "1" || "${CI:-}" == "true" || "${EAS_NONINTERACTIVE:-}" == "1" ]]; then
  : # already non-interactive
fi

EAS_JSON="$ROOT/rn-client/eas.json"
EAS_JSON_BAK="$(mktemp)"
cp "$EAS_JSON" "$EAS_JSON_BAK"
restore_eas() {
  cp "$EAS_JSON_BAK" "$EAS_JSON"
  rm -f "$EAS_JSON_BAK"
}
trap restore_eas EXIT

bash "$ROOT/scripts/rn-eas-inject-env.sh"

if command -v eas >/dev/null 2>&1; then
  echo "[rn:package:$PLATFORM] eas build --platform $PLATFORM --profile $PROFILE ${EXTRA_FLAGS[*]:-}"
  # Upload working tree so gitignored rn-client/.env reaches the EAS worker.
  EAS_NO_VCS=1 eas build --platform "$PLATFORM" --profile "$PROFILE" "${EXTRA_FLAGS[@]}" "$@"
else
  echo "[rn:package:$PLATFORM] eas-cli not installed; running expo export as local fallback"
  npx expo export --platform "$PLATFORM" --output-dir "dist-$PLATFORM"
  echo "[rn:package:$PLATFORM] wrote rn-client/dist-$PLATFORM (install eas-cli for store builds)"
fi
