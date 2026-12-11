# Project Goal: Make LuaJIT Faster (`src/`)

## Mission
Deliver measurable speedups and compilation improvements in LuaJIT's C/DynASM implementation (`src/`). The test and benchmark suites already exist to guard correctness and verify speedups; do **not** spend iterations expanding test suites or writing planning documents unless paired with an optimization in `src/`.

## Non-Negotiable Rules
1. **Read context first:** Read `TASKS.md`, the last ~40 lines of `BENCH_LOG.md`, and `git log -n 5 --oneline`.
2. **Every iteration MUST modify `src/`:** Do not run test-only, benchmark-only, doc-only, or refactor-only iterations. Each commit must implement a real performance improvement in `src/` (unless fixing a broken build on `HEAD`).
3. **Strict scope & immutable rules:**
   - **Never** modify `AGENTS.md` or `.github/`.
   - **Never** add new test/benchmark phases to `TASKS.md`. Only check off the task you completed, or split one large `src/` optimization into smaller `src/` sub-steps (keep `TASKS.md` under 150 lines).
4. **Preserve full LuaJIT compatibility:** Never sacrifice correctness, 5.1/JIT semantics, FFI behavior, or safety checks just to win a microbenchmark.
5. **Pair every `src/` change with a targeted test:** Add *one* focused regression test in `test/regression/` proving the optimized path behaves identically on edge cases.
6. **Prove the speedup objectively (same-runner A/B):**
   - Measure `HEAD` (baseline) vs your modified build **back-to-back in the same session** using `bench/run_bench.sh` (interleaved runs) AND deterministic metrics where relevant: `luajit -jv` (fewer trace aborts / side exits) or `luajit -jdump` (fewer IR instructions / smaller hot mcode).
   - If the change does not measurably improve runtime, trace compilation, or instruction count—or causes regressions elsewhere—**revert it and try a different approach** instead of committing dead weight.
7. **Quality & cleanliness gates:**
   - Never mark a task `[x]` or commit unless `./check.sh` exits `0`.
   - Never commit build artifacts (`*.o`, `*.a`, `*.so`, `src/luajit`, `src/minilua`, `src/buildvm*`).
   - Make local commits only (`git commit ...`); do **not** run `git push` (CI pushes verified commits).

## High-Value LuaJIT `src/` Optimization Areas
Prefer small, surgical changes in:
- **Trace recording (`src/lj_record.c`, `src/lj_ffrecord.c`):** Eliminate common `NYI` trace aborts or unnecessary side-exit fallbacks in hot stdlib/table/string/FFI operations.
- **IR optimization (`src/lj_opt_fold.c`, `src/lj_opt_mem.c`, `src/lj_opt_narrow.c`, `src/lj_opt_sink.c`, `src/lj_opt_dce.c`):** Add algebraic simplifications, redundant guard elimination, better load/store forwarding, or allocation sinking.
- **Codegen (`src/lj_asm.c`, `src/lj_asm_x86.h`, `src/vm_x86.dasc`):** Reduce redundant instructions, spill/reload traffic, or branch mispredictions in hot paths.
- **C runtime hot paths (`src/lj_tab.c`, `src/lj_str.c`, `src/lj_strfmt.c`, `src/lj_gc.c`, `src/lj_meta.c`, `src/lj_carith.c`):** Improve fast-path inlining, branch hints (`LJ_LIKELY`/`LJ_UNLIKELY`), hash/array lookup paths, or GC/allocation overhead.
