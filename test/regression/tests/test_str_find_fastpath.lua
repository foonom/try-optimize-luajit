-- Regression: string.find()/string.match() keep full argument semantics
-- through the lean fixed-string leaf and inline entry fast paths. The fixed
-- leaf only accepts validated string arguments and a plain integer start;
-- every other shape must fall back to str_find_aux() for coercion, defaults
-- and errors, and pattern searches must still return positions/captures.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local find, match = string.find, string.match

-- 1. Fixed-string searches: explicit plain flag, cached non-pattern literal,
-- and literal pattern bytes with plain=true.
local hay = string.rep("abc123xyz,", 4)
for r = 1, 4 do
  h.eq(find(hay, "123xyz", 1, true), 4, "plain fixed find round " .. r)
  h.eq(select(2, find(hay, "123xyz", 1, true)), 9,
    "plain fixed find end round " .. r)
  h.eq(find(hay, "123xyz", 10, true), 14, "plain fixed find next start")
  h.eq(find(hay, "nothere", 1, true), nil, "plain fixed miss")
  h.eq(find("abc123xyz", "123xyz"), 4,
    "literal no-pattern find on cached path round " .. r)
  h.eq(find("a.b[%]^", ".", 1, true), 2, "plain flag treats '.' literally")
  h.eq(find("a.b[%]^", "[%]", 1, true), 4, "plain flag treats '[%]' literally")
  h.eq(find("a.b[%]^", "^", 1, true), 7, "plain flag treats '^' literally")
end
h.eq(find("aaa", "aa", 2, true), 2, "overlapping fixed find from start")
h.eq(find("abc", "", 2, true), 2, "empty fixed pattern at start")
h.eq(select(2, find("abc", "", 2, true)), 1, "empty fixed pattern end")
h.eq(find("abc", "abcd", 1, true), nil, "fixed pattern longer than subject")

-- 2. Start index handling: negative, zero, past end, float and numeric string.
h.eq(find("abcabc", "bc", -3, true), 5, "negative start")
h.eq(find("abcabc", "bc", 0, true), 2, "zero start clamps to first byte")
h.eq(find("abcabc", "bc", 99, true), nil, "start past end misses")
h.eq(find("abcabc", "bc", 2.9, true), 2, "float start truncates")
h.eq(find("abcabc", "bc", "4", true), 5, "numeric string start coerces")
h.eq(find("abcabc", "bc", nil, true), 2, "nil start uses default")
h.eq(find("abcabc", "bc", 4, true), 5, "integer start")
h.eq(find("abcabc", "bc", 6, false), nil, "pattern start at end misses")

-- 3. Pattern searches after cached/uncached pattern classification, including
-- bracket classes, captures and malformed pattern errors.
h.eq(find("abc123", "%d+"), 4, "pattern find")
h.eq(select(2, find("abc123", "%d+")), 6, "pattern find end")
h.eq(find("abc123", "%d+", 5), 5, "pattern find with start")
h.eq(match("abc123def", "(%a+)(%d+)"), "abc", "capture one")
h.eq(select(2, match("abc123def", "(%a+)(%d+)")), "123", "capture two")
h.eq(match("x=42", "=(%d+)"), "42", "capture after literal")
h.eq(match("abc", "^a.c$"), "abc", "anchored pattern")
h.eq(find("a.b[%]^", "."), 1, "unplain dot is a wildcard")
h.eq(find("a.b[%]^", "%."), 2, "escaped dot is literal")
h.eq(find("a.b[%]^", "[%]]"), 6, "bracket class with escape")
for r = 1, 3 do
  local p = string.char(37) .. "d+" .. string.rep("", r)
  h.eq(find("xx42yy", p), 3, "fresh pattern classification round " .. r)
end
for _, p in ipairs({"(", "[", "%"}) do
  local ok, err = pcall(find, "abc", p)
  h.eq(ok, false, ("malformed pattern %q errors"):format(p))
  h.ok(tostring(err):find("malformed", 1, true) or
       tostring(err):find("unfinished", 1, true) or
       tostring(err):find("expected", 1, true),
       ("malformed pattern %q error text"):format(p))
end

-- 4. Numeric argument coercion and string.match start/argument shapes.
h.eq(find(12345, 23), 2, "number subject and pattern coerce to strings")
h.eq(select(2, find(12345, 23)), 3, "coerced find end")
h.eq(match(12345, "23"), "23", "match coerces numeric arguments")
h.eq(match("abc123", "%d+", 4), "123", "match start")
h.eq(match("abc123", "%d+", -4), "123", "match negative start")
h.eq(match("abc123", "%d+", "4"), "123", "match numeric string start")
h.eq(find("abc123", "%d+", "2"), 4, "find numeric string start")
h.eq(select(2, find("abc123", "%d+", 2.9)), 6, "find float start")

-- 5. Invalid arguments still raise the original errors.
local function perr(...)
  local ok, err = pcall(find, ...)
  return ok, tostring(err)
end
local ok, err = perr(nil, "b")
h.eq(ok, false, "nil subject errors")
h.ok(err:find("string expected", 1, true), "nil subject error text")
ok, err = perr("abc", nil)
h.eq(ok, false, "nil pattern errors")
h.ok(err:find("string expected", 1, true), "nil pattern error text")
ok, err = perr("abc", "b", true)
h.eq(ok, false, "boolean start errors")
h.ok(err:find("number expected", 1, true), "boolean start error text")
local okm, errm = pcall(match, "abc", "b", true)
h.eq(okm, false, "match boolean start errors")
h.ok(tostring(errm):find("number expected", 1, true), "match error text")

-- 6. JIT and interpreter agree on the mixed fixed/pattern dispatch.
local function parity(s, i)
  local p = string.char(37) .. "d+"
  local a, b = find(s, '"', i, true)
  local c, d = find(s, p, i)
  local m = match(s, "=(%w+)", i)
  return a, b, c, d, m
end
h.jit_consistent(parity, "mixed fixed/pattern find parity",
  '{"a":12,"b":"x"}', 1)

h.done()
