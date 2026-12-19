#!/usr/bin/env bash
# Optional Linux shell: export RN web bundle for a future Electron/Tauri wrapper.
# Does NOT replace Flutter desktop packaging.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT/rn-client"
npx expo export --platform web --output-dir dist-linux-web-shell
mkdir -p dist-linux-web-shell
cat > dist-linux-web-shell/README-SHELL.md <<'EOF'
Linux desktop production remains `desktop-flutter` (`npm run package:linux:desktop`).
This folder is a static web export intended for an optional Electron/Tauri shell later.
EOF
echo "[rn:package:linux:web-shell] wrote rn-client/dist-linux-web-shell"
