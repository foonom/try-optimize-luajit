-- Regression: compiled class descriptors (src/lib_string.c bclass_* and
-- src/lj_obj.h PClassSlot) are used by single-match tests, greedy and minimum
-- expansions, default match items, prefix scans and %f frontiers, for both
-- bracket classes ([...]) and single %classes (%a, %A, %d, ...). Short
-- subjects (< LJ_PCLASS_MINSCAN) and classes longer than LJ_PCLASS_MAXSRC
-- must keep the plain per-byte path and produce identical results.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local byte, char, concat = string.byte, string.char, table.concat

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
local function neg(pred) return function(c) return not pred(c) end end

local function count_matches(s, pred)
  local n = 0
  for i = 1, #s do
    if pred(byte(s, i)) then n = n + 1 end
  end
  return n
end

-- Independent expected output for s:gsub(cls, "@").
local function filter(s, pred)
  local out, n = {}, 0
  for i = 1, #s do
    local c = byte(s, i)
    if pred(c) then out[i] = "@"; n = n + 1 else out[i] = char(c) end
  end
  return concat(out), n
end

-- Independent expected output for s:gsub(cls.."+", "@").
local function runs(s, pred)
  local out, n, i = {}, 0, 1
  while i <= #s do
    local c = byte(s, i)
    if pred(c) then
      out[#out + 1] = "@"; n = n + 1
      repeat i = i + 1 until i > #s or not pred(byte(s, i))
    else
      out[#out + 1] = char(c); i = i + 1
    end
  end
  return concat(out), n
end

local function lead_len(s, pred)
  local i = 1
  while i <= #s and pred(byte(s, i)) do i = i + 1 end
  return i - 1
end

-- Longer than LJ_PCLASS_MINSCAN (16) and contains every byte category,
-- including an embedded NUL for %z/%Z.
local subject = "Abc 123 _-\t!XYZ 789\n" .. char(0) .. "qrs456_uvw\tDEF 000??"
h.eq(#subject >= 32, true, "class test subject is long enough to compile")

local classes = {
  { "%a", is_alpha }, { "%A", neg(is_alpha) },
  { "%d", is_digit }, { "%D", neg(is_digit) },
  { "%l", is_lower }, { "%u", is_upper },
  { "%w", is_alnum }, { "%W", neg(is_alnum) },
  { "%s", is_space }, { "%S", neg(is_space) },
  { "%p", is_punct }, { "%c", is_cntrl },
  { "%g", is_graph }, { "%G", neg(is_graph) },
  { "%x", is_xdigit }, { "%X", neg(is_xdigit) },
  { "%z", function(c) return c == 0 end },
  { "%Z", function(c) return c ~= 0 end },
}

-- Single %-classes through the default match item path with every quantifier
-- and through both gsub search and gmatch iteration.
for _, spec in ipairs(classes) do
  local cls, pred = spec[1], spec[2]
  local want, wn = filter(subject, pred)
  local got, gn = subject:gsub(cls, "@")
  h.eq(got, want, cls .. " default match test rewrite")
  h.eq(gn, wn, cls .. " default match test count")

  local rwant, rn = runs(subject, pred)
  local rgot, rgn = subject:gsub(cls .. "+", "@")
  h.eq(rgot, rwant, cls .. "+ greedy expansion rewrite")
  h.eq(rgn, rn, cls .. "+ greedy expansion count")

  local lc = count_matches(subject, pred)
  local glc = 0
  for _ in subject:gmatch(cls) do glc = glc + 1 end
  h.eq(glc, lc, cls .. " gmatch count")

  local lead = lead_len(subject, pred)
  local cap = subject:match("^(" .. cls .. "*)")
  h.eq(#cap, lead, cls .. "* leading run length")
  local plus = subject:match("^(" .. cls .. "+)")
  if lead == 0 then
    h.eq(plus, nil, cls .. "+ rejects subject with no leading match")
  else
    h.eq(#plus, lead, cls .. "+ leading run length")
  end
  local opt = subject:match("^(" .. cls .. "?)")
  h.eq(#opt, lead > 0 and 1 or 0, cls .. "? optional single test")
  local one = subject:match("^" .. cls)
  h.eq(one, lead > 0 and subject:sub(1, 1) or nil,
    cls .. " unquantified single test")
end

-- Minimum expansion through compiled single classes and bracket classes.
local letters = "abcdefghijklmnopqrstuvwxyz"
local digits = "1234567890123456"
h.eq((letters .. "!abc"):match("^([a-z]-)!abc"), letters,
  "bracket class min_expand on long subject")
h.eq((letters .. "!abc"):match("^(%a-)!abc"), letters,
  "single %class min_expand on long subject")
h.eq((digits .. "z"):match("^(%A-)z"), digits,
  "negated single %class min_expand on long subject")
h.eq((letters .. "!"):match("^([a-z]-)!"), letters,
  "bracket class min_expand over entire subject")
h.eq(("abcD123!"):match("^([a-z]-)!") , nil,
  "bracket class min_expand stops at a non-matching byte")
local m1, m2 = ("abc123!x"):match("^([a-z]-)(%d+!)")
h.eq(m1, "abc", "bracket class min_expand prefix capture")
h.eq(m2, "123!", "bracket class min_expand suffix capture")

-- Bracket classes through the same quantifier matrix.
local bclasses = {
  { "[a-z]", is_lower }, { "[^a-z]", neg(is_lower) },
  { "[%a_]", function(c) return is_alpha(c) or c == 95 end },
  { "[%w%-]", function(c) return is_alnum(c) or c == 45 end },
  { "[0-9a-fA-F]", is_xdigit },
  { "[^%w]", neg(is_alnum) },
  { "[%s]", is_space }, { "[%c%p]", function(c) return is_cntrl(c) or is_punct(c) end },
}
for _, spec in ipairs(bclasses) do
  local cls, pred = spec[1], spec[2]
  local want, wn = filter(subject, pred)
  local got, gn = subject:gsub(cls, "@")
  h.eq(got, want, cls .. " default match test rewrite")
  h.eq(gn, wn, cls .. " default match test count")

  local rwant, rn = runs(subject, pred)
  local rgot, rgn = subject:gsub(cls .. "+", "@")
  h.eq(rgot, rwant, cls .. "+ greedy expansion rewrite")
  h.eq(rgn, rn, cls .. "+ greedy expansion count")

  local lead = lead_len(subject, pred)
  h.eq(#subject:match("^(" .. cls .. "*)"), lead, cls .. "* leading run")
  local opt = subject:match("^(" .. cls .. "?)")
  h.eq(#opt, lead > 0 and 1 or 0, cls .. "? optional single test")
end

-- Short subject fallback (< LJ_PCLASS_MINSCAN): no stale compiled result.
h.eq(("abc123"):gsub("[a-z]+", "@"), "@123", "short subject bracket class")
h.eq(("abc123"):gsub("%a+", "@"), "@123", "short subject %class")
h.eq(("abc!"):match("^([a-z]-)!"), "abc", "short subject bracket min_expand")
h.eq(("ab12"):gsub("%f[%a]%a+", "W"), "W12", "short subject %f frontier")

-- Long class fallback (> LJ_PCLASS_MAXSRC): still exact, never truncated.
local long_cls = "[abcdefghijklmnopqrstuvwxyz]"
h.eq(#long_cls > 16, true, "long class exceeds descriptor cache limit")
h.eq(("abcdefghijklmnopqrstuvwxyz!"):match("^(" .. long_cls .. "-)!"),
  letters, "long bracket class min_expand fallback")
local lsub = string.rep("abc123XYZ", 8)
local lwant, lwn = filter(lsub, is_lower)
local lgot, lgn = lsub:gsub(long_cls, "@")
h.eq(lgot, lwant, "long bracket class gsub fallback")
h.eq(lgn, lwn, "long bracket class gsub count")
local lrwant, lrn = runs(lsub, is_lower)
local lrgot, lrgn = lsub:gsub(long_cls .. "+", "@")
h.eq(lrgot, lrwant, "long bracket class greedy expansion fallback")
h.eq(lrgn, lrn, "long bracket class greedy expansion count")
h.eq(("ab 12 cd"):gsub("%f" .. long_cls .. long_cls .. "+", "W"),
  "W 12 W", "long bracket class %f frontier fallback")

-- %f frontier compiled path, including matches at subject start and after
-- separators, unanchored scan skipping, and leading position captures.
local fs = "one two 123 four_five six"
h.eq(fs:gsub("%f[%a]%a+", "W"), "W W 123 W_W W", "%f[%a] compiled rewrite")
h.eq(select(2, fs:gsub("%f[%d]%d+", "N")), 1, "%f[%d] compiled count")
local fsm = string.rep("aa bb 12 cc ", 4)
h.eq(select(2, fsm:gsub("%f[%a]%a+", "W")), 12,
  "%f[%a] long subject token count")
local pos = {}
for p, w in ("abc 123 def ghi"):gmatch("()%f[%a](%a+)") do
  pos[#pos + 1] = p .. ":" .. w
end
h.eq(concat(pos, ","), "1:abc,9:def,13:ghi",
  "%f frontier positions after prefix captures")
local fpos = {}
for p in ("abc 123 def 456"):gmatch("()%f[%d]") do fpos[#fpos + 1] = p end
h.eq(concat(fpos, ","), "5,13", "%f[%d] frontier start positions")

-- More classes than the 16 descriptor slots, across calls and within one
-- match call (eviction must not corrupt the descriptor in use).
local hot = string.rep("a1_ b2- \tA3? z9! ", 8)
local pressure = {
  { "[a-z]", is_lower }, { "[A-Z]", is_upper }, { "[0-9]", is_digit },
  { "[%a]", is_alpha }, { "[%d]", is_digit }, { "[%s]", is_space },
  { "[^%w]", neg(is_alnum) }, { "[a-f0-9]", function(c)
      return (c >= 97 and c <= 102) or is_digit(c) end },
  { "%a", is_alpha }, { "%d", is_digit }, { "%s", is_space }, { "%w", is_alnum },
  { "%l", is_lower }, { "%u", is_upper }, { "%p", is_punct }, { "%W", neg(is_alnum) },
  { "%D", neg(is_digit) }, { "%S", neg(is_space) }, { "%x", is_xdigit },
  { "[abc]", function(c) return c == 97 or c == 98 or c == 99 end },
  { "[^abc]", function(c) return c ~= 97 and c ~= 98 and c ~= 99 end },
  { "[A-Za-z]", is_alpha }, { "[0-9a-fA-F]", is_xdigit },
  { "[ \t]", function(c) return c == 32 or c == 9 end },
}
for round = 1, 3 do
  for _, spec in ipairs(pressure) do
    local cls, pred = spec[1], spec[2]
    local want, wn = filter(hot, pred)
    local got, gn = hot:gsub(cls, "@")
    h.eq(got, want, ("cache pressure round %d %s output"):format(round, cls))
    h.eq(gn, wn, ("cache pressure round %d %s count"):format(round, cls))
  end
end

-- Seventeen distinct compiled classes in a single match call force eviction
-- while matching; all positions must still test their own class.
local seq = "abcdefghijklmnopqrstuvwxyz0123456789"
local parts = {}
for i = 1, 20 do parts[i] = "[" .. seq:sub(i, i) .. "]" end
h.eq(seq:match("^(" .. concat(parts) .. ")"), seq:sub(1, 20),
  "20 distinct bracket classes in one compiled match")

-- Minimum expansion retries the rest of the pattern before testing another
-- byte of its own class. The recursive match can evict that class descriptor,
-- so it must be revalidated before the next byte test.
local mevict = { "[ab]" }
for i = 1, 30 do mevict[#mevict + 1] = "[b" .. seq:sub(i, i) .. "]" end
local mpat = "^([ab]-)" .. concat(mevict) .. "="
local msubj = "a" .. string.rep("b", 32) .. "="
h.eq(msubj:match(mpat), "ab",
  "min_expand revalidates its class after recursive eviction")
local mrewrite = msubj:gsub(mpat, "<%1>")
h.eq(mrewrite, "<ab>",
  "min_expand eviction leaves the matched capture intact")

-- Classes adjacent in one pattern exercise alternating descriptor lookups.
h.eq(select(2, string.rep("ab_1 cd_2 ", 8):gsub("[%a_][%w_]*", "I")), 16,
  "adjacent bracket classes with alternating lookups")

-- Fresh/recycled pattern strings must never hit a descriptor keyed only by a
-- recycled pointer: slots validate the class source bytes.
local recycle = {
  { "^([%a]-)!", "abcdefghij!abc", "abcdefghij" },
  { "^([%d]-)!", "1234567890!7", "1234567890" },
  { "%f[%a]%a+", "aa bb cc dd ee ff gg hh", "aa,bb,cc,dd,ee,ff,gg,hh" },
  { "[a-c]+", "abcabcxyz123abc", "abcabc,abc" },
  { "%A+", "abc123def456", "123,456" },
  { "[^0-9]+", "a12b345c6", "a,b,c" },
}
for round = 1, 200 do
  local case = recycle[(round - 1) % #recycle + 1]
  local pattern = case[1]:sub(1, -1)
  local out = {}
  if case[1]:sub(1, 1) == "^" then
    out[1] = case[2]:match(pattern)
  else
    for m in case[2]:gmatch(pattern) do out[#out + 1] = m end
  end
  h.eq(concat(out, ","), case[3],
    ("recycled pattern round %d %q"):format(round, pattern))
  if round % 20 == 0 then collectgarbage() end
end

-- Malformed patterns still raise the usual errors through the compiled path.
local function perr(p)
  local ok, err = pcall(string.match, string.rep("a", 32), p)
  return ok, tostring(err)
end
local ok1, err1 = perr("%")
h.eq(ok1, false, "trailing % still errors on long subject")
h.eq(err1:find("ends with '%'", 1, true) ~= nil, true, "trailing % message")
local ok2, err2 = perr("[abc")
h.eq(ok2, false, "missing ] still errors on long subject")
h.eq(err2:find("missing ']'", 1, true) ~= nil, true, "missing ] message")

-- JIT and interpreter paths produce identical results and traces are created.
local sample = string.rep("abc=12, def=345, ghi=6789; ", 4)
local function scan(s)
  local total = 0
  for _ = 1, 10 do
    for w in s:gmatch("[%a_]+") do total = total + #w end
    for n in s:gmatch("%d+") do total = total + #n end
    local first = s:match("^(%a+)")
    total = total + #first
    local _, frontier = s:gsub("%f[%a]%a+", "x")
    total = total + frontier
    local min = s:match("^([%a]-)=1")
    total = total + (min and #min or 0)
  end
  return total
end
-- All four units: 36 alpha bytes + 36 digit bytes + first "abc" (3) +
-- 12 %f[%a] frontiers + min capture "abc" (3) = 90; 10 iterations = 900.
h.eq(scan(sample), 900, "compiled class scan matches independent count")
h.eq(h.jit_consistent(scan, "compiled class scan", sample), 900,
  "compiled class scan: JIT matches interpreter")
if jit.status() then
  h.assert_traced(function() return scan(sample) end, "compiled class scan")
end

h.done()
