# LuaJIT `src/` Optimization Queue
Keep this file under 80 lines. Only add tasks that modify `src/`. Full
measurements, A/B tables and regression notes for every done item live in
`BENCH_LOG.md` (section per phase); this file only keeps the index.

## Done (one line + commit; details archived in `TASKS_OLD.md`)
- [x] Ph36-67: string/buffer/format/pattern/JIT/GC/sort/table phases (`547fb0c`..`140b4a6`)
- [x] Ph68-72: table node reuse, decimal writers, GC string sweep, intern chain walk, allocator free path (`984ad63`..`4f472db`)
- [x] Ph73: split `lj_str_new()` miss path into cold noinline helper (`c1c800e`)
- [x] Ph74: cache `lj_str_haspattern()` in `GCstr.hashalg` bits with byte table (`0e1527f`)
- [x] Ph75: lean fixed-string `string.find()` leaf + inline arg fast paths (`1e3cf1b`)
- [x] Ph76: literal-run `match()` loop + long-run `gsub()` fast path (`cfc6527`)
- [x] Ph77: allocator smallbin/dv split + lean large-treebin merge checks (`61440a8`)

## Queue
- [ ] Make `capture_to_close()` O(1) (`lib_string.c:196-203`, 7.6% of the text macro): track the innermost unfinished capture in `MatchState` across `start_capture()`/`end_capture()` backtracking instead of scanning down from `level`; keep `LJ_ERR_STRPATC` for an unmatched `)`, and add a nested/backtracking capture regression test.
- [ ] Reduce `match()` per-call overhead (`lib_string.c:965-1148`, 63.7% of the text macro; lines `:965/:967/:970/:1148` ~38%, 5 saved registers + 0x20 stack): move cold `%b`/`%f`/capture cases out of line and/or shrink register pressure and `ms->depth` memory traffic (the depth increment also shows up inlined in `bclass_expand`); preserve `LJ_MAX_XLEVEL` and all pattern semantics.
- [ ] Specialize the intern hit/miss hot path (`lj_str.c:640,707,713`; 24.1% `lj_str_new` + 12.3% `lj_str_new_miss` in the alloc macro, 9.9% + 2.1% in JSON, 6.9% + 2.0% in the suite): split short/long-key validation and remove redundant length/header/secondary-hash reloads on misses, and measure hit-cache sizing/indexing for L1 pressure on alloc-heavy churn; keep hashes, `sid`, GC rescue and rehash invariants identical.
- [ ] Streamline the table lifecycle (`lj_tab_free()` 8.1%, `lj_tab_dup()` 2.3%, `newtab()` 2.1% of the tables macro; `lj_tab_free()` line `lj_tab.c:220` alone 5.2%): add a lean colocated/no-hash free path, bulk-copy small template hash nodes in `lj_tab_dup()`, and trim redundant `newtab()` initialization; add a colocated/allocated/hash + metatable-key teardown/copy regression test.
- [ ] Cut general GC sweep/mark cost (`gc_onestep` 4.7% alloc / 3.1% JSON / 2.0% suite; `gc_sweep` 3.8% tables / 1.9% JSON; `propagatemark` 4.2% tables / 2.0% alloc): trim per-object branches and strong-table traversal work (`lj_gc.c:243-246,472-474`) without child-prefetch experiments already rejected in phase 64; regression for live/dead mixes, weak tables and thread open-upvalues.

## Avoid (already done or measured/rejected)
- ph61's `9acbfe3` all-empty four-chain grouping (replaced: real intern tables are 50-76% non-empty, so the group test only adds loads).
- ph42c cdata int64 `%` node reuse; ph43/44/44b/45 `wfnum` G14/integral/k-8 and `wint`/`wuint9` number formatting; ph46 pattern prefix scans; ph47 payload copy; ph48 pool/shrink; ph49 short-key hash inline; ph50 const-int `%` fold; ph51 bracket classes; ph52 bump chunks; ph53 upvalue-free FNEW/UCLO recording; ph54 internalized `table.sort`; ph60 `lj_tab_newkey` fast/slow split, `clearhpart` range clearing and clear-only-non-nil keys (all neutral; the last is also incorrect because main-position hash slots live below `freetop`). Do not re-add a fixed pool budget or an eager `poolput` growth (both regress `iter/next`/`iter/pairs`), and do not drop the per-class chunk charge from the retention budget (variant C measured `iter/next` +15% and `string/format` +10% against phase 52).
