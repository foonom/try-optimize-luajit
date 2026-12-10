# LuaJIT Benchmark & Diagnostics Log

All measurements are recorded with the environment and upstream revision below.
Re-run the same commands when comparing against a new baseline.

## Environment baseline

| Item | Value |
| --- | --- |
| Date | 2026-12-10 |
| Upstream | LuaJIT/LuaJIT `b82d612` (shallow clone) |
| Version | LuaJIT 2.1.1796932516 |
| Compiler | gcc (Ubuntu 15.2.0-16ubuntu1) 15.2.0 |
| OS / arch | Linux, x86_64 |
| Build | `make -j$(nproc)` (default flags) |

## Smoke build check

`./check.sh` builds the tree, runs a trivial Lua sanity assertion, and executes
every `test/regression/*.lua` script. Result at bootstrap: **OK**.

## Benchmarks

No benchmark harness yet (`bench/run_bench.sh` is created in Phase 1). The
first entries here will record median runtime (best of N runs) plus `luajit -jv`
trace/abort counts per benchmark.
