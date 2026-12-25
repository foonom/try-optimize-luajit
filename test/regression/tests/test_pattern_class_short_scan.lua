-- Regression: compiled-class short scans take a direct range probe for
-- single-range classes (`%d', `%l', `%u', `[a-z]', ...) and keep the accept-map
-- path for complex/negated classes (src/lib_string.c bclass_scalar_find/
-- bclass_scalar_skip/bclass_scan_run). Check the 0..255 accept set, short runs
-- around the 12-byte scalar probe and the word-scan tail, pair scans, and
-- JIT/interpreter parity while classes are mixed and evicted from the cache.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local byte, char, concat, find, gsub, match, gmatch, rep =
  string.byte, string.char, table.concat, string.find, string.gsub,
  string.match, string.gmatch, string.rep

local function is_digit(c) return c >= 48 and c <= 57 end
local function is_lower(c) return c >= 97 and c <= 122 end
local function is_upper(c) return c >= 65 and c <= 90 end
local function is_alpha(c) return is_lower(c) or is_upper(c) end
local function is_space(c) return c == 32 or (c >= 9 and c <= 13) end
local function neg(p) return function(c) return not p(c) end end

local function filter(s, pred)
  local out, n = {}, 0
  for i = 1, #s do
    local c = byte(s, i)
    if pred(c) then out[i] = "@"; n = n + 1 else out[i] = char(c) end
  end
  return concat(out), n
end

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

local all = {}
for i = 0, 255 do all[i + 1] = char(i) end
all = concat(all)

-- One-range classes take the direct range probe (nranges == 1); the negated
-- and multi-range classes keep the accept-map fallback (nranges != 1).
local classes = {
  { "%d", is_digit },
  { "%l", is_lower },
  { "%u", is_upper },
  { "[0-9]", is_digit },
  { "[a-z]", is_lower },
  { "[A-Z]", is_upper },
  { "[!-~]", function(c) return c >= 33 and c <= 126 end },
  { "[%d]", is_digit },
  { "[%l]", is_lower },
  { "%D", neg(is_digit) },
  { "%L", neg(is_lower) },
  { "%a", is_alpha },
  { "%s", is_space },
  { "[^a-z]", neg(is_lower) },
  { "[%w_]", function(c) return is_alpha(c) or is_digit(c) or c == 95 end },
}

-- Full byte matrix: single-char rewrite, leading run and find must match the
-- direct predicate for both the range and map paths.
for _, spec in ipairs(classes) do
  local cls, pred = spec[1], spec[2]
  local want, wn = filter(all, pred)
  local got, gn = gsub(all, cls, "@")
  h.eq(got, want, cls .. ": single-match rewrite over 0..255")
  h.eq(gn, wn, cls .. ": single-match count over 0..255")
  local rwant, rn = runs(all, pred)
  local rgot, rgn = gsub(all, cls .. "+", "@")
  h.eq(rgot, rwant, cls .. "+: greedy run rewrite over 0..255")
  h.eq(rgn, rn, cls .. "+: greedy run count over 0..255")
  for startc = 0, 255 do
    local exp = nil
    for c = startc, 255 do
      if pred(c) then exp = c + 1 break end
    end
    local s, e = find(all, cls, startc + 1)
    h.eq(s, exp, cls .. ": find from byte " .. startc)
    if exp then h.eq(e, exp, cls .. ": find end from byte " .. startc) end
  end
end

-- Short runs and gaps around the 12-probe scalar prefix, with alternating
-- one- and two-class replacements so the compiled descriptor is reused across
-- all lengths.
for _, spec in ipairs(classes) do
  local cls, pred = spec[1], spec[2]
  local ch = (pred == is_digit or pred == is_lower) and
    ((pred == is_digit) and "1" or "q") or "?"
  if pred == is_upper then ch = "Q" end
  if pred == is_space then ch = " " end
  local function mk(n)
    local t = {}
    for i = 1, n do t[i] = ch end
    return concat(t)
  end
  local sep = cls == "%s" and "x" or "!"
  for rlen = 0, 19 do
    local run = mk(rlen)
    for glen = 0, 17, 3 do
      local subj = rep(sep, glen) .. run .. rep(sep, glen) .. run ..
                   rep(sep, 1)
      local rwant, rn = runs(subj, pred)
      local rgot, rgn = gsub(subj, cls .. "+", "@")
      h.eq(rgot, rwant,
        ("%s: short run %d gap %d rewrite"):format(cls, rlen, glen))
      h.eq(rgn, rn,
        ("%s: short run %d gap %d count"):format(cls, rlen, glen))
      local lead = 0
      while lead < #subj and pred(byte(subj, lead + 1)) do lead = lead + 1 end
      h.eq(#match(subj, "^(" .. cls .. "*)"), lead,
        ("%s: short run %d gap %d leading match"):format(cls, rlen, glen))
    end
  end
end

-- Adjacent class pair scans exercise bclass_pair_find with one-range and
-- map-fallback descriptors over short and long gaps.
local pairs = {
  { "%d%l", function(a, b) return is_digit(a) and is_lower(b) end },
  { "%l%d", function(a, b) return is_lower(a) and is_digit(b) end },
  { "%a%a", function(a, b) return is_alpha(a) and is_alpha(b) end },
  { "[0-9][a-z]", function(a, b) return is_digit(a) and is_lower(b) end },
}
local sample = "a1b22c333!dd44ee!7f8g!xyz90123"
for _, spec in ipairs(pairs) do
  local pat, pred = spec[1], spec[2]
  local out = {}
  local i = 1
  while i < #sample do
    local a, b = byte(sample, i), byte(sample, i + 1)
    if pred(a, b) then
      out[#out + 1] = "@"; i = i + 2
    else
      out[#out + 1] = char(a); i = i + 1
    end
  end
  if i <= #sample then out[#out + 1] = char(byte(sample, i)) end
  local want, wn = concat(out), 0
  for _ in want:gmatch("@") do wn = wn + 1 end
  local got, gn = gsub(sample, pat, "@")
  h.eq(got, want, pat .. ": pair gsub rewrite")
  h.eq(gn, wn, pat .. ": pair gsub count")
  local gm = {}
  for m in gmatch(sample, pat) do gm[#gm + 1] = m end
  h.eq(#gm, wn, pat .. ": pair gmatch count")
  for _, m in ipairs(gm) do
    h.ok(pat == "%a%a" or #m == 2, pat .. ": pair match width")
  end
end

-- Mix one-range and complex classes while other short classes churn the
-- compiled-class cache; every result must stay exact.
for round = 1, 3 do
  for i, spec in ipairs(classes) do
    local cls, pred = spec[1], spec[2]
    local subj = "1qQ a!?" .. rep("1", round + i % 5) .. "zz" ..
                 rep("9", round + 2) .. "!!"
    local _, wn = runs(subj, pred)
    local _, gn = gsub(subj, cls .. "+", "@")
    h.eq(gn, wn, ("%s: cache churn round %d class %d"):format(cls, round, i))
  end
end

-- JIT/interpreter parity for short scans.
local function scan(s)
  local total = 0
  for _ = 1, 40 do
    local out, n = gsub(s, "%d+", "#")
    total = total + n + #out
    out, n = gsub(s, "%l+", "@")
    total = total + n + #out
    total = total + (find(s, "%u") or 0)
    total = total + #match(s, "^([%d]+)")
    for w in gmatch(s, "%d%l") do total = total + #w end
  end
  return total
end
local jsample = "12ab34cd!56ef78gh!90ij"
local jexpect = scan(jsample)
h.ok(jexpect > 0, "short-scan parity checksum nonzero")
h.eq(h.jit_consistent(scan, "short-scan class paths", jsample), jexpect,
  "short-scan class paths: JIT matches interpreter")
if jit.status() then
  h.assert_traced(function() return scan(jsample) end, "short-scan class paths")
end

h.done()
