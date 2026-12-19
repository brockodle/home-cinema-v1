#!/usr/bin/env bash
# Build Flutter desktop release and install to ~/Apps/Home Cinema (NAS API client only).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

SKIP_FLUTTER=0
WRITE_TARBALL=1
INSTALL_DIR="${HOME}/Apps/Home Cinema"

usage() {
  cat <<'EOF'
Usage: scripts/package-linux-desktop.sh [options]

Builds the Flutter Linux release bundle (NAS API client) and installs it to
~/Apps/Home Cinema by default.

Options:
  --install-dir DIR  Install directory (default: ~/Apps/Home Cinema).
  --skip-flutter     Skip flutter build (use existing desktop-flutter/build/.../bundle).
  --no-tarball       Do not write homecinema-desktop-<version>.tar.gz in install dir.
  -h, --help         Show this help.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --skip-flutter) SKIP_FLUTTER=1; shift ;;
    --no-tarball) WRITE_TARBALL=0; shift ;;
    --install-dir)
      INSTALL_DIR="${2:?--install-dir requires a path}"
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

# NAS API URL baked into release (override at pack time or via .env at launch).
if [[ -f "$ROOT/.env" ]]; then
  set +u
  set -a
  # shellcheck disable=SC1091
  source "$ROOT/.env"
  set +a
  set -u
fi
: "${HOMECINEMA_BASE_URL:=http://nas.example:8787}"
: "${HOMECINEMA_VLC_HTTP_BASE_URL:=$HOMECINEMA_BASE_URL}"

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
  echo "    HOMECINEMA_BASE_URL=$HOMECINEMA_BASE_URL"
  bash "$ROOT/scripts/patch-flutter-linux-plugins.sh"
  (
    cd "$ROOT/desktop-flutter"
    "$FLUTTER" pub get
    "$FLUTTER" build linux --release \
      --dart-define="HOMECINEMA_BASE_URL=$HOMECINEMA_BASE_URL" \
      --dart-define="HOMECINEMA_VLC_HTTP_BASE_URL=$HOMECINEMA_VLC_HTTP_BASE_URL" \
      --dart-define="HOMECINEMA_PLAYER_ENGINE=vlc"
  )
fi

if [[ ! -x "$DESKTOP_BUNDLE/homecinema_desktop" ]]; then
  echo "Desktop bundle not found at $DESKTOP_BUNDLE/homecinema_desktop" >&2
  echo "Run without --skip-flutter or build manually first." >&2
  exit 1
fi

VERSION="$(git -C "$ROOT" describe --tags --always 2>/dev/null || date +%Y%m%d)"
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/homecinema-desktop-pack.XXXXXX")"
PKG_NAME="homecinema-desktop-${VERSION}"
PKG_ROOT="$STAGE/$PKG_NAME"

cleanup() {
  rm -rf "$STAGE"
}
trap cleanup EXIT

echo "==> Staging $PKG_NAME"
mkdir -p "$PKG_ROOT/desktop" "$PKG_ROOT/deploy/bin"
cp -a "$DESKTOP_BUNDLE" "$PKG_ROOT/desktop/bundle"
cp "$ROOT/deploy/bin/homecinema-app" "$PKG_ROOT/deploy/bin/homecinema-app"
chmod +x "$PKG_ROOT/deploy/bin/homecinema-app"
cp "$ROOT/deploy/.env.client.example" "$PKG_ROOT/.env.example"

cat >"$PKG_ROOT/INSTALL.txt" <<EOF
Home Cinema desktop (${VERSION}) — NAS API client

Install directory: ${INSTALL_DIR}

1. Ensure .env exists (cp .env.example .env if needed) and set:
   HOMECINEMA_BASE_URL, LIBRARY_SSH_HOST, LIBRARY_SSH_USER, LIBRARY_SSH_PASSWORD
2. Install runtime: vlc / libvlc (embedded player)
3. Launch: ${INSTALL_DIR}/deploy/bin/homecinema-app

API runs on the NAS (home_cinema_server), not on this machine.
EOF

mkdir -p "$INSTALL_DIR"

echo "==> Installing to $INSTALL_DIR"
if [[ -d "$INSTALL_DIR/desktop/bundle" ]]; then
  rm -rf "$INSTALL_DIR/desktop/bundle"
fi
mkdir -p "$INSTALL_DIR/desktop" "$INSTALL_DIR/deploy/bin"
cp -a "$PKG_ROOT/desktop/bundle" "$INSTALL_DIR/desktop/bundle"
cp "$PKG_ROOT/deploy/bin/homecinema-app" "$INSTALL_DIR/deploy/bin/homecinema-app"
chmod +x "$INSTALL_DIR/deploy/bin/homecinema-app"
cp "$PKG_ROOT/.env.example" "$INSTALL_DIR/.env.example"
cp "$PKG_ROOT/INSTALL.txt" "$INSTALL_DIR/INSTALL.txt"

if [[ ! -f "$INSTALL_DIR/.env" ]]; then
  cp "$PKG_ROOT/.env.example" "$INSTALL_DIR/.env"
  echo "==> Created $INSTALL_DIR/.env from .env.example — edit NAS URL and SSH creds."
else
  echo "==> Left existing $INSTALL_DIR/.env unchanged."
fi

if [[ "$WRITE_TARBALL" -eq 1 ]]; then
  ARCHIVE="$INSTALL_DIR/${PKG_NAME}.tar.gz"
  echo "==> Creating $ARCHIVE"
  tar -C "$STAGE" -czf "$ARCHIVE" "$PKG_NAME"
fi

echo "Done. Launch: $INSTALL_DIR/deploy/bin/homecinema-app"
