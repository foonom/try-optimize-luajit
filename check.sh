#!/usr/bin/env bash
set -euo pipefail

if [ -f "Makefile" ] && [ -d "src" ]; then
  make -j"$(nproc)"
  ./src/luajit -e 'assert(1 + 1 == 2)'

  shopt -s nullglob
  for f in test/unit/*.lua; do
    echo "==> running $f"
    ./src/luajit "$f"
  done

  ./src/luajit test/regression/run.lua

  echo "==> running test/luajit-test/run.lua"
  ./src/luajit test/luajit-test/run.lua

  echo "check.sh: OK"
else
  echo "LuaJIT source not initialized yet; skipping build check."
fi
