#!/usr/bin/env bash
# Install Flutter deps and ensure client .env template exists.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

if [[ ! -f "$ROOT/.env" ]]; then
  if [[ -f "$ROOT/deploy/.env.client.example" ]]; then
    cp "$ROOT/deploy/.env.client.example" "$ROOT/.env"
    echo "==> Created .env from deploy/.env.client.example — set HOMECINEMA_BASE_URL and library creds."
  else
    echo "==> Warning: .env missing."
  fi
else
  echo "==> .env already exists (left unchanged)"
fi

_flutter=""
if [[ -n "${FLUTTER:-}" && -x "${FLUTTER}" ]]; then
  _flutter="$FLUTTER"
elif [[ -x "$ROOT/.tools/flutter/bin/flutter" ]]; then
  _flutter="$ROOT/.tools/flutter/bin/flutter"
elif command -v flutter >/dev/null 2>&1; then
  _flutter="$(command -v flutter)"
fi

if [[ -n "$_flutter" ]]; then
  echo "==> $_flutter pub get (desktop-flutter)"
  (cd "$ROOT/desktop-flutter" && "$_flutter" pub get)
else
  echo "==> Flutter SDK not found — skipped desktop-flutter."
  echo "    Install Flutter or unpack it to $ROOT/.tools/flutter and re-run this script."
fi

if [[ "$(uname -s)" == "Linux" ]] && command -v pkg-config >/dev/null 2>&1; then
  _miss=()
  pkg-config --exists mpv || _miss+=(libmpv-dev)
  pkg-config --exists epoxy || _miss+=(libepoxy-dev)
  pkg-config --exists libvlc || _miss+=(libvlc-dev)
  if [[ ${#_miss[@]} -gt 0 ]]; then
    echo "==> Optional Linux desktop packages missing: ${_miss[*]}"
    echo "    sudo apt install libmpv-dev libepoxy-dev libvlc-dev"
  fi
fi

echo "==> Done. Start the NAS server, then: npm run desktop:native"
