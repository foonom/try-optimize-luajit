-- Regression: compiled character classes use an accept table and word-wise
-- run/search scans (src/lib_string.c bclass_scan_find/bclass_scan_run,
-- bclass_word_find/bclass_word_skip). The scalar probe, 16-byte SSE2 chunks,
-- 8-byte SWAR chunks and scalar tail must all agree with the byte predicate
-- over the full 0..255 range, at every alignment/tail length and for classes
-- with one to four ranges as well as the >4-range scalar fallback.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local byte, char, concat, find, gsub, match, gmatch, rep =
  string.byte, string.char, table.concat, string.find, string.gsub,
  string.match, string.gmatch, string.rep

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
local all2 = all .. all

-- Classes with 1, 2, 3, 4 and >4 ranges (the last use the scalar fallback),
-- including negations and classes crossing the 128-byte range split.
local classes = {
  { "%d", is_digit }, { "%D", neg(is_digit) },
  { "%a", is_alpha }, { "%A", neg(is_alpha) },
  { "%w", is_alnum }, { "%W", neg(is_alnum) },
  { "%l", is_lower }, { "%L", neg(is_lower) },
  { "%u", is_upper }, { "%U", neg(is_upper) },
  { "%x", is_xdigit }, { "%X", neg(is_xdigit) },
  { "%s", is_space }, { "%S", neg(is_space) },
  { "%p", is_punct }, { "%P", neg(is_punct) },
  { "%c", is_cntrl }, { "%C", neg(is_cntrl) },
  { "%g", is_graph }, { "%G", neg(is_graph) },
  { "%z", function(c) return c == 0 end },
  { "%Z", function(c) return c ~= 0 end },
  { "[0-9a-f]", function(c) return is_digit(c) or (c >= 97 and c <= 102) end },
  { "[^%s]", neg(is_space) },
  { "[%w_]", function(c) return is_alnum(c) or c == 95 end },
  { "[%a%d_]", function(c) return is_alnum(c) or c == 95 end },
  { "[^%z]", function(c) return c ~= 0 end },
  { "[%z\1-\255]", function() return true end },
  { "[\128-\255]", function(c) return c >= 128 end },
  { "[%z\1-\127]", function(c) return c <= 127 end },
}

-- Full byte matrix: single-match rewrites, greedy runs, gsub leaf, and
-- string.find() from every possible start offset (search scans).
for _, spec in ipairs(classes) do
  local cls, pred = spec[1], spec[2]
  local want, wn = filter(all, pred)
  local got, gn = gsub(all, cls, "@")
  h.eq(got, want, cls .. ": single-match rewrite over 0..255")
  h.eq(gn, wn, cls .. ": single-match count over 0..255")

  local rwant, rn = runs(all2, pred)
  local rgot, rgn = gsub(all2, cls .. "+", "@")
  h.eq(rgot, rwant, cls .. "+: greedy run rewrite over 0..255 twice")
  h.eq(rgn, rn, cls .. "+: greedy run count over 0..255 twice")

  local first = nil
  for c = 0, 255 do
    if pred(c) then first = c break end
  end
  local bad = 0
  for startc = 0, 255 do
    local exp = nil
    for c = startc, 255 do
      if pred(c) then exp = c + 1 break end
    end
    local s, e = find(all, cls, startc + 1)
    if s ~= exp or (exp and e ~= exp) then bad = bad + 1 end
  end
  h.eq(bad, 0, cls .. ": find from every start offset")
  if first then
    h.eq(find(all, cls), first + 1, cls .. ": first find position")
  end
end

