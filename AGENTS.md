# Project Goal: Make LuaJIT Faster

## Mission
Autonomously discover bottlenecks in LuaJIT (`src/`), implement safe speedups, and maintain an accurate upstream comparison in `SHOWCASE.md`.

## Non-Negotiable Rules
1. **Read context first:** Read `TASKS.md`, the last ~40 lines of `BENCH_LOG.md`, and `git log -n 5 --oneline`.
2. **Every optimization iteration MUST modify `src/`:** Do not do test-only, benchmark-only, or doc-only iterations (except dedicated discovery turns when `TASKS.md` has 0 unchecked items).
3. **Keep `TASKS.md` lean (<100 lines):** Never modify `AGENTS.md` or `.github/`. When checking off a task, keep the `[x]` entry to **one short line + commit hash**; put full details in `BENCH_LOG.md` and `SHOWCASE.md`.
4. **Prioritize real impact over microbenchmark tricks:** Prefer optimizations that improve multi-benchmark geometric mean, macro workloads, trace recording, IR/register allocation, GC, or core C hot paths—never sacrifice correctness or FFI/5.1 semantics.
5. **Pair every `src/` change with 1 focused regression test** in `test/regression/`.
6. **Prove speedup & showcase it:**
   - Run same-runner A/B benchmarks (baseline vs modified) + deterministic `-jv` / `-jdump` / allocator checks. Revert if there is no clear win.
   - Update `BENCH_LOG.md` and **`SHOWCASE.md`** (including upstream vs current `HEAD` total/geomean `% faster`, per-optimization `%` gains, and updating any upstream comparison dataset checked by `test_showcase.lua`).
7. **Quality & cleanliness:**
   - Never mark `[x]` or commit unless `./check.sh` exits `0`.
   - Never commit build artifacts (`*.o`, `*.a`, `*.so`, `src/luajit`, `src/minilua`, `src/buildvm*`).
   - Make local commits only (`git commit`); do not run `git push`.
