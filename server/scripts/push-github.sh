#!/usr/bin/env bash
# Create github.com/brockodle/home_cinema_server (once) then push main.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
if ! git remote get-url origin >/dev/null 2>&1; then
  git remote add origin git@github.com:brockodle/home_cinema_server.git
fi
if command -v gh >/dev/null 2>&1; then
  gh repo create brockodle/home_cinema_server --private --source=. --remote=origin --push
  exit 0
fi
echo "Create an empty repo at https://github.com/new named home_cinema_server"
echo "Then: git push -u origin main"
git push -u origin main
