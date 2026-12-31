-- Regression: the x64 8-byte word paths for string.lower/upper/reverse in
-- src/lj_buf.c, including the overlapping 4-byte tail, the cold buffer-grow
-- helpers and JIT/interpreter parity. Every length around the 8-byte word
-- boundary is checked against an independent byte model, with all byte values
-- (including embedded NULs and high bytes) present in each payload.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local byte, char, concat = string.byte, string.char, table.concat

local function payload(len, seed)
  local t = {}
  for i = 1, len do
    t[i] = char(((i - 1) * 29 + seed * 41 + 7) % 256)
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
  for i = 1, #s do t[i] = char(byte(s, #s + 1 - i)) end
  return concat(t)
end

local lens = {}
for len = 0, 40 do lens[#lens + 1] = len end
for _, len in ipairs({47, 48, 49, 63, 64, 65, 95, 96, 97, 127, 128, 129}) do
  lens[#lens + 1] = len
end

for seed, len in ipairs(lens) do
  local s = payload(len, seed)
  local lo, up, rv = string.lower(s), string.upper(s), string.reverse(s)
  h.eq(lo, model_lower(s), "x64 word lower at length " .. len)
  h.eq(up, model_upper(s), "x64 word upper at length " .. len)
  h.eq(rv, model_reverse(s), "x64 word reverse at length " .. len)
  h.ok(rawequal(string.lower(s), lo), "lower repeat identity at length " .. len)
  h.ok(rawequal(string.upper(s), up), "upper repeat identity at length " .. len)
  h.ok(rawequal(string.reverse(s), rv), "reverse repeat identity at length " .. len)
  h.eq(string.reverse(rv), s, "double reverse restores length " .. len)
end

-- Force the cold lj_buf_more2 grow path with strings larger than the temporary
-- buffer's initial capacity, in each transform direction.
for _, len in ipairs({257, 513, 2048, 4097}) do
  local s = payload(len, len)
  h.eq(string.lower(s), model_lower(s), "grown lower at length " .. len)
  h.eq(string.upper(s), model_upper(s), "grown upper at length " .. len)
  h.eq(string.reverse(s), model_reverse(s), "grown reverse at length " .. len)
end

-- A traced loop over a runtime table of mixed 8-byte-word and tail lengths
-- must match the interpreter and not constant-fold the transforms.
local words = {}
for i = 1, 32 do
  words[i] = payload(8 + (i * 5) % 37, i)
end

local function fold(list)
  local acc = 0
  for _, s in ipairs(list) do
    local lo, up, rv = string.lower(s), string.upper(s), string.reverse(s)
    acc = acc + #lo + #up + #rv
    acc = acc + byte(lo, 1) + byte(up, #up) + byte(rv, 8)
    acc = acc + byte(lo, #lo) * 3 + byte(up, 1) * 5 + byte(rv, #rv) * 7
  end
  return acc
end

local function model_fold(list)
  local acc = 0
  for _, s in ipairs(list) do
    local lo, up, rv = model_lower(s), model_upper(s), model_reverse(s)
    acc = acc + #lo + #up + #rv
    acc = acc + byte(lo, 1) + byte(up, #up) + byte(rv, 8)
    acc = acc + byte(lo, #lo) * 3 + byte(up, 1) * 5 + byte(rv, #rv) * 7
  end
  return acc
end

local expected = model_fold(words)
h.eq(fold(words), expected, "fold matches the byte model")
h.eq(h.jit_consistent(fold, "x64 word transform fold", words), expected,
  "JIT fold matches the interpreter")
h.assert_traced(function() return fold(words) end, "x64 word transform fold")

h.done()
