-- Regression: supported anchored class patterns (`^%d+`, `^[%a_]`,
-- `^[%a_][%w_]*`, `^%s*`, ...) take a lean cached leaf in string.find() and
-- string.match() in src/lib_string.c instead of entering str_find_aux()'s
-- MatchState/pattern_prefix/match path. Results must match the general
-- matcher for every start position and argument shape; captures, tails,
-- malformed patterns and long classes keep the general path and errors.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local byte, char, find, match, rep, format =
  string.byte, string.char, string.find, string.match, string.rep, string.format

local cases = {
  { "123abc", "^%d+", "123", 1, 3 },
  { "abc123", "^%d+", nil, nil, nil },
  { "abc_9!", "^[%a_][%w_]*", "abc_9", 1, 5 },
  { "_x9", "^[%a_][%w_]*", "_x9", 1, 3 },
  { "9x", "^[%a_][%w_]*", nil, nil, nil },
  { "A", "^[%a]+", "A", 1, 1 },
  { "  \tab", "^%s*", "  \t", 1, 3 },
  { "ab", "^%s*", "", 1, 0 },
  { "7x", "^%d", "7", 1, 1 },
  { "x", "^%d", nil, nil, nil },
  { "5", "^%d?", "5", 1, 1 },
  { "x", "^%d?", "", 1, 0 },
  { "123abc", "^%d+$", nil, nil, nil },
  { "123", "^%d+$", "123", 1, 3 },
}

for _, c in ipairs(cases) do
  local s, pat, want = c[1], c[2], c[3]
  local a, b = find(s, pat)
  h.eq(a, c[4], pat .. " find start")
  h.eq(b, c[5], pat .. " find end")
  h.eq(match(s, pat), want, pat .. " match result")
end

