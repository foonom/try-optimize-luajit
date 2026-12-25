# LuaJIT `src/` Optimization Queue
Keep this file under 80 lines. Only add tasks that modify `src/`. Full
measurements, A/B tables and regression notes for every done item live in
`BENCH_LOG.md` (section per phase); this file only keeps the index.

## Done (one line + commit; details archived in `TASKS_OLD.md`)
- [x] Ph36-104 + Tasks 1-5: string/buffer/format/pattern/JIT/GC/sort/table/allocator phases (`547fb0c`..`60b3b56`; index `eb502c5`, `TASKS_OLD.md`)
- [x] Ph106-110: inline int/nil helpers, short pattern classes, direct `TGETS`, paired-digit strscan, DSE call barrier (`6ef4bfa`..`bbda27b`; `TASKS_OLD.md`)
- [x] Ph111-119: insert shift, short-frac strscan, closure alloc, gsub class leaf, two-operand concat, all-number sort, paired dense append/len, pattern close-tail/class aliases, 256-chain sweep batches, lean short-string intern/alloc (`a893008`..`a4b1133`; `TASKS_OLD.md`)
- [x] Ph120-124: dense default sort, batched `%q`, adjacent class pairs, chunked decimal scan, compiled-class capture leaves (`796e063`..`d3cb8a1`; `TASKS_OLD.md`)
- [x] Ph125: dense direct-slot defaults for `table.sort()` (`ef32335`; `BENCH_LOG.md`)
- [x] Ph126: generation-cached revalidation + lean class-run capture shapes in `gmatch`/`gsub` (`5a62c9c`; `BENCH_LOG.md`)

## Queue (post-phase-126 discovery profiling; details in `BENCH_LOG.md`)
- [ ] `src/lj_strfmt.c`: cut `string.format` parse/dispatch overhead in `lj_strfmt_putarg()`/`lj_strfmt_parse()` (4.4%+4.4% of `fmt`; hot `597/618/683` and `35/41/93`) by scanning literal runs to the next `%` and adding a lean no-flag `%d`/`%s`/`%q` path; preserve `%q`, flags/width/precision and error semantics; add a format regression.
- [ ] `src/lj_gc.c` + `src/lj_alloc.c`: trim GC/allocator churn (`fmt` `gc_onestep` 20.7% and `gc_sweepstr:538/540/543/544`; `gc` `gc_onestep` 13.7%/`gc_sweep` 6.3%; `alloc` `free_forward_large` 6.2%/`free_backward` 6.2%): streamline mostly-alive `gc_sweepstr()` chain walking and `free_forward_large()`/`free_backward()` merge bookkeeping (`lj_alloc.c:1439/1445/1501/1548`), preserving recycle order, 256-chain batches, treebin invariants and GC pacing; add a stress regression.
- [ ] `src/lib_string.c`: speed compiled-class short-run scans (`regex`/`text` `bclass_scalar_find:573/574`, `bclass_pair_find:818-821`, `bclass_scan_find:761/764/769`): add a direct range/bitmask fast path for common single-range ASCII classes so short gaps skip the 256-byte map indirection and scalar/word dispatch, retaining the map fallback for complex classes; add a class-scan regression.

## Avoid (already done or measured/rejected)
- ph61's `9acbfe3` all-empty four-chain grouping (replaced: real intern tables are 50-76% non-empty, so the group test only adds loads).
- ph42c cdata int64 `%` node reuse; ph43/44/44b/45 `wfnum` G14/integral/k-8 and `wint`/`wuint9` number formatting; ph46 pattern prefix scans; ph47 payload copy; ph48 pool/shrink; ph49 short-key hash inline; ph50 const-int `%` fold; ph51 bracket classes; ph52 bump chunks; ph53 upvalue-free FNEW/UCLO recording; ph54 internalized `table.sort`; ph60 `lj_tab_newkey` fast/slow split, `clearhpart` range clearing and clear-only-non-nil keys (all neutral; the last is also incorrect because main-position hash slots live below `freetop`). Do not re-add a fixed pool budget or an eager `poolput` growth (both regress `iter/next`/`iter/pairs`), and do not drop the per-class chunk charge from the retention budget (variant C measured `iter/next` +15% and `string/format` +10% against phase 52); do not replace phase-82 pointer-increment `lj_tab_dup()` copies with memcpy/unrolled small-template variants (slower/mixed).
- `fold_intmod_magic` (`src/lj_opt_fold.c`) expands non-power-of-two constant `%`; the latest `ffi/copy_big` refresh reads +26.4% (9.690 vs 7.669 ms) with layout sensitivity, so do not expand or remove it without a direct A/B on that row.
