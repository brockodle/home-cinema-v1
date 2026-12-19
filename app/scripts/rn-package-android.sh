#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
exec bash "$ROOT/scripts/rn-eas-build.sh" android "${1:-preview}" "${@:2}"
