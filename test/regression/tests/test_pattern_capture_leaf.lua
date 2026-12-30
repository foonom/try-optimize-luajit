-- Regression: simple class-run capture patterns in string.gmatch() and the
-- string/number-replacement form of string.gsub() use the cached GCapSlot
-- capture leaf in src/lib_string.c. The cache stores literal runs and one or
-- two class captures, validates class descriptor tags on every yield/use,
-- and must match the general matcher for quantifiers, separators, edits,
-- malformed patterns, anchors, limits and replacement templates.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local char, concat, format, gmatch, gsub, match, rep, sub =
  string.char, table.concat, string.format, string.gmatch, string.gsub,
  string.match, string.rep, string.sub

local function collect_leaf(s, pat, ncap)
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

-- Prefixing a position capture makes the pattern unsupported by GCapSlot,
-- forcing the general matcher while preserving the original match bounds.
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

local function same_list(a, b)
  if #a ~= #b then return false end
  for i = 1, #a do
    if a[i] ~= b[i] then return false end
  end
  return true
end

local subjects = {
  "", "a", "abc", "abc123", "x1,y22,z333", "alpha=1,beta=22,gamma=333",
  "AAA 999", "a\0b=12", "\0\0", rep("x=1,", 50), "123-456",
  "xx=1239 yy=19", "abc=1 def=2", "no digits here", rep("ab12,", 30),
}

local patterns = {
  { "(%a+)", 1 },
  { "([a-z]+)", 1 },
  { "(%d+)", 1 },
  { "(%a*)x", 1 },
  { "x(%a?)", 1 },
  { "(%a%d+)", 1 },
  { "([^,]+),", 1 },
  { "(%a+)=(%d+)", 2 },
  { "(%a+),(%d+)", 2 },
  { "x(%a*)=(%d+)y", 2 },
  { "([%a_]+):(%d+)", 2 },
  { "([^,]+),(%d+)", 2 },
}

-- Every leaf shape must yield the same captures as the forced general
-- matcher, including empty-capable captures after a required literal.
for _, pc in ipairs(patterns) do
  local pat, ncap = pc[1], pc[2]
  for si, s in ipairs(subjects) do
    local a = collect_leaf(s, pat, ncap)
    local b = collect_general(s, pat, ncap)
    h.ok(same_list(a, b),
      ("gmatch leaf matches general pattern %q subject %d"):format(pat, si))
  end
end

-- Pinned capture and progress behavior for one- and two-capture shapes.
do
  h.ok(same_list(collect_leaf("alpha=1,beta=22,gamma=333",
    "(%a+)=(%d+)", 2),
    { "alpha|1", "beta|22", "gamma|333" }),
    "two captures with literal separator")
  h.ok(same_list(collect_leaf("a1,b22,c333", "(%a%d+)", 1),
    { "a1", "b22", "c333" }), "two-item capture with quantified second item")
  h.ok(same_list(collect_leaf("xx=1239 yy=19", "(%a+)=(%d+)9", 2),
    { "xx|123", "yy|1" }),
    "ambiguous quantified capture falls back with backtracking")
  h.ok(same_list(collect_leaf("aa=1 bb=2", "(%a+)=(%d+)$", 2),
    { "bb|2" }), "end anchor falls back to general matcher")
  h.ok(same_list(collect_leaf("abc", "(%a+)()", 2),
    { "abc|4" }), "position capture fallback preserves values")
  h.ok(same_list(collect_leaf("^aa^bb", "^(%a+)", 1), { "aa", "bb" }),
    "gmatch leading caret is a literal prefix, not an anchor")
  h.ok(same_list(collect_leaf("aa^bb", "^(%a+)", 1), { "bb" }),
    "gmatch caret literal can match later in the subject")
  h.ok(same_list(collect_leaf("aa^bb", "(%a+)^", 1), { "aa" }),
    "literal caret tail in a capture pattern")
  h.ok(same_list(collect_leaf("ab", "(%a*)", 1), { "ab", "" }),
    "empty-capable leading capture falls back cleanly")
end

