-- Regression: the quicksort partition used by bench/algorithms.lua must stay
-- correct for degenerate inputs and must produce identical results when JIT
-- compiled and when interpreted.
--
-- The shape matters as much as the result: the single-loop three-way partition
-- is what removes the "inner loop in root trace" aborts documented in
-- BENCH_LOG.md. Sorted, reverse-sorted, all-equal and duplicate-heavy arrays
-- are the cases where the partition's pointer movement is most extreme.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local quicksort = dofile(dir .. "/../../../bench/lib/quicksort.lua")

local SHAPES = { "random", "sorted", "reverse", "all_equal", "duplicates" }
local N = 501

local function build(shape, n)
  local t = {}
  if shape == "random" then
    local x = 12345
    for i = 1, n do
      x = (x * 1103515245 + 12345) % 2147483648
      t[i] = x
    end
  elseif shape == "sorted" then
    for i = 1, n do t[i] = i end
  elseif shape == "reverse" then
    for i = 1, n do t[i] = n - i + 1 end
  elseif shape == "all_equal" then
    for i = 1, n do t[i] = 7 end
  elseif shape == "duplicates" then
    for i = 1, n do t[i] = i % 4 end
  else
    error("unknown shape " .. tostring(shape))
  end
  return t
end

local function run(shape, n)
  local t = build(shape, n)
  quicksort(t, 1, n)
  return t
end

local function same_values(a, b, n)
  if #a ~= #b then return false end
  for i = 1, n do
    if a[i] ~= b[i] then return false end
  end
  return true
end

-- Correctness: every shape must match the reference sort (which also proves
-- the result is a permutation, not just "ascending").
for _, shape in ipairs(SHAPES) do
  local got = run(shape, N)
  local want = build(shape, N)
  table.sort(want)
  h.ok(same_values(got, want, N), "quicksort matches table.sort for " .. shape)
end

-- Edge cases: empty range, single element, pair, and a sub-range.
h.eq(#run("random", 0), 0, "quicksort handles an empty array")
h.eq(run("sorted", 1)[1], 1, "quicksort handles a single element")

local two = { 2, 1 }
quicksort(two, 1, 2)
h.eq(two[1], 1, "quicksort sorts a two-element array (first)")
h.eq(two[2], 2, "quicksort sorts a two-element array (second)")

local sub = { 9, 5, 3, 7, 1 }
quicksort(sub, 2, 4)
h.eq(sub[1], 9, "quicksort leaves the array below lo untouched")
h.eq(sub[5], 1, "quicksort leaves the array above hi untouched")
h.ok(sub[2] == 3 and sub[3] == 5 and sub[4] == 7,
  "quicksort sorts the requested sub-range")

-- JIT/interpreter parity for every degenerate shape.
for _, shape in ipairs(SHAPES) do
  h.jit_consistent(run, "quicksort " .. shape, shape, N)
end

-- Make sure the partition loop is actually compiled, otherwise the parity
-- checks above would silently only exercise the interpreter.
h.assert_traced(function() return run("random", 2000) end, "quicksort")

h.done()
