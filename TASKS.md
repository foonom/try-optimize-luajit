# LuaJIT `src/` Optimization Queue
Keep this file under 80 lines. Only add tasks that modify `src/`. Full
measurements, A/B tables and regression notes for every done item live in
`BENCH_LOG.md` (section per phase); this file only keeps the index.

## Done (one line + commit; details archived in `TASKS_OLD.md`)
- [x] Ph36-94 + Tasks 1-5: string/buffer/format/pattern/JIT/GC/sort/table/allocator phases (`547fb0c`..`b83e0b2`)
- [x] Ph95-104: match/getindex/table-growth/pattern leaves and tail refinements (`a85d988`..`60b3b56`; index `eb502c5`, `TASKS_OLD.md`)

## Queue
- [ ] Fix `BC_UCLO` recorder stack/snapshot corruption in `src/lj_record.c` (regression must pin `env2.lua C` 646 x30 and `bugfull.lua 100` 13726; phase-53 close sync, no wrong SSA slot).
- [ ] Add a plain short-decimal fast path to `lj_strscan_scan()` in `src/lj_strscan.c` (<=9 digits, no sign/dot/exponent; preserve hex/octal/binary/C suffix/negative-zero/overflow/whitespace/inf/nan and error semantics).
- [ ] Extend compiled bracket-class handling to short remainders below `LJ_PCLASS_MINSCAN` in `match()`/`max_expand()`/`min_expand()` (`src/lib_string.c`), covering `[^,]*`/`%a+` captures without repeated `classend()`/`matchbracketclass()` fallback.
- [ ] Inline the integer/nil fast path of `lj_lib_optint()`/`lj_lib_checkint()` (`src/lj_lib.h`, `src/lj_lib.c`, hot callers in `src/lib_string.c`), preserving numeric coercion and argument errors.
- [ ] Add a direct string-receiver, string-key fast path for `BC_TGETS`/`TGETS` (`src/vm_x64.dasc` plus C fallback in `src/lj_meta.c`) that resolves the base string metatable's interned method before entering `lj_meta_tget()`; preserve metamethod chains, `nomm` and errors.

## Avoid (already done or measured/rejected)
- ph61's `9acbfe3` all-empty four-chain grouping (replaced: real intern tables are 50-76% non-empty, so the group test only adds loads).
- ph42c cdata int64 `%` node reuse; ph43/44/44b/45 `wfnum` G14/integral/k-8 and `wint`/`wuint9` number formatting; ph46 pattern prefix scans; ph47 payload copy; ph48 pool/shrink; ph49 short-key hash inline; ph50 const-int `%` fold; ph51 bracket classes; ph52 bump chunks; ph53 upvalue-free FNEW/UCLO recording; ph54 internalized `table.sort`; ph60 `lj_tab_newkey` fast/slow split, `clearhpart` range clearing and clear-only-non-nil keys (all neutral; the last is also incorrect because main-position hash slots live below `freetop`). Do not re-add a fixed pool budget or an eager `poolput` growth (both regress `iter/next`/`iter/pairs`), and do not drop the per-class chunk charge from the retention budget (variant C measured `iter/next` +15% and `string/format` +10% against phase 52); do not replace phase-82 pointer-increment `lj_tab_dup()` copies with memcpy/unrolled small-template variants (slower/mixed).
