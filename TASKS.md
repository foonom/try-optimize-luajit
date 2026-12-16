# LuaJIT `src/` Optimization Queue
Keep this file under 80 lines. Only add tasks that modify `src/`. Full
measurements, A/B tables and regression notes for every done item live in
`BENCH_LOG.md` (section per phase); this file only keeps the index.

## Done (one line + commit; details archived in `TASKS_OLD.md`)
- [x] Ph36-57: 22 string/buffer/format/pattern/JIT/GC/sort phases (`547fb0c`..`08ff0b8`, details in `TASKS_OLD.md`)

## Queue
- [ ] Extend compiled bracket-class bitmaps to `singlematch`, `min_expand`, default `match` tests and `%f` frontier in `src/lib_string.c` (keep short-subject/long-class fallbacks). Profile: macro `matchbracketclass`/`classend`/`singlematch` ~4.0% with 19.8M/26.1M/58.2M calls.
- [ ] Trim per-call `gmatch_aux` setup in `src/lib_string.c`: reuse pattern prefix/compiled class state and avoid `push_captures` -> `luaL_checkstack` on the zero-capture path. Profile: macro 4.00% (9.36M calls); suite `pattern_prefix` 1.39M, `gmatch_aux` 1.09M calls.
- [ ] Skip runs of empty intern-table chains with wider zero scanning in `GCSweepstring` (`src/lj_gc.c`) while keeping per-chain `GCSWEEPCOST`, `GCSWEEPSTRMAX`, pool pressure and shrink behavior. Profile: suite `gc_onestep` 5.57% (2.96M calls), macro `gc_sweepstr` lines ~6%.
- [ ] Add a fast path for the `buffer:set` copy-on-write/self-set sequence across `src/lj_buf.c`, `src/lib_buffer.c` and `src/lj_ffrecord.c`. Profile: suite `lj_bufx_set` 4.95%; `buffer/set` reads 22.907 vs 24.676 ms (-7.2%).
- [ ] Tighten table hash-part setup/clearing and `lj_tab_newkey`/`rehashtab` paths in `src/lj_tab.c` (touch only used nodes, fuse rehash scan). Profile: suite `lj_tab_newkey` 1.86% (1.25M calls), macro `newtab`/`clearhpart`/`lj_tab_newkey` ~7.5%.

## Avoid (already done or measured/rejected)
- ph42c cdata int64 `%` node reuse; ph43/44/44b/45 `wfnum` G14/integral/k-8 and `wint`/`wuint9` number formatting; ph46 pattern prefix scans; ph47 payload copy; ph48 pool/shrink; ph49 short-key hash inline; ph50 const-int `%` fold; ph51 bracket classes; ph52 bump chunks; ph53 FNEW/UCLO recording; ph54 internalized `table.sort`. Do not re-add a fixed pool budget or an eager `poolput` growth (both regress `iter/next`/`iter/pairs`), and do not drop the per-class chunk charge from the retention budget (variant C measured `iter/next` +15% and `string/format` +10% against phase 52).
