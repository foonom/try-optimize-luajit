-- Regression: length of a buffer-constructed string (IR_BUFSTR).
--
-- lj_opt_fold.c now folds FLOAD str.len of a buffer construction chain when
-- every appended part has a known length: constant strings, string.char
-- (TOSTR CHAR), nested buffers, extractions (SNEW) and string.rep with a
-- constant pattern. The length then replaces the load and, when nothing else
-- observes the string, the whole buffer/allocation chain is dropped by DCE.
--
-- The fold must agree with the real buffer contents for every edge case:
-- zero and negative repeat counts (string.rep appends nothing), empty
-- patterns, a separator (whose prefix is put once), character values with
-- embedded NUL/0xff bytes, and buffer reuse via an APPEND header
-- (`string.rep(...) .. s`). These builders deliberately avoid string.rep and
-- string.char, so the model is independent of the code being tested.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local char, concat = string.char, table.concat

-- Build `pat` repeated `n` times, joined by `sep` (as string.rep does).
-- n <= 0 is the empty string, n == 1 is just `pat`, and the separator only
-- appears between copies (never at the start or the end).
local function rep_model(pat, n, sep)
  if n <= 0 then return "" end
  local parts = {pat}
  for i = 2, n do
    parts[#parts + 1] = sep or ""
    parts[#parts + 1] = pat
  end
  return concat(parts)
end

-- Exhaustive small grid: content and length of every pattern/repeat/separator
-- combination around the zero boundary. Comparing the actual string also
-- proves the fold did not lose bytes when only the length was observed.
local patterns = { "", "a", "ab", "abcde", "\0\0", "\0a\255" }
local seps = { "", "-", "--", "\0" }
local bad_content, bad_len = 0, 0
for _, pat in ipairs(patterns) do
  for _, sep in ipairs(seps) do
    for n = -3, 24 do
      local want_plain = rep_model(pat, n)
      local want_sep = rep_model(pat, n, sep)
      local got_plain = pat:rep(n)
      local got_sep = pat:rep(n, sep)
      if got_plain ~= want_plain then bad_content = bad_content + 1 end
      if got_sep ~= want_sep then bad_content = bad_content + 1 end
      if #got_plain ~= #want_plain then bad_len = bad_len + 1 end
      if #got_sep ~= #want_sep then bad_len = bad_len + 1 end
    end
  end
end
h.eq(bad_content, 0, "string.rep content matches the model on the small grid")
h.eq(bad_len, 0, "string.rep length matches the model on the small grid")

-- Pinned edges where an off-by-one repeat or a missing prefix shows up.
h.eq(#char(65), 1, "string.char of one byte is length 1")
h.eq(#char(0, 0, 0, 0), 4, "string.char keeps embedded NUL bytes")
h.eq(#("a" .. char(255) .. "b"), 3, "concat of chars and constants")
h.eq(#("ab"):rep(0), 0, "rep of an empty count is empty")
h.eq(#("ab"):rep(-7), 0, "rep of a negative count is empty")
h.eq(#("ab"):rep(1, "--"), 2, "rep with a separator of count 1 is just pat")
h.eq(#("ab"):rep(2, "--"), 6, "rep with a separator of count 2 is pat+sep+pat")

-- Length-only hot loops. Their repeat counts are dynamic and cross zero, so
-- the compiled code exercises both the MAX(count, 0) clamp and the
-- recorder's side exit for the separator path.
local function rep_len_sum(rounds, n)
  local total = 0
  for i = 1, n * rounds do
    total = total + #("ab"):rep(i % 5 - 2)
  end
  return total
end

local function rep_sep_len_sum(rounds, n)
  local total = 0
  for i = 1, n * rounds do
    total = total + #("q"):rep(i % 7 - 1, "--")
  end
  return total
end

local function char_len_sum(rounds, n)
  local total = 0
  for i = 1, n * rounds do
    -- Four bytes: 65 + i%26, NUL, 255 and 10. The first byte keeps the
    -- argument non-constant.
    total = total + #char(65 + i % 26, 0, 255, 10)
  end
  return total
end

-- Buffer reuse: the reps's buffer is continued by concat (APPEND header), so
-- the fold has to count the prefix built by string.rep plus the suffix.
local function cat_len_sum(rounds, n)
  local total = 0
  for i = 1, n * rounds do
    total = total + #(("ab"):rep(i % 9) .. "!")
  end
  return total
end

-- The string content is observed too, so the buffer must still be materialized
-- correctly (the length fold must not remove a live chain).
local function content_sum(rounds, n)
  local total = 0
  for i = 1, n * rounds do
    local s = ("ab"):rep(i % 9 + 1)
    total = total + #s + s:byte(1) + s:byte(#s)
  end
  return total
end

local function rep_model_len(i)  -- #("ab"):rep(i % 5 - 2)
  local n = i % 5 - 2
  return n > 0 and 2 * n or 0
end

local function rep_sep_model_len(i)  -- #("q"):rep(i % 7 - 1, "--")
  local n = i % 7 - 1
  if n <= 0 then return 0 end
  return 1 + 3 * (n - 1)
end

local function cat_model_len(i)  -- #(("ab"):rep(i % 9) .. "!")
  local n = i % 9
  return (n > 0 and 2 * n or 0) + 1
end

-- Closed-form checks (no string.rep/char in the models).
h.eq(rep_len_sum(1, 5), 6, "plain rep lengths over one zero-crossing cycle")
h.eq(rep_sep_len_sum(1, 7), 35, "separator rep lengths over one cycle")
h.eq(char_len_sum(1, 26), 104, "char lengths are 4 bytes per step")
h.eq(cat_len_sum(1, 9), 81, "concat continues the rep buffer")

local bad_rep, bad_rep_sep, bad_char, bad_cat, bad_content = 0, 0, 0, 0, 0
for rounds = 0, 2 do
  for n = 0, 40 do
    local want_rep, want_rep_sep, want_cat, want_content = 0, 0, 0, 0
    for i = 1, n * rounds do
      want_rep = want_rep + rep_model_len(i)
      want_rep_sep = want_rep_sep + rep_sep_model_len(i)
      want_cat = want_cat + cat_model_len(i)
      local k = i % 9 + 1
      want_content = want_content + 2 * k + 97 + 98
    end
    if rep_len_sum(rounds, n) ~= want_rep then bad_rep = bad_rep + 1 end
    if rep_sep_len_sum(rounds, n) ~= want_rep_sep then
      bad_rep_sep = bad_rep_sep + 1
    end
    if char_len_sum(rounds, n) ~= 4 * n * rounds then
      bad_char = bad_char + 1
    end
    if cat_len_sum(rounds, n) ~= want_cat then bad_cat = bad_cat + 1 end
    if content_sum(rounds, n) ~= want_content then
      bad_content = bad_content + 1
    end
  end
end
h.eq(bad_rep, 0, "plain rep length loop matches its model on a grid")
h.eq(bad_rep_sep, 0, "separator rep length loop matches its model on a grid")
h.eq(bad_char, 0, "char length loop matches its model on a grid")
h.eq(bad_cat, 0, "buffer-reuse length loop matches its model on a grid")
h.eq(bad_content, 0, "content-observed rep loop matches its model on a grid")

-- A variable-length part must keep the real buffer: the fold has to bail out
-- when a put's length is only known at runtime.
local function tostring_len_sum(n)
  local total = 0
  for i = 1, n do
    total = total + #("item" .. tostring(i))
  end
  return total
end
local want = 0
for i = 1, 200 do want = want + 4 + #tostring(i) end
h.eq(tostring_len_sum(200), want, "concat with tostring keeps its runtime length")

-- JIT/interpreter parity at sizes large enough to compile the loops.
h.eq(h.jit_consistent(rep_len_sum, "rep_len_sum", 4, 2000),
  (function() local s = 0; for i = 1, 8000 do s = s + rep_model_len(i) end; return s end)(),
  "rep length loop: JIT result matches the interpreter")
h.eq(h.jit_consistent(rep_sep_len_sum, "rep_sep_len_sum", 4, 2000),
  (function() local s = 0; for i = 1, 8000 do s = s + rep_sep_model_len(i) end; return s end)(),
  "separator rep length loop: JIT result matches the interpreter")
h.eq(h.jit_consistent(cat_len_sum, "cat_len_sum", 4, 2000),
  (function() local s = 0; for i = 1, 8000 do s = s + cat_model_len(i) end; return s end)(),
  "buffer-reuse length loop: JIT result matches the interpreter")
h.eq(h.jit_consistent(char_len_sum, "char_len_sum", 4, 2000), 4 * 2000 * 4,
  "char length loop: JIT result matches the interpreter")
h.eq(h.jit_consistent(content_sum, "content_sum", 2, 1000),
  (function()
    local s = 0
    for i = 1, 2000 do
      local k = i % 9 + 1
      s = s + 2 * k + 97 + 98
    end
    return s
  end)(),
  "content-observed loop: JIT result matches the interpreter")
h.eq(h.jit_consistent(tostring_len_sum, "tostring_len_sum", 200),
  (function()
    local s = 0
    for i = 1, 200 do s = s + 4 + #tostring(i) end
    return s
  end)(),
  "tostring concat: JIT result matches the interpreter")

-- Oversized repetitions must still raise the same error. The fold guards the
-- repeat count against LJ_MAX_STR / #pat, so a count whose product exceeds the
-- string limit takes a side exit and the interpreter raises, exactly like the
-- unoptimized path. Execute the failures from a compiled trace to prove the
-- guard is in place.
local function rep_len(rep)
  return #("ab"):rep(rep)
end
h.assert_traced(function() return rep_len(3) end, "rep_len")
local bad = 0
for i = 1, 200 do
  if not pcall(rep_len, 0x40000000 + i) then bad = bad + 1 end
end
h.eq(bad, 200, "oversized rep raises from the compiled trace")
h.eq(#("ab"):rep(-1), 0, "negative count never raises")
local ok = pcall(function() return #("ab"):rep(0x7fffffff) end)
h.eq(ok, false, "count above the string limit raises")

h.assert_traced(function() return rep_len_sum(4, 2000) end, "rep_len_sum")
h.assert_traced(function() return rep_sep_len_sum(4, 2000) end, "rep_sep_len_sum")
h.assert_traced(function() return cat_len_sum(4, 2000) end, "cat_len_sum")
h.assert_traced(function() return char_len_sum(4, 2000) end, "char_len_sum")
h.assert_traced(function() return content_sum(2, 1000) end, "content_sum")

h.done()
