# Project Goal: LuaJIT Optimization, Unit Tests & Regression Suite

## Mission
Incrementally optimize LuaJIT (`src/`) while maintaining a comprehensive unit test, regression test, and benchmark suite (`test/regression/`, `bench/`). Remember, the primary goal is a FASTER LuaJIT. All other tasks are complementary.

## Rules for Every Iteration
1. Read `TASKS.md`, `BENCH_LOG.md` (if present), and `git log -n 5 --oneline` first.
2. Work on **one** unchecked task in `TASKS.md` per iteration. Focus on optimization.
3. You **are allowed and encouraged** to update `TASKS.md`, `BENCH_LOG.md`, `PLAN.md`, and`AGENTS.md` (e.g., splitting a large task into smaller subtasks, documenting discovered hotspots, or recording benchmark baselines).
4. Optimize LuaJIT without sacrificing any functionality.
5. Every optimization or bug fix must be paired with a deterministic regression test in `test/regression/`.
6. Never mark a task `[x]` or commit broken code unless `./check.sh` exits `0`.
7. Commit and push each code edit with a clear message before exiting or continuing.