-- Long runs around the scalar probe (12), SSE2 (16) and SWAR (8) chunk
-- boundaries, with a non-matching terminator and a matching tail after it.
local long_cases = {
  { "%d", is_digit, "1", "!" },
  { "%D", neg(is_digit), "!", "1" },
  { "%a", is_alpha, "q", "!" },
  { "%A", neg(is_alpha), char(200), "a" },
  { "%w", is_alnum, "7", "!" },
  { "%W", neg(is_alnum), "!", "a" },
  { "%s", is_space, " ", "x" },
  { "%S", neg(is_space), "x", " " },
  { "%z", function(c) return c == 0 end, char(0), "!" },
  { "[^%s]", neg(is_space), "x", " " },
  { "[%w_]", function(c) return is_alnum(c) or c == 95 end, "_", "!" },
  { "[0-9a-f]", function(c) return is_digit(c) or (c >= 97 and c <= 102) end,
    "f", "!" },
  { "[%a%d_]", function(c) return is_alnum(c) or c == 95 end, "Z", "!" },
  { "[\128-\255]", function(c) return c >= 128 end, char(200), "!" },
  { "[%z\1-\127]", function(c) return c <= 127 end, "m", char(200) },
  { "[^%z]", function(c) return c ~= 0 end, "x", char(0) },
  { "[^a-z]", neg(is_lower), char(128), "a" },
}
local lengths = { 0, 1, 2, 7, 8, 9, 11, 12, 13, 15, 16, 17, 18, 23, 24, 31, 32, 33, 47, 48, 49 }
for _, spec in ipairs(long_cases) do
  local cls, pred, ch, term = spec[1], spec[2], spec[3], spec[4]
  for _, n in ipairs(lengths) do
    local run = rep(ch, n)
    local subj = run .. term
    local cap = match(subj, "^(" .. cls .. "*)")
    h.eq(cap, run, ("%s: * leading run length %d"):format(cls, n))
    if n > 0 then
      h.eq(match(subj, "^(" .. cls .. "+)"), run,
        ("%s: + leading run length %d"):format(cls, n))
    else
      h.eq(match(subj, "^(" .. cls .. "+)"), nil,
        ("%s: + rejects empty run"):format(cls))
    end
    local shifted = term .. run .. term
    local s = find(shifted, cls)
    if n > 0 then
      h.eq(s, 2, ("%s: find run after prefix length %d"):format(cls, n))
    else
      h.eq(s, nil, ("%s: find misses empty run"):format(cls))
    end
    local tail = run .. term .. rep(ch, 3)
    local rwant, rn = runs(tail, pred)
    local rgot, rgn = gsub(tail, cls .. "+", "@")
    h.eq(rgot, rwant, ("%s: two runs rewrite tail %d"):format(cls, n))
    h.eq(rgn, rn, ("%s: two runs count tail %d"):format(cls, n))
  end
  -- Find misses over longer non-matching stretches and hits near the end.
  for miss = 0, 35 do
    local hit = find(rep(term, miss) .. ch .. term, cls)
    h.eq(hit, miss + 1, ("%s: find miss prefix %d"):format(cls, miss))
    local none = find(rep(term, miss), cls)
    h.eq(none, nil, ("%s: find all-miss prefix %d"):format(cls, miss))
  end
end

-- A class that accepts every byte cannot be terminated; its runs span the
-- whole subject and exercise range splitting across 0..255.
for _, n in ipairs(lengths) do
  local run = rep("x", n)
  h.eq(match(run, "^([%z\1-\255]*)"), run,
    ("all-byte class leading run %d"):format(n))
  h.eq(select(2, gsub(run, "[%z\1-\255]+", "@")), n > 0 and 1 or 0,
    ("all-byte class gsub count %d"):format(n))
  h.eq(find(run, "[%z\1-\255]"), n > 0 and 1 or nil,
    ("all-byte class find %d"):format(n))
end

-- Composite-class tails: verify word scans stop exactly at the first byte
-- outside the class, including after >16 matching bytes.
local composite = {
  { "%a", is_alpha, "abcXYZ" },
  { "%w", is_alnum, "aZ09" },
  { "%A", neg(is_alpha), " 123" },
  { "%W", neg(is_alnum), "!? \t" },
  { "[^%s]", neg(is_space), "abc123" },
  { "[%w_]", function(c) return is_alnum(c) or c == 95 end, "a_9" },
  { "[0-9a-f]", function(c) return is_digit(c) or (c >= 97 and c <= 102) end,
    "0f9a" },
  { "[\128-\255]", function(c) return c >= 128 end,
    char(128) .. char(200) .. char(255) },
  { "[^%z]", function(c) return c ~= 0 end, "abc" .. char(255) },
  { "[^a-z]", neg(is_lower), "ABC123" },
}
for _, spec in ipairs(composite) do
  local cls, pred, chars = spec[1], spec[2], spec[3]
  local subj = rep(chars, 7) .. "!" .. rep(chars, 2)
  if cls == "[^%s]" or cls == "%A" or cls == "%W" or cls == "[^a-z]" or
     cls == "[^%z]" then
    -- Pick a separator that is outside this particular class.
    local sep = cls == "[^%s]" and " " or
                cls == "%A" and "a" or
                cls == "%W" and "a" or
                cls == "[^a-z]" and "a" or char(0)
    subj = rep(chars, 7) .. sep .. rep(chars, 2)
  end
  local rwant, rn = runs(subj, pred)
  local rgot, rgn = gsub(subj, cls .. "+", "@")
  h.eq(rgot, rwant, cls .. ": composite long run rewrite")
  h.eq(rgn, rn, cls .. ": composite long run count")
  local lead = 0
  while lead < #subj and pred(byte(subj, lead + 1)) do lead = lead + 1 end
  h.eq(#match(subj, "^(" .. cls .. "*)"), lead,
    cls .. ": composite leading run length")
