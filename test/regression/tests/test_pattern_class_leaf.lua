-- Regression: single character-class patterns (`[class]` or `%class`, with
-- no captures, quantifiers, anchors or tail) and quantified `class+' patterns
-- take dedicated scanning/rewriting leaves in string.find()/string.gsub()
-- (src/lib_string.c). Those leaves must agree byte-for-byte with the general
-- pattern matcher over the full 0..255 range, for both the bitmask `%class`
-- and accept-map class paths, because they bypass MatchState and match()
-- recursion.
--
-- Expected positions and outputs below are derived from explicit byte
-- predicates, never by another pattern call. The test also covers the
-- fallback shapes (other quantifiers, captures, anchors, long classes,
-- malformed patterns and special %b/%f/%1 items), replacement template
-- semantics, limits, callbacks that evict the class cache, and
-- JIT/interpreter parity.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local byte, char, find, gsub, format, rep =
  string.byte, string.char, string.find, string.gsub, string.format, string.rep

local all = {}
for i = 0, 255 do all[i + 1] = char(i) end
all = table.concat(all)

local function is_alpha(c) return (c >= 65 and c <= 90) or (c >= 97 and c <= 122) end
local function is_digit(c) return c >= 48 and c <= 57 end
local function is_lower(c) return c >= 97 and c <= 122 end
local function is_upper(c) return c >= 65 and c <= 90 end
local function is_alnum(c) return is_alpha(c) or is_digit(c) end
local function is_space(c) return c == 32 or (c >= 9 and c <= 13) end
local function is_cntrl(c) return c < 32 or c == 127 end
local function is_punct(c)
  return (c >= 33 and c <= 47) or (c >= 58 and c <= 64) or
         (c >= 91 and c <= 96) or (c >= 123 and c <= 126)
end
local function is_xdigit(c)
  return is_digit(c) or (c >= 97 and c <= 102) or (c >= 65 and c <= 70)
end
local function is_graph(c) return c > 32 and c < 127 end
local function not_(f) return function(c) return not f(c) end end

-- Single `%class' items (class_charbits mask path, accept-map fallback for
-- %z/%Z/unknown escapes) and bracket classes (always accept-map path),
-- including negation, ranges, escapes and `]' as the first item.
local cases = {
  { "%a", is_alpha }, { "%A", not_(is_alpha) },
  { "%c", is_cntrl }, { "%C", not_(is_cntrl) },
  { "%d", is_digit }, { "%D", not_(is_digit) },
  { "%g", is_graph }, { "%G", not_(is_graph) },
  { "%l", is_lower }, { "%L", not_(is_lower) },
  { "%p", is_punct }, { "%P", not_(is_punct) },
  { "%s", is_space }, { "%S", not_(is_space) },
  { "%u", is_upper }, { "%U", not_(is_upper) },
  { "%w", is_alnum }, { "%W", not_(is_alnum) },
  { "%x", is_xdigit }, { "%X", not_(is_xdigit) },
  { "%z", function(c) return c == 0 end },
  { "%Z", function(c) return c ~= 0 end },
  -- Unknown %-letter falls through match_class() as itself.
  { "%k", function(c) return c == 107 end },
  { "%K", function(c) return c == 75 end },
  { "[abc]", function(c) return c == 97 or c == 98 or c == 99 end },
  { "[a-c]", function(c) return c >= 97 and c <= 99 end },
  { "[^a-c]", function(c) return not (c >= 97 and c <= 99) end },
  { "[%a]", is_alpha }, { "[%A]", not_(is_alpha) },
  { "[%d]", is_digit }, { "[%D]", not_(is_digit) },
  { "[%a%d_]", function(c) return is_alnum(c) or c == 95 end },
  { "[%w_]", function(c) return is_alnum(c) or c == 95 end },
  { "[0-9a-f]", function(c) return is_digit(c) or (c >= 97 and c <= 102) end },
  { "[%d%.]", function(c) return is_digit(c) or c == 46 end },
  { "[%x%p]", function(c) return is_xdigit(c) or is_punct(c) end },
  { "[%c%g]", function(c) return is_cntrl(c) or is_graph(c) end },
  { "[%]]", function(c) return c == 93 end },
  { "[]]", function(c) return c == 93 end },
  { "[^]]", function(c) return c ~= 93 end },
  { "[[%]]", function(c) return c == 91 or c == 93 end },
  { "[%%]", function(c) return c == 37 end },
  { "[%^]", function(c) return c == 94 end },
  { "[%-]", function(c) return c == 45 end },
  { "[a%-z]", function(c) return c == 97 or c == 45 or c == 122 end },
  { "[a-]", function(c) return c == 97 or c == 45 end },
  { "[-a]", function(c) return c == 97 or c == 45 end },
  { "[%z]", function(c) return c == 0 end },
  { "[%Z]", function(c) return c ~= 0 end },
  { "[%b]", function(c) return c == 98 end },
}

for _, case in ipairs(cases) do
  local pat, pred = case[1], case[2]
  local count, firstc, secondc = 0, nil, nil
  for c = 0, 255 do
    if pred(c) then
      count = count + 1
      if not firstc then firstc = c elseif not secondc then secondc = c end
    end
  end

  local s, e = find(all, pat)
  if firstc then
    h.eq(s, firstc + 1, pat .. ": find start on full byte string")
    h.eq(e, firstc + 1, pat .. ": find end is one class byte")
  else
    h.eq(s, nil, pat .. ": find has no match on full byte string")
  end
  if secondc then
    local s2, e2 = find(all, pat, firstc + 2)
    h.eq(s2, secondc + 1, pat .. ": second find start")
    h.eq(e2, secondc + 1, pat .. ": second find end")
  else
    h.eq(find(all, pat, (firstc or 0) + 2), nil, pat .. ": no second match")
  end

  -- Every start position must find the first matching byte at or after it.
  local bad = 0
  for startc = 0, 255 do
    local want = nil
    for c = startc, 255 do
      if pred(c) then want = c + 1 break end
    end
    local got, got_end = find(all, pat, startc + 1)
    if got ~= want or (want and got_end ~= want) then
      bad = bad + 1
    end
  end
  h.eq(bad, 0, pat .. ": find at every start position")

  local plain_out, plain_n = gsub(all, pat, "")
  local want_out, want_strip, want_del = {}, {}, {}
  for c = 0, 255 do
    local ch = char(c)
    if pred(c) then
      want_strip[#want_strip + 1] = "[" .. ch .. "]"
      want_del[#want_del + 1] = "<" .. ch .. ">"
    else
      want_out[#want_out + 1] = ch
      want_strip[#want_strip + 1] = ch
      want_del[#want_del + 1] = ch
    end
  end
  h.eq(plain_n, count, pat .. ": gsub delete match count")
  h.eq(plain_out, table.concat(want_out), pat .. ": gsub delete output")
  local rep_out, rep_n = gsub(all, pat, "<%0>")
  h.eq(rep_n, count, pat .. ": gsub %0 match count")
  h.eq(rep_out, table.concat(want_del), pat .. ": gsub %0 output")
  local id_out, id_n = gsub(all, pat, "%1")
  h.eq(id_n, count, pat .. ": gsub %1 match count")
  h.eq(id_out, all, pat .. ": gsub %1 identity")
end

-- Quantified single-class patterns (`class+'): greedy runs bypass the
-- general matcher through the cached class-kind leaf. Model every start
-- position from the same byte predicate and compare start/end and misses.
for _, case in ipairs(cases) do
  local pat, pred = case[1], case[2]
  local qpat = pat .. "+"
  local firstc, runlast, secondc, secondlast
  for c = 0, 255 do
    if not firstc and pred(c) then
      firstc = c
      runlast = c
      while runlast + 1 <= 255 and pred(runlast + 1) do
        runlast = runlast + 1
      end
    end
    if firstc and not secondc and c > runlast and pred(c) then
      secondc = c
      secondlast = c
      while secondlast + 1 <= 255 and pred(secondlast + 1) do
        secondlast = secondlast + 1
      end
    end
  end

  local qs, qe = find(all, qpat)
  if firstc then
    h.eq(qs, firstc + 1, qpat .. ": quantified find start")
    h.eq(qe, runlast + 1, qpat .. ": quantified find greedy run end")
  else
    h.eq(qs, nil, qpat .. ": quantified find has no match")
  end
  if secondc then
    local s2, e2 = find(all, qpat, runlast + 2)
    h.eq(s2, secondc + 1, qpat .. ": second quantified find start")
    h.eq(e2, secondlast + 1, qpat .. ": second quantified find run end")
  else
    h.eq(find(all, qpat, (runlast and runlast + 2) or 1), nil,
         qpat .. ": no second quantified match")
  end

  local qbad = 0
  for startc = 0, 255 do
    local sc, sl = nil, nil
    for c = startc, 255 do
      if pred(c) then
        sc = c
        sl = c
        while sl + 1 <= 255 and pred(sl + 1) do sl = sl + 1 end
        break
      end
    end
    local gs, ge = find(all, qpat, startc + 1)
    if sc then
      if gs ~= sc + 1 or ge ~= sl + 1 then qbad = qbad + 1 end
    elseif gs ~= nil then
      qbad = qbad + 1
    end
  end
  h.eq(qbad, 0, qpat .. ": quantified find at every start position")