-- gsub string replacement through the leaf must equal the general core path
-- using a function replacement with the same capture expansion. Limits cover
-- default, zero, finite, negative, fractional and string-coerced max counts.
local limits = { 0, 1, 2, 3, 10, 2.7, "2", -1 }
for _, pc in ipairs(patterns) do
  local pat, ncap = pc[1], pc[2]
  local tmpl, expand
  if ncap == 1 then
    tmpl = "<%1>%%"
    expand = function(a) return "<" .. a .. ">%" end
  else
    tmpl = "<%2:%1>%%"
    expand = function(a, b) return "<" .. b .. ":" .. a .. ">%" end
  end
  for si, s in ipairs(subjects) do
    for li, lim in ipairs(limits) do
      local o1, n1 = gsub(s, pat, tmpl, lim)
      local calls = 0
      local o2, n2 = gsub(s, pat, function(...)
        calls = calls + 1
        return expand(...)
      end, lim)
      h.eq(o1, o2,
        ("gsub capture leaf output %q subject %d limit %d"):format(
          pat, si, li))
      h.eq(n1, n2,
        ("gsub capture leaf count %q subject %d limit %d"):format(
          pat, si, li))
      h.eq(calls, n2,
        ("gsub capture leaf callback count %q subject %d limit %d"):format(
          pat, si, li))
    end
  end
end