-- Start positions: positive, zero, negative and past end must agree with the
-- general matcher's anchored evaluation at the normalized position.
local subj = "aa 12bb_3"
local starts = { -20, -5, -2, -1, 0, 1, 2, 3, 4, 5, 8, #subj, #subj + 1, #subj + 2 }
local pats = { "^%a+", "^%d+", "^[%a_][%w_]*", "^%s*", "^%d", "^%a?", "^[%w_]+" }
for _, pat in ipairs(pats) do
  -- Wrap the same item in a capture to force the general matcher path; the
  -- captured result and positions must agree with the lean anchored leaf.
  local general = "^(" .. pat:sub(2) .. ")"
  for _, st in ipairs(starts) do
    local af, bf = find(subj, pat, st)
    local ag, bg, cg = find(subj, general, st)
    h.eq(af, ag, pat .. " find start at " .. st)
    h.eq(bf, bg, pat .. " find end at " .. st)
    h.eq(match(subj, pat, st), cg, pat .. " match result at " .. st)
  end
end

-- Plain flag and argument coercion fallbacks stay on the general path.
h.eq(find("a1b2", "^%d+", 1, true), nil, "plain flag searches literal ^%d+")
h.eq(find("x^%d+y", "^%d+", 1, true), 2, "plain flag anchored-looking literal")
h.eq(find("x^%d+y", "^%d+", 1, false), nil, "explicit false plain uses pattern")
h.eq(find("a1b2", "^%d+", 2.9), 2, "float start coerces through fallback")
h.eq(find("a1b2", "^%d+", "2"), 2, "string start coerces through fallback")
h.eq(match(12345, "^%d+"), "12345", "numeric subject coerces through fallback")
h.eq(match("a1b2", "^%d+", 2.9), "1", "match float start fallback")
h.eq(select(2, find("123abc", "^%d+", 1, false)), 3, "explicit false plain find")
h.eq(select(1, find("abc", "^%d+", nil)), nil, "nil start miss")
h.eq(find("abc", "^%d+", 99), nil, "past-end start miss")
h.eq(find("", "^%a*"), 1, "empty subject star start")
h.eq(select(2, find("", "^%a*")), 0, "empty subject star end")
h.eq(match("", "^%a*"), "", "empty subject star match")

-- All byte values across class boundaries, including NUL bytes.
local all = {}
for i = 0, 255 do all[i + 1] = char(i) end
all = table.concat(all)
local alpha = {}
for i = 0, 255 do
  if (i >= 65 and i <= 90) or (i >= 97 and i <= 122) then alpha[#alpha + 1] = char(i) end
end
local alphas = table.concat(alpha)
h.eq(find(all, "^%z+"), 1, "NUL byte starts all-byte subject")
h.eq(select(2, find(all, "^%z+")), 1, "NUL run length")
h.eq(match(all, "^%z+"), "\0", "NUL class matches byte zero")
h.eq(find(alphas .. all, "^[%a]+"), 1, "first alpha run starts at one")
h.eq(select(2, find(alphas .. all, "^[%a]+")), #alphas,
     "full ASCII letter run")
h.eq(match(alphas .. all, "^%a+"), alphas, "matched ASCII letter run")
h.eq(match("\0\0a", "^%z+"), "\0\0", "embedded NUL class run")
h.eq(find("a\0b1", "^%a+"), 1, "letter before NUL")
h.eq(select(2, find("a\0b1", "^%a+")), 1, "letter run stops at NUL")
h.eq(match("_x9!", "^[%a_][%w_]*"), "_x9", "identifier stops at punctuation")

-- Captures, tails, quantifiers and special items stay on the general path.
h.eq(match("abc123", "^(%a+)(%d+)$"), "abc", "capture anchored pattern")
h.eq(select(2, match("abc123", "^(%a+)(%d+)$")), "123", "capture anchored tail")
h.eq(match("123abc", "^%d+abc$"), "123abc", "literal tail anchored pattern")
h.eq(match("aaab", "^%a-%a"), "a", "minimum quantifier fallback")
h.eq(match("(x)", "^%b()"), "(x)", "balanced item fallback")
h.eq(match("a1", "^%f[%a]%a+"), "a", "frontier item fallback")
local longcls = "[" .. "abcdefghijklmnopqrstuvwxyz" .. "]"
h.eq(match("abcX", "^" .. longcls .. "+"), "abc", "long bracket class fallback")
h.eq(match("abcX", "^" .. longcls), "a", "long bracket single fallback")
for _, bad in ipairs({ "^[", "^[]", "^%", "^[a%]" }) do
  local okf, errf = pcall(find, "abc", bad)
  h.eq(okf, false, "malformed anchored pattern errors in find: " .. bad)
  h.ok(type(errf) == "string", "malformed find error is a string")
  local okm = pcall(match, "abc", bad)
  h.eq(okm, false, "malformed anchored pattern errors in match: " .. bad)
end

-- Dynamic anchored classes and GC recycle must not return stale cached
-- descriptors or pattern records.
for r = 1, 200 do
  local c = char(97 + (r % 26))
  local pat = "^[" .. c .. "]+"
  local s = rep(c, 5) .. "!" .. rep(c, 2)
  h.eq(match(s, pat), rep(c, 5), "dynamic anchored class " .. r)
  h.eq(find(s, pat), 1, "dynamic anchored find " .. r)
  if r % 25 == 0 then collectgarbage() end
end

-- JIT-compiled loop mixing find and match anchored leaves matches interpreter.
local text = rep("abc_12 345\nzz9 ", 20)
local function work(rounds)
  local total = 0
  for _ = 1, rounds do
    local pos = 1
    while pos <= #text do
      local a, b = find(text, "^%s*", pos)
      if b >= pos then pos = b + 1 end
      if pos > #text then break end
      local tok = match(text, "^[%a_][%w_]*", pos)
      if tok then
        total = total + #tok
        pos = pos + #tok
      else
        local d = match(text, "^%d+", pos)
        if d then
          total = total + #d
          pos = pos + #d
        else
          local c = match(text, "^%p", pos)
          total = total + (c and #c or 1)
          pos = pos + (c and #c or 1)
        end
      end
    end
  end
  return total
end
local expected = work(15)
h.eq(expected, 15 * 20 * 12, "anchored tokenizer independent result")
h.eq(h.jit_consistent(work, "anchored tokenizer loop", 15), expected,
     "anchored tokenizer JIT parity")
h.assert_traced(function() return work(10) end, "anchored tokenizer traces")

h.done()