end

-- Quantified class leaf edge cases: empty subject, null bytes, negative and
-- out-of-range starts, explicit plain mode, and long classes using the
-- uncached scalar fallback.
h.eq(find("", "%a+"), nil, "empty subject quantified class misses")
local zs, ze = find("a\0\0b", "%z+")
h.eq(zs, 2, "%z+ starts at embedded NUL")
h.eq(ze, 3, "%z+ consumes the whole NUL run")
h.eq(find("abc 123_xYz\t99!", "[%w_]+", 5), 5, "[%w_]+ positive start")
h.eq(select(2, find("abc 123_xYz\t99!", "[%w_]+", 5)), 11,
     "[%w_]+ greedy end after start")
h.eq(find("abc 123_xYz\t99!", "%d+", -2), 14, "%d+ negative start")
h.eq(select(2, find("abc 123_xYz\t99!", "%d+", -2)), 14,
     "%d+ negative-start run end")
h.eq(find("abc123", "%d+", #"abc123" + 1), nil,
     "quantified class start past end")
h.eq(find("x[%d]+y", "[%d]+", 1, true), 2,
     "plain flag treats quantified class as literal")
-- The same class scanned from a subject without a NUL halfway through and
-- with an explicit negative/zero start index on representative classes.
local text = "abc 123_xYz\t99!"
h.eq(find(text, "%d"), 5, "%d finds first digit")
h.eq(find(text, "%d", 6), 6, "%d finds next digit with positive start")
h.eq(find(text, "%d", -3), 13, "%d handles a negative start index")
h.eq(find(text, "%d", 0), 5, "%d treats start 0 as the beginning")
h.eq(find(text, "%d", #text + 1), nil, "%d start past the end finds nothing")
h.eq(find(text, "[%s]", 1), 4, "[%s] finds the first space")
h.eq(find(text, "[^%w%s]", 1), 8, "[^%w%s] finds '_'")
h.eq(find("", "%a"), nil, "empty subject has no match")
h.eq(select(2, gsub("", "%a", "X")), 0, "empty subject substitutes nothing")
h.eq(gsub("", "%a", "X"), "", "empty subject gsub keeps empty output")

-- Embedded NUL bytes in the subject are scanned as ordinary bytes.
h.eq(find("a\0b", "%z"), 2, "%z finds an embedded NUL")
h.eq(find("a\0b", "[%z]"), 2, "[%z] finds an embedded NUL")
h.eq(find("a\0b", "[^%z]"), 1, "[^%z] finds a non-NUL byte")
h.eq(gsub("a\0b", "%z", "X"), "aXb", "%z gsub replaces embedded NUL")
h.eq(select(2, gsub("a\0b\0", "[%z]", "XY")), 2, "[%z] gsub count")

-- Plain-flag searches must keep treating the class text literally.
h.eq(find("x[%d]y", "[%d]"), nil, "non-plain [%d] searches for a digit")
h.eq(find("x[%d]y", "[%d]", 1, true), 2, "plain flag finds literal bracket text")
local ps, pe = find("x[%d]y", "[%d]", 1, true)
h.eq(ps, 2, "plain find returns literal start")
h.eq(pe, 5, "plain find returns literal end")
local pd = find("x5y", "[%d]", 1, true)
h.eq(pd, nil, "plain flag does not treat [%d] as a class")

-- Extended patterns outside the single-class/`class+' leaves must fall back
-- to the general matcher unchanged.
h.eq(find("abc123", "%d*"), 1, "%d* still matches the empty prefix")
h.eq(select(2, find("abc123", "%d*")), 0, "%d* keeps zero-width end")
h.eq(find("abc123", "%d-"), 1, "%d- still matches the empty prefix")
h.eq(find("123abc", "%d+$"), nil, "%d+$ still anchors to the subject end")
local as, ae = find("123abc", "^%d+")
h.eq(as, 1, "^%d+ still anchors at the beginning")
h.eq(ae, 3, "^%d+ keeps the greedy run end")
local cps, cpe, cap1 = find("abc123", "(%d+)")
h.eq(cps, 4, "(%d+) capture find start")
h.eq(cpe, 6, "(%d+) capture greedy end")
h.eq(cap1, "123", "(%d+) capture value")
h.eq(find("abc123", "%d+"), 4, "quantified %d+ still finds the digit run")
local qs, qe = find("abc123", "%d+")
h.eq(qe, 6, "quantified %d+ still consumes the whole run")
h.eq(gsub("abc123", "%d+", "#"), "abc#", "gsub %d+ still rewrites the run")
h.eq(select(2, gsub("abc123", "%d+", "#")), 1, "gsub %d+ match count")
h.eq(find("aaa", "[a]+"), 1, "[a]+ still matches the first run")
local bq1, bq2 = find("aaa", "[a]+")
h.eq(bq2, 3, "[a]+ is greedy")
h.eq(gsub("aaa", "[a]*", "X"), "XX", "gsub [a]* still handles a zero-width tail")
h.eq(find("a1b2", "[%d]x"), nil, "subject lacks the class+tail sequence")
local ts, te = find("a1b2x", "[%d]x")
h.eq(ts, 4, "class+tail finds digit before x")
h.eq(te, 5, "class+tail end includes both bytes")
h.eq(gsub("a1b2x", "[%d]x", "#"), "a1b#", "gsub with class+tail")
h.eq(find("a1", "%d$"), 2, "anchored tail pattern still works")
h.eq(gsub("a1", "%d$", "#"), "a#", "gsub with anchored tail")
h.eq(gsub("a1a2", "^%d", "X"), "a1a2", "anchored gsub checks the beginning")
h.eq(select(2, gsub("a1a2", "^%d", "X")), 0, "anchored gsub miss count")
h.eq(gsub("1a2", "^%d", "X"), "Xa2", "anchored gsub rewrites first only")
h.eq(select(2, gsub("1a2", "^%d", "X")), 1, "anchored gsub match count")
local cs, ce, cap = find("a1", "[a](%d)")
h.eq(cs, 1, "capture after class find start")
h.eq(ce, 2, "capture after class find end")
h.eq(cap, "1", "capture after class capture value")
h.eq(gsub("a1", "([a])(%d)", "%2%1"), "1a", "captures with bracket class")

-- Single-class gsub replacement forms: template escapes, trailing %,
-- embedded NUL, numeric replacement, limits and errors.
h.eq(gsub("a1b2c3", "%d", "%0%0"), "a11b22c33", "%0 duplicated")
h.eq(gsub("a1b2", "%d", "%%"), "a%b%", "%% emits a literal percent")
h.eq(gsub("a1b2", "%d", "%x"), "axbx", "non-digit escape keeps only the byte")
-- A trailing bare % consumes the template NUL and emits it once per match.
local bare = gsub("ab", "%a", "%")
h.eq(#bare, 2, "trailing bare % emits one byte per match")
h.eq(byte(bare, 1), 0, "trailing bare % emits NUL")
h.eq(byte(bare, 2), 0, "trailing bare % emits NUL for each match")
h.eq(#gsub("a1", "%d", "x\0y"), 4, "embedded NUL template gives expected length")
local nulout = gsub("a1", "%d", "x\0y")
h.eq(byte(nulout, 1), 97, "embedded NUL template subject prefix")
h.eq(byte(nulout, 2), 120, "embedded NUL template replacement prefix")
h.eq(byte(nulout, 3), 0, "embedded NUL template NUL payload")
h.eq(byte(nulout, 4), 121, "embedded NUL template suffix")
h.eq(gsub("a1b2", "%d", 9), "a9b9", "integer replacement")
h.eq(gsub("a1b2", "%d", 12.5), "a12.5b12.5", "float replacement")
h.eq(gsub("a1b2c3", "%d", "X", 0), "a1b2c3", "limit 0 leaves input")
h.eq(select(2, gsub("a1b2c3", "%d", "X", 0)), 0, "limit 0 match count")
h.eq(gsub("a1b2c3", "%d", "X", 2), "aXbXc3", "limit 2 stops after two matches")
h.eq(select(2, gsub("a1b2c3", "%d", "X", 2)), 2, "limit 2 match count")
h.eq(gsub("a1b2c3", "%d", "X", -1), "a1b2c3", "negative limit stops immediately")
h.eq(select(2, gsub("a1b2c3", "%d", "X", -1)), 0, "negative limit count")

-- Function and table replacements are invoked per match with one argument
-- and keep nil/false and non-string semantics.
local argc, fncalls = 0, 0
local fout, fn = ("a1b2"):gsub("%d", function(...)
  fncalls = fncalls + 1
  argc = select("#", ...)
  local c = ...
  return "[" .. c .. "]"
end)
h.eq(fout, "a[1]b[2]", "function replacement result")
h.eq(fn, 2, "function replacement count")
h.eq(fncalls, 2, "function called once per class byte")
h.eq(argc, 1, "function receives the whole single-byte match")
local keepout, keepn = ("a1b2"):gsub("%d", function(c)
  if c == "1" then return nil end
  return false
end)
h.eq(keepout, "a1b2", "nil/false callback results keep original bytes")
h.eq(keepn, 2, "nil/false callback match count")
h.eq(gsub("a1b2", "%d", function(c) return tonumber(c) end), "a1b2",
     "numeric callback result is accepted")

local tbl = { ["1"] = "one", ["2"] = false }
local tout, tn = ("a1b2"):gsub("%d", tbl)
h.eq(tout, "aoneb2", "table replacement result")
h.eq(tn, 2, "table replacement count")
local mt = setmetatable({}, { __index = function(_, c)
  return c == "2" and "TWO" or nil
end })
h.eq(gsub("a1b2", "%d", mt), "a1bTWO", "table __index replacement")

-- Errors on bad replacement types, values and indices stay identical.
local ok, err = pcall(gsub, "a1", "%d", true)
h.eq(ok, false, "boolean replacement type errors")
h.ok(type(err) == "string" and err:find("string/function/table expected", 1, true) ~= nil,
     "bad replacement type message")
ok, err = pcall(gsub, "a1", "%d", function() return {} end)
h.eq(ok, false, "table callback value errors")
h.ok(type(err) == "string" and err:find("invalid replacement value", 1, true) ~= nil,
     "invalid replacement value message")
ok, err = pcall(gsub, "a1", "%d", "%2")
h.eq(ok, false, "%2 capture in template errors without captures")
h.ok(type(err) == "string" and err:find("invalid capture index", 1, true) ~= nil,
     "invalid capture index message")
ok, err = pcall(gsub, "a1", "%d", "%9")
h.eq(ok, false, "%9 capture in template errors without captures")
ok, err = pcall(gsub, "a1", "%d")
h.eq(ok, false, "missing replacement errors")
h.ok(type(err) == "string" and err:find("string/function/table expected", 1, true) ~= nil,
     "missing replacement message")

-- Malformed patterns and special items excluded from the leaf must reach
-- the general parser and report the same errors.
local badpat = {
  { "[", "missing ']'" }, { "[]", "missing ']'" }, { "[^", "missing ']'" },
  { "[a", "missing ']'" }, { "[%", "missing ']'" }, { "[%]", "missing ']'" },
  { "[a%]", "missing ']'" }, { "[a\0b]", "missing ']'" },
  { "[^\0]", "missing ']'" }, { "%", "ends with '%'" },
  { "%\0", "ends with '%'" }, { "%1", "invalid capture index" },
  { "%2", "invalid capture index" }, { "%b", "unbalanced pattern" },
  { "%bx", "unbalanced pattern" }, { "%f", "missing '[' after '%f'" },
}
for _, case in ipairs(badpat) do
  local pat, msg = case[1], case[2]
  local ok1, e1 = pcall(find, "abc", pat)
  h.eq(ok1, false, ("find rejects malformed/special pattern %q"):format(pat))
  h.ok(type(e1) == "string" and e1:find(msg, 1, true) ~= nil,
       ("find error for %q mentions %q"):format(pat, msg))
  local ok2, e2 = pcall(gsub, "abc", pat, "X")
  h.eq(ok2, false, ("gsub rejects malformed/special pattern %q"):format(pat))
  h.ok(type(e2) == "string" and e2:find(msg, 1, true) ~= nil,
       ("gsub error for %q mentions %q"):format(pat, msg))
end

-- Classes longer than LJ_PCLASS_MAXSRC (16 bytes) fall back to the per-byte
-- scan in find()/gsub() without truncation.
local long = "[" .. rep("abcdefghij", 5) .. "]"
h.eq(find("zzjzz", long), 3, "long class find start")
local ls, le = find("zzjzz", long)
h.eq(le, 3, "long class find end")
h.eq(find("zzzzz", long), nil, "long class find miss")
local lout, ln = gsub("abjz", long, "X")
h.eq(lout, "XXXz", "long class gsub output")
h.eq(ln, 3, "long class gsub count")
local neglong = "[^" .. rep("a-cx-z0-9", 6) .. "]"
local nls = find("abcQdef", neglong, 1)
h.eq(nls, 4, "long negated class finds the excluded byte")
local nlout, nln = gsub("abcQxyz09", neglong, "_")
h.eq(nlout, "abc_xyz09", "long negated class gsub")
h.eq(nln, 1, "long negated class gsub count")

local lps, lpe = find("zzjjkk", long .. "+")
h.eq(lps, 3, "long quantified class find start")
h.eq(lpe, 4, "long quantified class greedy run end")
h.eq(find("zzkk", long .. "+"), nil, "long quantified class miss")

-- The cached single-class classification in GCstr.hashalg must distinguish
-- one-class patterns from quantified/tailed bracket classes and survive
-- dynamic pattern creation and collection unchanged.
for i = 1, 20 do
  h.eq(find("abc123", "[%a]+"), 1, "repeated quantified class find")
  h.eq(gsub("abc123", "[%a]+", "X"), "X123", "repeated quantified class gsub")
end
do
  local letters = {}
  for i = 1, 26 do letters[i] = char(96 + i) end
  for i = 1, 40 do
    local letter = letters[(i % 26) + 1]
    local pat = format("[%c]", byte(letter))
    local subject = "==" .. letter .. "=="
    h.eq(find(subject, pat), 3, "dynamic class find")
    h.eq(gsub(subject, pat, "!"), "==!==", "dynamic class gsub")
  end
  letters = nil
  collectgarbage("collect")
  for i = 1, 40 do
    local letter = char(97 + (i % 26))
    local pat = "[^" .. letter .. "]"
    h.eq(find(rep(letter, 3) .. "Q", pat), 4, "collected dynamic class find")
  end
end
-- The lean find entry must match the general path for non-integer, string
-- and explicit-pattern start arguments.
h.eq(find("a1b2", "%d", 2.9), 2, "float start falls back and converts")
h.eq(find("a1b2", "%d", "2"), 2, "string start falls back and converts")
h.eq(find("a1b2", "%d", nil, false), 2, "nil start with explicit pattern mode")
h.eq(find("a1b2", "%d", 2, false), 2, "pattern mode keeps start handling")

-- Replacement callbacks can run arbitrary patterns. Churning more classes
-- than the cache holds must not let the active descriptor be swapped out
-- under the loop.
local churn = {}
for i = 1, 80 do
  churn[i] = format("[%c-%c]", 65 + (i % 26), 97 + (i % 26))
end
local function evict_class(seed)
  for j = 1, 40 do
    find(all, churn[(j + seed) % #churn + 1])
  end
end
local digitsubject = rep("a1b2c3d4", 40)
local wantparts = {}
for i = 1, #digitsubject do
  local ch = digitsubject:sub(i, i)
  if ch >= "0" and ch <= "9" then
    wantparts[#wantparts + 1] = "[" .. ch .. "]"
  else
    wantparts[#wantparts + 1] = ch
  end
end
local rn, rcalls = 0, 0
local rout
rout, rn = digitsubject:gsub("%d", function(c)
  rcalls = rcalls + 1
  evict_class(rcalls)
  return "[" .. c .. "]"
end)
h.eq(rn, 160, "reentrant gsub match count")
h.eq(rcalls, 160, "reentrant gsub callback count")
h.eq(rout, table.concat(wantparts), "reentrant gsub keeps the active class")
local r2out, r2n = ("a1b2"):gsub("%d", setmetatable({}, { __index = function(_, c)
  evict_class(byte(c))
  return c == "1" and "ONE" or nil
end }))
h.eq(r2out, "aONEb2", "reentrant table replacement keeps the active class")
h.eq(r2n, 2, "reentrant table replacement count")
local r3out, r3n = ("a1b2"):gsub("[%a]", setmetatable({}, { __index = function(_, c)
  evict_class(byte(c))
  return c:upper()
end }))
h.eq(r3out, "A1B2", "reentrant bracket-class replacement keeps the class")
h.eq(r3n, 2, "reentrant bracket-class replacement count")

-- JIT-compiled loops calling the find/gsub leaves must agree with the
-- interpreter and create traces.
local subject = rep("a1 b2_c3-xy 99\n", 40)
local ndigit, nspace = 0, 0
for i = 1, #subject do
  local c = byte(subject, i)
  if is_digit(c) then ndigit = ndigit + 1 end
  if is_space(c) then nspace = nspace + 1 end
end
local function work(rounds)
  local total = 0
  for _ = 1, rounds do
    local digits = 0
    local pos = 1
    while true do
      local s, e = find(subject, "%d", pos)
      if not s then break end
      digits = digits + e - s + 1
      pos = e + 1
    end
    local out, count = gsub(subject, "[%s]", "_")
    total = total + digits + count + #out
  end
  return total
end
local expect_work = 20 * (ndigit + nspace + #subject)
h.eq(work(20), expect_work, "find/gsub class loop independent result")
h.eq(h.jit_consistent(work, "single-class find/gsub loop", 20), expect_work,
     "single-class find/gsub loop: JIT result matches interpreter")
h.assert_traced(function() return work(20) end, "single-class find/gsub loop")

local function workplus(rounds)
  local total = 0
  for _ = 1, rounds do
    local pos = 1
    while true do
      local s, e = find(subject, "%d+", pos)
      if not s then break end
      total = total + e - s + 1
      pos = e + 1
    end
  end
  return total
end
h.eq(workplus(20), 20 * ndigit, "quantified class loop independent result")
h.eq(h.jit_consistent(workplus, "quantified class find loop", 20),
     20 * ndigit, "quantified class find loop: JIT result matches interpreter")
h.assert_traced(function() return workplus(20) end,
                "quantified class find loop")

h.done()
