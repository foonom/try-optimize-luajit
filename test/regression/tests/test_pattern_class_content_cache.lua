-- Regression: compiled pattern-class descriptors (src/lib_string.c bclass_*,
-- src/lj_obj.h PClassSlot) are keyed by class source content, not by the
-- pattern occurrence pointer. Identical `%class'/`[...]' items in one pattern
-- or across different patterns share one slot, so a shared slot must never
-- yield a class-end pointer into the pattern that installed it: callers
-- compute the end as p + pc->len in the current pattern. This test exercises
-- shared descriptors at different pattern offsets and tails, repeated items
-- in one pattern, full-cache eviction, recycled pattern strings, long-class
-- fallback, gsub callbacks that evict the cache and malformed patterns.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local byte, char, concat, rep, gp =
  string.byte, string.char, table.concat, string.rep, string.gsub

local letters = rep("abc", 8)      -- 24 bytes, > LJ_PCLASS_MINSCAN (16)
local digits = rep("123", 8)
h.eq(#letters, 24, "letters subject length")
h.eq(#letters >= 20, true, "letters long enough for compiled class")

-- Same class item (`[a-z]') at different pattern offsets and followed by
-- different literals/quantifiers/items. A slot reused from another pattern
-- must resume at the current pattern's item end, not the installer's.
local shared_cases = {
  { { letters .. "!123", "([a-z]+)!(%d+)" }, { letters, "123" } },
  { { "x" .. letters .. "=456", "x([a-z]+)=(%d+)" }, { letters, "456" } },
  { { "789" .. letters, "^(%d+)([a-z]+)$" }, { "789", letters } },
  { { letters .. "+" .. digits, "([a-z]+)%+(%d+)" }, { letters, digits } },
  { { "zz" .. letters .. "?", "^zz([a-z]+)%?$" }, { letters } },
  { { letters .. "abc", "([a-z]+)abc$" }, { letters } },
  { { letters .. "abc", "([a-z]-)abc$" }, { letters } },
  { { "Q" .. letters, "^Q([a-z]*)$" }, { letters } },
  { { letters .. "!", "^([a-z]?)" .. letters .. "!$" },
    { "" } },
}
for round = 1, 8 do
  for i = 1, #shared_cases do
    local c = shared_cases[(i + round) % #shared_cases + 1]
    local s, p = c[1][1], c[1][2]
    local got = { string.match(s, p) }
    for k = 1, #c[2] do
      h.eq(got[k], c[2][k],
        ("shared descriptor round %d case %d capture %d"):format(round, i, k))
    end
  end
end

-- The class followed by a literal must use the current pattern's tail: if a
-- slot installed by a pattern ending after the class were reused verbatim,
-- these matches would read the wrong pattern bytes.
h.eq((letters .. "XYZ"):match("^([a-z]+)$"), nil,
  "anchored tail rejects extra literal bytes")
h.eq(("x" .. letters .. "=42"):match("x([a-z]+)=(%d+)"), letters,
  "offset class match returns the current pattern capture")
h.eq(select(2, ("Q" .. letters):gsub("^Q([a-z]+)$", "<%1>")), 1,
  "gsub uses current pattern class end")
h.eq(("Q" .. letters):gsub("^Q([a-z]+)$", "<%1>"), "<" .. letters .. ">",
  "gsub replacement sees complete class run")

-- Repeated identical class items far exceeding the 16 descriptor slots in a
-- single pattern: every occurrence must match with its own quantifier and
-- capture, without evicting and recompiling per match.
local reps = rep("%s*", 20)
local pat = "^" .. reps .. "(%a+)" .. reps .. "(%d+)" .. reps .. "$"
local subj = "  hello \t" .. " 12345 \t "
h.eq(subj:match(pat), "hello", "40 repeated %s* items first capture")
local a, b = subj:match(pat)
h.eq(a, "hello", "repeated-item pattern alpha capture")
h.eq(b, "12345", "repeated-item pattern digit capture")
for _ = 1, 5 do
  local x, y = subj:match(pat)
  h.eq(x .. ":" .. y, "hello:12345", "repeated-item repeated match")
end
local p20 = "^" .. rep("[%d]", 20) .. "$"
h.eq(("12345678901234567890"):match(p20), "12345678901234567890",
  "20 identical bracket classes in one pattern")
local p20e = "^" .. rep("%d", 20) .. "$"
h.eq(("98765432109876543210"):match(p20e), "98765432109876543210",
  "20 identical %%d classes in one pattern")
h.eq(("12345678901234567890"):gsub(p20, "<%0>"),
  "<12345678901234567890>", "repeated bracket classes through gsub")
local pcomb = "^" .. rep("(%a)%s*", 12) .. "$"
local comb = rep("x ", 11) .. "x"
h.eq(select("#", comb:match(pcomb)), 12,
  "repeated captures with shared class items")
h.eq(select(1, comb:match(pcomb)), "x", "first repeated capture value")
local crep, cn = comb:gsub("(%a)%s*", "%1")
h.eq(crep, rep("x", 12), "repeated class captures rewrite")
h.eq(cn, 12, "repeated class captures count")

-- More distinct classes than slots force round-robin eviction while shared
-- items keep being used; results must stay exact.
local seq = "abcdefghijklmnopqrstuvwxyz0123456789"
local hot = rep("a1_ b2- \tA3? z9! ", 8)
local distinct = {}
for i = 1, 20 do
  distinct[#distinct + 1] = "[" .. seq:sub(i, i) .. "]"
end
for round = 1, 4 do
  for i = 1, #distinct do
    local cls = distinct[i]
    local r, n = hot:gsub(cls, "")
    h.eq(#r, #hot - n,
      ("eviction round %d class %s output length"):format(round, cls))
  end
  -- Shared built-in class used while the table is under pressure.
  h.eq((letters .. digits):gsub("%a+", "A"), "A" .. digits,
    "shared %a class after eviction pressure")
  h.eq((letters .. digits):match("^([a-z]+)(%d+)$"), letters,
    "shared bracket class after eviction pressure")
end

-- Recycled pattern strings with same-length but different class content must
-- never produce a stale hit from an old slot at a reused address.
for round = 1, 300 do
  local idx = round % 26
  local c = char(97 + idx)
  local other = char(97 + (idx + 1) % 26)
  local s = rep(c, 24) .. other .. rep(c, 4)
  local p = "^(" .. "[" .. c .. "]" .. "+)" .. "[" .. other .. "]" ..
    "([" .. c .. "]" .. "+)$"
  local x, y = s:match(p)
  h.eq(x, rep(c, 24), ("recycled pattern %d prefix"):format(round))
  h.eq(y, rep(c, 4), ("recycled pattern %d suffix"):format(round))
  if round % 20 == 0 then collectgarbage() end
end

-- Long bracket class (> LJ_PCLASS_MAXSRC) keeps the uncached per-byte path
-- and must not disturb content-keyed slots used afterwards.
local longcls = "[" .. "abcdefghijklmnopqrstuvwxyz" .. "]"
h.eq(#longcls > 16, true, "long class exceeds cache limit")
local lsub = rep("abcXYZ", 8)
h.eq(lsub:match(longcls .. "+"), "abc",
  "long class fallback match unchanged")
h.eq(lsub:gsub(longcls, "@"), rep("@@@XYZ", 8),
  "long class fallback gsub unchanged")
h.eq((letters .. digits):match("^([a-z]+)(%d+)$"), letters,
  "shared class works after long-class fallback")

-- gsub single-class leaf with a callback that runs many other patterns and
-- evicts its own descriptor; it must re-resolve by content and continue.
local evict_pats = {}
for i = 1, 20 do
  local cc = char(97 + i % 26)
  evict_pats[i] = "^(" .. "[" .. cc .. "]" .. "+)" .. char(65 + i % 26) .. "$"
end
local cb_subject = rep("abC", 10)  -- 30 bytes
local seen = 0
local rewritten, n = gp(cb_subject, "[ab]", function(ch)
  seen = seen + 1
  for k = 1, #evict_pats do
    string.match(rep("q", 24) .. "Z", evict_pats[k])
  end
  return string.upper(ch)
end)
h.eq(n, 20, "callback gsub counts 20 class matches")
h.eq(rewritten, rep("ABC", 10), "callback gsub rewrites all bytes")
h.eq(seen, 20, "callback invoked once per matched byte")

-- %f frontier shares its bracket class descriptor with ordinary items.
local fs = rep("aa bb 12 cc dd ", 4)
local fout, fn = fs:gsub("%f[a-z][a-z]+", "W")
h.eq(fn, 16, "%f frontier with class shared by ordinary items")
h.eq(fout, rep("W W 12 W W ", 4), "%f frontier rewrite with shared class")

-- Malformed items still raise the same errors through the content lookup.
local function perr(p)
  local ok, err = pcall(string.match, rep("a", 32), p)
  return ok, tostring(err)
end
local ok1, err1 = perr("%")
h.eq(ok1, false, "trailing % errors after content lookup")
h.eq(err1:find("ends with '%'", 1, true) ~= nil, true, "trailing % message")
local ok2, err2 = perr("[abc")
h.eq(ok2, false, "missing ] errors after content lookup")
h.eq(err2:find("missing ']'", 1, true) ~= nil, true, "missing ] message")

-- JIT/interpreter parity for a loop mixing shared and repeated classes.
local sample = rep("key_1=11, key_2=22, key_3=33; ", 4)
local function scan(s)
  local total = 0
  for _ = 1, 10 do
    for k, v in s:gmatch("([%a_]+)=(%d+)") do
      total = total + #k + #v
    end
    local x, y = s:match("^([%a_]+)=(%d+),")
    total = total + (x and #x or 0) + (y and #y or 0)
    local z = s:match("^" .. rep("%s*", 8) .. "([%a_]+)")
    total = total + (z and #z or 0)
  end
  return total
end
local want_scan = scan(sample)
h.eq(want_scan > 0, true, "scan produced a positive total")
h.eq(h.jit_consistent(scan, "content-keyed class scan", sample), want_scan,
  "content-keyed class scan: JIT matches interpreter")
if jit.status() then
  h.assert_traced(function() return scan(sample) end,
    "content-keyed class scan")
end

h.done()
