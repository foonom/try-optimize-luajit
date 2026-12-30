-- Regression: the single-character-class string.gsub() leaf has a lean
-- path for string/number replacements (src/lib_string.c). It parses %0/%1/%%/
-- %<char> escapes once, writes empty/literal/short replacements directly into
-- a stack or temporary buffer, handles longer expansions via a counted exact
-- buffer, returns the source unchanged for lone %0/%1 or no matches, and
-- falls back to the general class path for invalid/trailing escapes. This test
-- covers every branch and boundary (short/stack/tmpbuf, partial max_s, long
-- deletion, binary subjects, GC, fallback patterns and callbacks) and checks
-- JIT/interpreter parity.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local gsub, rep, format = string.gsub, string.rep, string.format

local function callg(s, p, r, m)
  if m == nil then return gsub(s, p, r) end
  return gsub(s, p, r, m)
end

local function eqg(label, s, p, r, m, exp, expn)
  local out, n = callg(s, p, r, m)
  h.eq(out, exp, label .. ": result")
  h.eq(n, expn, label .. ": substitutions")
end

-- Empty and literal replacements on the short stack-buffer path.
eqg("delete spaces", "foo bar baz", "%s", "", nil, "foobarbaz", 2)
eqg("delete no match", "abcdef", "%d", "", nil, "abcdef", 0)
eqg("one-byte literal", "a1b2c3", "%d", "x", nil, "axbxcx", 3)
eqg("multi-byte literal short", "a1b2c3", "%d", "xy", nil, "axybxycxy", 3)
eqg("literal escaped percent", "a1b2", "%d", "%%", nil, "a%b%", 2)
eqg("literal escaped char", "a1b2", "%d", "%a", nil, "aaba", 2)
eqg("number zero replacement", "a1b2", "%d", 0, nil, "a0b0", 2)
eqg("number int replacement", "a1b2", "%d", 12, nil, "a12b12", 2)
eqg("number float replacement", "a1b2", "%d", 1.5, nil, "a1.5b1.5", 2)

-- %0/%1/%<char> escapes and the lone %0/%1 identity fast path.
eqg("bracketed %0", "a1b2", "%d", "<%0>", nil, "a<1>b<2>", 2)
eqg("mixed escapes", "a1b2", "%d", "<%0:%%>", nil, "a<1:%>b<2:%>", 2)
eqg("identity %0", "a1b2", "%d", "%0", nil, "a1b2", 2)
eqg("identity %1", "a1b2", "%d", "%1", nil, "a1b2", 2)
eqg("identity %1 partial", "a1b2c3", "%d", "%1", 2, "a1b2c3", 2)
eqg("embedded nul literal", "a1b", "%d", "x\0y", nil, "ax\0yb", 1)
eqg("binary source literal", "a\0b\0c", "%z", "Z", nil, "aZbZc", 2)
eqg("binary source delete", "a\0b\0c", "%z", "", nil, "abc", 2)
eqg("binary source escape", "a\0b\0c", "%z", "<%0>", nil, "a<\0>b<\0>c", 2)

-- Trailing % and invalid capture escapes keep the general path's lazy
-- behavior: trailing % emits NUL, invalid %2 only errors once a match occurs.
eqg("trailing percent nul", "a1b2", "%d", "x%", nil, "ax\0bx\0", 2)
eqg("invalid %2 no match", "abc", "%d", "%2", nil, "abc", 0)
eqg("invalid %9 max_s zero", "a1b2", "%d", "%99", 0, "a1b2", 0)
local ok, err = pcall(gsub, "a1b2", "%d", "<%2>")
h.eq(ok, false, "invalid capture %2 raises")
h.ok(type(err) == "string" and err:find("invalid capture index", 1, true) ~= nil,
     "invalid capture %2 error text")
ok, err = pcall(gsub, "a1b2", "%d", "%0x%3y")
h.eq(ok, false, "invalid capture after valid escape raises")

-- Limits and empty/no-match corners.
eqg("max_s one", "a1b2", "%d", "x", 1, "axb2", 1)
eqg("max_s exactly two", "a1b2", "%d", "x", 2, "axbx", 2)
eqg("max_s beyond matches", "a1b2", "%d", "x", 50, "axbx", 2)
eqg("max_s zero", "a1b2", "%d", "x", 0, "a1b2", 0)
eqg("max_s negative", "a1b2", "%d", "x", -1, "a1b2", 0)
eqg("empty source", "", "%a", "x", nil, "", 0)
eqg("empty source invalid escape", "", "%a", "%2", nil, "", 0)
eqg("no-match large source", rep("abc", 200), "%d", "", nil,
    rep("abc", 200), 0)

-- Short-length copy boundaries for gaps and replacement templates, plus
-- stack-buffer/tmpbuf output transitions.
local lens = { 0, 1, 2, 3, 4, 7, 8, 9, 15, 16, 17, 31, 32, 33, 40 }
for _, left in ipairs(lens) do
  for _, right in ipairs(lens) do
    for _, rl in ipairs({ 0, 1, 2, 3, 4, 7, 8, 9, 15, 16, 17, 31, 32, 33, 40 }) do
      local s = rep("a", left) .. "1" .. rep("b", right)
      local r = rep("R", rl)
      local exp = rep("a", left) .. r .. rep("b", right)
      local out, n = gsub(s, "%d", r)
      if out ~= exp or n ~= 1 then
        h.ok(false, format("copy boundary left=%d right=%d rl=%d", left, right, rl))
      end
    end
  end
