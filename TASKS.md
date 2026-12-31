# LuaJIT `src/` Optimization Queue
Keep this file under 80 lines. Only add tasks that modify `src/`. Full
measurements, A/B tables and regression notes for every done item live in
`BENCH_LOG.md` (section per phase); this file only keeps the index.

## Done (one line + commit; details archived in TASKS_OLD.md / BENCH_LOG.md)
- [x] Ph36-104: string/buffer/format/pattern/JIT/GC/sort/table/allocator phases (`547fb0c`..`60b3b56`; `TASKS_OLD.md`, `eb502c5`)
- [x] Ph106-119: int/nil helpers, short classes, TGETS, strscan, DSE UCLO, insert shift, closures, sort, dense append/len, string sweep batches, lean intern (`6ef4bfa`..`a4b1133`; `TASKS_OLD.md`)
- [x] Ph120-129: dense/default sorts, batched `%q`, class pair/capture/scan leaves, generation-cached `gmatch`/`gsub`, `string.format` parse/conversion paths, GC sweep/allocator trims (`796e063`..`d455403`; `TASKS_OLD.md`, `BENCH_LOG.md`)
- [x] Ph130: dense all-double default `table.sort()` direct `.n` pivot/swaps (`5a9284c`; `BENCH_LOG.md`, `SHOWCASE.md`)
- [x] Ph131: byte-pair hex table and `%#` direct width/zero/left `%x`/`%X` (`18a5c6b`; `BENCH_LOG.md`, `SHOWCASE.md`)
- [x] Ph132: cached deterministic three-capture class-run `string.find()` leaf (`2e120c6`; `BENCH_LOG.md`, `SHOWCASE.md`)
- [x] Ph133: source-sliced identifier/keyword lexing and direct keyword classification (`e8af8fe`; `BENCH_LOG.md`, `SHOWCASE.md`)
- [x] Ph134: lean JIT coroutine resume/yield/wrap continuation paths (`ee55856`; `BENCH_LOG.md`, `SHOWCASE.md`)
- [x] Ph135: lower constant-base `2 ^ int`/`math.pow(2, int)` to `IR_LDEXP` (`7bbe78a`; `BENCH_LOG.md`, `SHOWCASE.md`)
- [x] Ph136: fused explicit `next(t,k)` key lookup/traversal (`9bc33b6`; `BENCH_LOG.md`, `SHOWCASE.md`)
- [x] Ph137: fuse 2..4 argument `string.char()` into one direct string intern call (`b08c89e`; `BENCH_LOG.md`, `SHOWCASE.md`)
- [x] Ph138: direct plain `%.Nf` decimal-grid formatting fast path (`464a634`; `BENCH_LOG.md`, `SHOWCASE.md`)
- [x] Ph139: direct `table.concat()` integral/eighth-fraction G14 numeric writer (`b06dc15`; `BENCH_LOG.md`, `SHOWCASE.md`)
- [x] Ph140: inline JIT array successor for explicit `next(t,k)` (`62d8919`; `BENCH_LOG.md`, `SHOWCASE.md`)
- [x] Ph141: inline numeric-array serializer fast paths + pooled colocated tables (`791c4b8`; `BENCH_LOG.md`, `SHOWCASE.md`)
- [x] Ph142: inline short fixed-string scanning in `lj_str_find()` (`41b9c07`; `BENCH_LOG.md`, `SHOWCASE.md`)
- [x] Ph143: inline plain `%.Nf` writer with `lj_strfmt_wint_core()` in `lj_strfmt_num.c` (`a27f680`; `BENCH_LOG.md`, `SHOWCASE.md`)
- [x] Ph144: x64 8-byte word paths for `string.lower`/`upper`/`reverse` (`d916408`; `BENCH_LOG.md`, `SHOWCASE.md`)
- [x] Ph145: inline JIT array-part `ITERN` traversal in `lj_record.c` (`ee298a1`; `BENCH_LOG.md`, `SHOWCASE.md`)
- [x] Ph146: narrow integral numeric modulo divisors in `lj_opt_narrow_mod()` (`e93696c`; `BENCH_LOG.md`, `SHOWCASE.md`)
- [x] Ph147: fold single in-range negative-index `string.byte` endpoint guards (`82ea9fa`; `BENCH_LOG.md`, `SHOWCASE.md`)
- [x] Ph148: direct precision-padded `%x`/`%X` emission in `lj_strfmt_putfxint()` (`76799d8`; `BENCH_LOG.md`, `SHOWCASE.md`)
- [x] Ph149: guarded inline `string.buffer:reserve()` fast path (`1b8bec0`; `BENCH_LOG.md`, `SHOWCASE.md`)
- [x] Ph150: fold width-padded `%c` buffer chains into length/byte folds (`579c865`; `BENCH_LOG.md`, `SHOWCASE.md`)
- [x] Ph151: fold `#tostring(int)` to a decimal-length helper (`5fb979d`; `BENCH_LOG.md`, `SHOWCASE.md`)
- [x] Ph152: fold width/precision `%s` and `%q` buffer-chain lengths (`e7ac3c1`; `BENCH_LOG.md`, `SHOWCASE.md`)
- [x] Ph153: fold `lj_strfmt_putfxint()` buffer chains into length/byte folds (`8de8f7e`; `BENCH_LOG.md`, `SHOWCASE.md`)
- [x] Ph154: inline small-copy path in `lj_buf_putmem()` (`d2ca2a9`; `BENCH_LOG.md`, `SHOWCASE.md`)
- [x] Rewrite README.md to match optimized tree and current harness (`9bc33b6`)
## Queue
- [ ] (none currently; add only `src/` optimization tasks after the next discovery profile)

## Avoid (already done or measured/rejected)
- ph61's `9acbfe3` all-empty four-chain grouping (replaced: real intern tables are 50-76% non-empty, so the group test only adds loads).
- ph42c cdata int64 `%` node reuse; ph43/44/44b/45 `wfnum` G14/integral/k-8 and `wint`/`wuint9` number formatting; ph46 pattern prefix scans; ph47 payload copy; ph48 pool/shrink; ph49 short-key hash inline; ph50 const-int `%` fold; ph51 bracket classes; ph52 bump chunks; ph53 upvalue-free FNEW/UCLO recording; ph54 internalized `table.sort`; ph60 `lj_tab_newkey` fast/slow split, `clearhpart` range clearing and clear-only-non-nil keys (all neutral; the last is also incorrect because main-position hash slots live below `freetop`). Do not re-add a fixed pool budget or an eager `poolput` growth (both regress `iter/next`/`iter/pairs`), and do not drop the per-class chunk charge from the retention budget (variant C measured `iter/next` +15% and `string/format` +10% against phase 52); do not replace phase-82 pointer-increment `lj_tab_dup()` copies with memcpy/unrolled small-template variants (slower/mixed).
- `fold_intmod_magic` (`src/lj_opt_fold.c`) expands non-power-of-two constant `%`; the post-phase-137 `ffi/copy_big` refresh reads +30.3% (10.601 vs 8.135 ms) with layout sensitivity, so do not expand or remove it without a direct A/B on that row.
