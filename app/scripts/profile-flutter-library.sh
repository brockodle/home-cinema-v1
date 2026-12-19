#!/usr/bin/env bash
# Launch Flutter desktop in profile mode for DevTools timeline capture.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT/desktop-flutter"
echo "Profile build — open DevTools Performance tab, record while exercising:"
echo "  1. Drawer open/close x10"
echo "  2. Home → Movies → TV → back x10"
echo "  3. Fling scroll Movies grid 3s"
echo "  4. Open TV hub (Kevin/King)"
exec bash "$ROOT/scripts/run-flutter-desktop.sh" --profile
