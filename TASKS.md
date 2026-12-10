# LuaJIT Autonomous Roadmap
This is a draft and must be expanded upon and revised.

## Phase 0: Bootstrap Repo & Baseline
- [ ] Clone upstream LuaJIT (`https://github.com/LuaJIT/LuaJIT.git`) into the repository (preserving `.github/`, `AGENTS.md`, `TASKS.md`, `check.sh`), build `src/luajit`, and verify `./check.sh` passes.
- [ ] Clone or vendor LuaJIT test suites into `test/` and wire them into `./check.sh`.

## Phase 1: Benchmark & Trace Diagnostics Harness
- [ ] Create `bench/run_bench.sh` and core microbenchmarks (`bench/*.lua`) covering numeric loops, table operations, string manipulation, coroutines, many standard algorithms, and FFI calls, logging median runtime and `luajit -jv` trace/abort counts to `BENCH_LOG.md`.
- [ ] Add regression test runner in `test/regression/` executed by `./check.sh`.

## Phase 2: Targeted Optimizations & Regression Hardening
- [ ] Audit `luajit -jv` trace aborts across `bench/*.lua`, document findings in `BENCH_LOG.md`, and add subtasks below for the top optimization opportunities.
- [ ] Implement first targeted hotspot or trace-abort optimization with regression tests and verify improvement against baseline.
