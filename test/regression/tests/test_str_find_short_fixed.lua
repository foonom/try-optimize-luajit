-- Regression: fixed-string string.find() searches must stay byte-exact
-- across the short-pattern inline scan in lj_str_find() (1..9 byte patterns,
-- 8-byte SWAR first-byte scan, inline small comparisons) and the long-pattern
-- memchr/memcmp fallback. The grid covers matches and near misses at every
-- word/tail offset, embedded NUL and high bytes, all start-index forms,
-- overlapping matches and JIT/interpreter parity.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")
local find = string.find

-- Independent reference for plain string.find(s, p, init, true), following
-- the 0-based start normalization and clamping of the C implementation.
local function naive_find(s, p, init)
  local n, plen = #s, #p
  local st
  if init < 0 then
    st = n + init
  else
    st = init - 1
  end
  if st < 0 then st = 0 end
  if st > n then st = n end
  if plen == 0 then return st + 1, st end
  for i = st, n - plen do
    if s:sub(i + 1, i + plen) == p then
      return i + 1, i + plen
    end
  end
  return nil
end

local cases, mismatches = 0, {}
local function check_find(s, p, st, label)
  cases = cases + 1
  local a, b = find(s, p, st, true)
  local ea, eb = naive_find(s, p, st)
  if a ~= ea or b ~= eb then
    if #mismatches < 8 then
      mismatches[#mismatches + 1] = string.format(
        "%s: s=%q p=%q start=%s got=(%s,%s) want=(%s,%s)",
        label or "find", s, p, tostring(st), tostring(a), tostring(b),
        tostring(ea), tostring(eb))
    end
  end
end

local function check_all_starts(s, p, label)
  for st = -#s - 2, #s + 3 do
    check_find(s, p, st, label)
  end
end

local alphabet = {"a", "b", "c", "0", ",", "\0", "\1", "\255"}
local patterns = {
  "", "a", "b", "\0", "\1", "\255", "ab", "aa", "a\0", "\0a",
  "\1\1", "abc", "aba", "aXc", "a\0b", "123xy", "123xyz",
  "aXbXcXdX", "abcdefghi", "abcdefghij", "1234567890",
  "\0\1\2\3\4\5\6\7\8", "\0\1\2\3\4\5\6\7\8\9",
}
-- Cover every remainder length 1..8 and a few >8.
for n = 2, 12 do
  patterns[#patterns + 1] = string.sub("abc123xyz0", 1, n)
  patterns[#patterns + 1] = string.rep("a", n - 1) .. "b"
end

-- Word-boundary, tail and miss grids for each pattern: put the true pattern
-- after 0..17 filler bytes, after a false candidate, and at the exact end.
for _, p in ipairs(patterns) do
  local first = p:sub(1, 1)
  for off = 0, 17 do
    local fill = string.rep(off % 2 == 0 and "b" or "x", off)
    local hay1 = fill .. p
    local hay2 = fill .. first .. "Z" .. p
    local hay3 = "Q" .. fill .. p .. "R"
    check_all_starts(hay1, p, "short-fixed prefix")
    check_all_starts(hay2, p, "short-fixed false candidate")
    check_all_starts(hay3, p, "short-fixed suffix")
  end
end

-- Binary and repeated-byte patterns across word boundaries.
local binary = {
  "\0\1\0\1\0\1\0\1\0\1\0\1",
  "\255\254\253\252\251\250\249\248\247\246",
  string.rep("a", 37),
  string.rep("ab", 21),
  string.rep("a\0b", 13),
  string.rep("123xyz,", 5),
}
for _, s in ipairs(binary) do
  for _, p in ipairs(patterns) do
    for _, st in ipairs({-40, -1, 0, 1, 2, 3, 4, 7, 8, 9, 15, 16,
                         #s - #p, #s - #p + 1, #s, #s + 1}) do
      check_find(s, p, st, "short-fixed binary")
    end
  end
end

-- Deterministic pseudo-random haystacks over the binary alphabet.
local seed = 12345
local function next_byte()
  seed = (seed * 1103515245 + 12345) % 2147483648
  return alphabet[(seed >> 16) % #alphabet + 1]
end
for round = 1, 40 do
  local pieces = {}
  local len = (round * 7) % 41
  for i = 1, len do pieces[i] = next_byte() end
  local s = table.concat(pieces)
  for _, p in ipairs(patterns) do
    for _, st in ipairs({1, 2, 3, 7, 8, 9, 15, 16, 17,
                         -#s, #s, #s + 1}) do
      check_find(s, p, st, "short-fixed random")
    end
  end
end

h.ok(cases > 10000, "short fixed find grid has broad coverage")
h.eq(#mismatches, 0, "short fixed find matches the naive reference" ..
  (#mismatches > 0 and (": " .. table.concat(mismatches, "; ")) or ""))

-- Repeated fixed-string scans exercise the JIT recorder's lj_str_find call
-- with literal patterns of length 1, 6, 9 and >9 (both inline and fallback
-- paths), and must match interpreter results and independent counts.
local function scan_literal(haystack, pat, reps)
  local total = 0
  for _ = 1, reps do
    local pos = 1
    while true do
      local a, b = find(haystack, pat, pos, true)
      if not a then break end
      total = total + (b - a + 1)
      pos = b + 1
    end
  end
  return total
end

local hay = string.rep("abc123xyz,", 20) .. "x12345y1234567890z"
local literal_pats = {"a", "123xyz", "123456789", "1234567890"}
local function expected_count(haystack, pat, reps)
  local total = 0
  for _ = 1, reps do
    local pos = 1
    while true do
      local a, b = naive_find(haystack, pat, pos)
      if not a then break end
      total = total + (b - a + 1)
      pos = b + 1
    end
  end
  return total
end
for _, pat in ipairs(literal_pats) do
  local exp = expected_count(hay, pat, 20)
  local got = h.jit_consistent(function() return scan_literal(hay, pat, 20) end,
    "short fixed literal JIT parity " .. pat)
  h.eq(got, exp, "short fixed literal count " .. pat)
end

-- Pin the benchmark loop shape (literal "123xyz" scan) as a compiled trace.
local function scan_bench_shape(haystack, reps)
  local c = 0
  for _ = 1, reps do
    local pos = 1
    while true do
      local s, e = find(haystack, "123xyz", pos, true)
      if not s then break end
      c = c + (e - s + 1)
      pos = e + 1
    end
  end
  return c
end
h.eq(scan_bench_shape(string.rep("abc123xyz,", 5), 100), 3000,
  "benchmark-shaped literal scan count")
h.assert_traced(function() return scan_bench_shape(string.rep("abc123xyz,", 5), 100) end,
  "short fixed scan")

h.done()
