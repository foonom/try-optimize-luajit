-- Regression: the table workloads used by bench/table.lua must keep their
-- results against independent closed forms and must produce identical results
-- when JIT compiled and when interpreted.
--
-- The loops live in bench/lib/table.lua so this test exercises the
-- benchmark's exact code. Small sizes are used here; the benchmark checksums
-- themselves are pinned by test/bench_suite.lua.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local tab = dofile(dir .. "/../../../bench/lib/table.lua")

-- Pinned small values for the dense-array loop.
h.eq(tab.array_sum(0, 10), 0, "array_sum with no rounds is 0")
h.eq(tab.array_sum(1, 0), 0, "array_sum with no elements is 0")
h.eq(tab.array_sum(1, 1), 1, "array_sum of one element is 1")
h.eq(tab.array_sum(1, 10), 55, "array_sum of 1..10 is 55")
h.eq(tab.array_sum(2, 10), 110, "array_sum of two rounds of 1..10 is 110")

-- The hash loop sums the same values, so its totals match the array loop.
h.eq(tab.hash_sum(0, 10), 0, "hash_sum with no rounds is 0")
h.eq(tab.hash_sum(1, 0), 0, "hash_sum with no elements is 0")
h.eq(tab.hash_sum(1, 10), 55, "hash_sum of 1..10 is 55")
h.eq(tab.hash_sum(2, 10), 110, "hash_sum of two rounds of 1..10 is 110")

-- Pinned small values for the allocation loop, whose summand is 2i + 1.
h.eq(tab.alloc_sum(0, 10), 0, "alloc_sum with no rounds is 0")
h.eq(tab.alloc_sum(1, 0), 0, "alloc_sum with no elements is 0")
h.eq(tab.alloc_sum(1, 1), 3, "alloc_sum of one record is 3")
h.eq(tab.alloc_sum(1, 10), 120, "alloc_sum of ten records is 120")
h.eq(tab.alloc_sum(2, 10), 240, "alloc_sum of two rounds of ten records is 240")

-- Pinned small values for the insert/remove loop. Each round drains the array
-- from the end, so the position-weighted total is
-- sum(i * (n + 1 - i)) = n(n + 1)(n + 2) / 6.
h.eq(tab.insert_remove(0, 10), 0, "insert_remove with no rounds is 0")
h.eq(tab.insert_remove(1, 0), 0, "insert_remove with no elements is 0")
h.eq(tab.insert_remove(1, 1), 1, "insert_remove of one element is 1")
h.eq(tab.insert_remove(1, 10), 220, "insert_remove of 1..10 is 220")
h.eq(tab.insert_remove(2, 10), 440, "insert_remove of two rounds of 1..10 is 440")

-- The weight makes the total depend on the drain order: removing from the
-- front instead would sum i * i = n(n + 1)(2n + 1) / 6 = 385 for n = 10, so a
-- rewrite that changes which end table.remove takes is caught here.
h.eq(tab.insert_remove(1, 10), 220,
  "insert_remove drains from the end (220), not the front (385)")

-- The two pre-sized-constructor loops store and read back their own step
-- counter, so both total sum(1 .. rounds * n) -- not rounds * sum(1 .. n).
h.eq(tab.new(0, 10), 0, "new with no rounds is 0")
h.eq(tab.new(1, 0), 0, "new with no elements is 0")
h.eq(tab.new(1, 1), 1, "new of one element is 1")
h.eq(tab.new(1, 10), 55, "new of ten elements is 55")
h.eq(tab.new(2, 10), 210, "new of two rounds of ten elements is sum(1..20) = 210")
h.eq(tab.new_var(0, 10), 0, "new_var with no rounds is 0")
h.eq(tab.new_var(1, 0), 0, "new_var with no elements is 0")
h.eq(tab.new_var(1, 10), 55, "new_var of ten elements is 55")
h.eq(tab.new_var(2, 10), 210, "new_var of two rounds of ten elements is sum(1..20) = 210")

