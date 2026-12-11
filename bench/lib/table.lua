-- Table workloads shared by bench/table.lua and
-- test/regression/tests/test_table.lua.
--
-- Keeping the benchmark's exact loops here means the regression test exercises
-- the same code that bench/table.lua times (the sieve/quicksort/binary-search
-- and numeric pattern from Phase 2/3). Each function returns the sum of its
-- store/load or allocation work, which has a closed form the test can check
-- independently.

local M = {}

-- LuaJIT ships its pre-sized table constructor and the table clear operation
-- as preloaded modules, not as fields of the table library:
--   local tnew = require("table.new")
-- They are stored on the module table so test/regression can swap in counting
-- wrappers. The checksums cannot tell a pre-sized table from a plain {} (both
-- work), but the call counts can.
M.tnew = require("table.new")
M.tclear = require("table.clear")

-- Fills and reads back a dense array `n` times per round. The total is
-- rounds * (1 + ... + n) = rounds * n(n + 1) / 2.
function M.array_sum(rounds, n)
  local t, s = {}, 0
  for _ = 1, rounds do
    for i = 1, n do t[i] = i end
    for i = 1, n do s = s + t[i] end
  end
  return s
end

-- Same shape as array_sum, but with string keys so every store/load hashes.
-- The summed values are the same, so the closed form is identical.
function M.hash_sum(rounds, n)
  local t, s = {}, 0
  for _ = 1, rounds do
    for i = 1, n do t["k" .. i] = i end
    for i = 1, n do s = s + t["k" .. i] end
  end
  return s
end

-- Allocates a fresh two-field record per iteration. Each iteration adds
-- i + (i + 1) = 2i + 1, so the total is rounds * n(n + 2).
function M.alloc_sum(rounds, n)
  local s = 0
  for _ = 1, rounds do
    for i = 1, n do
      local p = {x = i, y = i + 1}
      s = s + p.x + p.y
    end
  end
  return s
end

-- Grows an array with the simple-push fast function (table.insert(t, v), which
-- the recorder lowers to an IR_ALEN guard plus an index store) and then drains
-- it from the end with table.remove(t), which is a Lua-level library function
-- and is traced into the caller. Each round removes n, n-1, ..., 1, so the
-- position-weighted total is rounds * sum(i * (n + 1 - i)) = rounds *
-- n(n + 1)(n + 2)/6. The weight makes the checksum depend on the drain order:
-- removing from the front instead would give sum(i * i) = n(n + 1)(2n + 1)/6.
function M.insert_remove(rounds, n)
  local s = 0
  for _ = 1, rounds do
    local t = {}
    for i = 1, n do table.insert(t, i) end
    for i = 1, n do s = s + table.remove(t) * i end
  end
  return s
end

-- Allocates a fresh table per element with the pre-sized constructor. The
-- sizes are literals, so the recorder folds table.new(8, 0) into an IR_TNEW
-- (the allocation is then sunk by the optimizer); a computed size goes through
-- the slow IR_CALL to lj_tab_new_ah instead. Each element stores and reads
-- back its own step counter, so the total is sum(1 .. rounds*n) whichever
-- branch of the recorder runs.
function M.new(rounds, n)
  local s = 0
  for step = 1, rounds * n do
    local t = M.tnew(8, 0)
    t[1] = step
    s = s + t[1]
  end
  return s
end

-- Same loop with a computed size, so table.new's constant-fold path (IR_TNEW)
-- is unavailable and the recorder emits a call to lj_tab_new_ah. The table is
-- really allocated on every step (an IR_CALL cannot be sunk like IR_TNEW), so
-- this times allocation plus the first store rather than just arithmetic.
function M.new_var(rounds, n)
  local s = 0
  for step = 1, rounds * n do
    local t = M.tnew(step % 8 + 1, 0)
    t[1] = step
    s = s + t[1]
  end
  return s
end

-- Joins a window of an integer array with a string separator. The explicit
-- start (2) and end (n - 1) exercise recff_table_concat's narrowed bounds: the
-- recorder converts both to int IR instead of reading the array length, so the
-- trace contains no IR_ALEN. The elements are integers, which lj_buf_puttab
-- formats with lj_strfmt_wint (a table of strings would use the copy path
-- instead). For n < 3 the window is empty and the result is "". Each round's
-- length is sum(digits(i), i = 2 .. n - 1) + (n - 3).
function M.concat_bounds(rounds, n)
  local t = {}
  for i = 1, n do t[i] = i end
  local s = 0
  for _ = 1, rounds do
    s = s + #table.concat(t, ",", 2, n - 1)
  end
  return s
end

-- Joins a dense array of half-integers with a string separator and the default
-- bounds (no explicit start/end, so the recorder emits IR_ALEN for the end).
-- The elements are doubles, so lj_buf_puttab takes its lj_strfmt_putfnum
-- branch rather than the int branch. A value i + 0.5 always prints as
-- digits(i) + 2 bytes ("1.5" ... "19999.5"), so each round is
-- sum(digits(i) + 2, i = 1 .. n) + (n - 1).
function M.concat_num(rounds, n)
  local t = {}
  for i = 1, n do t[i] = i + 0.5 end
  local s = 0
  for _ = 1, rounds do
    s = s + #table.concat(t, ",")
  end
  return s
end

-- Passes a *number* as the separator and rotates it (1, 0, 1, ...). The
-- interpreter converts it with lj_lib_checkstr; the recorder lowers that to
-- IR_TOSTR on the argument before the lj_buf_puttab call, which the constant
-- path in this recorder (`sep` pulled from IR) cannot exercise. Both separators
-- are one byte, so each round is sum(digits(i), i = 1 .. n) + (n - 1), the
-- same as a one-byte string separator.
function M.concat_sepnum(rounds, n)
  local t = {}
  for i = 1, n do t[i] = i end
  local s = 0
  for r = 1, rounds do
    s = s + #table.concat(t, r % 2)
  end
  return s
end

-- Reuses one pre-sized table and clears it at every round boundary, which is
-- the idiom table.new/table.clear exist for. The sentinel `t[n + 1] = 999` is
-- stored once, outside the loop: if table.clear runs, the read after it is nil
-- and adds nothing; if the clear were dropped, every round would add 999 again
-- and the checksum would grow by rounds * 999. The flat loop keeps this to one
-- traceable loop (a fill loop nested in a rounds loop aborts with "loop unroll
-- limit reached" when its bounds change per iteration).
function M.reuse(rounds, n)
  local t = M.tnew(4096, 0)
  t[n + 1] = 999
  local s = 0
  for step = 1, rounds * n do
    local i = (step - 1) % n + 1
    t[i] = i
    s = s + t[i]
    if step % n == 0 then
      M.tclear(t)
      s = s + (t[n + 1] or 0)
    end
  end
  return s
end

return M
