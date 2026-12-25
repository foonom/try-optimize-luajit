# LuaJIT `src/` Optimization Queue
Keep this file under 80 lines. Only add tasks that modify `src/`. Full
measurements, A/B tables and regression notes for every done item live in
`BENCH_LOG.md` (section per phase); this file only keeps the index.

## Done (one line + commit; details archived in `TASKS_OLD.md`)
- [x] Ph36-104 + Tasks 1-5: string/buffer/format/pattern/JIT/GC/sort/table/allocator phases (`547fb0c`..`60b3b56`; index `eb502c5`, `TASKS_OLD.md`)
- [x] Ph106-110: inline int/nil helpers, short pattern classes, direct `TGETS`, paired-digit strscan, DSE call barrier (`6ef4bfa`..`bbda27b`; `TASKS_OLD.md`)
- [x] Ph111-119: insert shift, short-frac strscan, closure alloc, gsub class leaf, two-operand concat, all-number sort, paired dense append/len, pattern close-tail/class aliases, 256-chain sweep batches, lean short-string intern/alloc (`a893008`..`a4b1133`; `TASKS_OLD.md`)
- [x] Ph120: dense-array direct-slot default `table.sort()` (`796e063`; `BENCH_LOG.md`)
- [x] Ph121: batched quoted-string escape emission in `strfmt_putquotedlen()` (`35ba8e2`; `BENCH_LOG.md`)

## Queue (post-phase-119 discovery; profiling in `BENCH_LOG.md`)
- [ ] **Adjacent single-byte class-pair dispatch** in `match()` (`src/lib_string.c:1481-1673`), compiled-class `string_gsub_class*()` (`2865+`) and `gmatch` leaves (`2387+`, `2435+`): profiles put `match` at 22-30%, `bclass_find_start` at 8-14% (`methods`/`text`/`parse`), and candidate `%a%a`/`[a-z][a-z]` `gsub` are slower than upstream (about +27-38% and +10%) while `%d%d`/`%a+` are faster; pre-validate adjacent one-byte class atoms and advance both without per-byte descriptor/switch round-trips.
- [ ] **Chunked decimal accumulation in `lj_strscan_scan()`** (`src/lj_strscan.c:381-611`, generic `strscan_dec()` dispatch at `601`): `parse` candidate `lj_strscan_scan` 28.57% (line samples `446/434/436/611/383`) and `json` 4.69%; extend the 1..9-digit integer and short fractional fast paths with 4/8-digit chunk accumulation/validation for 10-19-digit plain integers and longer plain decimals, preserving leading-zero/octal/hex/suffix/overflow and exact rounding semantics.
- [ ] **Lean compiled-class repeat/capture-close leaf** in `bclass_expand()` (`src/lib_string.c:1204-1224`), `expand_capture_close()` (`1340-1402`) and `gmatch` leaves (`2387+`/`2435+`): `parse`/`text` candidate profiles show `bclass_expand` 14.0-14.3%, `expand_capture_close` 7.0-7.1% and `gmatch_aux` 4.3-8.8%; specialize the common class-run + capture-tail shape without duplicating phase-117 helpers or phase-118 sweep batches, validating descriptor tags on eviction/callback paths.

## Avoid (already done or measured/rejected)
- ph61's `9acbfe3` all-empty four-chain grouping (replaced: real intern tables are 50-76% non-empty, so the group test only adds loads).
- ph42c cdata int64 `%` node reuse; ph43/44/44b/45 `wfnum` G14/integral/k-8 and `wint`/`wuint9` number formatting; ph46 pattern prefix scans; ph47 payload copy; ph48 pool/shrink; ph49 short-key hash inline; ph50 const-int `%` fold; ph51 bracket classes; ph52 bump chunks; ph53 upvalue-free FNEW/UCLO recording; ph54 internalized `table.sort`; ph60 `lj_tab_newkey` fast/slow split, `clearhpart` range clearing and clear-only-non-nil keys (all neutral; the last is also incorrect because main-position hash slots live below `freetop`). Do not re-add a fixed pool budget or an eager `poolput` growth (both regress `iter/next`/`iter/pairs`), and do not drop the per-class chunk charge from the retention budget (variant C measured `iter/next` +15% and `string/format` +10% against phase 52); do not replace phase-82 pointer-increment `lj_tab_dup()` copies with memcpy/unrolled small-template variants (slower/mixed).
- `fold_intmod_magic` (`src/lj_opt_fold.c`) expands non-power-of-two constant `%`; the latest `ffi/copy_big` refresh reads +26.4% (9.690 vs 7.669 ms) with layout sensitivity, so do not expand or remove it without a direct A/B on that row.
