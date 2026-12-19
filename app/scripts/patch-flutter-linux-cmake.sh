#!/usr/bin/env bash
# Flutter's Linux build passes environment: { CC: clang, CXX: clang++ } into cmake.
# CMake 3.28+ treats bare "clang++" as a relative path for EXISTS() and fails to configure.
set -euo pipefail

FLUTTER_ROOT="${1:?usage: patch-flutter-linux-cmake.sh FLUTTER_ROOT}"
FILE="$FLUTTER_ROOT/packages/flutter_tools/lib/src/linux/build_linux.dart"
STAMP="$FLUTTER_ROOT/bin/cache/flutter_tools.stamp"
SNAPSHOT="$FLUTTER_ROOT/bin/cache/flutter_tools.snapshot"

[[ -f "$FILE" ]] || exit 0

_changed=0
for _line in \
  "    environment: <String, String>{'CC': 'clang', 'CXX': 'clang++'}," \
  '    environment: <String, String>{"CC": "clang", "CXX": "clang++"},'
do
  if grep -qF "$_line" "$FILE"; then
    grep -vF "$_line" "$FILE" >"$FILE.tmp"
    mv "$FILE.tmp" "$FILE"
    _changed=1
  fi
done

if [[ "$_changed" -eq 1 ]]; then
  rm -f "$STAMP" "$SNAPSHOT"
  echo "Patched Flutter Linux cmake CC/CXX override; rebuilding flutter tool on next run (one-time)."
fi
