-- Regression: direct capture-close tails for quantified compiled classes and
-- the tag-validated class-alias fast path. Patterns ending in `class+)` or
-- `class+)$` must close/rollback captures exactly, and cached occurrence
-- aliases must miss after descriptor eviction, tag changes, or GC string
-- recycling instead of returning a stale accept map.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local match, gmatch, gsub, rep, char = string.match, string.gmatch,
  string.gsub, string.rep, string.char

-- Quantified compiled classes followed directly by `)' at pattern end.
h.eq(("abc123"):match("(%a+)(%d+)"), "abc", "end-close first capture")
h.eq(select(2, ("abc123"):match("(%a+)(%d+)")), "123",
  "end-close second capture")
h.eq(("123abc"):match("(%d+)(%a+)"), "123", "end-close digit capture")
h.eq(select(2, ("123abc"):match("(%d+)(%a+)")), "abc",
  "end-close alpha capture")
h.eq(("aaab"):match("^(a+)(a)b$"), "aa",
  "end-close nested literal backtrack keeps capture")
h.eq(select(2, ("aaab"):match("^(a+)(a)b$")), "a",
  "end-close backtrack adjusts following capture")
h.eq(("aaaa"):match("^(%a+%a+)$"), "aaaa",
  "adjacent quantified classes close at end")

-- Quantified compiled classes followed directly by `)$' (end anchor).
h.eq(("abc"):match("^(%a+)$"), "abc", "dollar-close alpha capture")
h.eq(("123"):match("^(%d+)$"), "123", "dollar-close digit capture")
h.eq(("abc123"):match("^(%a+)$"), nil,
  "dollar-close rejects run not reaching source end")
h.eq(("aaa1aaa"):match("(%a+)$"), "aaa",
  "unanchored dollar-close finds last run")
h.eq(("aaa1"):match("(%a+)$"), nil,
  "unanchored dollar-close fails without end run")
h.eq(("abc123xyz"):match("^(%a+)%d+(%a+)$"), "abc",
  "dollar-close after suffix capture keeps prefix capture")
h.eq(select(2, ("abc123xyz"):match("^(%a+)%d+(%a+)$")), "xyz",
  "dollar-close suffix capture value")
h.eq(("aaaa"):match("^(%a+)%1$"), "aa",
  "dollar-close backreference retry reaches closed capture")
h.eq(("aaa"):match("^(%a+)%1$"), nil,
  "dollar-close backreference failure restores state")

-- Long subjects exercise compiled descriptors and the word-wise run scan.
local la = rep("a", 24)
local ld = rep("7", 24)
local ls = la .. ld
h.eq(ls:match("^(%a+)(%d+)$"), la, "long end-close alpha capture")
h.eq(select(2, ls:match("^(%a+)(%d+)$")), ld,
  "long end-close digit capture")
h.eq((la .. "9"):match("^(%a+)$"), nil,
  "long dollar-close rejects trailing byte")
h.eq((la .. "9"):match("(%a+)$"), nil,
  "long unanchored dollar-close rejects trailing byte")
h.eq((la .. "9" .. ld):match("(%a+)$"), nil,
  "long trailing class run before non-class fails dollar-close")
local lmid = rep("b", 20)
h.eq((la .. lmid .. ld):match("^(%a+)%d+$"), la .. lmid,
  "long dollar-close prefix capture")
h.eq((la .. ld .. la):match("^(%a+)%d+(%a+)$"), la,
  "long dollar-close split captures prefix")
h.eq(select(2, (la .. ld .. la):match("^(%a+)%d+(%a+)$")), la,
  "long dollar-close split captures suffix")

-- gsub/gmatch iteration reuses the MatchState and must reset capture state.
h.eq(("a1,b22,c333"):gsub("(%a+)(%d+)", "%2%1"),
  "1a,22b,333c", "gsub end-close rewrites adjacent captures")
