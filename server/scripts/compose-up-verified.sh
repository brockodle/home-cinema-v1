#!/usr/bin/env bash
# Bring up docker compose and verify LAN port publish + container network attach.
# Usage: compose-up-verified.sh <container_name> <host_port> [docker compose up args...]
set -euo pipefail

CONTAINER="${1:?container name required}"
PORT="${2:?host port required}"
shift 2

LAN_IP="${LAN_BIND_IP:-nas.example}"

compose_up() {
  /usr/bin/docker compose up -d --remove-orphans "$@"
  sleep 1
}

verify() {
  local nets
  nets="$(/usr/bin/docker inspect -f '{{len .NetworkSettings.Networks}}' "$CONTAINER" 2>/dev/null || echo 0)"
  [[ "$nets" != "0" ]] && ss -tln | grep -q "${LAN_IP}:${PORT} "
}

compose_up "$@"
if /usr/bin/docker compose ps --status exited --status created --status dead -q 2>/dev/null | grep -q .; then
  compose_up --force-recreate "$@"
fi
if ! verify; then
  echo "Port/network check failed for ${CONTAINER}:${LAN_IP}:${PORT} — recreating" >&2
  compose_up --force-recreate "$@"
  verify || {
    echo "Port/network check still failed for ${CONTAINER}:${LAN_IP}:${PORT}" >&2
    exit 1
  }
fi
