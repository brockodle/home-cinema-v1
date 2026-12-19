#!/usr/bin/env bash
# Safe wrapper for this stack only (homecinema + gateway).
# Bare `docker compose up` attaches your terminal; Ctrl+C stops the API and breaks playback.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

if [[ "${1:-}" == "up" ]]; then
  detached=false
  for arg in "$@"; do
    case "$arg" in
      -d | --detach) detached=true ;;
    esac
  done
  if [[ "$detached" == "false" ]]; then
    echo "home-cinema: starting detached (use: npm run docker:logs to follow logs)." >&2
    echo "Tip: Ctrl+C on 'docker compose up' stops Home Cinema and breaks video playback." >&2
    exec docker compose up -d "${@:2}"
  fi
fi

exec docker compose "$@"