end
h.ok(true, "copy boundary matrix (gaps and templates 0..40)")

-- Long single-byte output (tmpbuf path), long multi-match output, and long
-- deletion counted to the actual result size.
eqg("long single-byte replace", rep("ab1", 500), "%d", "X", nil, rep("abX", 500), 500)
eqg("long deletion", rep("ab1", 1000), "%d", "", nil, rep("ab", 1000), 1000)
eqg("long deletion to empty", rep("1", 500), "%d", "", nil, "", 500)
eqg("long deletion partial max_s", rep("a1", 300), "%d", "", 100,
    rep("a", 100) .. rep("a1", 200), 100)
eqg("long deletion no matches", rep("a", 600), "%d", "", nil, rep("a", 600), 0)
local long_s = "a1" .. rep("b", 300) .. "2" .. rep("c", 300)
eqg("long multi replacement", long_s, "%d", "<%0>", nil,
    "a<1>" .. rep("b", 300) .. "<2>" .. rep("c", 300), 2)
local esc_r = rep("1x", 12)
eqg("long escape expansion", rep("1", 20), "%d", esc_r, nil,
    rep(esc_r, 20), 20)
eqg("long identity %0", rep("ab1", 200), "%d", "%0", 77,
    rep("ab1", 200), 77)

-- Function/table replacements still take the callback path; unmatched false/
-- nil keeps the original byte, non-string results raise the standard error,
-- and callback pattern use does not break the single-class scan.
eqg("function replacement", "a1b2", "%d", function(c) return "<" .. c .. ">" end,
    nil, "a<1>b<2>", 2)
eqg("C function replacement", "abc", "%a", string.upper, nil, "ABC", 3)
eqg("function nil keeps byte", "a1b2", "%d", function() return nil end,
    nil, "a1b2", 2)
eqg("table replacement", "abc", "%a", { a = "A" }, nil, "Abc", 3)
eqg("table false keeps byte", "abc", "%a", { a = false }, nil, "abc", 3)
eqg("callback evicts class cache", rep("a1b2", 50), "%d", function(c)
  local _ = ("xy"):gsub("[xy]", "z")
  return c == "1" and "one" or "two"
end, nil, rep("aonebtwo", 50), 100)
ok, err = pcall(gsub, "ab", "%a", function() return {} end)
h.eq(ok, false, "callback returning table raises")
h.ok(type(err) == "string" and err:find("invalid replacement value", 1, true) ~= nil,
     "callback error text")

-- Non-class fallback shapes must remain on the general matcher.
eqg("anchor fallback", "abc", "^%a", "X", nil, "Xbc", 1)
eqg("quantifier fallback", "abc", "%a+", "X", nil, "X", 1)
eqg("capture fallback", "a1b2", "(%d)", "<%1>", nil, "a<1>b<2>", 2)
eqg("bracket quantifier fallback", "abc", "[ab]+", "X", nil, "Xc", 1)

-- GC stress: result strings must stay rooted across the final GC check and
-- temporary output buffers must survive allocation churn.
local oldpause, oldstep = collectgarbage("setpause"), collectgarbage("setstepmul")
collectgarbage("setpause", 100)
collectgarbage("setstepmul", 500)
for i = 1, 120 do
  local s = rep("ab1", 20 + i % 70)
  collectgarbage("step", 1)
  local out, n = gsub(s, "%d", "%0" .. (i % 7))
  collectgarbage("step", 1)
  local exp = rep("ab1" .. (i % 7), #s / 3)
  if out ~= exp or n ~= #s / 3 then
    h.ok(false, "GC stress mismatch at iteration " .. i)
    break
  end
end
collectgarbage("setpause", oldpause)
collectgarbage("setstepmul", oldstep)
h.ok(true, "GC stress with temporary/result strings")

-- JIT/interpreter parity for repeated single-class gsub calls.
local function work(rounds)
  local total = 0
  for i = 1, rounds do
    local s = "a1b2c3 " .. tostring(i % 10)
    local a, an = gsub(s, "%d", "x")
    local b, bn = gsub(s, "%s", "")
    local c, cn = gsub(s, "%d", "<%0>")
    local d, dn = gsub(s, "%d", "")
    local e, en = gsub(s, "%d", "%1")
    total = total + #a + an + #b + bn + #c + cn + #d + dn + #e + en
  end
  return total
end
local expected = 0
for i = 1, 30 do
  local s = "a1b2c3 " .. tostring(i % 10)
  local a, an = gsub(s, "%d", "x")
  local b, bn = gsub(s, "%s", "")
  local c, cn = gsub(s, "%d", "<%0>")
  local d, dn = gsub(s, "%d", "")
  local e, en = gsub(s, "%d", "%1")
  expected = expected + #a + an + #b + bn + #c + cn + #d + dn + #e + en
end
h.eq(work(30), expected, "gsub class replacement loop result")
h.eq(h.jit_consistent(work, "gsub class replacement loop", 30), expected,
     "gsub class replacement loop: JIT matches interpreter")
h.assert_traced(function() return work(30) end, "gsub class replacement loop")

h.done()
