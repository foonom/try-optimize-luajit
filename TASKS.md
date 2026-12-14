# LuaJIT `src/` Optimization Queue
Keep this file under 80 lines. Only add tasks that modify `src/`. Full
measurements, A/B tables and regression notes for every done item live in
`BENCH_LOG.md` (section per phase); this file only keeps the index.

## Done (one line + commit; Ph36-45 archived in `TASKS_OLD.md`)
- [x] Ph36-45: 13 string/buffer/format/pattern/GC phases (`547fb0c`..`4b015da`, details in `TASKS_OLD.md`)
- [x] Ph46 Pattern prefix scans + literal/class expansion fast paths (`7dd7ba6`)
- [x] Ph47 Inline short-string payload copy, no `memcpy` call up to 32 B (`2d24ef3`)
- [x] Ph48 Adaptive pool budget + peak-gated intern-table shrink (`0958c7d`)
- [x] Ph49 Inline the 1-8 byte short-key hash in `lj_str_new` (`eff5217`)
- [x] Ph50 Const-int `%` magic fold + 3-op sign fixup (`5e9ab76`)

## Queue (discovery profile 2026-12-14: macro C profile, 15.4k samples)
- [ ] **Stop NYI bytecodes from blacklisting closure-creating hot loops.**
  Handle `BC_UCLO` as a no-op when the current frame has no open upvalues, and
  record `BC_FNEW` for upvalue-free closures via a new alloc call/IR; otherwise
  realistic loops hit `NYI: bytecode FNEW/UCLO` and the enclosing function is
  blacklisted. Macro evidence: 17 FNEW + 21 UCLO aborted recordings, `enc`
  blacklisted at its first line; hoisting one callback out of the loop is
  -10% on the macro workload.
- [ ] **Precompile bracket classes into a 256-entry accept map in the matcher.**
  Cache the `[...]` set (keyed by pattern pointer) in `MatchState` /
  `matchbracketclass` (`src/lib_string.c`), built once per class per call
  instead of re-parsing `%w`, ranges and escapes for every input byte.
  Evidence: pattern matcher is 25.7% of the macro C profile
  (`matchbracketclass` 5.8%, `match_class` 4.0%, `classend` 2.9%,
  `singlematch` 0.7%).
- [ ] **Restore contiguous allocation for new short strings.**
  Layer size-class bump chunks under the phase-47 free lists (`lj_str.c` /
  `lj_obj.h`) so fresh short strings sit next to each other while recycled
  blocks still come from the pool. `iter/next` (explicit `next(t, stringkey)`)
  is +15.9% vs upstream because key headers are now individually malloc'd
  (19.0 vs 16.4 ms today); phase 46's arena build measured 19.8 ms vs 22.2 ms
  in the phase-49 layout, with identical trace counts and checksums. Keep the
  byte budget and `gc.total` accounting.

## Avoid (already done or measured/rejected)
- ph42c cdata int64 `%` node reuse; ph43/44/44b/45 number formatting; ph46
  pattern prefix scans; ph47 payload copy; ph48 pool/shrink; ph49 short-key
  hash inline; ph50 const-int `%` fold. Do not re-add a fixed pool budget or
  an eager `poolput` growth (both regress `iter/next`/`iter/pairs`).
