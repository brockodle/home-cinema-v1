#!/usr/bin/env bash
# Build and export Home Cinema for a single Linux machine (Node server + Flutter desktop).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

INCLUDE_DATA=0
SKIP_FLUTTER=0
OUTPUT_DIR=""

usage() {
  cat <<'EOF'
Usage: scripts/package-linux-single.sh [options]

Builds the server (npm) and Flutter Linux release bundle, then writes a tarball
suitable for installing on one Linux PC.

Options:
  --include-data    Copy server/data/ into the package (catalog, metadata, posters).
  --skip-flutter    Skip flutter build (use existing desktop-flutter/build/.../bundle).
  --output-dir DIR  Write tarball to DIR (default: repo root).
  -h, --help        Show this help.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --include-data) INCLUDE_DATA=1; shift ;;
    --skip-flutter) SKIP_FLUTTER=1; shift ;;
    --output-dir)
      OUTPUT_DIR="${2:?--output-dir requires a path}"
      shift 2
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

if ! command -v npm >/dev/null 2>&1 && [[ -s "${NVM_DIR:-$HOME/.nvm}/nvm.sh" ]]; then
  # shellcheck disable=SC1091
  source "${NVM_DIR:-$HOME/.nvm}/nvm.sh"
fi

if ! command -v npm >/dev/null 2>&1; then
  echo "npm not found (install Node 22 or source nvm)." >&2
  exit 1
fi

echo "==> Building server"
npm ci --workspaces --include-workspace-root
npm run build -w server
if [[ ! -f server/dist/index.js ]]; then
  echo "server/dist/index.js missing after build." >&2
  exit 1
fi

FLUTTER=""
if [[ -x "$ROOT/.tools/flutter/bin/flutter" ]]; then
  FLUTTER="$ROOT/.tools/flutter/bin/flutter"
elif command -v flutter >/dev/null 2>&1; then
  FLUTTER="$(command -v flutter)"
fi

DESKTOP_BUNDLE="$ROOT/desktop-flutter/build/linux/x64/release/bundle"
if [[ "$SKIP_FLUTTER" -eq 0 ]]; then
  if [[ -z "$FLUTTER" ]]; then
    echo "Flutter not found; install Flutter or pass --skip-flutter." >&2
    exit 1
  fi
  echo "==> Building Flutter desktop (linux release)"
  (
    cd "$ROOT/desktop-flutter"
    "$FLUTTER" pub get
    "$FLUTTER" build linux --release \
      --dart-define=HOMECINEMA_BASE_URL=http://127.0.0.1:8787
  )
fi

if [[ ! -x "$DESKTOP_BUNDLE/homecinema_desktop" ]]; then
  echo "Desktop bundle not found at $DESKTOP_BUNDLE/homecinema_desktop" >&2
  echo "Run without --skip-flutter or build manually first." >&2
  exit 1
fi

VERSION="$(git -C "$ROOT" describe --tags --always 2>/dev/null || date +%Y%m%d)"
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/homecinema-pack.XXXXXX")"
PKG_NAME="homecinema-linux-${VERSION}"
PKG_ROOT="$STAGE/$PKG_NAME"

cleanup() {
  rm -rf "$STAGE"
}
trap cleanup EXIT

echo "==> Staging $PKG_NAME"
mkdir -p "$PKG_ROOT/server" "$PKG_ROOT/desktop" "$PKG_ROOT/deploy"

cp "$ROOT/package.json" "$ROOT/package-lock.json" "$PKG_ROOT/"
cp "$ROOT/server/package.json" "$PKG_ROOT/server/"
cp -a "$ROOT/server/dist" "$PKG_ROOT/server/dist"
cp -a "$DESKTOP_BUNDLE" "$PKG_ROOT/desktop/bundle"
cp -a "$ROOT/deploy/systemd" "$ROOT/deploy/bin" "$PKG_ROOT/deploy/"
chmod +x "$PKG_ROOT/deploy/bin/"*
cp "$ROOT/deploy/.env.production.example" "$PKG_ROOT/.env.example"
cp "$ROOT/docs/PRODUCTION.md" "$PKG_ROOT/README-PRODUCTION.md"

if [[ "$INCLUDE_DATA" -eq 1 && -d "$ROOT/server/data" ]]; then
  echo "==> Including server/data"
  cp -a "$ROOT/server/data" "$PKG_ROOT/server/data"
fi

echo "==> Installing production node_modules in package"
(
  cd "$PKG_ROOT"
  npm ci --omit=dev --workspaces --include-workspace-root
)

cat >"$PKG_ROOT/INSTALL.txt" <<EOF
Home Cinema Linux package (${VERSION})

1. Extract this directory to e.g. ~/homecinema
2. cp .env.example .env and edit SMB paths + credentials
3. Install runtime deps (see README-PRODUCTION.md): Node 22, ffmpeg, vlc, libvlc
4. Start server: ./deploy/bin/homecinema-server
5. Launch app: ./deploy/bin/homecinema-app

Optional: install systemd user units from deploy/systemd/ (see README-PRODUCTION.md).
EOF

DEST="${OUTPUT_DIR:-$ROOT}"
mkdir -p "$DEST"
ARCHIVE="$DEST/${PKG_NAME}.tar.gz"
echo "==> Creating $ARCHIVE"
tar -C "$STAGE" -czf "$ARCHIVE" "$PKG_NAME"
echo "Done: $ARCHIVE"
