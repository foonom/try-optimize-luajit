# LuaJIT `src/` Optimization Queue
Keep this file under 80 lines. Only add tasks that modify `src/`. Full
measurements, A/B tables and regression notes for every done item live in
`BENCH_LOG.md` (section per phase); this file only keeps the index.

## Done (one line + commit; details archived in `TASKS_OLD.md`)
- [x] Ph36-104 + Tasks 1-5: string/buffer/format/pattern/JIT/GC/sort/table/allocator phases (`547fb0c`..`60b3b56`; index `eb502c5`, `TASKS_OLD.md`)
- [x] Ph106-110: inline int/nil helpers, short pattern classes, direct `TGETS`, paired-digit strscan, DSE call barrier (`6ef4bfa`..`bbda27b`; `TASKS_OLD.md`)
- [x] Phase 111: dense-array backward-shift fast path in `table.insert()` (`a893008`)

## Queue
- [ ] Add a direct fractional short-decimal fast path to `lj_strscan_scan()` (`src/lj_strscan.c`): parse common unsigned `digits.digits` inputs in one pass with exact single-rounding semantics instead of the preliminary scan plus `strscan_dec()` rescan; fall back for signs, leading zeros, exponents, suffixes, malformed inputs and all non-TONUM formats. Profile evidence: `strscan_dec()` 21.2% of the `parse` macro (1.725M calls, hottest lines 279/280).
- [ ] Add a lean two-operand string/number concatenation path in `lj_meta_cat()` (`src/lj_meta.c`, lines 380-404): avoid temporary `SBuf` setup, per-operand `lj_buf_putmem()` calls and `lj_buf_str()` for the common two-string or string+number case, using direct length/copy/intern helpers; preserve buffers, integer/G14 number formatting, `__concat` metamethods, `LJ_MAX_STR` errors and the GC step. Profile evidence: `lj_meta_cat()` 7.2% of the `json` macro (1.66M calls).
- [ ] Add a lean Lua-closure allocation path for upvalue-free and inherited-upvalue closures in `lj_func_newL_gc()`/`func_newL()` (`src/lj_func.c`): streamline the GC check, size computation, header/closure-counter initialization and upvalue loop, keeping white-mark/GC parity and matching `lj_func_newL_jit()`. Profile evidence: `lj_func_newL_gc()` 8.5% of the `callbacks` macro (4.8M calls) plus `lj_mem_newgco()` 4.3%.
- [ ] Add a lean string-replacement loop in the cached single-class `string.gsub()` leaf (`string_gsub_class()`/`string_gsub_class_entry()`, `src/lib_string.c`): handle empty and literal (`%0`/`%1`-aware) string replacements without per-match `luaL_Buffer`/`add_class_value()` overhead, while preserving function/table replacements, `max_s`, anchors/quantifiers fallback, captures and error behavior. Profile evidence: `methods` macro performs 5M single-class `gsub` calls; `string_gsub_class_entry()`/`luaL_addlstring` and adjacent class-routine samples are prominent.

## Avoid (already done or measured/rejected)
- ph61's `9acbfe3` all-empty four-chain grouping (replaced: real intern tables are 50-76% non-empty, so the group test only adds loads).
- ph42c cdata int64 `%` node reuse; ph43/44/44b/45 `wfnum` G14/integral/k-8 and `wint`/`wuint9` number formatting; ph46 pattern prefix scans; ph47 payload copy; ph48 pool/shrink; ph49 short-key hash inline; ph50 const-int `%` fold; ph51 bracket classes; ph52 bump chunks; ph53 upvalue-free FNEW/UCLO recording; ph54 internalized `table.sort`; ph60 `lj_tab_newkey` fast/slow split, `clearhpart` range clearing and clear-only-non-nil keys (all neutral; the last is also incorrect because main-position hash slots live below `freetop`). Do not re-add a fixed pool budget or an eager `poolput` growth (both regress `iter/next`/`iter/pairs`), and do not drop the per-class chunk charge from the retention budget (variant C measured `iter/next` +15% and `string/format` +10% against phase 52); do not replace phase-82 pointer-increment `lj_tab_dup()` copies with memcpy/unrolled small-template variants (slower/mixed).
