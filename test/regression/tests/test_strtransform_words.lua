-- Regression: word-wise string.lower / string.upper / string.reverse.
--
-- The x64 buffer transforms process 8-byte chunks (4-byte chunks on x86) for
-- the three whole-string operations (src/lj_buf.c). Those paths start at
-- length 8 and use overlapping final stores, while shorter strings keep the
-- byte loop. Check exact bytes (lower/upper touch only ASCII A-Z / a-z, reverse
-- mirrors every byte) at every boundary length around 8, with all 256 byte
-- values and embedded NULs, in both the interpreter and JIT-compiled loops.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local byte, char, rep, concat = string.byte, string.char, string.rep, table.concat

local function make_bytes(len, seed)
  local t = {}
  for i = 1, len do
    t[i] = char(((i - 1) * 37 + seed * 53 + 11) % 256)
  end
  return concat(t)
end

local function model_lower(s)
  local t = {}
  for i = 1, #s do
    local c = byte(s, i)
    if c >= 65 and c <= 90 then c = c + 32 end
    t[i] = char(c)
  end
  return concat(t)
end

local function model_upper(s)
  local t = {}
  for i = 1, #s do
    local c = byte(s, i)
    if c >= 97 and c <= 122 then c = c - 32 end
    t[i] = char(c)
  end
  return concat(t)
end

local function model_reverse(s)
  local t = {}
  for i = 1, #s do
    t[i] = char(byte(s, #s + 1 - i))
  end
  return concat(t)
end

-- 1. Exact semantics across the length boundaries. Lengths below 8 use the
-- byte loop; 8..16 and longer use 1..N overlapping 4-byte chunks and tails.
local lens = {0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16,
              17, 18, 19, 20, 23, 24, 31, 32, 33, 47, 48, 63, 64, 65, 100}
for n, len in ipairs(lens) do
  local s = make_bytes(len, n + 3)
  local lo = string.lower(s)
  local up = string.upper(s)
  local rv = string.reverse(s)
  h.eq(#lo, len, "lower length " .. len)
  h.eq(#up, len, "upper length " .. len)
  h.eq(#rv, len, "reverse length " .. len)
  h.eq(lo, model_lower(s), "lower bytes at length " .. len)
  h.eq(up, model_upper(s), "upper bytes at length " .. len)
  h.eq(rv, model_reverse(s), "reverse bytes at length " .. len)
  -- Running the transform twice must produce the same interned result.
  h.ok(rawequal(string.lower(s), lo), "lower repeat identity at length " .. len)
  h.ok(rawequal(string.upper(s), up), "upper repeat identity at length " .. len)
  h.ok(rawequal(string.reverse(s), rv), "reverse repeat identity at length " .. len)
  h.eq(string.reverse(rv), s, "double reverse restores length " .. len)
end

-- 2. All 256 byte values in one mixed payload: only ASCII letters move, every
-- other byte (including NUL and >= 128) must be preserved in place.
local all = {}
for i = 0, 255 do all[#all + 1] = char(i) end
local alls = concat(all)
local all_lower = model_lower(alls)
local all_upper = model_upper(alls)
local all_reverse = model_reverse(alls)
h.eq(string.lower(alls), all_lower, "all 256 bytes lower")
h.eq(string.upper(alls), all_upper, "all 256 bytes upper")
h.eq(string.reverse(alls), all_reverse, "all 256 bytes reverse")
for _, c in ipairs({0, 64, 65, 90, 91, 96, 97, 122, 123, 127, 128, 255}) do
  local payload = rep(char(c), 19)
  h.eq(string.lower(payload), rep(char(c >= 65 and c <= 90 and c + 32 or c), 19),
       "uniform byte " .. c .. " lower")
  h.eq(string.upper(payload), rep(char(c >= 97 and c <= 122 and c - 32 or c), 19),
       "uniform byte " .. c .. " upper")
  h.eq(string.reverse(payload), payload,
       "uniform byte " .. c .. " reverse")
end

-- 3. Embedded NULs must be significant and preserved for both word stores
-- and byte tails (no C-string termination anywhere in the transforms).
for _, len in ipairs({7, 8, 9, 10, 15, 16, 17, 33, 64}) do
  local t = {}
  for i = 1, len do t[i] = char(i == 1 and 0 or (i == len and 0 or (i * 29) % 256)) end
  local s = concat(t)
  h.eq(#string.lower(s), len, "NUL lower length " .. len)
  h.eq(#string.upper(s), len, "NUL upper length " .. len)
  h.eq(#string.reverse(s), len, "NUL reverse length " .. len)
  h.eq(string.lower(s), model_lower(s), "NUL lower bytes " .. len)
  h.eq(string.upper(s), model_upper(s), "NUL upper bytes " .. len)
  h.eq(string.reverse(s), model_reverse(s), "NUL reverse bytes " .. len)
end

-- 4. Interpreter/JIT parity on a runtime word table so string.lower/upper/
-- reverse are recorded through their trace IRCALL rather than constant-folded.
-- The table spans short byte-loop and word-loop lengths and varying bytes.
local words = {}
for i = 1, 64 do
  local len = (i * 7) % 45  -- cycles through 0..44, hitting 8 and longer often
  words[i] = make_bytes(len, i + 11)
end

local function transform_sum(mode, list, reps)
  local acc = 0
  for _ = 1, reps do
    for i = 1, #list do
      local s = list[i]
      local t
      if mode == 1 then t = string.lower(s)
      elseif mode == 2 then t = string.upper(s)
      else t = string.reverse(s) end
      acc = acc + #t
      for j = 1, #t, 7 do
        acc = acc + byte(t, j) * j
      end
    end
  end
  return acc
end

for mode = 1, 3 do
  local expected = 0
  for r = 1, 3 do expected = expected + transform_sum(mode, words, 1) end
  h.eq(transform_sum(mode, words, 3), expected,
       "transform sum repeat " .. mode)
  local got = h.jit_consistent(transform_sum, "transform mode " .. mode,
                               mode, words, 3)
  h.eq(got, expected, "transform mode " .. mode .. ": JIT matches model")
end

h.done()
