#!/usr/bin/env bash
set -euo pipefail

if [ -f "Makefile" ] && [ -d "src" ]; then
  make -j"$(nproc)"
  ./src/luajit -e 'assert(1 + 1 == 2)'
  for f in test/regression/*.lua; do
    [ -e "$f" ] && ./src/luajit "$f"
  done
else
  echo "LuaJIT source not initialized yet; skipping build check."
fi
