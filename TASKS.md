# LuaJIT `src/` Optimization Queue
Keep this file under 80 lines. Only add tasks that modify `src/`. Full
measurements, A/B tables and regression notes for every done item live in
`BENCH_LOG.md` (section per phase); this file only keeps the index.

## Done (one line + commit; details archived in `TASKS_OLD.md`)
- [x] Ph36-59: 24 string/buffer/format/pattern/JIT/GC/sort phases (`547fb0c`..`9ae0ee2`, details in `TASKS_OLD.md`)
- [x] Ph60: per-table `#t` border hint in `GCtab` (`78b09fd`)

## Queue
- [ ] Extend compiled bracket-class bitmaps to `singlematch`, `min_expand`, default `match` tests and `%f` frontier in `src/lib_string.c` (keep short-subject/long-class fallbacks). Profile: macro `matchbracketclass`/`classend`/`singlematch` ~4.0% with 19.8M/26.1M/58.2M calls.
- [ ] Skip runs of empty intern-table chains with wider zero scanning in `GCSweepstring` (`src/lj_gc.c`) while keeping per-chain `GCSWEEPCOST`, `GCSWEEPSTRMAX`, pool pressure and shrink behavior. Profile: suite `gc_onestep` 5.57% (2.96M calls), macro `gc_sweepstr` lines ~6%.

## Avoid (already done or measured/rejected)
- ph42c cdata int64 `%` node reuse; ph43/44/44b/45 `wfnum` G14/integral/k-8 and `wint`/`wuint9` number formatting; ph46 pattern prefix scans; ph47 payload copy; ph48 pool/shrink; ph49 short-key hash inline; ph50 const-int `%` fold; ph51 bracket classes; ph52 bump chunks; ph53 FNEW/UCLO recording; ph54 internalized `table.sort`; ph60 `lj_tab_newkey` fast/slow split, `clearhpart` range clearing and clear-only-non-nil keys (all neutral; the last is also incorrect because main-position hash slots live below `freetop`). Do not re-add a fixed pool budget or an eager `poolput` growth (both regress `iter/next`/`iter/pairs`), and do not drop the per-class chunk charge from the retention budget (variant C measured `iter/next` +15% and `string/format` +10% against phase 52).
