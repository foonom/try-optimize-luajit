-- Regression: `string.match()` with an unadorned single-class pattern takes
-- a cached-class leaf (src/lib_string.c) that scans via PClassSlot instead of
-- entering str_find_aux(). It must agree byte-for-byte with the general
-- matcher over all byte values, start positions and argument shapes, while
-- captures, quantifiers, anchors and malformed patterns keep the general path.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local byte, char, match, format, rep =
  string.byte, string.char, string.match, string.format, string.rep

local all = {}
for i = 0, 255 do all[i + 1] = char(i) end
all = table.concat(all)

local function is_digit(c) return c >= 48 and c <= 57 end
local function is_alpha(c) return (c >= 65 and c <= 90) or (c >= 97 and c <= 122) end
local function is_alnum(c) return is_alpha(c) or is_digit(c) end
local function is_space(c) return c == 32 or (c >= 9 and c <= 13) end
local function is_lower(c) return c >= 97 and c <= 122 end
local function is_w(c) return is_alnum(c) or c == 95 end
local function not_(f) return function(c) return not f(c) end end

local cases = {
  { "%d", is_digit }, { "%D", not_(is_digit) },
  { "%a", is_alpha }, { "%s", is_space }, { "%l", is_lower },
  { "%w", is_alnum }, { "%z", function(c) return c == 0 end },
  { "%k", function(c) return c == 107 end },
  { "[%a_]", function(c) return is_alpha(c) or c == 95 end },
  { "[%w_]", is_w },
  { "[^%d]", not_(is_digit) },
  { "[0-9a-f]", function(c) return is_digit(c) or (c >= 97 and c <= 102) end },
  { "[%]]", function(c) return c == 93 end },
  { "[]]", function(c) return c == 93 end },
  { "[%z]", function(c) return c == 0 end },
  -- Longer than LJ_PCLASS_MAXSRC: uses the exact uncached fallback scan.
  { "[" .. rep("abcdefghij", 5) .. "]", function(c)
      return c >= 97 and c <= 106 end },
}

for _, case in ipairs(cases) do
  local pat, pred = case[1], case[2]
  local firstc = nil
  for c = 0, 255 do
    if pred(c) then firstc = c break end
  end
  local got = match(all, pat)
  if firstc then
    h.eq(got, char(firstc), pat .. ": match returns first accepted byte")
    h.eq(#got, 1, pat .. ": match result is one byte")
  else
    h.eq(got, nil, pat .. ": match miss returns nil")
  end
  local bad = 0
  for startc = 0, 255 do
    local want = nil
    for c = startc, 255 do
      if pred(c) then want = char(c) break end
    end
    if match(all, pat, startc + 1) ~= want then bad = bad + 1 end
  end
  h.eq(bad, 0, pat .. ": match at every positive start position")
  local negbad = 0
  for start = -256, 0 do
    local sc = start < 0 and (256 + start) or 0
    local want = nil
    for c = sc, 255 do
      if pred(c) then want = char(c) break end
    end
    if match(all, pat, start) ~= want then negbad = negbad + 1 end
  end
  h.eq(negbad, 0, pat .. ": match at non-positive and negative starts")
end

-- Edge cases: empty subject, NUL bytes, start bounds and fallbacks.
h.eq(match("", "%a"), nil, "empty subject misses")
h.eq(match("a\0b", "%z"), "\0", "embedded NUL matches")
h.eq(match("a1b2", "%d"), "1", "first digit")
h.eq(match("a1b2", "%d", 3), "2", "positive start")
h.eq(match("a1b2", "%d", -1), "2", "negative start")
h.eq(match("a1b2", "%d", 0), "1", "zero start clamps to beginning")
h.eq(match("a1b2", "%d", 5), nil, "start past end misses")
h.eq(match("a1b2", "%d", nil), "1", "nil start defaults to 1")
h.eq(match("a1b2", "%d", 2.9), "1", "float start coerces through fallback")
h.eq(match("a1b2", "%d", "3"), "2", "string start coerces through fallback")
h.eq(match(12345, "%d"), "1", "numeric subject coerces through fallback")
h.eq(match("123abc", "%d+"), "123", "quantified pattern uses general path")
h.eq(match("abc123", "(%d+)"), "123", "capture uses general path")
h.eq(match("123abc", "^%d"), "1", "anchor uses general path")
h.eq(match("abc", "%d+"), nil, "quantified miss")
do
  local ok, err = pcall(match, "abc", "[")
  h.eq(ok, false, "malformed class still errors")
  h.ok(type(err) == "string" and err:find("missing ']'", 1, true) ~= nil,
       "malformed class error message")
end

-- Dynamic classes and GC churn keep classification and cache valid.
for i = 1, 40 do
  local pat = format("[%c]", byte("a") + (i % 26))
  local ch = char(byte("a") + (i % 26))
  h.eq(match("zz" .. ch .. "q", pat), ch, "dynamic class match")
end

-- JIT-compiled loop through the leaf agrees with the interpreter.
local subject = rep("a1 b2_c3-xy 99\n", 40)
local ndigit = 0
for i = 1, #subject do
  if is_digit(byte(subject, i)) then ndigit = ndigit + 1 end
end
local function work(rounds)
  local total = 0
  for _ = 1, rounds do
    local pos, digits = 1, 0
    while true do
      local ch = match(subject, "%d", pos)
      if not ch then break end
      digits = digits + 1
      pos = subject:find(ch, pos, true) + 1
    end
    total = total + digits
  end
  return total
end
h.eq(work(20), 20 * ndigit, "match class loop independent result")
h.eq(h.jit_consistent(work, "match class loop", 20), 20 * ndigit,
     "match class loop: JIT result matches interpreter")
h.assert_traced(function() return work(20) end, "match class loop")

h.done()