h.eq(select(2, ("a1,b22,c333"):gsub("(%a+)(%d+)", "%2%1")), 3,
  "gsub end-close count")
h.eq(("aa1bb2cc"):gsub("(%a+)$", "<%1>"),
  "aa1bb2<cc>", "gsub dollar-close rewrites trailing run only")
h.eq(select(2, ("aa1bb2cc"):gsub("(%a+)$", "<%1>")), 1,
  "gsub dollar-close count")
local words = {}
for w, n in ("ab12,cd34,ef56,"):gmatch("(%a+)(%d+),") do
  words[#words + 1] = n .. w
end
h.eq(table.concat(words, "/"), "12ab/34cd/56ef",
  "gmatch end-close captures across yields")

-- Evict the 16-slot class descriptor cache with many distinct classes, then
-- revisit previously aliased occurrences so tag validation must reject the
-- old alias and re-resolve the descriptor.
local classes, subjects, pats = {}, {}, {}
for i = 1, 80 do
  local c = char(32 + (i % 60))
  local esc = c:match("%w") and c or ("%" .. c)
  classes[i] = "[" .. esc .. "]"
  subjects[i] = rep(c, 12)
  pats[i] = "^(" .. classes[i] .. "+)$"
end
for round = 1, 3 do
  for i = 1, #classes do
    h.eq(subjects[i]:match(pats[i]), subjects[i],
      ("class install round %d i %d"):format(round, i))
  end
  for i = 1, #classes do
    h.eq(subjects[i]:match(pats[i]), subjects[i],
      ("revisited alias round %d i %d"):format(round, i))
  end
end

-- Dynamic pattern strings and full collections recycle pattern-string
-- addresses; aliases keyed by occurrence pointers must be dropped before the
-- string sweep, and stale descriptors must never validate by tag alone.
for round = 1, 160 do
  local ca = char(97 + (round % 26))
  local cb = char(97 + ((round + 7) % 26))
  local pat1 = "^(" .. "[" .. ca .. "]" .. "+)$"
  local pat2 = "^(" .. "[" .. cb .. "]" .. "+)([%d]+)$"
  local s1 = rep(ca, 20)
  local s2 = rep(cb, 18) .. rep("4", 4)
  h.eq(s1:match(pat1), s1, "recycled alias pat1 round " .. round)
  local x, y = s2:match(pat2)
  h.eq(x, rep(cb, 18), "recycled alias pat2 prefix round " .. round)
  h.eq(y, "4444", "recycled alias pat2 suffix round " .. round)
  h.eq(("not" .. rep(ca, 18)):match(pat2), nil,
    "recycled alias pat2 rejects mismatch round " .. round)
  if round % 16 == 0 then collectgarbage("collect") end
end

-- Depth-limit diagnostics still fire through the direct close helpers.
local deep_s = rep("a", 205)
local deep_p = "(" .. rep("a?", 198) .. "(%a+))"
local ok, err = pcall(function() return deep_s:match(deep_p) end)
h.eq(ok, false, "deep class close raises")
h.ok(tostring(err):find("pattern too complex", 1, true) ~= nil,
  "deep class close reports pattern too complex")

-- JIT/interpreter parity on a traced loop over both direct close tails.
local function scan(n)
  local acc = 0
  for i = 1, n do
    local s = "name" .. i .. "=" .. tostring(i * 13)
    local k2, v2 = s:match("^(%a+)(%d+)$")
    local k3, v3 = s:match("^(%a+)=(%d+)$")
    acc = acc + (k2 and #k2 or 0) + (v2 and 1 or 0) +
          (k3 and #k3 or 0) + (v3 and tonumber(v3) or 0)
  end
  return acc
end
local want = scan(120)
h.eq(scan(120), want, "traced close-tail scan is stable")
h.eq(h.jit_consistent(scan, "close-tail scan", 120), want)
h.eq(h.jit_consistent(scan, "close-tail scan parity", 220), scan(220))

h.done()
