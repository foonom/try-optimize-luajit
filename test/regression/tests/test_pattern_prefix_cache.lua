-- Regression: src/lib_string.c caches parsed pattern prefixes in global_State
-- (PPfxSlot) and uses an inlined stack-space check in push_captures(). gmatch
-- calls pattern_prefix() for every yielded match with the same pattern string,
-- so the cache must return the exact prefix decision for every pattern form,
-- validate cached bytes against the current pattern before a hit, survive
-- eviction/reuse when more patterns are used than cache slots, and leave
-- captures, error reporting and JIT/interpreter results unchanged.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local function gmatch_list(s, p)
  local out = {}
  for a, b in s:gmatch(p) do
    out[#out + 1] = tostring(a) .. (b ~= nil and (":" .. tostring(b)) or "")
  end
  return table.concat(out, ",")
end

-- Repeat every pattern enough times to exercise cached prefix hits after the
-- first parse, including leading captures (consuming and position), literal
-- and %-escape prefix scans, bracket classes, special escapes, and items that
-- may match empty and therefore must not skip input positions.
local cases = {
  { "...x1...x22...", "x(%d+)", "1,22" },
  { "12ab34 cd56", "(%a+)(%d+)", "ab:34,cd:56" },
  { "a12b345", "%d+", "12,345" },
  { "xxabcyycc", "[a-c]+", "abc,cc" },
  { "12ab 34cd", "()(%a+)", "3:ab,8:cd" },
  { "one two", "%f[%a]%a+", "one,two" },
  { "x(a(b)c)y(z)", "%b()", "(a(b)c),(z)" },
  { "abab xx abab", "(ab)%1", "ab,ab" },
  { "ab", "x*", ",," },
  { "ab", "x?", ",," },
  { "ab", "x-", ",," },
  { "ab", ".", "a,b" },
}
for round = 1, 20 do
  for _, case in ipairs(cases) do
    h.eq(gmatch_list(case[1], case[2]), case[3],
      ("cached prefix case round %d pattern %q"):format(round, case[2]))
  end
end

-- Leading capture followed by a literal item and a position capture keep the
-- matcher's anchor on the right source byte.
h.eq(("axya xby"):gsub("(x)y", "[%1]"), "a[x]a xby",
  "literal prefix after a leading capture keeps the captured byte")
h.eq(gmatch_list("12ab 34cd", "()(%a+)"), "3:ab,8:cd",
  "leading position capture and consuming capture both survive caching")

-- More distinct live patterns than cache slots: slots are evicted round-robin
-- while every pattern still produces its own result.
local words = {}
for i = 1, 16 do
  words[i] = string.char(96 + i) .. "=" .. i
end
local subject = table.concat(words, ",")
for i = 1, 16 do
  local c = string.char(96 + i)
  local pattern = "(" .. c .. "+)=(%d+)"
  local out = {}
  for name, value in subject:gmatch(pattern) do
    out[#out + 1] = name .. ":" .. value
  end
  h.eq(table.concat(out, ","), c .. ":" .. i,
    ("pattern %d uses its own cached prefix"):format(i))
end

-- Recreate short patterns after GC so the allocator can recycle string
-- addresses. Cached entries keyed by a recycled address must never return the
-- previous pattern's prefix decision.
local recycle = {
  { "%a+", "a1 b2\tc3", "a,b,c" },
  { "%d+", "a1 b2\tc3", "1,2,3" },
  { "%w+", "a1 b2\tc3", "a1,b2,c3" },
  { "%s+", "a1 b2\tc3", " ,\t" },
}
for round = 1, 200 do
  local case = recycle[(round - 1) % #recycle + 1]
  local pattern = string.sub(case[1], 1)  -- force a fresh pattern object
  local out = {}
  for m in case[2]:gmatch(pattern) do out[#out + 1] = m end
  h.eq(table.concat(out, ","), case[3],
    ("recycled pattern round %d %q"):format(round, pattern))
  if round % 20 == 0 then collectgarbage() end
end

-- Pattern parse errors must still be raised even after a valid prefix for the
-- same address was cached.
local function perr(p)
  local ok, err = pcall(string.match, "abc", p)
  return ok, tostring(err)
end
for round = 1, 5 do
  local ok, err = perr("[abc")
  h.eq(ok, false, ("missing ']' still errors round %d"):format(round))
  h.eq(err:find("missing ']'", 1, true) ~= nil, true, "missing ']' message")
  local ok2, err2 = perr("%")
  h.eq(ok2, false, ("trailing %% still errors round %d"):format(round))
  h.eq(err2:find("ends with '%'", 1, true) ~= nil, true, "trailing %% message")
  local ok3, err3 = perr("(abc")
  h.eq(ok3, false, ("unfinished capture still errors round %d"):format(round))
  h.eq(err3:find("unfinished capture", 1, true) ~= nil, true, "capture message")
end

-- Many captures and position captures still push the exact values, with
-- find() returning the two indices before the captures.
local cp = {}
for i = 1, 16 do cp[#cp + 1] = "(.)" end
local cp_pat = table.concat(cp)
local chars = "0123456789abcdef"
local f1, f2 = string.find(chars, cp_pat)
h.eq(f1, 1, "16-capture find start index")
h.eq(f2, 16, "16-capture find end index")
local caps = { string.find(chars, cp_pat) }
h.eq(#caps, 18, "find returns indices plus all 16 captures")
h.eq(table.concat(caps, ",", 3, 18), "0,1,2,3,4,5,6,7,8,9,a,b,c,d,e,f",
  "16-capture values are preserved")
h.eq(select("#", ("a1"):match("(a)(1)")), 2, "match still returns captures")
h.eq(gmatch_list("a1b2", "(%a)(%d)"), "a:1,b:2",
  "gmatch still returns adjacent captures")

-- JIT/interpreter parity on a loop that repeatedly uses cached prefixes and
-- the escaped-class prefix scan added on the hot path.
local function scan(s)
  local total = 0
  for _ = 1, 20 do
    for word in s:gmatch("%a+") do total = total + #word end
    for num in s:gmatch("(%d+)") do total = total + #num end
    for pair in s:gmatch("[^,]+") do
      local a, b = pair:match("([^=]+)=(.*)")
      total = total + #a + #b
    end
  end
  return total
end
local sample = "alpha=1,beta=22,gamma=333,delta=4444"
-- Independent byte count: 20 * (word bytes + digit bytes + name/value bytes),
-- where the name/value part excludes the three commas and four '=' signs.
local pair_bytes = #sample - 3 - 4
local word_bytes, digit_bytes = 0, 0
for ch in sample:gmatch(".") do
  local c = ch:byte()
  if (c >= 65 and c <= 90) or (c >= 97 and c <= 122) then word_bytes = word_bytes + 1 end
  if c >= 48 and c <= 57 then digit_bytes = digit_bytes + 1 end
end
local expected = 20 * (word_bytes + digit_bytes + pair_bytes)
h.eq(scan(sample), expected, "prefix-cache scan matches independent byte count")
h.eq(h.jit_consistent(scan, "prefix-cache scan", sample), expected,
  "prefix-cache scan: JIT result matches interpreter")
h.assert_traced(function() return scan(sample) end, "prefix-cache scan")

h.done()
