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
every `test/regression/*.lua` and `test/unit/*.lua` script. Result at bootstrap: **OK**.

## Unit tests

`test/unit/` is a deterministic, self-contained suite (no network required) that
is run by `./check.sh`. It uses the shared helper `test/unit/lib/tap.lua`.

| File | Covers | Assertions |
| --- | --- | --- |
| `test_core.lua` | control flow, goto, strings, tables, closures, varargs, metatables, coroutines, errors, math | 46 |
| `test_bit.lua` | `bit.*` operations | 13 |
| `test_ffi.lua` | `ffi.cdef`, structs, arrays, casts, `ffi.string`, cdata | 14 |
| `test_jit.lua` | `jit.status`/`flush`/`off`/`on`, hot-loop results, trace creation via `jit.util` | 28 |

Baseline total: **101 assertions, all passing**. The external
`LuaJIT/LuaJIT-test` corpus is not vendored because the current environment has
no network access; this is tracked as a follow-up in `TASKS.md`.

## Benchmarks

No benchmark harness yet (`bench/run_bench.sh` is created in Phase 1). The
first entries here will record median runtime (best of N runs) plus `luajit -jv`
trace/abort counts per benchmark.