-- reuse clears the table at every round boundary. The only stale entry is the
-- sentinel at t[n + 1], so a dropped table.clear adds 999 per round: one round
-- of ten would total 1054 instead of 55.
h.eq(tab.reuse(0, 10), 0, "reuse with no rounds is 0")
h.eq(tab.reuse(1, 0), 0, "reuse with no elements is 0")
h.eq(tab.reuse(1, 1), 1, "reuse of one element is 1")
h.eq(tab.reuse(1, 10), 55, "reuse of 1..10 is 55")
h.eq(tab.reuse(2, 10), 110, "reuse of two rounds is 110")
h.eq(tab.reuse(1, 10), 55, "reuse really clears each round (55, not 55 + 999)")

-- table.concat coverage. The three drivers exercise the recorder's branches:
-- concat_bounds narrows an explicit start/end (no IR_ALEN), concat_num formats
-- double elements (digits(i) + 2 bytes each) with the default bounds, and
-- concat_sepnum passes a numeric separator that the recorder converts with
-- IR_TOSTR. The models below use plain integer arithmetic, never table.concat.
local function digits(x)
  local d = 1
  while x >= 10 do x = math.floor(x / 10); d = d + 1 end
  return d
end

-- sum(digits(i), i = 2 .. n - 1) + (n - 3) for n >= 3; empty otherwise.
local function concat_bounds_model(rounds, n)
  if n < 3 then return 0 end
  local len = 0
  for i = 2, n - 1 do len = len + digits(i) end
  return rounds * (len + (n - 3))
end

-- sum(digits(i) + 2, i = 1 .. n) + (n - 1): every element is "i.5".
local function concat_num_model(rounds, n)
  if n < 1 then return 0 end
  local len = 0
  for i = 1, n do len = len + digits(i) + 2 end
  return rounds * (len + (n - 1))
end

-- A one-byte numeric separator: sum(digits(i), i = 1 .. n) + (n - 1).
local function concat_sepnum_model(rounds, n)
  if n < 1 then return 0 end
  local len = 0
  for i = 1, n do len = len + digits(i) end
  return rounds * (len + (n - 1))
end

h.eq(tab.concat_bounds(0, 10), 0, "concat_bounds with no rounds is 0")
h.eq(tab.concat_bounds(1, 0), 0, "concat_bounds with no elements is 0")
h.eq(tab.concat_bounds(1, 1), 0, "concat_bounds of a one-element table (empty window) is 0")
h.eq(tab.concat_bounds(1, 2), 0, "concat_bounds of a two-element table (empty window) is 0")
h.eq(tab.concat_bounds(1, 3), 1, "concat_bounds of three elements joins only #2")
h.eq(tab.concat_bounds(1, 10), 15, "concat_bounds of 1..10 joins 2..9 (15 bytes)")
h.eq(tab.concat_bounds(2, 10), 30, "concat_bounds of two rounds of 1..10 is 30")
-- Joining the whole table would be sum(digits(1..10)) + 9 = 20 bytes, so this
-- pins that both ends really are excluded.
h.eq(tab.concat_bounds(1, 10), 15,
  "concat_bounds excludes both ends (15), not the full table (20)")

h.eq(tab.concat_num(0, 10), 0, "concat_num with no rounds is 0")
h.eq(tab.concat_num(1, 0), 0, "concat_num with no elements is 0")
h.eq(tab.concat_num(1, 1), 3, "concat_num of one element is \"1.5\" (3 bytes)")
h.eq(tab.concat_num(1, 10), 40, "concat_num of 1..10 is 40 bytes")
h.eq(tab.concat_num(2, 10), 80, "concat_num of two rounds of 1..10 is 80")
-- The bare integer model would be 20 bytes, so the +2 per element pins the
-- double (putfnum) element path rather than an integer-formatting rewrite.
h.eq(tab.concat_num(1, 10), 40,
  "concat_num formats doubles (40), not bare integers (20)")

h.eq(tab.concat_sepnum(0, 10), 0, "concat_sepnum with no rounds is 0")
h.eq(tab.concat_sepnum(1, 0), 0, "concat_sepnum with no elements is 0")
h.eq(tab.concat_sepnum(1, 1), 1, "concat_sepnum of one element has no separator")
h.eq(tab.concat_sepnum(1, 10), 20, "concat_sepnum of 1..10 is 20 bytes")
h.eq(tab.concat_sepnum(2, 10), 40, "concat_sepnum of two rounds of 1..10 is 40")

