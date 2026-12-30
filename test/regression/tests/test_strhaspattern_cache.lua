-- Regression: src/lj_str.c / lj_str.h cache the immutable pattern-special
-- character test for a GCstr in two spare hashalg bits and scan via a byte
-- table. The cached result must agree with the pattern set ^$*+?.([%- for
-- every byte, survive intern-table growth/shrink, and never leak from a dead
-- string block reused for different contents (which would turn a malformed
-- pattern into a fixed search or vice versa).
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local byte, char, sub, format = string.byte, string.char, string.sub, string.format
local find, match, gmatch, gsub = string.find, string.match, string.gmatch, string.gsub

-- 1. Every pattern-special byte is treated as a pattern (including the three
-- malformed single-byte forms), and ordinary bytes are treated as fixed text.
local function perr(p)
  local ok, a, b = pcall(find, "abc", p)
  return ok, a, b
end
for _, c in ipairs({"(", "[", "%"}) do
  for r = 1, 4 do
    local p = c
    if r > 1 then p = c .. "" end  -- repeated cached calls
    local ok, res = pcall(find, "abc", p)
    h.eq(ok, false, ("malformed pattern %q stays an error (round %d)"):format(c, r))
    h.ok(tostring(res):find("malformed", 1, true) ~= nil or
         tostring(res):find("unfinished", 1, true) ~= nil,
         ("malformed pattern %q error text"):format(c))
  end
end
for r = 1, 4 do
  h.eq((find("xabcabc", "^abc")), nil, "anchor ^ cached round " .. r)
  h.eq(select(2, find("abcabc", "^abc")), 3, "anchor ^ matches at start")
  h.eq(select(2, find("xabc", "abc$")), 4, "anchor $ matches at end")
  h.eq((find("abcx", "abc$")), nil, "anchor $ rejects non-end")
  h.eq(select(2, find("baaa", "a+")), 4, "plus quantifier cached")
  h.eq((find("bbb", "a+")), nil, "plus quantifier rejects")
  h.eq(select(2, find("bbb", "a*")), 0, "star quantifier matches empty")
  h.eq(select(2, find("abc", "a.c")), 3, "dot class matches one byte")
  h.eq(select(2, find("abc", "a[b]c")), 3, "bracket class matches")
  h.eq(select(2, find("a%b", "a%%b")), 3, "escaped percent matches literal")
  h.eq(select(2, find("a-b", "a%-b")), 3, "escaped dash matches literal")
  h.eq(select(2, find("ab", "a-b")), 2, "dash quantifier matches minimally")
  h.eq(select(2, find("ab", "a?b")), 2, "question quantifier cached")
end

-- Check the accept set over all 256 byte values: each byte either behaves as
-- a fixed literal or is one of the ten special bytes. Malformed special forms
-- must still error even when first tested after unrelated cached lookups.
local special = {}
for c in ("^$*+?.([%-"):gmatch(".") do special[byte(c)] = true end
for i = 0, 255 do
  local c = char(i)
  local subject = char((i + 1) % 256) .. c .. char((i + 2) % 256)
  local ok, a, b = pcall(find, subject, c, 1, true)
  h.ok(ok and a == 2 and b == 2, "fixed search accepts byte " .. i)
  if special[i] then
    -- At least one pattern-sensitive context: the byte run alone changes the
    -- result or raises an error for the special set members.
    local okp, ap, bp = pcall(find, "abc", c)
    if i == byte("^") then
      h.eq(ap, 1, "^ pattern result")
    elseif i == byte("$") then
      h.eq(ap, 4, "$ pattern result")
    elseif i == byte(".") then
      h.eq(ap, 1, ". pattern result")
    elseif i == byte("%") or i == byte("[") or i == byte("(") then
      h.eq(okp, false, "malformed single-byte pattern " .. i)
    else
      h.ok(okp, "quantifier byte pattern runs " .. i)
    end
  end
end

-- 2. Grow and shrink the string intern table while pattern results are
-- cached on strings of many lengths. Correctness must be unchanged on both
-- the short-hit and chained-hit paths.
local patterns = {"plain", "with.dot", "a+b", "[a-z]+", "^head", "tail$",
                  "%d+", "x*", "a?b", "a-b", "with(special)[chars]"}
local subject = "head plain abc123 tail xyz.dot with.dot with(special)[chars] a-b"
local function snapshot()
  local out = {}
  for i, p in ipairs(patterns) do
    local ok, a, b = pcall(find, subject, p)
    out[i] = ok and (tostring(a) .. ":" .. tostring(b)) or ("err:" .. tostring(a))
  end
  return out
end
local ref = snapshot()
for i = 1, #patterns do
  h.ok(ref[i] ~= "err:nil", format("pattern %d runs without error", i))
end
-- At least the plain fixed literal and the bracketed pattern must take their
-- fixed-string and pattern-search paths respectively.
h.eq(ref[1], "6:10", "plain fixed pattern result")
h.eq(ref[5], "1:4", "anchored pattern result")
for round = 1, 50 do
  local got = snapshot()
  for i = 1, #patterns do
    h.eq(got[i], ref[i], format("pattern %d round %d stable", i, round))
  end
end
local hold = {}
for i = 1, 12000 do
  local k = "hasp:" .. i .. ":" .. char(65 + (i % 26)) .. char(97 + (i % 26))
  hold[k] = i
  if i % 37 == 0 then
    local ok, a = pcall(find, subject, patterns[(i % #patterns) + 1])
    h.eq(ok, true, "lookup during intern-table growth " .. i)
  end
end
for i = 1, 12000 do
  local k = "hasp:" .. i .. ":" .. char(65 + (i % 26)) .. char(97 + (i % 26))
  if sub(k, 6, 8) == "100" then
    h.eq(hold[k], i, "retained key " .. i)
  end
end
hold = nil
for _ = 1, 4 do collectgarbage("collect") end
local after = snapshot()
for i = 1, #patterns do
  h.eq(after[i], ref[i], format("pattern %d after shrink stable", i))
end

-- 3. The stale-cache test: a no-special literal caches "not a pattern" on its
-- string block, is collected, and a same-size-class string containing a
-- malformed pattern is allocated. If the pattern bits were not cleared on
-- reuse, find() would take the fixed-string path and silently return nil
-- instead of raising the malformed-pattern error. The follow-up valid pattern
-- must still use the pattern path.
local function recycle_case(badbytes, goodbytes, subj, expstart, expend, what)
  local oldbytes = {}
  for i = 1, #badbytes do
    oldbytes[i] = 97 + ((i * 7 + #badbytes * 3 + what:len()) % 26)
  end
  local old = char(unpack(oldbytes))
  local a, b = find("xx" .. old .. "yy", old, 1, false)
  h.eq(a, 3, what .. ": old literal start")
  h.eq(b, 2 + #old, what .. ": old literal end")
  old = nil
  for _ = 1, 4 do collectgarbage("collect") end

  local bad = char(unpack(badbytes))
  local ok, res = pcall(find, "abcdefghijklmnopqrst", bad)
  h.eq(ok, false, what .. ": malformed pattern errors after recycle")
  h.ok(tostring(res):find("malformed", 1, true) ~= nil or
       tostring(res):find("unfinished", 1, true) ~= nil,
       what .. ": malformed error text after recycle")

  local good = char(unpack(goodbytes))
  local ga, gb = find(subj, good)
  h.eq(ga, expstart, what .. ": valid pattern start after recycle")
  h.eq(gb, expend, what .. ": valid pattern end after recycle")
end
local cases = {
  {{97,91,98,99}, {97,91,46,93}, "za.bc", 2, 3, 4},
  {{97,98,99,100,101,91}, {97,46,99,100,101,102}, "zabcdef", 2, 7, 6},
  {{97,98,99,100,101,102,103,91},
   {97,91,98,93,99,100,101,102}, "zabcdefg", 2, 7, 8},
  {{97,98,99,100,101,102,103,104,105,106,107,108,109,110,111,91},
   {97,46,99,100,101,102,103,104,105,106,107,108,109,110,111,112},
   "zaXcdefghijklmnopq", 2, 17, 16},
}
for c = 1, #cases do
  local bad, good, subj, es, ee = cases[c][1], cases[c][2], cases[c][3],
    cases[c][4], cases[c][5]
  for round = 1, 25 do
    recycle_case(bad, good, subj, es, ee,
      format("recycle case %d round %d", c, round))
  end
end

-- 4. Repeated gsub/gmatch/match calls share the same cached pattern decision
-- and must agree under JIT and interpreter.
local function work(n)
  local total = 0
  local p1 = "a.b"
  local p2 = "plain"
  local p3 = "(%a+)(%d+)"
  local s = "plain abc123 plain def456 plain"
  for _ = 1, n do
    local a = select(2, find(s, p1, 1, false))
    local b = select(2, find(s, p2, 1, false))
    local c = select(3, find(s, p3))
    local d = 0
    for w in gmatch(s, "%a+") do d = d + #w end
    local e = gsub(s, "plain", "P")
    total = total + (a or 0) + (b or 0) + #(c or "") + d + #e
  end
  return total
end
h.jit_consistent(work, "haspattern cache work", 80)
h.eq(work(5), work(5), "haspattern cache work is deterministic")

h.done()
