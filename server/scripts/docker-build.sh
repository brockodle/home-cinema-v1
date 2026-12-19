#!/usr/bin/env bash
# Build Home Cinema Docker image. Works when Docker bridge DNS is broken (common
# with Mullvad: containers get 8.8.8.8 / 1.1.1.1 which the VPN blocks).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

if ! command -v npm >/dev/null 2>&1 && [[ -s "${NVM_DIR:-$HOME/.nvm}/nvm.sh" ]]; then
  # shellcheck disable=SC1091
  source "${NVM_DIR:-$HOME/.nvm}/nvm.sh"
fi

docker_dns_ok() {
  docker run --rm alpine:3.23 sh -c \
    'wget -qO- --timeout=8 https://registry.npmjs.org/npm/latest 2>/dev/null | head -c 20' \
    | grep -q '{' 2>/dev/null
}

restore_dockerignore() {
  if [[ -f .dockerignore.bak ]]; then
    mv .dockerignore.bak .dockerignore
  fi
}

# Honor USE_HOST_BUILD=1 from deploy; otherwise only host-build when Docker DNS is blocked.
if [[ "${USE_HOST_BUILD:-0}" != "1" ]]; then
  USE_HOST_BUILD=0
  if ! docker_dns_ok; then
    echo "[docker-build] Docker bridge DNS cannot reach npm — building server on the host first."
    USE_HOST_BUILD=1
  fi
fi

if [[ "${USE_HOST_BUILD}" == "1" ]]; then
  echo "[docker-build] Host-building server (USE_HOST_BUILD=1)."
  npm install --workspaces --include-workspace-root
  npm run build -w server
  if [[ ! -f server/dist/index.js ]]; then
    echo "[docker-build] server/dist/index.js missing after host build." >&2
    exit 1
  fi
  cp .dockerignore .dockerignore.bak
  grep -Ev '^(node_modules|server/node_modules|server/dist)$' .dockerignore.bak > .dockerignore
  trap restore_dockerignore EXIT
fi

export DOCKER_BUILDKIT=1
export USE_HOST_BUILD
docker compose build --build-arg "USE_HOST_BUILD=${USE_HOST_BUILD}" "$@"