-- Cross-check a whole (rounds, n) grid against the three models.
local concat_bounds_bad, concat_num_bad, concat_sepnum_bad = 0, 0, 0
for rounds = 0, 5 do
  for n = 0, 40 do
    if tab.concat_bounds(rounds, n) ~= concat_bounds_model(rounds, n) then
      concat_bounds_bad = concat_bounds_bad + 1
    end
    if tab.concat_num(rounds, n) ~= concat_num_model(rounds, n) then
      concat_num_bad = concat_num_bad + 1
    end
    if tab.concat_sepnum(rounds, n) ~= concat_sepnum_model(rounds, n) then
      concat_sepnum_bad = concat_sepnum_bad + 1
    end
  end
end
h.eq(concat_bounds_bad, 0, "concat_bounds matches its digit model on a 0..5 x 0..40 grid")
h.eq(concat_num_bad, 0, "concat_num matches its digit model on a 0..5 x 0..40 grid")
h.eq(concat_sepnum_bad, 0, "concat_sepnum matches its digit model on a 0..5 x 0..40 grid")

-- 60 rounds is above the hot-loop threshold, so these really compare the
-- compiled concat lowering against the interpreter (a 3-round call would leave
-- the concat loop interpreted and still pass).
h.eq(h.jit_consistent(tab.concat_bounds, "concat_bounds", 60, 200), 41100,
  "concat_bounds of 60 rounds x 200: JIT result matches the interpreter")
h.eq(h.jit_consistent(tab.concat_num, "concat_num", 60, 200), 65460,
  "concat_num of 60 rounds x 200: JIT result matches the interpreter")
h.eq(h.jit_consistent(tab.concat_sepnum, "concat_sepnum", 60, 200), 41460,
  "concat_sepnum of 60 rounds x 200: JIT result matches the interpreter")

-- The three drivers must really call table.concat with the recorded arguments.
-- A manual join (or a cached local copy of the library function) returns the
-- same lengths, so only the call observations can catch those rewrites.
local real_concat = table.concat
local concat_calls, concat_args = 0, {}
table.concat = function(t, sep, i, e)
  concat_calls = concat_calls + 1
  concat_args[concat_calls] = {sep = sep, i = i, e = e}
  return real_concat(t, sep, i, e)
end
h.eq(tab.concat_bounds(2, 10), 30,
  "concat_bounds's result is unchanged when table.concat is wrapped")
h.eq(concat_calls, 2, "concat_bounds calls table.concat once per round")
h.eq(concat_args[1].sep, ",", "concat_bounds passes a comma separator")
h.eq(concat_args[1].i, 2, "concat_bounds passes the explicit start 2")
h.eq(concat_args[1].e, 9, "concat_bounds passes the explicit end n - 1")
concat_calls, concat_args = 0, {}
h.eq(tab.concat_num(2, 10), 80,
  "concat_num's result is unchanged when table.concat is wrapped")
h.eq(concat_calls, 2, "concat_num calls table.concat once per round")
h.eq(concat_args[1].sep, ",", "concat_num passes a comma separator")
h.eq(concat_args[1].i, nil, "concat_num uses the default start")
h.eq(concat_args[1].e, nil, "concat_num uses the default end")
concat_calls, concat_args = 0, {}
h.eq(tab.concat_sepnum(3, 10), 60,
  "concat_sepnum's result is unchanged when table.concat is wrapped")
h.eq(concat_calls, 3, "concat_sepnum calls table.concat once per round")
h.eq(type(concat_args[1].sep), "number",
  "concat_sepnum passes a numeric separator (the IR_TOSTR branch)")
h.eq(concat_args[1].sep, 1, "concat_sepnum's first separator is 1")
h.eq(concat_args[2].sep, 0, "concat_sepnum's second separator is 0")
h.eq(concat_args[3].sep, 1, "concat_sepnum rotates the separator")
table.concat = real_concat
h.eq(tab.concat_sepnum(1, 10), 20,
  "concat_sepnum still joins correctly after table.concat is restored")