-- Replacement templates, %0/%1/%2, %% literal escapes, numeric replacements,
-- anchors, empty subjects and normalized limits.
do
  local o, n = gsub("x1,y22,z333", "(%a)(%d+)", "<%2:%1>")
  h.eq(o, "<1:x>,<22:y>,<333:z>", "gsub capture reorder template")
  h.eq(n, 3, "gsub capture reorder count")
  o, n = gsub("a1 b22 c333", "(%a%d+)", "[%0]")
  h.eq(o, "[a1] [b22] [c333]", "gsub %0 inserts the whole match")
  h.eq(n, 3, "gsub %0 count")
  o, n = gsub("a1 b22", "(%a%d+)", 42)
  h.eq(o, "42 42", "numeric replacement")
  h.eq(n, 2, "numeric replacement count")
  o, n = gsub("abc", "(%a+)", 1.5)
  h.eq(o, "1.5", "fractional numeric replacement")
  h.eq(n, 1, "fractional numeric replacement count")
  o, n = gsub("abc", "(%a+)", "x", 0)
  h.eq(o, "abc", "zero max substitutions leaves subject unchanged")
  h.eq(n, 0, "zero max substitutions count")
  o, n = gsub("abc", "(%a+)", "x", 2.7)
  h.eq(o, "x", "fractional max substitution count")
  h.eq(n, 1, "fractional max substitution count value")
  o, n = gsub("abc", "(%a+)", "x", "1")
  h.eq(o, "x", "numeric-string max substitution")
  h.eq(n, 1, "numeric-string max count")
  o, n = gsub("abc", "(%a+)", "x", -1)
  h.eq(o, "abc", "negative max substitutions")
  h.eq(n, 0, "negative max count")
  o, n = gsub("", "(%a+)", "x")
  h.eq(o, "", "empty subject unchanged")
  h.eq(n, 0, "empty subject count")
  o, n = gsub("abc=1 def=2", "^(%a+)=(%d+)", "<%2:%1>")
  h.eq(o, "<1:abc> def=2", "gsub leading caret uses anchor path")
  h.eq(n, 1, "gsub leading caret count")
  o, n = gsub("aa=129", "(%a+)=(%d+)9", "<%2:%1>")
  h.eq(o, "<12:aa>", "gsub ambiguous tail falls back with backtracking")
  h.eq(n, 1, "gsub ambiguous tail count")
  local seen = {}
  o, n = gsub("a1,b22", "(%a)(%d+)", function(a, b)
    seen[#seen + 1] = a .. b
    return b .. a
  end)
  h.eq(o, "1a,22b", "function replacement still receives captures")
  h.eq(n, 2, "function replacement count")
  h.ok(same_list(seen, { "a1", "b22" }), "function replacement captures")
end

-- Invalid replacement capture indices and malformed patterns fall back and
-- preserve diagnostics.
do
  local ok, err = pcall(gsub, "abc", "(%a+)", "%2")
  h.eq(ok, false, "%2 with one capture still errors")
  h.ok(tostring(err):find("invalid capture index", 1, true) ~= nil,
    "invalid capture index error text preserved")
  local ok2, err2 = pcall(gsub, "abc", "(%a+)", "x", true)
  h.eq(ok2, false, "non-number max argument errors")
  h.ok(tostring(err2):find("bad argument #4", 1, true) ~= nil,
    "max argument diagnostic preserved")
  for _, pat in ipairs({ "(%a+", "(%a", "(%", "([a-z]", "((%a+))",
                       "(%a+)%", "(%1)" }) do
    local okm, errm = pcall(gmatch, "abc", pat)
    if pat == "((%a+))" then
      -- Nested captures are valid but rejected by the leaf: iteration works.
      h.eq(okm, true, "nested captures still create an iterator")
      local got = {}
      for v in gmatch("abc", pat) do got[#got + 1] = v end
      h.eq(got[1], "abc", "nested capture falls back to general matcher")
    else
      local it = gmatch("abc", pat)
      local oki, erri = pcall(function() for _ in it do end end)
      h.eq(oki, false, ("malformed iterator pattern %q errors"):format(pat))
      h.ok(tostring(erri) ~= "", "malformed pattern diagnostic present")
    end
  end
  local okg, errg = pcall(gsub, "abc", "(%a+)%", "x")
  h.eq(okg, false, "malformed gsub pattern errors")
  h.ok(tostring(errg):find("ends with '%'", 1, true) ~= nil,
    "malformed gsub diagnostic preserved")
end

-- Evict descriptors from the class cache between gmatch yields; each yield
-- must re-resolve its cached class items before scanning.
do
  local out = {}
  local it = ("aa=1,bb=22,cc=333,dd=4444,ee=55555"):gmatch("(%a+)=(%d+)")
  for name, num in it do
    out[#out + 1] = name .. ":" .. num
    for j = 1, 22 do
      local c1 = char(1 + ((j + #out) % 20))
      local c2 = char(140 + ((j * 3) % 60))
      match(rep("x", 20), "[" .. c1 .. c2 .. "]")
    end
    if #out % 2 == 0 then collectgarbage("collect") end
  end
  h.eq(concat(out, ","),
    "aa:1,bb:22,cc:333,dd:4444,ee:55555",
    "gmatch capture descriptors revalidate after eviction")
end

-- GC clears the pattern-keyed GCapSlot cache before recycling pattern
-- strings; repeated distinct class-capture patterns must stay accurate.
for r = 1, 160 do
  local b = 97 + (r % 25)
  local c1, c2 = char(b), char(b + 1)
  local pat = "([" .. c1 .. c2 .. "]+)"
  local s = rep(c1, 3) .. "!" .. rep(c2, 2)
  h.ok(same_list(collect_leaf(s, pat, 1), { rep(c1, 3), rep(c2, 2) }),
    "recycled capture pattern round " .. r)
  if r % 20 == 0 then collectgarbage("collect") end
end

-- JIT/interpreter parity and trace recording for capture iterators and gsub.
local function scan_captures(s)
  local sum = 0
  for k, v in gmatch(s, "(%a+)=(%d+)") do
    sum = sum + #k + #v
  end
  for v in gmatch(s, "(%a+)") do
    sum = sum + #v
  end
  local out, n = gsub(s, "(%a+)=(%d+)", "<%2:%1>")
  sum = sum + #out + n
  local out2, n2 = gsub(s, "(%d+)", 7)
  return sum + #out2 + n2
end
local sample = rep("alpha=1,beta=22,gamma=333 ", 4)
h.eq(h.jit_consistent(scan_captures, "capture pattern leaves", sample),
  scan_captures(sample), "JIT matches interpreter for capture leaves")
h.assert_traced(function() return scan_captures(sample) end,
  "gmatch/gsub capture leaves")

h.done()