end

-- Many distinct classes evict/reinstall descriptors while long runs are in
-- use; the scan must re-read the installed table/ranges safely.
local evict = {
  { "[a-z]", is_lower, "q", "!" },
  { "[A-Z]", is_upper, "Q", "!" },
  { "[0-9]", is_digit, "7", "!" },
  { "[%a]", is_alpha, "q", "!" },
  { "[%d]", is_digit, "7", "!" },
  { "[%s]", is_space, " ", "x" },
  { "[^%w]", neg(is_alnum), "!", "a" },
  { "[a-f0-9]", function(c) return is_digit(c) or (c >= 97 and c <= 102) end,
    "a", "z" },
  { "%a", is_alpha, "q", "!" },
  { "%d", is_digit, "7", "!" },
  { "%s", is_space, " ", "x" },
  { "%w", is_alnum, "7", "!" },
  { "%l", is_lower, "q", "!" },
  { "%u", is_upper, "Q", "!" },
  { "%p", is_punct, "!", "a" },
  { "%W", neg(is_alnum), "!", "a" },
  { "%D", neg(is_digit), "!", "1" },
  { "%S", neg(is_space), "x", " " },
  { "%x", is_xdigit, "a", "!" },
  { "[abc]", function(c) return c == 97 or c == 98 or c == 99 end, "b", "!" },
  { "[^abc]", function(c) return c ~= 97 and c ~= 98 and c ~= 99 end, "z", "a" },
  { "[A-Za-z]", is_alpha, "q", "!" },
  { "[0-9a-fA-F]", is_xdigit, "a", "!" },
  { "[ \t]", function(c) return c == 32 or c == 9 end, " ", "x" },
}
for round = 1, 3 do
  for i, spec in ipairs(evict) do
    local cls, _, ch, term = spec[1], spec[2], spec[3], spec[4]
    local subj = rep(ch, 40) .. term .. rep(ch, 5)
    local _, n = gsub(subj, cls .. "+", "@")
    h.eq(n, 2, ("cache pressure round %d class %d %s"):format(round, i, cls))
  end
end

-- gmatch and lazy expansion still agree on long subjects and short fallback.
local sample = rep("alpha=12345,beta=67890,gamma=7;", 5)
local words, nums = 0, 0
for w in gmatch(sample, "%a+") do words = words + #w end
for n in gmatch(sample, "%d+") do nums = nums + #n end
h.eq(words, 5 * (5 + 4 + 5), "gmatch %a+ long token lengths")
h.eq(nums, 5 * (5 + 5 + 1), "gmatch %d+ long token lengths")
h.eq(match(rep("a", 32) .. "!abc", "^([a-z]-)!abc"), rep("a", 32),
  "min_expand over long compiled class")
h.eq(match("abc" .. rep("Z", 40) .. "!", "^([a-z]+)(%u+)!"),
  "abc", "greedy class run followed by long negated run")
h.eq(select(2, gsub(rep("abc123", 8), "%a+", "@")), 8,
  "gsub alternates long %a+ runs")
h.eq(find(rep("z", 40) .. "7" .. rep("z", 40), "%d"), 41,
  "find word scan finds digit after 40 misses")

-- JIT/interpreter parity for the word-scan paths.
local function scan(s)
  local total = 0
  for _ = 1, 20 do
    local out, n = gsub(s, "%d+", "#")
    total = total + n + #out
    total = total + #match(s, "^([%a_]+)") + #match(s, "^([%w_]+)")
    total = total + (find(s, "%d") or 0)
  end
  return total
end
local jsample = rep("alpha123_456,beta789,", 8)
local jexpect = 20 * 167
h.eq(scan(jsample), jexpect, "word-scan scan checksum")
h.eq(h.jit_consistent(scan, "word-scan class paths", jsample), jexpect,
  "word-scan class paths: JIT matches interpreter")
if jit.status() then
  h.assert_traced(function() return scan(jsample) end, "word-scan class paths")
end

h.done()
