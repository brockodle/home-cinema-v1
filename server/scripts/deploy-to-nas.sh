#!/usr/bin/env bash
# Sync server code to NAS Docker install and rebuild. Narrow rsync — no full-repo --delete.
set -euo pipefail

NAS_HOST="${NAS_HOST:-nas.example}"
NAS_USER="${NAS_USER:-USER}"
NAS_DIR="${NAS_DIR:-Docker/home_cinema_server}"
LOCAL_ROOT="$(cd "$(dirname "$0")/.." && pwd)"

echo "==> Playwright pre-deploy checks"
bash "$LOCAL_ROOT/scripts/predeploy-e2e.sh"

REMOTE="${NAS_USER}@${NAS_HOST}"
REMOTE_DIR="~/${NAS_DIR}"

echo "Deploying Home Cinema server to ${REMOTE}:${REMOTE_DIR} …"

SSH_OPTS=(-o ConnectTimeout=15 -o ServerAliveInterval=30 -o StrictHostKeyChecking=accept-new)
RSYNC_SSH="ssh ${SSH_OPTS[*]}"
if [[ -n "${NAS_SSH_PASSWORD:-}" ]]; then
  if ! command -v sshpass >/dev/null 2>&1; then
    echo "NAS_SSH_PASSWORD set but sshpass is not installed." >&2
    exit 1
  fi
  RSYNC_SSH="sshpass -p ${NAS_SSH_PASSWORD} ssh ${SSH_OPTS[*]}"
fi

# Only sync what Docker build needs — avoids hanging on huge server/data or node_modules.
rsync -az --delete --info=progress2 \
  -e "${RSYNC_SSH}" \
  "${LOCAL_ROOT}/server/src/" "${REMOTE}:${REMOTE_DIR}/server/src/"
rsync -az \
  -e "${RSYNC_SSH}" \
  "${LOCAL_ROOT}/server/tsconfig.json" \
  "${LOCAL_ROOT}/server/package.json" \
  "${REMOTE}:${REMOTE_DIR}/server/"
if [[ -f "${LOCAL_ROOT}/package-lock.json" ]]; then
  rsync -az \
    -e "${RSYNC_SSH}" \
    "${LOCAL_ROOT}/package-lock.json" \
    "${REMOTE}:${REMOTE_DIR}/"
fi
if [[ -d "${LOCAL_ROOT}/server/dist" ]]; then
  rsync -az --delete \
    -e "${RSYNC_SSH}" \
    "${LOCAL_ROOT}/server/dist/" "${REMOTE}:${REMOTE_DIR}/server/dist/"
fi
rsync -az \
  -e "${RSYNC_SSH}" \
  "${LOCAL_ROOT}/scripts/" "${REMOTE}:${REMOTE_DIR}/scripts/"
rsync -az \
  -e "${RSYNC_SSH}" \
  "${LOCAL_ROOT}/docker-compose.yml" \
  "${LOCAL_ROOT}/package.json" \
  "${REMOTE}:${REMOTE_DIR}/"
if [[ -d "${LOCAL_ROOT}/cast-receiver" ]]; then
  rsync -az --delete \
    -e "${RSYNC_SSH}" \
    "${LOCAL_ROOT}/cast-receiver/" "${REMOTE}:${REMOTE_DIR}/cast-receiver/"
fi
[[ -f "${LOCAL_ROOT}/Dockerfile" ]] && rsync -az -e "${RSYNC_SSH}" "${LOCAL_ROOT}/Dockerfile" "${REMOTE}:${REMOTE_DIR}/"
[[ -f "${LOCAL_ROOT}/.dockerignore" ]] && rsync -az -e "${RSYNC_SSH}" "${LOCAL_ROOT}/.dockerignore" "${REMOTE}:${REMOTE_DIR}/"
[[ -f "${LOCAL_ROOT}/deploy/Caddyfile.gateway" ]] && rsync -az -e "${RSYNC_SSH}" "${LOCAL_ROOT}/deploy/Caddyfile.gateway" "${REMOTE}:${REMOTE_DIR}/deploy/Caddyfile.gateway"

ENV_SYNC="${HOME_CINEMA_ENV:-${LOCAL_ROOT}/../HomeCinema/.env}"
if [[ -f "${ENV_SYNC}" ]] && [[ -n "${NAS_SSH_PASSWORD:-}" ]]; then
  GOOGLE_KEY="$(python3 - <<PY
import re
from pathlib import Path
text = Path("${ENV_SYNC}").read_text()
m = re.search(r'^GOOGLE_TRANSLATE_API_KEY=(.*)$', text, re.M)
if m:
    print(m.group(1).strip().strip("'").strip('"'), end="")
PY
)"
  if [[ -n "${GOOGLE_KEY}" ]]; then
    sshpass -p "${NAS_SSH_PASSWORD}" ssh "${SSH_OPTS[@]}" "${REMOTE}" \
      "cd ${REMOTE_DIR} && touch .env && grep -q '^GOOGLE_TRANSLATE_API_KEY=' .env || echo 'GOOGLE_TRANSLATE_API_KEY=${GOOGLE_KEY}' >> .env"
  fi
fi

echo "Rebuilding Docker container on NAS (this may take 1–2 minutes)…"
DOCKER_UP="cd ${REMOTE_DIR} && USE_HOST_BUILD=1 npm run docker:build && docker compose up -d"
if [[ -n "${NAS_SSH_PASSWORD:-}" ]]; then
  sshpass -p "${NAS_SSH_PASSWORD}" ssh "${SSH_OPTS[@]}" "${REMOTE}" "${DOCKER_UP}"
else
  ssh "${SSH_OPTS[@]}" "${REMOTE}" "${DOCKER_UP}"
fi

echo "Verifying translation API…"
sleep 3
bash "${LOCAL_ROOT}/scripts/verify-translate-endpoints.sh" "http://${NAS_HOST}:8787"
