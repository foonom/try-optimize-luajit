-- Regression: unanchored multi-capture `string.find()` patterns use the
-- cached deterministic class-run capture leaf in src/lib_string.c. The cache
-- now holds up to three literal-run-separated class captures shared with
-- gmatch/gsub; deterministic greedy scans must still agree exactly with the
-- general matcher for positions, captures, start offsets, plain flags,
-- malformed patterns, unsupported shapes, class-cache eviction and GC reuse.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local char, concat, find, gmatch, gsub, match, rep, sub =
  string.char, table.concat, string.find, string.gmatch, string.gsub,
  string.match, string.rep, string.sub

local function results(...)
  return { n = select("#", ...), ... }
end

-- Force the general matcher by prefixing a position capture; drop that extra
-- capture before comparing with the leaf result.
local function general_find(s, pat, st)
  local r = results(find(s, "()" .. pat, st))
  if r[1] == nil then return r end
  local o = { n = r.n - 1 }
  o[1], o[2] = r[1], r[2]
  for i = 4, r.n do o[i - 1] = r[i] end
  return o
end

local function same_find(s, pat, st, label)
  local a = results(find(s, pat, st))
  local b = general_find(s, pat, st)
  h.ok(h.results_equal(a, b),
    ("capture find leaf %q subject %d start %s"):format(
      pat, #s, tostring(st)))
end

local json_parent = '{"id":12,"name":"alpha","v":34}'
local json_leaf = '"id":12,"name":"alpha","v":34'
local json_pat = '"id":(%d+),"name":"([^"]*)","v":(%d+)'

local subjects = {
  "", "a", "1", "123", "abc", "x123", "x123y", "a1,b22,c333",
  "aa=1,bb=22,cc=333", "x=12,y=345", "x1y2", "12abc", "123abc",
  "aa=129", "x=1 x=4567 x=89", "a\0b=12", "\0\n\0",
  json_leaf, json_parent, rep(json_leaf .. ",", 7),
  rep("x=123,y=45,", 30),
}

local patterns = {
  "(%d+)", "([a-z]+)", "x(%d+)", "=(%d+)", "(%a+)=(%d+)",
  "(%a+),(%d+)", "x(%a*)=(%d+)y", "x(%a?)y", "x(%a*)y",
  "(%a%d+),", "([%w_]+):(%d+)", "(%a+):(%d+):(%a+)",
  "(%d+),(%a+),(%a+)", "([^,]+),([^,]+),([^,]+)",
  json_pat,
  -- Unsupported/ambiguous shapes must safely use the general matcher.
  "(%d*)abc", "(%a+)=(%d+)9", "(%a+)(%d+)", "(%a-),",
  "(%a+),(%a+),(%a+),(%a+)",
}

for _, pat in ipairs(patterns) do
  for _, s in ipairs(subjects) do
    same_find(s, pat, nil)
  end
end

-- Every start offset normalization (negative, zero, past end) agrees too.
local subject = rep('"id":7,"name":"n","v":9|', 4)
local starts = { -80, -20, -1, 0, 1, 2, 5, 17, #subject - 2,
                 #subject, #subject + 1, #subject + 2 }
for _, pat in ipairs({ json_pat, "(%d+)", "=(%d+)", "(%a+)=(%d+)",
                       "([^,]+),([^,]+)" }) do
  for _, st in ipairs(starts) do
    same_find(subject, pat, st)
  end
end

-- Exact pinned JSON-style field extraction with three captures.
do
  local s, e, id, name, v = find(json_leaf, json_pat)
  h.eq(s, 1, "JSON field match start")
  h.eq(e, #json_leaf, "JSON field match end")
  h.eq(id, "12", "JSON id capture")
  h.eq(name, "alpha", "JSON name capture")
  h.eq(v, "34", "JSON value capture")
  local s2, e2 = find(json_leaf, json_pat, 2)
  h.eq(s2, nil, "JSON search from second byte misses")
  local s3, e3, id3, name3, v3 =
    find("xx" .. json_leaf, json_pat, 1)
  h.eq(s3, 3, "JSON match start after prefix")
  h.eq(e3, #json_leaf + 2, "JSON match end after prefix")
  h.eq(id3, "12", "prefixed JSON id capture")
  h.eq(name3, "alpha", "prefixed JSON name capture")
  h.eq(v3, "34", "prefixed JSON value capture")
  -- Empty middle capture and empty trailing empty class are preserved.
  local es, ee, a, b, c = find('"id":1,"name":"","v":2', json_pat)
  h.eq(es, 1, "empty-name JSON match start")
  h.eq(ee, 22, "empty-name JSON match end")
  h.eq(a, "1", "empty-name id")
  h.eq(b, "", "empty-name capture is empty")
  h.eq(c, "2", "empty-name value")
end

-- Plain flag and argument coercion keep their fixed/general fallbacks.
do
  local literal = '"id":(%d+),"name":"([^"]*)","v":(%d+)'
  local hay = "AA" .. literal .. "BB"
  h.eq(find(hay, literal, 1, true), 3, "plain flag finds literal pattern")
  h.eq(select(2, find(hay, literal, 1, true)), #hay - 2,
       "plain flag literal end")
  h.eq(find(hay, literal, 1, false), nil,
       "explicit false treats pattern as pattern")
  h.eq(find(json_leaf, json_pat, 2.9), nil,
       "fractional start falls back for coercion")
  h.eq(find("xx" .. json_leaf, json_pat, "3"), 3,
       "numeric-string start coerces through fallback")
  h.eq(select(3, find(12345, "(%d+)")), "12345",
       "numeric subject coerces through fallback")
  h.eq(find(json_leaf, json_pat, nil), 1, "nil start uses default")
  h.eq(find(json_leaf, json_pat, 999), nil, "past-end start misses")
end

-- Malformed patterns containing '(' still fall back and preserve errors.
do
  for _, bad in ipairs({ "(%a+", "(%", "(%a+)%", "([]" }) do
    local okf, errf = pcall(find, "abc123", bad)
    local okm, errm = pcall(find, "abc123", "()" .. bad)
    h.eq(okf, false, "malformed capture find errors: " .. bad)
    h.eq(okm, false, "general malformed capture find errors: " .. bad)
    h.ok(type(errf) == "string" and type(errm) == "string",
         "malformed find diagnostic is a string: " .. bad)
  end
  local okr, errr = pcall(find, "abc", "(%1)")
  h.eq(okr, false, "invalid capture reference errors")
  h.ok(tostring(errr):find("invalid capture index", 1, true) ~= nil,
       "invalid capture reference diagnostic preserved")
end

-- The shared capture cache also serves gmatch/gsub; three-capture patterns
-- must agree with the general core on yields and replacement expansion.
do
  local s = "aa:11:xx;bb:22:yy;cc:33:zz"
  local got = {}
  for a, b, c in gmatch(s, "(%a+):(%d+):(%a+)") do
    got[#got + 1] = a .. "|" .. b .. "|" .. c
  end
  h.eq(concat(got, " "), "aa|11|xx bb|22|yy cc|33|zz",
       "gmatch three-capture leaf yields")
  local out, n = gsub(s, "(%a+):(%d+):(%a+)", "<%2:%3:%1>")
  h.eq(out, "<11:xx:aa>;<22:yy:bb>;<33:zz:cc>", "gsub capture leaf output")
  h.eq(n, 3, "gsub capture leaf count")
  local okbad, errbad = pcall(gsub, s, "(%a+):(%d+):(%a+)", "%4")
  h.eq(okbad, false, "gsub invalid fourth capture still errors")
  h.ok(tostring(errbad):find("invalid capture index", 1, true) ~= nil,
       "gsub invalid fourth capture diagnostic preserved")
end

-- Evict class descriptors from the 16-slot class cache between finds; the
-- cached capture slot must re-resolve its class items before scanning.
do
  local pat = "(%a+):(%d+):(%a+)"
  local src = "aa:11:bb,cc:222:dd,ee:3:ff"
  h.eq(select(2, find(src, pat)), 8, "initial cached find spans first record")
  for j = 1, 24 do
    local c1 = char(1 + ((j * 7) % 30))
    local c2 = char(130 + ((j * 5) % 80))
    match(rep("q", 19), "[" .. c1 .. c2 .. "]")
  end
  local s1, e1, a, b, c = find(src, pat, 10)
  h.eq(s1, 10, "post-eviction find start")
  h.eq(e1, 18, "post-eviction find end")
  h.eq(a .. ":" .. b .. ":" .. c, "cc:222:dd", "post-eviction captures")
  collectgarbage("collect")
  local s2, e2, a2, b2, c2 = find(src, pat, 20)
  h.eq(s2, 20, "post-GC find start")
  h.eq(e2, 26, "post-GC find end")
  h.eq(a2 .. ":" .. b2 .. ":" .. c2, "ee:3:ff", "post-GC captures")
end

-- Repeated distinct dynamic capture patterns keep their captures accurate as
-- the cache slot and class descriptors are recycled.
for r = 1, 120 do
  local b = char(97 + (r % 26))
  local pat = "(%a+):([" .. b .. "]+):(%d+)"
  local s = "k:" .. rep(b, 3) .. ":42"
  local st, en, x, y, z = find(s, pat)
  h.eq(st, 1, "dynamic pattern start " .. r)
  h.eq(en, #s, "dynamic pattern end " .. r)
  h.eq(x .. ":" .. y .. ":" .. z, "k:" .. rep(b, 3) .. ":42",
       "dynamic pattern captures " .. r)
  if r % 20 == 0 then collectgarbage("collect") end
end

-- JIT-compiled find loops using the capture leaf agree with the interpreter.
local function scan_find(s, rounds)
  local total = 0
  for _ = 1, rounds do
    local pos = 1
    while true do
      local a, e, id, name, v = find(s, json_pat, pos)
      if not a then break end
      total = total + (e - a + 1) + #id + #name + #v
      pos = e + 1
    end
  end
  return total
end
local sample = rep(json_leaf .. ";", 8)
local expected = scan_find(sample, 6)
h.ok(expected > 0, "capture find scan independent result")
h.eq(h.jit_consistent(scan_find, "find capture leaf loop", sample, 6),
     expected, "JIT matches interpreter for find capture leaf")
h.assert_traced(function() return scan_find(sample, 6) end,
  "find capture leaf traces")

h.done()
