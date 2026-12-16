# LuaJIT `src/` Optimization Queue
Keep this file under 80 lines. Only add tasks that modify `src/`. Full
measurements, A/B tables and regression notes for every done item live in
`BENCH_LOG.md` (section per phase); this file only keeps the index.

## Done (one line + commit; details archived in `TASKS_OLD.md`)
- [x] Ph36-59: 24 string/buffer/format/pattern/JIT/GC/sort phases (`547fb0c`..`9ae0ee2`)
- [x] Ph60-67: `#t` hint, 4-wide intern sweep, compiled class descriptors, dense concat, GC prefetch, gsub setup, intern hit cache, FNEW upvalue resolution (`78b09fd`..`140b4a6`)

## Queue
- [ ] Table insertion: pass the already-probed main hash node from
  `lj_tab_setstr()`/`lj_tab_setinth()`/`lj_tab_set()` into an internal
  `lj_tab_newkey` entry point instead of calling `hashkey()`/`hashstr()`/
  `hashnum()` a second time on every miss. Profile: `lj_tab_setstr` +
  `lj_tab_newkey` + `hashkey` are ~17% of the keys macro (full macro 1.75% +
  1.52% + 0.73%, suite `lj_tab_newkey` 0.55%). Keep Brent rechain/rehash
  semantics; do not repeat the rejected ph60 fast/slow split. Add a
  collision/rehash regression test.
- [ ] String intern miss: guard the secondary-hash low-bit test on the existing
  `g->str.second` flag and split out a primary-only chain walk when it is
  clear, so the common lookup never branches on the loaded bucket pointer's
  marker (`lj_str.c:621`, 45% of `lj_str_new` samples, 14.8% of macro samples;
  chain-next load 8.3%). Must preserve `LJ_STR_MAXCOLL`, rehash-chain marking
  and resize `newsecond`; add a secondary-chain + resize regression test.
- [ ] GC string sweep: in `gc_onestep`'s four-chain batch, prefetch the next
  non-empty chain heads before calling `gc_sweepstr()` on the current one, and
  skip writing an unchanged chain head back when no string in it died.
  Profile: `gc_onestep` 9.9% of the macro, `gc_sweepstr` `nextgc` load line
  `lj_gc.c:506` 8.0% of samples. Keep phase64's within-chain prefetch,
  `GCSWEEPSTRMAX` batching and `GCSWEEPCOST` accounting; add sweep/weak-table
  regression coverage.
- [ ] Allocator free: add a small-chunk fast path in `lj_alloc_free()` for the
  common both-neighbours-in-use case (`pinuse(p) && cinuse(next)`, not top/dv)
  straight into `insert_small_chunk()`, with the backward/forward consolidation
  paths split into cold helpers. Profile: `lj_alloc_free` 6.7% macro / 7.9%
  upstream, hotspot lines 1372/1400/1415. Preserve `IS_DIRECT_BIT`, top/dv,
  trim and `release_checks`; add a fragmentation/consolidation regression test.
- [ ] Fixed-width decimal formatting: split `strfmt_wdec32rev()` and
  `strfmt_wdec64rev()` in `lj_strfmt.c` at 1e4/1e8 into independent digit
  groups, like `lj_strfmt_wint()` already does for forward writes, to break the
  serial `/100` dependency chain behind `lj_strfmt_putfxint()`. Profile: suite
  `lj_strfmt_wint` 1.52% + `lj_strfmt_putfxint` 0.74%, macro format row 0.73%;
  not the rejected `wfnum`/G14/k-8 or `wint`/`wuint9` paths. Cover zero, signed,
  precision/width and 64-bit cases in a regression test.

## Avoid (already done or measured/rejected)
- ph61's `9acbfe3` all-empty four-chain grouping (replaced: real intern tables are 50-76% non-empty, so the group test only adds loads).
- ph42c cdata int64 `%` node reuse; ph43/44/44b/45 `wfnum` G14/integral/k-8 and `wint`/`wuint9` number formatting; ph46 pattern prefix scans; ph47 payload copy; ph48 pool/shrink; ph49 short-key hash inline; ph50 const-int `%` fold; ph51 bracket classes; ph52 bump chunks; ph53 upvalue-free FNEW/UCLO recording; ph54 internalized `table.sort`; ph60 `lj_tab_newkey` fast/slow split, `clearhpart` range clearing and clear-only-non-nil keys (all neutral; the last is also incorrect because main-position hash slots live below `freetop`). Do not re-add a fixed pool budget or an eager `poolput` growth (both regress `iter/next`/`iter/pairs`), and do not drop the per-class chunk charge from the retention budget (variant C measured `iter/next` +15% and `string/format` +10% against phase 52).