-- Cross-check a whole (rounds, n) grid against closed forms instead of another
-- copy of the same loops:
--   array_sum / hash_sum: rounds * n * (n + 1) / 2
--   alloc_sum:            rounds * n * (n + 2)
--   insert_remove:        rounds * n * (n + 1) * (n + 2) / 6
--   new / new_var:        (rounds * n) * (rounds * n + 1) / 2
--   reuse:                rounds * n * (n + 1) / 2
-- Every product stays far below 2^53, so the comparisons are exact.
local array_mismatches, hash_mismatches, alloc_mismatches = 0, 0, 0
local insert_mismatches = 0
local new_mismatches, new_var_mismatches, reuse_mismatches = 0, 0, 0
for rounds = 0, 5 do
  for n = 0, 100 do
    local triangular = rounds * n * (n + 1) / 2
    if tab.array_sum(rounds, n) ~= triangular then
      array_mismatches = array_mismatches + 1
    end
    if tab.hash_sum(rounds, n) ~= triangular then
      hash_mismatches = hash_mismatches + 1
    end
    local record = rounds * n * (n + 2)
    if tab.alloc_sum(rounds, n) ~= record then
      alloc_mismatches = alloc_mismatches + 1
    end
    local drained = rounds * n * (n + 1) * (n + 2) / 6
    if tab.insert_remove(rounds, n) ~= drained then
      insert_mismatches = insert_mismatches + 1
    end
    local steps = rounds * n
    if tab.new(rounds, n) ~= steps * (steps + 1) / 2 then
      new_mismatches = new_mismatches + 1
    end
    if tab.new_var(rounds, n) ~= steps * (steps + 1) / 2 then
      new_var_mismatches = new_var_mismatches + 1
    end
    if tab.reuse(rounds, n) ~= triangular then
      reuse_mismatches = reuse_mismatches + 1
    end
  end
end
h.eq(array_mismatches, 0, "array_sum matches rounds * n(n + 1)/2 on a 0..5 x 0..100 grid")
h.eq(hash_mismatches, 0, "hash_sum matches rounds * n(n + 1)/2 on a 0..5 x 0..100 grid")
h.eq(alloc_mismatches, 0, "alloc_sum matches rounds * n(n + 2) on a 0..5 x 0..100 grid")
h.eq(insert_mismatches, 0, "insert_remove matches rounds * n(n + 1)(n + 2)/6 on a 0..5 x 0..100 grid")
h.eq(new_mismatches, 0, "new matches sum(1 .. rounds * n) on a 0..5 x 0..100 grid")
h.eq(new_var_mismatches, 0, "new_var matches sum(1 .. rounds * n) on a 0..5 x 0..100 grid")
h.eq(reuse_mismatches, 0, "reuse matches rounds * n(n + 1)/2 on a 0..5 x 0..100 grid")

-- JIT/interpreter parity at sizes large enough to be fully traced. The
-- expected values come from the closed forms above.
h.eq(h.jit_consistent(tab.array_sum, "array_sum", 20, 2000), 40020000,
  "array_sum of 20 rounds x 2000: JIT result matches the interpreter")
h.eq(h.jit_consistent(tab.hash_sum, "hash_sum", 10, 200), 201000,
  "hash_sum of 10 rounds x 200: JIT result matches the interpreter")
h.eq(h.jit_consistent(tab.alloc_sum, "alloc_sum", 20, 2000), 80080000,
  "alloc_sum of 20 rounds x 2000: JIT result matches the interpreter")
h.eq(h.jit_consistent(tab.insert_remove, "insert_remove", 5, 300), 22725500,
  "insert_remove of 5 rounds x 300: JIT result matches the interpreter")
h.eq(h.jit_consistent(tab.new, "new", 5, 2000), 50005000,
  "new of 5 rounds x 2000: JIT result matches the interpreter")
h.eq(h.jit_consistent(tab.new_var, "new_var", 5, 2000), 50005000,
  "new_var of 5 rounds x 2000: JIT result matches the interpreter")
h.eq(h.jit_consistent(tab.reuse, "reuse", 20, 2000), 40020000,
  "reuse of 20 rounds x 2000: JIT result matches the interpreter")

