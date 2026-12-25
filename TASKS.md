# LuaJIT `src/` Optimization Queue
Keep this file under 80 lines. Only add tasks that modify `src/`. Full
measurements, A/B tables and regression notes for every done item live in
`BENCH_LOG.md` (section per phase); this file only keeps the index.

## Done (one line + commit; details archived in TASKS_OLD.md / BENCH_LOG.md)
- [x] Ph36-104: string/buffer/format/pattern/JIT/GC/sort/table/allocator phases (`547fb0c`..`60b3b56`; `TASKS_OLD.md`, `eb502c5`)
- [x] Ph106-119: int/nil helpers, short classes, TGETS, strscan, DSE UCLO, insert shift, closures, sort, dense append/len, string sweep batches, lean intern (`6ef4bfa`..`a4b1133`; `TASKS_OLD.md`)
- [x] Ph120-129: dense/default sorts, batched `%q`, class pair/capture/scan leaves, generation-cached `gmatch`/`gsub`, `string.format` parse/conversion paths, GC sweep/allocator trims (`796e063`..`d455403`; `TASKS_OLD.md`, `BENCH_LOG.md`)
## Queue (post-phase-129 discovery profiling; details in `BENCH_LOG.md`)
- [ ] Specialize dense all-double default `table.sort()` in `src/lib_table.c`: classify all-double arrays and add `auxsort_dbl_dense()` with direct `.n` compare/swap and a double pivot (no per-comparison `tvisint` tag checks), keeping int/mixed/hash/metatable paths and NaN/error semantics; `tables` macro `auxsort_num_dense` 70.59%.
- [ ] Add direct in-place width/zero-padded `%x`/`%X` emission in `lj_strfmt_putfxint()` (`src/lj_strfmt.c`) while preserving `%#`, precision, left-align and uppercase rules; `format` macro `putfxint` 13.11%.
- [ ] Trim the JIT coroutine resume/yield/wrap continuation path in `src/vm_x64.dasc` (and `src/lib_base.c` if needed): specialize the resume/wrap/yield handoff and `cont_stitch`/`cont_dispatch` result copies without changing stack moves, errors, hooks or wrap error propagation; `coroutine` macro leaders `lj_vm_exit_interp` 25.57%, `lj_ff_coroutine_resume` 17.05%, `lj_cont_stitch` 13.64%, `lj_cont_dispatch` 11.36%.
- [ ] Streamline lexer/parser hot loops in `src/lj_lex.c`/`src/lj_parse.c`: source-slice contiguous identifier/keyword scans in `lex_scan()` instead of per-char `lex_savenext`/`sb` copies, and trim `expr_discharge()`/`fs_fixup_k()` branches; `parse` macro leaders `lex_scan` 8.78%, `expr_discharge` 5.85%, `fs_finish` 5.85%, `lj_lex_next` 3.90%.
- [ ] Add a cached deterministic fixed-delimiter/multi-capture `string.find()` leaf in `src/lib_string.c` (literal runs around up to three simple class/class+ captures, e.g. the JSON field pattern) that bypasses `MatchState`/`pattern_prefix()`/recursive `match()` and falls back on ambiguous/unsupported shapes; JSON macro `match` 14.01%, `str_find_aux` 4.46%.

## Avoid (already done or measured/rejected)
- ph61's `9acbfe3` all-empty four-chain grouping (replaced: real intern tables are 50-76% non-empty, so the group test only adds loads).
- ph42c cdata int64 `%` node reuse; ph43/44/44b/45 `wfnum` G14/integral/k-8 and `wint`/`wuint9` number formatting; ph46 pattern prefix scans; ph47 payload copy; ph48 pool/shrink; ph49 short-key hash inline; ph50 const-int `%` fold; ph51 bracket classes; ph52 bump chunks; ph53 upvalue-free FNEW/UCLO recording; ph54 internalized `table.sort`; ph60 `lj_tab_newkey` fast/slow split, `clearhpart` range clearing and clear-only-non-nil keys (all neutral; the last is also incorrect because main-position hash slots live below `freetop`). Do not re-add a fixed pool budget or an eager `poolput` growth (both regress `iter/next`/`iter/pairs`), and do not drop the per-class chunk charge from the retention budget (variant C measured `iter/next` +15% and `string/format` +10% against phase 52); do not replace phase-82 pointer-increment `lj_tab_dup()` copies with memcpy/unrolled small-template variants (slower/mixed).
- `fold_intmod_magic` (`src/lj_opt_fold.c`) expands non-power-of-two constant `%`; the latest `ffi/copy_big` refresh reads +26.4% (9.690 vs 7.669 ms) with layout sensitivity, so do not expand or remove it without a direct A/B on that row.
