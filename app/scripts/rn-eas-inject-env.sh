#!/usr/bin/env bash
# Inject EXPO_PUBLIC_* into eas.json build profiles for this EAS worker run.
# Does not print secret values.
set -euo pipefail
_THIS="${BASH_SOURCE[0]:-$0}"
ROOT="$(cd "$(dirname "$_THIS")/.." && pwd)"
EAS_JSON="$ROOT/rn-client/eas.json"
if [[ ! -f "$EAS_JSON" ]]; then
  echo "[rn:eas-inject-env] missing $EAS_JSON" >&2
  exit 1
fi

python3 - "$EAS_JSON" <<'PY'
import json, os, sys
from urllib.parse import urlparse

path = sys.argv[1]
with open(path, encoding="utf-8") as f:
    j = json.load(f)
env = {}
for k in (
    "EXPO_PUBLIC_HOMECINEMA_BASE_URL",
    "EXPO_PUBLIC_HOMECINEMA_PUBLIC_URL",
    "EXPO_PUBLIC_IMMICH_BASE_URL",
    "EXPO_PUBLIC_IMMICH_API_KEY",
):
    v = os.environ.get(k, "").strip()
    if v:
        env[k] = v
build = j.get("build")
if not isinstance(build, dict):
    raise SystemExit("[rn:eas-inject-env] eas.json has no build profiles")
for prof in build.values():
    if isinstance(prof, dict):
        merged = dict(prof.get("env") or {})
        merged.update(env)
        prof["env"] = merged
with open(path, "w", encoding="utf-8") as f:
    json.dump(j, f, indent=2)
    f.write("\n")
host = env.get("EXPO_PUBLIC_HOMECINEMA_BASE_URL", "")
try:
    host_label = urlparse(host).netloc or host
except Exception:
    host_label = host or "(missing)"
immich = "yes" if env.get("EXPO_PUBLIC_IMMICH_API_KEY") else "no"
print(f"[rn:eas-inject-env] baked API host={host_label} immichKey={immich}")
PY
