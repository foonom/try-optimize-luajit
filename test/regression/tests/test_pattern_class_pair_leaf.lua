-- Regression: adjacent unquantified single-byte class pairs (`%a%a',
-- `[a-z][a-z]', ...) take dedicated pair leaves in string.find()/match()/
-- gsub()/gmatch() (src/lib_string.c, lj_str_class_kind kind 3). Pair gsub
-- validates replacement templates once and writes the result in one pass;
-- pair gmatch searches descriptors cached in APatSlot. The general matcher
-- also consumes adjacent class atoms in one loop. All shapes must agree with
-- the general captured forms, honor limits/templates/callbacks and revalidate
-- descriptors after cache eviction, with JIT/interpreter parity.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local byte, char, concat, find, format, gmatch, gsub, match, rep =
  string.byte, string.char, table.concat, string.find, string.format,
  string.gmatch, string.gsub, string.match, string.rep

local function collect(s, pat)
  local out = {}
  for tok in gmatch(s, pat) do out[#out + 1] = tok end
  return out
end

local function same_list(a, b)
  if #a ~= #b then return false end
  for i = 1, #a do
    if a[i] ~= b[i] then return false end
  end
  return true
end

local all = {}
for i = 0, 255 do all[i + 1] = char(i) end
all = concat(all)

local pats = {
  "%a%a", "%d%d", "%a%d", "%d%a", "%s%p", "%p%s", "%w%W", "%z%z",
  "%+%a", "%a%+", "%%%a", "%.%.", "%-%-", "[a-z][a-z]", "[a-z][A-Z]",
  "[^a][^b]", "[%a%d_][%s]", "[%z][a]", "[%+%a]", "[a-c][%d]",
  "[abcdefghijklmno][a]", "[abcdefghijklmnop][a]", "[%z\\1-\\255][^%a]",
}

local subjects = {
  "", "a", "ab", "abc", "aa", "aa bb cc 12 34", "delta %% +9 .z",
  "a1b2c3d4", "  ,\t\r\n", "AAAAaaaa1234____", "z\0z\0a\0b",
  "\0\0\0a\0b\0", all, all .. "aa", rep("alpha beta 123 ", 40),
  rep("\0a\1b\255c\200d", 20), rep("ab", 300),
}

-- Wrapping a whole pair in one capture forces the general pattern matcher
-- while preserving consumed bytes and capture text (the full match).
for pi, pat in ipairs(pats) do
  local wrap = "(" .. pat .. ")"
  for si, s in ipairs(subjects) do
    for _, st in ipairs({ -1, 0, 1, 2, #s, #s + 1 }) do
      local a = { find(s, pat, st) }
      local b = { find(s, "()" .. pat .. "()", st) }
      h.eq(a[1], b[1], ("find start %s #%d st=%d"):format(pat, si, st))
      h.eq(a[2], b[2], ("find end %s #%d st=%d"):format(pat, si, st))
      local m1, m2 = match(s, pat, st), match(s, wrap, st)
      h.eq(m1, m2, ("match %s #%d st=%d"):format(pat, si, st))
    end
    h.ok(same_list(collect(s, pat), collect(s, wrap)),
      ("gmatch pair %s #%d"):format(pat, si))
    if #s <= 32 then
      for _, repl in ipairs({ "", "x", "xy", "[%0|%1]", "%%", "%q", "%0%1" }) do
        local o1, n1 = gsub(s, pat, repl)
        local o2, n2 = gsub(s, wrap, repl)
        h.eq(o1, o2, ("gsub output %s #%d repl=%q"):format(pat, si, repl))
        h.eq(n1, n2, ("gsub count %s #%d repl=%q"):format(pat, si, repl))
      end
    end
  end
end

-- Explicit pinned pair results, including the full byte matrix around NUL.
do
  local s = "aa bb cc 12 34"
  h.eq(select(2, s:gsub("%a%a", "x")), 3, "%a%a pair count")
  h.eq(find(all, "%z%z"), nil, "single NUL does not form %z%z pair")
  local z = "\0\0\0"
  local a, b = find(z, "%z%z")
  h.eq(a, 1, "%z%z starts at first NUL")
  h.eq(b, 2, "%z%z matches two NUL bytes")
  h.ok(same_list(collect("a1b2c3", "%a%d"), { "a1", "b2", "c3" }),
    "gmatch yields each non-overlapping alpha-digit pair")
  h.eq(match("abc def XXX", "(%a%a)"), "ab", "captured pair inside matcher")
  h.eq(select(2, ("abcd"):gsub("%a%a", "%0%0")), 2, "%0 pair substitution count")
  h.eq(("abcd"):gsub("%a%a", "%0%0"), "ababcdcd", "%0 repeats whole pair")
end

-- Runs of three or more adjacent classes stay on the general matcher's class
-- loop. In particular, a different class after a consumed class must resolve
-- its own descriptor instead of reusing the previous item's map.
do
  local cases = {
    { "aa1", "%a%a%d", 1, 3, "aa1" },
    { "aa1b", "%a%a%d%a", 1, 4, "aa1b" },
    { "11a", "%d%d%a", 1, 3, "11a" },
    { "aaa1", "%a%a%a", 1, 3, "aaa" },
    { "aaa1", "%a%a%a%d", 1, 4, "aaa1" },
    { "aa11", "%a%a%d%d", 1, 4, "aa11" },
    { "aa1", "%a%a[%d]", 1, 3, "aa1" },
    { "aa1", "[a-z]%a[%d]", 1, 3, "aa1" },
    { "zz9", "[a-z][a-z]%d", 1, 3, "zz9" },
    { "aa1", "%a%a.", 1, 3, "aa1" },
  }
  for _, c in ipairs(cases) do
    local s, pat = c[1], c[2]
    local a, b = find(s, pat)
    h.eq(a, c[3], "multi-class find start " .. pat)
    h.eq(b, c[4], "multi-class find end " .. pat)
    h.eq(match(s, pat), c[5], "multi-class match " .. pat)
    h.eq(select(2, gsub(s, pat, "X")), 1, "multi-class gsub count " .. pat)
    h.ok(same_list(collect(s, pat), { c[5] }),
      "multi-class gmatch " .. pat)
  end
  h.eq(find("aa1", "%a%a%z"), nil, "changing to %z after classes misses")
  h.eq(match("aa\0", "%a%a%z"), "aa\0", "changing to %z after classes matches")
  h.eq(match("aa1", "%a%a%a"), nil, "extra class rejects short tail")
end

-- Long replacement and deletion paths cross the stack-buffer threshold and
-- must match the general buffer implementation exactly.
do
  local s = rep("ab cd ef ", 80)
  for _, repl in ipairs({ "", rep("Q", 300), "x", rep("<%0>", 40) }) do
    for _, lim in ipairs({ 0, 1, 2, 37, 1000 }) do
      local o1, n1 = gsub(s, "%a%a", repl, lim)
      local o2, n2 = gsub(s, "(%a%a)", repl, lim)
      h.eq(o1, o2, "long pair gsub output lim=" .. lim)
      h.eq(n1, n2, "long pair gsub count lim=" .. lim)
    end
  end
  -- Replacement template validation and argument handling fall back cleanly.
  local ok, out, n = pcall(gsub, "abcd", "%a%a", "%2")
  h.eq(ok, false, "%2 in pair replacement errors")
  h.ok(tostring(out):find("invalid capture index", 1, true) ~= nil,
    "%2 error text preserved")
  h.eq((gsub("abcd", "%a%a", 123)), "123123", "numeric pair replacement")
  h.eq((gsub(1234, "%d%d", "x")), "xx", "numeric pair subject coerces")
  h.eq((gsub("abcd", "%a%a", "%1")), "abcd", "%1 identity for pair")
end

-- Function/table replacements and cache eviction during callbacks.
do
  local function evict_classes()
    for j = 1, 22 do
      local c1, c2 = char(33 + j), char(180 + (j % 60))
      match(rep("x", 20), "[" .. c1 .. c2 .. "]")
    end
  end
  -- Warm the 16-slot descriptor cache and advance eviction so the pair's
  -- descriptors actually leave the cache during the callback.
  for k = 1, 40 do
    match(rep("x", 20), "[" .. char(1 + k % 20) .. char(100 + k % 50) .. "]")
  end
  for _, pat in ipairs({ "%a%a", "%a%d", "[a-z][a-z]", "[%a%d_][%s]" }) do
    local s = "alpha beta gamma delta 12 34 aa bb"
    local calls = 0
    local function fn(x)
      calls = calls + 1
      if calls <= 3 then evict_classes() end
      if calls == 4 then return false end
      if calls == 5 then return x end
      return "{" .. x .. "}"
    end
    local o1, n1 = gsub(s, pat, fn)
    local c1 = calls
    calls = 0
    local o2, n2 = gsub(s, "(" .. pat .. ")", fn)
    local c2 = calls
    h.eq(o1, o2, "callback gsub with eviction " .. pat)
    h.eq(n1, n2, "callback count with eviction " .. pat)
    h.eq(c1, c2, "callback calls with eviction " .. pat)

    local tab = setmetatable({}, { __index = function(_, x)
      if x == "ab" then return false end
      if x == "cd" then return nil end
      return "<" .. x .. ">"
    end })
    local t1, tn1 = gsub(s, pat, tab)
    local t2, tn2 = gsub(s, "(" .. pat .. ")", tab)
    h.eq(t1, t2, "table gsub " .. pat)
    h.eq(tn1, tn2, "table count " .. pat)
  end
  -- Captured pair through the general matcher must refresh its cached class
  -- memo after callback eviction and still process every match.
  local s = "aa bb cc dd ee ff gg hh ii jj"
  local calls = 0
  local out, n = gsub(s, "(%a%a)", function(x)
    calls = calls + 1
    if calls == 1 then evict_classes() end
    return "[" .. x .. "]"
  end)
  h.eq(calls, 10, "captured pair callback eviction count")
  h.eq(n, 10, "captured pair gsub count after eviction")
  h.eq(out, "[aa] [bb] [cc] [dd] [ee] [ff] [gg] [hh] [ii] [jj]",
    "captured pair output after eviction")
end

-- Fallback shapes (quantifiers, captures, anchors, special items, malformed
-- patterns) must stay on the general path and preserve errors.
do
  local kept = {
    { "aaab", "%a%a+", { "aaab" } },
    { "aaab", "%a+%a", { "aaab" } },
    { "aab", "%a?%a", { "aa", "b" } },
    { "^aa", "^%a%a", { "^aa" } },
    { "aaab", "%a%a$", { "ab" } },
    { "a1b2", "(%a%d)", { "a1", "b2" } },
    { "(ab)", "%bab", { "ab" } },
    { "one two", "%f[%a]%a%a", { "on", "tw" } },
  }
  for _, c in ipairs(kept) do
    local got = collect(c[1], c[2])
    h.ok(same_list(got, c[3]),
      ("gmatch fallback %q"):format(c[2]))
  end
  for _, pat in ipairs({ "[", "[a", "[%]", "%a%", "%a%a(", "%a[", "%b", "%f" }) do
    local it = gmatch("abc", pat)
    local ok, err = pcall(it)
    h.eq(ok, false, "gmatch malformed pair-shaped pattern errors " .. pat)
    local ok2, err2 = pcall(find, "abc", pat)
    h.eq(ok2, false, "find malformed pattern errors " .. pat)
    h.eq(tostring(err), tostring(err2),
      "gmatch/find malformed error text agrees " .. pat)
  end
  local it = gmatch("abc", "%a%a")
  h.eq(type(it), "function", "pair gmatch returns iterator")
  local ok, out, n = pcall(gsub, "abc", "%a%a", "%2")
  h.eq(ok, false, "pair malformed replacement still errors")
  h.eq(n, nil, "pair malformed replacement error leaves no count")
end

-- Descriptor eviction between iterator yields must revalidate both pair
-- classes and keep yielding the same sequence.
do
  local out = {}
  local calls = 0
  for tok in ("aa,bb,cc,dd"):gmatch("%a%a") do
    out[#out + 1] = tok
    calls = calls + 1
    for i = 1, 22 do
      local c1, c2 = char(33 + i), char(180 + (i % 60))
      match(rep("x", 20), "[" .. c1 .. c2 .. "]")
    end
  end
  h.eq(concat(out, "/"), "aa/bb/cc/dd",
    "pair gmatch revalidates after descriptor eviction")
  h.eq(calls, 4, "pair gmatch eviction yield count")
end

-- JIT/interpreter parity and trace recording through the pair iterator id.
local function scan_pairs(s)
  local sum = 0
  for m in gmatch(s, "%a%a") do sum = sum + #m end
  for m in gmatch(s, "[0-9][0-9]") do sum = sum + #m end
  for m in gmatch(s, "%a%d") do sum = sum + #m end
  local r, n = gsub(s, "%a%a", "xy")
  return sum + #r + n
end
local block = "alpha 12 beta 34 gamma 56 "
local sample = rep(block, 4)
-- Counts are pinned from the explicit non-overlapping pair scan; function
-- output expected values are computed below without using pair patterns.
local function ref_count(s, pred1, pred2)
  local i, n = 1, 0
  while i < #s do
    if pred1(byte(s, i)) and pred2(byte(s, i + 1)) then
      n = n + 1
      i = i + 2
    else
      i = i + 1
    end
  end
  return n
end
local function is_alpha(c) return (c >= 65 and c <= 90) or (c >= 97 and c <= 122) end
local function is_digit(c) return c >= 48 and c <= 57 end
local aa = ref_count(sample, is_alpha, is_alpha)
local dd = ref_count(sample, is_digit, is_digit)
local ad = ref_count(sample, is_alpha, is_digit)
local expected = 2 * (aa + dd + ad) + #sample + aa
h.eq(scan_pairs(sample), expected, "pair scan reference count")
h.eq(h.jit_consistent(scan_pairs, "pair gmatch/gsub leaves", sample),
  expected, "JIT result matches interpreter for pair leaves")
h.assert_traced(function() return scan_pairs(sample) end,
  "gmatch class-pair iterator")

h.done()
