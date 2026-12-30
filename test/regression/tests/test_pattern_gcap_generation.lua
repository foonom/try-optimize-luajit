-- Regression: the gmatch/gsub simple class-capture cache (GCapSlot) skips
-- its per-item class-tag walk while the global class-slot generation has not
-- changed, and revalidates every descriptor when a class slot is reinstalled.
-- The lean one/two-capture scan shapes (`class+', `lit=class+' and
-- `(class+)=(class+)') must stay identical to the general matcher for bounds,
-- literals, separators, binary bytes and empty/greedy edge cases.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local byte, char, concat, gmatch, gsub, match, rep =
  string.byte, string.char, table.concat, string.gmatch, string.gsub,
  string.match, string.rep

local function collect(s, pat, ncap)
  local out = {}
  for a, b in gmatch(s, pat) do
    if ncap == 1 then
      out[#out + 1] = tostring(a)
    else
      out[#out + 1] = tostring(a) .. "|" .. tostring(b)
    end
  end
  return out
end

-- Prefixing a position capture forces the general matcher; the extra first
-- capture is ignored by the leading `_' variable.
local function collect_general(s, pat, ncap)
  local out = {}
  for _, a, b in gmatch(s, "()" .. pat) do
    if ncap == 1 then
      out[#out + 1] = tostring(a)
    else
      out[#out + 1] = tostring(a) .. "|" .. tostring(b)
    end
  end
  return out
end

local function same(a, b)
  if #a ~= #b then return false end
  for i = 1, #a do if a[i] ~= b[i] then return false end end
  return true
end

local subjects = {
  "", "a", "=1", "x=1", "x=1,y=2", "x=1,y=22,z=333", "xx=1,,y=2",
  "x=1 x=4567 x=89", "=1=22=333", "x=1\nx=22\n",
  "x\0=12\0y\0=34", "a=1,b=2,c=3,d=4",
  rep("x=123,y=45,", 30), rep("=9", 25), "x=1y=2x=3",
}

local patterns = {
  { "(%a+)", 1 }, { "(%d+)", 1 }, { "([%w_]+)", 1 },
  { "x(%d+)", 1 }, { "=(%d+)", 1 }, { "=(%a+)", 1 },
  { "(%a+),", 1 }, { "([^,]+),", 1 }, { "x(%d+);", 1 },
  { "(%a+)=(%d+)", 2 }, { "(%d+):(%d+)", 2 }, { "(%a+)%-(%a+)", 2 },
  { "([%a_]+)=(%d+)", 2 }, { "([^,]+),([^,]+)", 2 },
}

-- Every lean shape and the generic class-capture shape must agree with the
-- general matcher on all subjects.
for _, pc in ipairs(patterns) do
  local pat, ncap = pc[1], pc[2]
  for si, s in ipairs(subjects) do
    local a = collect(s, pat, ncap)
    local b = collect_general(s, pat, ncap)
    h.ok(same(a, b),
      ("gcap generation shape %q subject %d"):format(pat, si))
  end
end

-- gsub string replacements through the same cached scan shapes must match
-- the function-replacement core path on both capture counts.
for _, pc in ipairs(patterns) do
  local pat, ncap = pc[1], pc[2]
  local tmpl = ncap == 1 and "<%1>%%" or "<%2:%1>%%"
  local function expand(a, b)
    if ncap == 1 then return "<" .. a .. ">%" end
    return "<" .. b .. ":" .. a .. ">%"
  end
  for si, s in ipairs(subjects) do
    local o1, n1 = gsub(s, pat, tmpl)
    local o2, n2 = gsub(s, pat, expand)
    h.eq(o1, o2, ("gcap generation gsub %q subject %d"):format(pat, si))
    h.eq(n1, n2, ("gcap generation gsub count %q subject %d"):format(pat, si))
  end
end

-- Force class-slot reinstallation between iterator yields. The cached class
-- descriptors are stale while the GCapSlot remains keyed by the live pattern,
-- so the generation check must trigger a full revalidation.
do
  local names = {
    "(%a+)=(%d+)", "x(%d+)", "(%d+)", "x(%d+)"
  }
  local inputs = {
    "aa=1,bb=22,cc=333,dd=4444,ee=55555",
    "x1 x22 x333 x4444 x55555",
    "1 22 333 4444 55555",
    "x9 x88 x777 x6666",
  }
  local expect = {
    "aa:1,bb:22,cc:333,dd:4444,ee:55555",
    "1,22,333,4444,55555",
    "1,22,333,4444,55555",
    "9,88,777,6666",
  }
  for k = 1, 4 do
    local pat, src = names[k], inputs[k]
    local out = {}
    local it = gmatch(src, pat)
    while true do
      local a, b = it()
      if a == nil then break end
      out[#out + 1] = b and (a .. ":" .. b) or a
      -- Install 20 distinct classes (more than the 16 class slots) to evict
      -- the descriptors cached by this iterator without touching GCapSlot.
      for j = 1, 20 do
        local c1 = char(1 + ((j + #out * 7 + k) % 24))
        local c2 = char(128 + ((j * 5 + k) % 120))
        match(rep("m", 18), "[" .. c1 .. c2 .. "]")
      end
      if #out % 2 == 0 then collectgarbage("collect") end
    end
    h.eq(concat(out, ","), expect[k],
      "gcap generation revalidation after class eviction " .. k)
  end
end

-- Interleaving iterators over many pattern-keyed slots, with GC and class
-- cache churn, must not mix descriptors between patterns.
do
  local iters = {}
  for i = 1, 24 do
    local pat = i % 2 == 0 and ("(%a+)=(%d+)") or ("x(%d+)")
    local src = i % 2 == 0 and rep("x=12,y=345,", 5) or
                              rep("x7 x89 x123 ", 4)
    iters[i] = { it = gmatch(src, pat), odd = i % 2 == 1, n = 0 }
  end
  for round = 1, 8 do
    for i = 1, #iters do
      local rec = iters[i]
      local a, b = rec.it()
      if a ~= nil then
        rec.n = rec.n + 1
        if rec.odd then
          h.eq(b, nil, "interleaved one-capture iterator has no second value")
        else
          h.ok(#a > 0 and b ~= nil, "interleaved two-capture match")
        end
      end
    end
    for j = 1, 18 do
      match(rep("q", 17), "[" .. char(33 + (j + round) % 20) ..
                             char(100 + (j * 3 + round) % 30) .. "]")
    end
    if round % 3 == 0 then collectgarbage("collect") end
  end
  for i = 1, #iters do
    h.ok(iters[i].n > 0, "interleaved iterator " .. i .. " yielded matches")
  end
end

-- JIT and interpreter paths must produce identical capture results and the
-- hot loop must compile.
local function scan(s)
  local sum = 0
  for a, b in gmatch(s, "(%a+)=(%d+)") do sum = sum + #a + #b end
  for v in gmatch(s, "x(%d+)") do sum = sum + #v end
  for v in gmatch(s, "(%d+)") do sum = sum + #v end
  local out, n = gsub(s, "x(%d+)", "[%1]")
  return sum + #out + n
end
local sample = rep("x=1,ab=22,x345,y=7777,", 6)
h.eq(h.jit_consistent(scan, "gcap generation scan", sample),
  scan(sample), "JIT matches interpreter for gcap scan")
h.assert_traced(function() return scan(sample) end, "gcap generation traces")

h.done()
