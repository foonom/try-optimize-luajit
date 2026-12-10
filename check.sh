#!/usr/bin/env bash
set -euo pipefail

if [ -f "Makefile" ] && [ -d "src" ]; then
  make -j"$(nproc)"
  ./src/luajit -e 'assert(1 + 1 == 2)'

  shopt -s nullglob
  for dir in test/regression test/unit; do
    for f in "$dir"/*.lua; do
      echo "==> running $f"
      ./src/luajit "$f"
    done
  done

  echo "check.sh: OK"
else
  echo "LuaJIT source not initialized yet; skipping build check."
fi
