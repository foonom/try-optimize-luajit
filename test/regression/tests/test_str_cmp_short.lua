-- Regression: lj_str_cmp() must order strings of every short length (0..12)
-- exactly as unsigned-byte lexicographic comparison, including embedded NUL,
-- high bytes >= 128, prefix/equal-prefix cases, and the branchless tail-word
-- clamp used instead of a data-dependent shift branch (src/lj_str.c).
-- Covers interpreter `<`/`>`/`<=`/`>=`, default table.sort, and JIT parity.
local dir = (arg and arg[0] and arg[0]:match("^(.*)[/\\]")) or "."
local h = dofile(dir .. "/../lib/harness.lua")

local byte, char, concat = string.byte, string.char, table.concat

local function refcmp(a, b)
  local n = #a < #b and #a or #b
  for i = 1, n do
    local ca, cb = byte(a, i), byte(b, i)
    if ca ~= cb then return ca < cb and -1 or 1 end
  end
  if #a == #b then return 0 end
  return #a < #b and -1 or 1
end

-- One-byte strings spanning all byte values exercise the one-word path,
-- including the unsigned ordering of 0x80..0xff.
local singles = {}
for i = 0, 255 do singles[i + 1] = char(i) end
local bad = 0
for i = 1, #singles do
  local a = singles[i]
  for j = 1, #singles, 3 do
    local b = singles[j]
    local r = refcmp(a, b)
    if (a < b) ~= (r < 0) or (a > b) ~= (r > 0) or
       (a <= b) ~= (r <= 0) or (a >= b) ~= (r >= 0) then
      bad = bad + 1
    end
  end
end
h.eq(bad, 0, "one-byte order matches unsigned byte order over 0..255")

-- Mixed short lengths (0..12) with embedded NUL, high bytes, prefixes and
-- equal strings. The reference is an explicit byte loop, not another compare.
local alphabet = { "\0", "\1", "\127", "\128", "\254", "\255", "A", "a", "_" }
local strs = { "", "A", "a", "AA", "AB", "A\0", "A\1", "A\127", "A\128",
               "\0", "\0\0", "\0\1", "\128", "\128\0", "\255", "\255\255",
               "abcdefgh", "abcdefgi", "abcdefg\0", "abcdefg\128",
               "pref", "prefix", "prefixes", "prefix\0", "prefix\255" }
for i = 1, 90 do
  local n = i % 13
  local t = {}
  for j = 1, n do
    t[j] = alphabet[((i * 7 + j * 5) % #alphabet) + 1]
  end
  strs[#strs + 1] = concat(t)
end

bad = 0
for i = 1, #strs do
  local a = strs[i]
  for j = 1, #strs do
    local b = strs[j]
    local r = refcmp(a, b)
    if (a < b) ~= (r < 0) or (a > b) ~= (r > 0) or
       (a <= b) ~= (r <= 0) or (a >= b) ~= (r >= 0) then
      bad = bad + 1
    end
  end
end
h.eq(bad, 0, "short/mixed string order matches byte-loop reference")

-- Tail-word clamp edge cases: prefix equal through a partial 4-byte word.
h.ok("abc" < "abcd", "shorter equal prefix sorts first")
h.ok(not ("abcd" < "abc"), "longer equal prefix sorts after")
h.ok("abc\0" < "abc\1", "partial-word trailing byte compared")
h.ok("abc\255" > "abc\128", "partial-word high bytes compared unsigned")
h.ok("\255" > "\127", "single high byte sorts after 0x7f")
h.ok("" < "\0", "empty string sorts before NUL byte")
h.eq(("x" < "x"), false, "equal one-byte string is not less")

-- Default table.sort uses lj_str_cmp() directly.
local sorted = {}
for i = 1, #strs do sorted[i] = strs[#strs - i + 1] end
table.sort(sorted)
local order_bad = 0
for i = 2, #sorted do
  if refcmp(sorted[i - 1], sorted[i]) > 0 then order_bad = order_bad + 1 end
end
h.eq(order_bad, 0, "default table.sort orders short/mixed strings")

-- JIT/interpreter parity for a hot comparison loop.
local sample = {}
for i = 1, 60 do sample[i] = strs[(i * 11) % #strs + 1] end
local function order_work(rounds)
  local c = 0
  for _ = 1, rounds do
    for i = 1, #sample do
      local a = sample[i]
      for j = 1, #sample do
        local b = sample[j]
        if a < b then c = c + 1 elseif b < a then c = c + 2 end
      end
    end
  end
  return c
end
local expect = 0
for _ = 1, 5 do
  for i = 1, #sample do
    for j = 1, #sample do
      local r = refcmp(sample[i], sample[j])
      if r < 0 then expect = expect + 1 elseif r > 0 then expect = expect + 2 end
    end
  end
end
h.eq(order_work(5), expect, "comparison loop matches reference count")
h.eq(h.jit_consistent(order_work, "short string compare loop", 5), expect,
     "short string compare loop: JIT result matches interpreter")
h.assert_traced(function() return order_work(5) end,
                "short string compare loop")

h.done()
