-- Regression: single-class `+' patterns (`%a+`, `[^,]+`, `%S+`, ...) in
-- string.gmatch() take a lean iterator leaf in src/lib_string.c that reuses a
-- cached compiled class descriptor (GPatSlot) and scans the next maximal run
-- without a MatchState, pattern_prefix(), pattern_find_start() or
-- max_expand() per yield. Captures, anchors, empty matches, special escapes
-- and malformed patterns must keep the general iterator path and errors.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local byte, char, concat, rep, match, gmatch, gsub =
  string.byte, string.char, table.concat, string.rep, string.match,
  string.gmatch, string.gsub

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

-- The captured form uses the general matcher path; both forms must yield the
-- same sequence of maximal class runs.
local function check_class(cls, subjects)
  local pat = cls .. "+"
  local wrapped = "(" .. cls .. "+)"
  for i, s in ipairs(subjects) do
    local got = collect(s, pat)
    local want = collect(s, wrapped)
    h.ok(same_list(got, want),
      ("%s gmatch matches general path on subject %d"):format(pat, i))
  end
end

local subjects = {
  "", "a", "abc 123 __ ,, \t\r\nx", "aaaa1111aaaa",
  "d\200\0 Z\200\0 Z", rep("abcdefghij", 5),
}
subjects[#subjects + 1] = rep("alpha,beta,,gamma,\\\0,delta", 7)
for i = 1, 12 do
  local t = {}
  for j = 1, (i * 11) % 47 do
    t[j] = char((i * 37 + j * 53) % 256)
  end
  subjects[#subjects + 1] = concat(t)
end

local classes = {
  "%a", "%A", "%d", "%D", "%w", "%W", "%l", "%L", "%u", "%U",
  "%s", "%S", "%p", "%P", "%c", "%C", "%g", "%G", "%x", "%X",
  "%z", "%Z", "[abc]", "[^abc]", "[a-z]", "[%a_]", "[^%s]",
  "[%z\1-\255]", "[%z\1-\127]", "[0-9a-f]", "[%a%d_]",
}
for _, cls in ipairs(classes) do
  check_class(cls, subjects)
end

-- The full 0..255 byte matrix including NUL runs for compiled `%z' and
-- broad classes, plus the bracket-class length boundary around the cache cap.
local all = {}
for i = 0, 255 do all[i + 1] = char(i) end
all = concat(all)
for _, cls in ipairs({ "%z", "%Z", "%S", "%w", "[^%z]", "[\1-\255]",
                       "[%z\1-\127]" }) do
  local got = collect(all .. all, cls .. "+")
  local want = collect(all .. all, "(" .. cls .. "+)")
  h.ok(same_list(got, want), cls .. "+ over full byte matrix")
end
for _, n in ipairs({ 14, 15, 16, 17, 18 }) do
  local body = ("abcdefghijklmnopqr"):sub(1, n)
  local cls = "[" .. body .. "]"
  check_class(cls, { "abcXdefXijk", body .. "," .. body })
end

-- Empty matches and non-class-plus patterns stay on the general iterator:
-- anchors, captures, other quantifiers, literals, frontiers and balanced items.
local kept = {
  { "ab", "x*", { "", "", "" } },
  { "ab", "x?", { "", "", "" } },
  { "ab", "x-", { "", "", "" } },
  { "a1b2", "(%a%d)", { "a1", "b2" } },
  { "abab", "a", { "a", "a" } },
  { "abab", ".", { "a", "b", "a", "b" } },
  { "aaab", "^%a+", {} },
  { "^aa", "^%a+", { "^aa" } },
  { "aaab", "%a+$", { "aaab" } },
  { "one two", "%f[%a]%a+", { "one", "two" } },
  { "(a(b)c)", "%b()", { "(a(b)c)" } },
}
for _, c in ipairs(kept) do
  h.ok(same_list(collect(c[1], c[2]), c[3]),
    ("general path pattern %q"):format(c[2]))
end

-- One iterator with yielded code compiling more distinct classes than the
-- 16-slot class cache evicts the cached descriptor between yields; the tag
-- check must re-resolve the same pattern on the next call.
do
  local out = {}
  local n = 0
  for tok in ("aa,bb,cc,dd"):gmatch("[^,]+") do
    out[#out + 1] = tok
    n = n + 1
    for i = 1, 22 do
      local c1 = char(33 + i)
      local c2 = char(180 + i)
      match(rep("x", 20), "[" .. c1 .. c2 .. "]")
    end
  end
  h.eq(concat(out, "/"), "aa/bb/cc/dd",
    "gmatch class descriptor revalidates after cache eviction")
  h.eq(n, 4, "eviction interleaving yield count")
end

-- GC clears the pattern-keyed GPatSlot cache before recycling strings.
for r = 1, 200 do
  local c = char(97 + (r % 26))
  local pat = "[" .. c .. "]+"
  local s = rep(c, 5) .. "!" .. rep(c, 2)
  local got = collect(s, pat)
  h.ok(same_list(got, { rep(c, 5), rep(c, 2) }),
    "recycled class pattern round " .. r)
  if r % 25 == 0 then collectgarbage() end
end

-- Argument coercion and deferred malformed-pattern errors match the general
-- gmatch() contract.
do
  local got = collect(12345, "%d+")
  h.ok(same_list(got, { "12345" }), "numeric subject coerces to string")
  local it = gmatch("abc", "[")
  h.eq(type(it), "function", "malformed pattern returns an iterator")
  local ok, err = pcall(it)
  h.eq(ok, false, "malformed pattern errors when iterated")
  h.ok(tostring(err):find("missing ']'", 1, true) ~= nil,
    "malformed pattern error text preserved")
  local it2 = gmatch("abc", "%")
  local ok2, err2 = pcall(it2)
  h.eq(ok2, false, "trailing escape errors when iterated")
  h.ok(tostring(err2):find("ends with '%'", 1, true) ~= nil,
    "trailing escape error text preserved")
end

-- JIT/interpreter parity and trace recording through the new C iterator id.
local function scan_classes(s)
  local sum = 0
  for w in gmatch(s, "%a+") do sum = sum + #w end
  for n in gmatch(s, "%d+") do sum = sum + #n end
  for f in gmatch(s, "[^,]+") do sum = sum + #f end
  return sum
end
local block = "alpha=1,beta=22,gamma=333,delta=4444 "
local sample = rep(block, 4)
local alpha_bytes = 5 + 4 + 5 + 5
local digit_bytes = 1 + 2 + 3 + 4
local field_bytes = #block - 3  -- everything except the three commas
local expected = 4 * (alpha_bytes + digit_bytes + field_bytes)
h.eq(h.jit_consistent(scan_classes, "gmatch class leaves", sample),
  expected, "JIT result matches interpreter for class-run iterators")
h.assert_traced(function() return scan_classes(sample) end,
  "gmatch class-run iterator")

h.done()
