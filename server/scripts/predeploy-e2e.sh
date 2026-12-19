#!/usr/bin/env bash
# Run Playwright before a Home Cinema deploy or public publish.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

if [[ "${SKIP_E2E:-0}" == "1" ]]; then
  echo "==> SKIP_E2E=1 — skipping Playwright pre-deploy checks"
  exit 0
fi

if [[ ! -d server/node_modules ]]; then
  echo "==> npm install (server workspace)"
  npm install
fi

if [[ ! -d node_modules/@playwright/test ]]; then
  echo "==> installing Playwright"
  npm install --no-save @playwright/test playwright
fi

if [[ "${CI:-}" == "true" ]]; then
  npx playwright install --with-deps chromium
else
  npx playwright install chromium
fi

echo "==> Playwright pre-deploy checks"
npx playwright test
echo "==> Playwright pre-deploy checks passed"
