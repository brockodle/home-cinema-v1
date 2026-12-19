#!/usr/bin/env bash
# Resolve the Flutter SDK for this repo (single source of truth).
# Prefer the pinned SDK at .tools/flutter so snap/global Flutter never mixes with package_config.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FLUTTER="${FLUTTER:-}"

if [[ -z "$FLUTTER" && -x "$ROOT/.tools/flutter/bin/flutter" ]]; then
  FLUTTER="$ROOT/.tools/flutter/bin/flutter"
fi
if [[ -z "$FLUTTER" ]]; then
  FLUTTER="$(command -v flutter || true)"
fi
if [[ -z "$FLUTTER" ]]; then
  echo "Install Flutter or place the SDK at $ROOT/.tools/flutter" >&2
  exit 1
fi

_flutter_bin_dir="$(cd "$(dirname "$FLUTTER")" && pwd -P)"
export FLUTTER
export PATH="$_flutter_bin_dir:$PATH"
if _sdk_path="$("$FLUTTER" sdk-path 2>/dev/null)" && [[ -n "$_sdk_path" ]]; then
  export FLUTTER_ROOT="$_sdk_path"
else
  export FLUTTER_ROOT="$(cd "$_flutter_bin_dir/.." && pwd -P)"
fi