-- The workloads must really go through table.new / table.clear. A plain {}
-- returns the same checksum, so only the call counts (and the recorded
-- constructor arguments) can catch a rewrite that drops the pre-sized
-- constructor or the clear.
local real_tnew, real_tclear = tab.tnew, tab.tclear
local news, clears, sizes = 0, 0, {}
tab.tnew = function(a, h)
  news = news + 1
  sizes[news] = a .. "x" .. h
  return real_tnew(a, h)
end
tab.tclear = function(t) clears = clears + 1; return real_tclear(t) end
h.eq(tab.reuse(2, 10), 110,
  "reuse's result is unchanged when table.new/table.clear are wrapped")
h.eq(news, 1, "reuse pre-sizes exactly one table with table.new")
h.eq(sizes[1], "4096x0", "reuse pre-sizes 4096 array slots and no hash slots")
h.eq(clears, 2, "reuse calls table.clear once per round")
news, clears, sizes = 0, 0, {}
h.eq(tab.new(2, 10), 210, "new's result is unchanged when table.new is wrapped")
h.eq(news, 20, "new allocates one pre-sized table per element")
h.eq(sizes[1] .. " " .. sizes[20], "8x0 8x0", "new always asks for 8 array slots")
news, clears, sizes = 0, 0, {}
h.eq(tab.new_var(2, 10), 210, "new_var's result is unchanged when table.new is wrapped")
h.eq(news, 20, "new_var allocates one pre-sized table per element")
h.eq(table.concat(sizes, ","),
  "2x0,3x0,4x0,5x0,6x0,7x0,8x0,1x0,2x0,3x0,4x0,5x0,6x0,7x0,8x0,1x0,2x0,3x0,4x0,5x0",
  "new_var cycles the computed size 1..8 through table.new")
h.eq(clears, 0, "new_var never clears a table")
tab.tnew, tab.tclear = real_tnew, real_tclear
h.eq(tab.reuse(1, 3), 6,
  "reuse still clears correctly after table.new/table.clear are restored")

-- A table.clear that silently does nothing must change the result: this is what
-- pins the stale-sentinel read that makes a dropped clear observable at all.
tab.tclear = function() return 0 end
h.eq(tab.reuse(1, 10), 1054,
  "a no-op table.clear leaves the stale sentinel in the sum (55 + 999)")
tab.tclear = real_tclear
h.eq(tab.reuse(1, 10), 55, "reuse clears again once table.clear is restored")


-- The workload must really go through table.insert / table.remove, not an
-- inlined array write: swapping each for a counting wrapper keeps the result
-- but must see every call.
local real_insert, real_remove = table.insert, table.remove
local inserts, removes = 0, 0
table.insert = function(t, v) inserts = inserts + 1; return real_insert(t, v) end
table.remove = function(t) removes = removes + 1; return real_remove(t) end
h.eq(tab.insert_remove(2, 10), 440,
  "insert_remove's result is unchanged when table.insert/remove are wrapped")
h.eq(inserts, 20, "insert_remove calls table.insert once per element")
h.eq(removes, 20, "insert_remove calls table.remove once per element")
table.insert, table.remove = real_insert, real_remove
h.eq(tab.insert_remove(1, 3), 10,
  "insert_remove still drains correctly after table.insert/remove are restored")

-- All four loops must actually be compiled; otherwise the parity checks above
-- only exercised the interpreter.
h.assert_traced(function() return tab.array_sum(20, 2000) end, "array_sum")
h.assert_traced(function() return tab.hash_sum(10, 200) end, "hash_sum")
h.assert_traced(function() return tab.alloc_sum(20, 2000) end, "alloc_sum")
h.assert_traced(function() return tab.insert_remove(5, 300) end, "insert_remove")
h.assert_traced(function() return tab.new(5, 2000) end, "new")
h.assert_traced(function() return tab.new_var(5, 2000) end, "new_var")
h.assert_traced(function() return tab.reuse(20, 2000) end, "reuse")
h.assert_traced(function() return tab.concat_bounds(60, 200) end, "concat_bounds")
h.assert_traced(function() return tab.concat_num(60, 200) end, "concat_num")
h.assert_traced(function() return tab.concat_sepnum(60, 200) end, "concat_sepnum")

h.done()
