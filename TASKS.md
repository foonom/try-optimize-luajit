# LuaJIT `src/` Optimization Queue
Keep this file under 80 lines. Only add tasks that modify `src/`. Full
measurements, A/B tables and regression notes for every done item live in
`BENCH_LOG.md` (section per phase); this file only keeps the index.

## Done (one line + commit; details archived in `TASKS_OLD.md`)
- [x] Ph36-67: string/buffer/format/pattern/JIT/GC/sort/table phases (`547fb0c`..`140b4a6`)
- [x] Ph68-72: table node reuse, decimal writers, GC string sweep, intern chain walk, allocator free path (`984ad63`..`4f472db`)

## Queue
- [ ] Split `lj_str_new()` hash/intern miss into a cold noinline helper so the hit-cache path is a slim leaf with minimal register saves (text 18.7%, pattern bench 22.3%, suite 9.0%).
- [ ] Cache immutable `lj_str_haspattern()` result in two spare `GCstr.hashalg` bits and replace the ispunct+strchr scan with a byte table, preserving hash/cache/arena bits across rehash and recycle (JSON 3.7%, hot `lj_str.c` loop).
- [ ] Consume consecutive unquantified literal pattern items in a tight loop inside `match()` before returning to the per-item switch (`match` 34.7% text, 30.4% pattern; lines 937/1068/1070/1090; distinct from ph46 prefix scans).
- [ ] Trim `str_find_aux()` entry overhead: lean fixed-string leaf plus noinline pattern frame/setup helper, avoiding the 0x2a8 stack frame and six saved registers on every call (JSON `str_find_aux` 9.3%, `bclass_find_start` 4.8%).
- [ ] Add a lean `lj_alloc_malloc` smallbin/dv split path and cut `free_forward`/`free_bin` large-treebin merge/insert checks; keep phase-72 free fast-path semantics (tables macro allocator ~33%, `free_forward` 13.4%, `free_bin` 6.9%, `malloc` 6.3%).

## Avoid (already done or measured/rejected)
- ph61's `9acbfe3` all-empty four-chain grouping (replaced: real intern tables are 50-76% non-empty, so the group test only adds loads).
- ph42c cdata int64 `%` node reuse; ph43/44/44b/45 `wfnum` G14/integral/k-8 and `wint`/`wuint9` number formatting; ph46 pattern prefix scans; ph47 payload copy; ph48 pool/shrink; ph49 short-key hash inline; ph50 const-int `%` fold; ph51 bracket classes; ph52 bump chunks; ph53 upvalue-free FNEW/UCLO recording; ph54 internalized `table.sort`; ph60 `lj_tab_newkey` fast/slow split, `clearhpart` range clearing and clear-only-non-nil keys (all neutral; the last is also incorrect because main-position hash slots live below `freetop`). Do not re-add a fixed pool budget or an eager `poolput` growth (both regress `iter/next`/`iter/pairs`), and do not drop the per-class chunk charge from the retention budget (variant C measured `iter/next` +15% and `string/format` +10% against phase 52).
