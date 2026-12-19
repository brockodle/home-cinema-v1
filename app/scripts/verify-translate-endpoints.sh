#!/usr/bin/env bash
# Verify Home Cinema translation HTTP endpoints on a running server.
set -euo pipefail

BASE="${1:-${HOMECINEMA_BASE_URL:-http://127.0.0.1:8787}}"
BASE="${BASE%/}"

echo "Checking Home Cinema server at ${BASE}…"

health_code="$(curl -sf -o /tmp/hc-verify-health.json -w '%{http_code}' "${BASE}/api/health" 2>/dev/null || echo "000")"
if [[ "$health_code" != "200" ]]; then
  echo "FAIL: GET /api/health returned ${health_code} (is the server running?)" >&2
  echo "  Build: npm run build -w server" >&2
  echo "  Start: deploy/bin/homecinema-server  (or npm run start -w server)" >&2
  exit 1
fi

caps_code="$(curl -s -o /tmp/hc-verify-caps.json -w '%{http_code}' "${BASE}/api/library/metadata/translate/capabilities" 2>/dev/null || echo "000")"
if [[ "$caps_code" == "404" || "$caps_code" == "404000" ]]; then
  echo "FAIL: translate/capabilities returned ${caps_code} — server binary is too old." >&2
  echo "  On NAS Docker: cd ~/Docker/home_cinema_server && npm run docker:up:build" >&2
  exit 1
fi
if [[ "$caps_code" != "200" ]]; then
  echo "FAIL: GET translate/capabilities returned ${caps_code}" >&2
  exit 1
fi

node -e "
const caps = require('/tmp/hc-verify-caps.json');
const health = require('/tmp/hc-verify-health.json');
const need = ['episode','season','show'];
for (const s of need) {
  if (!Array.isArray(caps.scopes) || !caps.scopes.includes(s)) {
    console.error('FAIL: capabilities.scopes missing', s);
    process.exit(1);
  }
}
if (!caps.asyncSupported) {
  console.error('FAIL: capabilities.asyncSupported is not true');
  process.exit(1);
}
if (!health.metadata?.translate?.scopes?.includes('show')) {
  console.error('FAIL: /api/health metadata.translate block missing or stale');
  process.exit(1);
}
console.log('OK: translation endpoints available');
console.log('  scopes:', caps.scopes.join(', '));
console.log('  version:', caps.version);
console.log('  tmdb:', caps.tmdbConfigured, 'google:', caps.googleConfigured, 'deepl:', caps.deeplConfigured);
console.log('  machineTranslate:', caps.machineTranslateConfigured, '(' + caps.machineTranslateProvider + ')');
if (!caps.machineTranslateConfigured) {
  console.warn('WARN: no machine translation provider configured (set GOOGLE_TRANSLATE_API_KEY on NAS)');
}
"
